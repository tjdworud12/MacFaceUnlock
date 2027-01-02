import AppKit
import Darwin
import Foundation
import MacFaceUnlockCore
import Observation
import SwiftUI

public enum OverlayPhase: Equatable {
    case hidden
    case scanning
    case success
    case failed
    case permissionNeeded
    case cooldown(remainingSeconds: Int)

    public static func formatCooldown(_ seconds: Int) -> String {
        let clamped = max(0, seconds)
        return String(format: "%d:%02d", clamped / 60, clamped % 60)
    }
}

@MainActor
@Observable
final class OverlayModel {
    var phase: OverlayPhase = .hidden
    var shakeToken: Int = 0
    var onRetry: (() -> Void)?
}

/// Optional lock-screen floating pill overlay using dynamically loaded `SkyLight.framework` symbols
/// (same MIT-safe mechanism as `Lakr233/SkyLightWindow`). Fails gracefully to no-UI mode if any
/// private symbol is absent or rejected on a future macOS release.
@MainActor
final class LockScreenOverlay {
    static let shared = LockScreenOverlay()

    private let model = OverlayModel()
    private var panel: NSPanel?
    private var hideWorkItem: DispatchWorkItem?
    private var skyLight: SkyLightBridge?
    private var overlaySpace: UInt64 = 0
    private var didLogAvailability = false

    private init() {
        skyLight = SkyLightBridge.load()
    }

    func showScanning() {
        cancelAutoHide()
        model.phase = .scanning
        ensurePanelVisible()
    }

    func showSuccess(autoHideAfter seconds: TimeInterval = 0.75) {
        cancelAutoHide()
        model.phase = .success
        ensurePanelVisible()
        scheduleHide(after: seconds)
    }

    func showFailed(onRetry: @escaping () -> Void, autoHideAfter seconds: TimeInterval = 8.0) {
        cancelAutoHide()
        model.onRetry = onRetry
        model.phase = .failed
        model.shakeToken += 1
        ensurePanelVisible()
        scheduleHide(after: seconds)
    }

    func showPermissionNeeded(autoHideAfter seconds: TimeInterval = 4.0) {
        cancelAutoHide()
        model.phase = .permissionNeeded
        ensurePanelVisible()
        scheduleHide(after: seconds)
    }

    func showCooldown(remainingSeconds: Int, autoHideAfter seconds: TimeInterval = 2.4) {
        cancelAutoHide()
        model.phase = .cooldown(remainingSeconds: remainingSeconds)
        ensurePanelVisible()
        scheduleHide(after: seconds)
    }

    func hide() {
        cancelAutoHide()
        model.phase = .hidden
        guard let panel else { return }
        panel.orderOut(nil)
        if let bridge = skyLight, overlaySpace != 0 {
            bridge.hideSpace(overlaySpace)
        }
    }

    private func cancelAutoHide() {
        hideWorkItem?.cancel()
        hideWorkItem = nil
    }

    private func scheduleHide(after seconds: TimeInterval) {
        let item = DispatchWorkItem { [weak self] in
            Task { @MainActor in
                self?.hide()
            }
        }
        hideWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: item)
    }

    private func ensurePanelVisible() {
        guard let bridge = skyLight else {
            if !didLogAvailability {
                didLogAvailability = true
                AppLogger.shared.log(category: "overlay", "SkyLight symbols unavailable; falling back to no-UI mode")
            }
            return
        }
        if !didLogAvailability {
            didLogAvailability = true
            AppLogger.shared.log(category: "overlay", "SkyLight bridge loaded successfully")
        }

        let panel = makeOrGetPanel()
        positionPanel(panel)

        if overlaySpace == 0 {
            overlaySpace = bridge.createOverlaySpace(level: 400)
        }
        if overlaySpace != 0 {
            let wid = NSNumber(value: panel.windowNumber)
            bridge.showSpace(overlaySpace)
            bridge.moveWindow(wid, toSpace: overlaySpace)
        }

        panel.orderFrontRegardless()
    }

    private func makeOrGetPanel() -> NSPanel {
        if let existing = panel {
            return existing
        }

        let size = NSSize(width: 268, height: 60)
        let p = NSPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.isMovable = false
        p.hidesOnDeactivate = false
        p.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.screenSaverWindow)) + 1)
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        Self.setCanBecomeVisibleWithoutLogin(p, enabled: true)

        let hosting = NSHostingView(rootView: LockScreenOverlayView(model: model))
        hosting.frame = NSRect(origin: .zero, size: size)
        hosting.autoresizingMask = [.width, .height]
        p.contentView = hosting

        self.panel = p
        return p
    }

    private func positionPanel(_ panel: NSPanel) {
        let screen = NSScreen.main ?? NSScreen.screens.first
        guard let frame = screen?.frame else { return }
        let width: CGFloat = 268
        let height: CGFloat = 60
        let x = frame.midX - width / 2
        let topOffset: CGFloat = 14
        let y = frame.maxY - height - topOffset
        panel.setFrame(NSRect(x: x, y: y, width: width, height: height), display: true)
    }

    private static func setCanBecomeVisibleWithoutLogin(_ panel: NSPanel, enabled: Bool) {
        let selector = NSSelectorFromString("setCanBecomeVisibleWithoutLogin:")
        guard panel.responds(to: selector),
              let imp = panel.method(for: selector)
        else { return }
        typealias SetBoolFn = @convention(c) (AnyObject, Selector, Bool) -> Void
        let fn = unsafeBitCast(imp, to: SetBoolFn.self)
        fn(panel, selector, enabled)
    }
}

