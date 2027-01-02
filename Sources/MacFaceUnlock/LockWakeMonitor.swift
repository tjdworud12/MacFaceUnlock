import AppKit
import CoreGraphics
import Foundation
import MacFaceUnlockCore

/// Shared lock-screen / wake / user-return detector used by both CLI `listen`
/// and the SwiftUI menu bar app. Runs a lightweight 0.35s timer ONLY while locked.
final class LockWakeMonitor {
    private let dryRun: Bool
    private let onStatusChange: ((String) -> Void)?
    private var isScreenLocked = false
    private var isVerifying = false
    private var isRunning = false
    private var wasDisplayAsleep = false
    private var lastIdleSeconds: Double = 0.0
    private var lockedAt: Date = Date.distantPast
    private var lastTriggerAt: Date = Date.distantPast
    private var monitorTimer: DispatchSourceTimer?
    private var wsObservers: [NSObjectProtocol] = []
    private var distObservers: [NSObjectProtocol] = []
    private let queue = DispatchQueue(label: "com.macfaceunlock.listener")

    private static let anyInputEvent = CGEventType(rawValue: UInt32.max)!

    /// Authoritative macOS WindowServer check — never trust cached notification booleans alone
    /// before firing camera verification or injecting a password with CGEvent.
    static func isSessionActuallyLocked() -> Bool {
        guard let dict = CGSessionCopyCurrentDictionary() as? [String: Any] else {
            return false
        }
        return (dict["CGSSessionScreenIsLocked"] as? Bool) == true
    }

    init(dryRun: Bool, onStatusChange: ((String) -> Void)? = nil) {
        self.dryRun = dryRun
        self.onStatusChange = onStatusChange
    }

    var active: Bool { isRunning }

    func start() {
        guard !isRunning else { return }
        isRunning = true

        let ws = NSWorkspace.shared.notificationCenter
        let dist = DistributedNotificationCenter.default()

        distObservers.append(
            dist.addObserver(
                forName: Notification.Name("com.apple.screenIsLocked"),
                object: nil,
                queue: .main
            ) { [weak self] _ in
                self?.onScreenLocked()
            }
        )

        distObservers.append(
            dist.addObserver(
                forName: Notification.Name("com.apple.screenIsUnlocked"),
                object: nil,
                queue: .main
            ) { [weak self] _ in
                self?.onScreenUnlocked()
            }
        )

        wsObservers.append(
            ws.addObserver(
                forName: NSWorkspace.didWakeNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                self?.handleTrigger(source: "systemDidWake")
            }
        )

        wsObservers.append(
            ws.addObserver(
                forName: NSWorkspace.screensDidWakeNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                self?.handleTrigger(source: "screensDidWake")
            }
        )

        emit("감시 시작 (dryRun=\(dryRun))")
    }

    func stop() {
        guard isRunning else { return }
        isRunning = false
        stopLockMonitorTimer()

        let ws = NSWorkspace.shared.notificationCenter
        let dist = DistributedNotificationCenter.default()
        for o in wsObservers { ws.removeObserver(o) }
        for o in distObservers { dist.removeObserver(o) }
        wsObservers.removeAll()
        distObservers.removeAll()
        Task { @MainActor in
            LockScreenOverlay.shared.hide()
        }
        emit("감시 중지")
    }

    deinit {
        stop()
    }

    private func emit(_ msg: String) {
        print("[listener] \(msg)")
        AppLogger.shared.log(category: "listener", msg)
        onStatusChange?(msg)
    }