/// Dynamic `dlsym` wrapper around private `SkyLight.framework` Space APIs.
private final class SkyLightBridge {
    private typealias MainConnectionIDFn = @convention(c) () -> Int32
    private typealias SpaceCreateFn = @convention(c) (Int32, Int32, Int32) -> UInt64
    private typealias SpaceSetAbsoluteLevelFn = @convention(c) (Int32, UInt64, Int32) -> Int32
    private typealias ShowSpacesFn = @convention(c) (Int32, CFArray) -> Int32
    private typealias HideSpacesFn = @convention(c) (Int32, CFArray) -> Int32
    private typealias AddWindowsFn = @convention(c) (Int32, UInt64, CFArray, Int32) -> Int32

    private let cid: Int32
    private let spaceCreate: SpaceCreateFn
    private let spaceSetLevel: SpaceSetAbsoluteLevelFn
    private let showSpaces: ShowSpacesFn
    private let hideSpaces: HideSpacesFn
    private let addWindows: AddWindowsFn

    private init(
        cid: Int32,
        spaceCreate: SpaceCreateFn,
        spaceSetLevel: SpaceSetAbsoluteLevelFn,
        showSpaces: ShowSpacesFn,
        hideSpaces: HideSpacesFn,
        addWindows: AddWindowsFn
    ) {
        self.cid = cid
        self.spaceCreate = spaceCreate
        self.spaceSetLevel = spaceSetLevel
        self.showSpaces = showSpaces
        self.hideSpaces = hideSpaces
        self.addWindows = addWindows
    }

    static func load() -> SkyLightBridge? {
        let path = "/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight"
        guard let handle = dlopen(path, RTLD_LAZY) else {
            return nil
        }
        guard
            let mainCIDPtr = dlsym(handle, "SLSMainConnectionID"),
            let createPtr = dlsym(handle, "SLSSpaceCreate"),
            let setLevelPtr = dlsym(handle, "SLSSpaceSetAbsoluteLevel"),
            let showPtr = dlsym(handle, "SLSShowSpaces"),
            let hidePtr = dlsym(handle, "SLSHideSpaces"),
            let addWinPtr = dlsym(handle, "SLSSpaceAddWindowsAndRemoveFromSpaces")
        else {
            return nil
        }

        let mainCID = unsafeBitCast(mainCIDPtr, to: MainConnectionIDFn.self)
        return SkyLightBridge(
            cid: mainCID(),
            spaceCreate: unsafeBitCast(createPtr, to: SpaceCreateFn.self),
            spaceSetLevel: unsafeBitCast(setLevelPtr, to: SpaceSetAbsoluteLevelFn.self),
            showSpaces: unsafeBitCast(showPtr, to: ShowSpacesFn.self),
            hideSpaces: unsafeBitCast(hidePtr, to: HideSpacesFn.self),
            addWindows: unsafeBitCast(addWinPtr, to: AddWindowsFn.self)
        )
    }

    func createOverlaySpace(level: Int32) -> UInt64 {
        let space = spaceCreate(cid, 1, 0)
        if space != 0 {
            _ = spaceSetLevel(cid, space, level)
        }
        return space
    }

    func showSpace(_ space: UInt64) {
        let arr = [NSNumber(value: space)] as CFArray
        _ = showSpaces(cid, arr)
    }

    func hideSpace(_ space: UInt64) {
        let arr = [NSNumber(value: space)] as CFArray
        _ = hideSpaces(cid, arr)
    }

    func moveWindow(_ windowID: NSNumber, toSpace space: UInt64) {
        let arr = [windowID] as CFArray
        _ = addWindows(cid, space, arr, 7)
    }
}

// MARK: - SwiftUI Capsule View (4 States)

private struct LockScreenOverlayView: View {
    @Bindable var model: OverlayModel
    @State private var scanOffset: CGFloat = -7
    @State private var pulse = false
    @State private var shakeX: CGFloat = 0

    var body: some View {
        ZStack {
            if model.phase != .hidden {
                pillContent
                    .padding(.horizontal, 14)
                    .frame(height: 46)
                    .background(
                        Capsule()
                            .fill(Color(red: 0.03, green: 0.03, blue: 0.04).opacity(0.95))
                    )
                    .overlay(
                        Capsule()
                            .stroke(Color.white.opacity(0.14), lineWidth: 1)
                    )
                    .offset(x: shakeX)
                    .transition(.opacity.combined(with: .scale(scale: 0.94)))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onChange(of: model.shakeToken) { _, _ in
            triggerShake()
        }
        .onAppear {
            withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) {
                scanOffset = 7
                pulse = true
            }
        }
    }

    @ViewBuilder
    private var pillContent: some View {
        switch model.phase {
        case .hidden:
            EmptyView()

        case .scanning:
            HStack(spacing: 10) {
                ZStack {
                    Image(systemName: "viewfinder")
                        .font(.system(size: 19, weight: .regular))
                        .foregroundStyle(.white)
                    RoundedRectangle(cornerRadius: 1)
                        .fill(Color.white.opacity(0.85))
                        .frame(width: 14, height: 1.6)
                        .offset(y: scanOffset)
                }
                .frame(width: 22, height: 22)

                Text(L10n.t("확인 중...", "Checking..."))
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.95))

                Circle()
                    .fill(Color.white.opacity(pulse ? 0.95 : 0.35))
                    .frame(width: 6, height: 6)
            }

        case .success:
            HStack(spacing: 10) {
                ZStack {
                    Circle()
                        .fill(Color(red: 0.19, green: 0.82, blue: 0.35).opacity(0.18))
                        .frame(width: 22, height: 22)
                    Image(systemName: "checkmark")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(Color(red: 0.19, green: 0.82, blue: 0.35))
                }
                Text(L10n.t("잠금 해제됨", "Unlocked"))
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(.white)
            }

        case .failed:
            HStack(spacing: 10) {
                Image(systemName: "viewfinder")
                    .font(.system(size: 19, weight: .regular))
                    .foregroundStyle(Color(red: 1.0, green: 0.27, blue: 0.23))

                Text(L10n.t("인식 실패", "Not recognized"))
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(Color(red: 1.0, green: 0.80, blue: 0.78))

                Button(L10n.t("재시도", "Retry")) {
                    model.onRetry?()
                }
                .buttonStyle(.plain)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 11)
                .padding(.vertical, 5)
                .background(Capsule().fill(Color.white.opacity(0.16)))
                .overlay(Capsule().stroke(Color.white.opacity(0.28), lineWidth: 1))
            }

        case .permissionNeeded:
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.orange)

                Text(L10n.t("권한 확인 필요", "Check Accessibility"))
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(Color(white: 0.92))
            }

        case let .cooldown(remainingSeconds):
            HStack(spacing: 10) {
                Image(systemName: "lock.slash")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color(red: 1.0, green: 0.27, blue: 0.23))

                Text(
                    L10n.t(
                        "쿨다운 차단 중 · \(OverlayPhase.formatCooldown(remainingSeconds))",
                        "Cooldown · \(OverlayPhase.formatCooldown(remainingSeconds))"
                    )
                )
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(Color(white: 0.88))
            }
        }
    }

    private func triggerShake() {
        let offsets: [CGFloat] = [-6, 6, -4, 4, -2, 0]
        for (idx, val) in offsets.enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(idx) * 0.045) {
                withAnimation(.linear(duration: 0.04)) {
                    shakeX = val
                }
            }
        }
    }
}