    private func onScreenLocked() {
        isScreenLocked = true
        lockedAt = Date()
        wasDisplayAsleep = CGDisplayIsAsleep(CGMainDisplayID()) != 0
        lastIdleSeconds = CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: Self.anyInputEvent)
        emit("화면 잠금 감지 (displayAsleep=\(wasDisplayAsleep))")
        startLockMonitorTimer()
    }

    private func onScreenUnlocked() {
        isScreenLocked = false
        stopLockMonitorTimer()
        Task { @MainActor in
            LockScreenOverlay.shared.hide()
        }
        emit("화면 잠금 해제 감지")
    }

    private func startLockMonitorTimer() {
        stopLockMonitorTimer()
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + 0.5, repeating: 0.35)
        timer.setEventHandler { [weak self] in
            self?.pollLockWakeSignals()
        }
        monitorTimer = timer
        timer.resume()
    }

    private func stopLockMonitorTimer() {
        monitorTimer?.cancel()
        monitorTimer = nil
    }

    private func pollLockWakeSignals() {
        // Self-heal if `screenIsUnlocked` notification was ever missed.
        guard Self.isSessionActuallyLocked() else {
            isScreenLocked = false
            stopLockMonitorTimer()
            return
        }

        let displayAsleep = CGDisplayIsAsleep(CGMainDisplayID()) != 0
        let idle = CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: Self.anyInputEvent)
        let sinceLock = Date().timeIntervalSince(lockedAt)

        if wasDisplayAsleep && !displayAsleep {
            wasDisplayAsleep = false
            lastIdleSeconds = idle
            handleTrigger(source: "displayWake")
            return
        }
        wasDisplayAsleep = displayAsleep

        if !displayAsleep && sinceLock >= 2.5 && lastIdleSeconds >= 2.0 && idle < 0.6 {
            lastIdleSeconds = idle
            handleTrigger(source: "hidActivityAfterIdle")
            return
        }
        lastIdleSeconds = idle
    }

    private func handleTrigger(source: String, bypassCooldown: Bool = false) {
        let now = Date()
        let actuallyLocked = Self.isSessionActuallyLocked()
        isScreenLocked = actuallyLocked
        guard actuallyLocked || dryRun else {
            emit("트리거 무시(\(source)): 현재 화면 잠금 상태가 아님")
            return
        }
        guard !isVerifying else { return }
        if !bypassCooldown {
            guard now.timeIntervalSince(lastTriggerAt) >= 8.0 else { return }
        }

        let state = GuardState.load()
        if state.isBlocked(now: now).blocked {
            let remaining: Int
            if let until = state.cooldownUntil {
                remaining = max(0, Int(ceil(until.timeIntervalSince(now))))
            } else {
                remaining = 0
            }
            Task { @MainActor in
                LockScreenOverlay.shared.showCooldown(remainingSeconds: remaining)
            }
            emit("트리거 무시(\(source)): 자동 비활성화/쿨다운 중")
            lastTriggerAt = now
            return
        }

        if !dryRun {
            let netCheck = TrustedNetworkStore().isCurrentNetworkAllowed()
            if !netCheck.allowed {
                emit("트리거 무시(\(source)) [네트워크]: \(netCheck.reason ?? "신뢰 네트워크 아님")")
                lastTriggerAt = now
                return
            }
        }

        lastTriggerAt = now
        isVerifying = true
        emit("깨어남/복귀 감지(\(source)) → 얼굴 검증 시작")
        Task { @MainActor in
            LockScreenOverlay.shared.showScanning()
        }

        let isDryRun = self.dryRun
        let settleDelay: TimeInterval = (source == "overlayRetry") ? 0.02 : ((source == "hidActivityAfterIdle") ? 0.05 : 0.15)
        let triggerStarted = Date()
        queue.async { [weak self] in
            defer { self?.isVerifying = false }
            Thread.sleep(forTimeInterval: settleDelay)
            let rc = runVerify(dryRun: isDryRun, timeoutSeconds: 5.5)
            let totalMs = Int(Date().timeIntervalSince(triggerStarted) * 1000)
            if rc == 0 {
                Task { @MainActor in
                    LockScreenOverlay.shared.showSuccess()
                }
                self?.emit("검증 완료 (\(isDryRun ? "dry-run" : "잠금 해제 시도 완료"), total=\(totalMs)ms, settle=\(Int(settleDelay * 1000))ms)")
            } else {
                let latestState = GuardState.load()
                if latestState.isBlocked().blocked {
                    let rem = latestState.cooldownUntil.map { max(0, Int(ceil($0.timeIntervalSinceNow))) } ?? 0
                    Task { @MainActor in
                        LockScreenOverlay.shared.showCooldown(remainingSeconds: rem)
                    }
                } else if rc == 5 {
                    Task { @MainActor in
                        LockScreenOverlay.shared.showPermissionNeeded()
                    }
                } else {
                    Task { @MainActor in
                        LockScreenOverlay.shared.showFailed(onRetry: { [weak self] in
                            self?.handleTrigger(source: "overlayRetry", bypassCooldown: true)
                        })
                    }
                }
                self?.emit("검증 실패/폴백 (code=\(rc), total=\(totalMs)ms)")
            }
        }
    }
}
