import AppKit
import AVFoundation
import Foundation
import Observation
import ServiceManagement

enum WizardStep: Int, CaseIterable, Identifiable {
    case welcome = 0
    case permissions = 1
    case enroll = 2
    case password = 3
    case finish = 4

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .welcome: return "시작"
        case .permissions: return "권한"
        case .enroll: return "얼굴 등록"
        case .password: return "암호 저장"
        case .finish: return "완료"
        }
    }
}

@MainActor
@Observable
final class AppViewModel {
    var currentStep: WizardStep = .welcome

    // Live status
    var hasTemplate = false
    var hasPassword = false
    var cameraAuthorized = false
    var cameraStatusText = "미결정"
    var axTrusted = false
    var guardState = GuardState.load()
    var launchAtLogin = false

    // Operation state
    var isBusy = false
    var isListening = false
    var statusMessage = ""
    var errorMessage: String?

    // Live circular camera preview & radial gauge state
    var previewSession: AVCaptureSession?
    var captureProgress: Double = 0.0
    var captureFaceDetected = false
    var captureSuccess = false
    var captureHint = ""

    // Enroll / verify metrics
    var lastEnrollSummary: String?
    var lastVerifySummary: String?
    var passwordInput = ""

    // Update check state (GitHub Releases API)
    var currentVersion = UpdateChecker.currentVersion
    var isCheckingUpdate = false
    var availableUpdateVersion: String?
    var availableUpdateURL: URL?
    var updateStatusText: String?

    private let keychain = KeychainStore()
    private let templateStore = FaceTemplateStore()
    private let updateChecker = UpdateChecker()
    private var monitor: LockWakeMonitor?

    init() {
        refreshStatus()
        // Silent 1-time check on launch (ignores network / rate-limit errors).
        checkForUpdates(silent: true)
    }

    var allPermissionsReady: Bool {
        cameraAuthorized && axTrusted
    }

    var isBlocked: Bool {
        guardState.isBlocked().blocked
    }

    var blockReason: String? {
        guardState.isBlocked().reason
    }

    func refreshStatus() {
        hasTemplate = templateStore.hasTemplate
        hasPassword = keychain.hasPassword()
        axTrusted = UnlockInjector.isAccessibilityTrusted(prompt: false)
        guardState = GuardState.load()
        launchAtLogin = (SMAppService.mainApp.status == .enabled)

        let cam = AVCaptureDevice.authorizationStatus(for: .video)
        switch cam {
        case .authorized:
            cameraAuthorized = true
            cameraStatusText = "허용됨"
        case .notDetermined:
            cameraAuthorized = false
            cameraStatusText = "미결정"
        case .denied:
            cameraAuthorized = false
            cameraStatusText = "거부됨"
        case .restricted:
            cameraAuthorized = false
            cameraStatusText = "제한됨"
        @unknown default:
            cameraAuthorized = false
            cameraStatusText = "알 수 없음"
        }
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        errorMessage = nil
        do {
            if enabled {
                try SMAppService.mainApp.register()
                statusMessage = "로그인 시 자동 실행이 켜졌습니다."
            } else {
                try SMAppService.mainApp.unregister()
                statusMessage = "로그인 시 자동 실행이 꺼졌습니다."
            }
            launchAtLogin = (SMAppService.mainApp.status == .enabled)
        } catch {
            launchAtLogin = (SMAppService.mainApp.status == .enabled)
            errorMessage = "로그인 항목 설정 실패: \(error.localizedDescription)"
        }
    }

    func requestCameraPermission() {
        errorMessage = nil
        let vm = self
        Task.detached {
            _ = CameraFaceVerifier.ensureCameraPermission()
            await MainActor.run {
                vm.refreshStatus()
            }
        }
    }

    func openCameraSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera") {
            NSWorkspace.shared.open(url)
        }
    }

    func openAccessibilitySettings() {
        _ = UnlockInjector.isAccessibilityTrusted(prompt: true)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    func revealAppInFinder() {
        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
    }

    private func resetCaptureUI(hint: String) {
        captureProgress = 0.0
        captureFaceDetected = false
        captureSuccess = false
        captureHint = hint
    }

    func runEnroll() {
        guard !isBusy else { return }
        isBusy = true
        errorMessage = nil
        lastEnrollSummary = nil
        statusMessage = ""
        resetCaptureUI(hint: "얼굴을 원 안에 맞춰 주세요")

        let vm = self
        Task.detached {
            let verifier = CameraFaceVerifier()
            let store = FaceTemplateStore()
            do {
                let result = try verifier.enroll(
                    onSessionReady: { session in
                        Task { @MainActor in
                            vm.previewSession = session
                        }
                    },
                    onProgress: { p in
                        Task { @MainActor in
                            vm.captureProgress = p.progress
                            vm.captureFaceDetected = p.faceDetected
                            vm.captureHint = p.hint
                        }
                    }
                )
                try store.save(template: result.template)
                var state = GuardState.load()
                state.clearLockout()
                state.lastEvent = "enrolled_gui"
                try? state.save()

                let summary = String(
                    format: "샘플 %d개 · 내부 최대 거리 %.4f · 대칭 변화 %.3f",
                    result.template.sampleCount,
                    result.template.maxIntraDistance,
                    result.observedYawDelta
                )
                await MainActor.run {
                    vm.previewSession = nil
                    vm.captureProgress = 1.0
                    vm.captureSuccess = true
                    vm.captureHint = "얼굴 등록 완료"
                    vm.lastEnrollSummary = summary
                    vm.statusMessage = "얼굴 등록이 완료되었습니다."
                    vm.isBusy = false
                    vm.refreshStatus()
                }
            } catch {
                await MainActor.run {
                    vm.previewSession = nil
                    vm.captureSuccess = false
                    vm.captureHint = ""
                    vm.errorMessage = error.localizedDescription
                    vm.statusMessage = ""
                    vm.isBusy = false
                    vm.refreshStatus()
                }
            }
        }
    }

    func savePassword() {
        errorMessage = nil
        let value = passwordInput
        guard !value.isEmpty else {
            errorMessage = "비밀번호를 입력하거나 [다음]으로 건너뛰세요."
            return
        }
        do {
            try keychain.savePassword(value)
            passwordInput = ""
            statusMessage = "Keychain에 암호를 안전하게 저장했습니다."
            refreshStatus()
        } catch {
            passwordInput = ""
            errorMessage = error.localizedDescription
        }
    }

    func runDryRunVerify() {
        guard !isBusy else { return }
        isBusy = true
        errorMessage = nil
        lastVerifySummary = nil
        statusMessage = ""
        resetCaptureUI(hint: "카메라 정면을 바라봐 주세요")

        let vm = self
        Task.detached {
            let store = FaceTemplateStore()
            let verifier = CameraFaceVerifier()
            var state = GuardState.load()
            let block = state.isBlocked()
            if block.blocked {
                await MainActor.run {
                    vm.captureHint = ""
                    vm.errorMessage = block.reason ?? "비활성화 상태"
                    vm.isBusy = false
                    vm.refreshStatus()
                }
                return
            }

            do {
                let template = try store.load()
                let res = try verifier.verify(
                    template: template,
                    timeoutSeconds: 5.5,
                    onSessionReady: { session in
                        Task { @MainActor in
                            vm.previewSession = session
                        }
                    },
                    onProgress: { p in
                        Task { @MainActor in
                            vm.captureProgress = p.progress
                            vm.captureFaceDetected = p.faceDetected
                            vm.captureHint = p.hint
                        }
                    }
                )
                state.recordSuccess(event: "verify_success_dry_run_gui")
                try? state.save()
                let summary = String(
                    format: "일치 · 연속 %d프레임 · 거리 %.4f ≤ %.4f · %.2fs",
                    res.matchedFrames,
                    res.bestDistance,
                    res.threshold,
                    res.elapsedSeconds
                )
                await MainActor.run {
                    vm.previewSession = nil
                    vm.captureProgress = 1.0
                    vm.captureSuccess = true
                    vm.captureHint = "일치 확인"
                    vm.lastVerifySummary = summary
                    vm.statusMessage = "검증 통과 (dry-run)"
                    vm.isBusy = false
                    vm.refreshStatus()
                }
            } catch {
                state.recordFailure(event: "verify_failed_gui")
                try? state.save()
                await MainActor.run {
                    vm.previewSession = nil
                    vm.captureSuccess = false
                    vm.captureHint = ""
                    vm.errorMessage = error.localizedDescription
                    vm.statusMessage = ""
                    vm.isBusy = false
                    vm.refreshStatus()
                }
            }
        }
    }

    func toggleListening() {
        if isListening {
            monitor?.stop()
            monitor = nil
            isListening = false
            statusMessage = "자동 잠금 해제 감시가 중지되었습니다."
        } else {
            // Pre-authorize Keychain ACL for BOTH items while unlocked so macOS never
            // displays the "항상 허용" dialog hidden behind the lock screen.
            do {
                _ = try templateStore.load()
                if keychain.hasPassword() {
                    if var pw = try keychain.loadPassword() {
                        pw.removeAll(keepingCapacity: false)
                    }
                }
            } catch {
                errorMessage = "Keychain 사전 확인 실패: \(error.localizedDescription)"
                return
            }

            let vm = self
            let m = LockWakeMonitor(dryRun: false) { msg in
                Task { @MainActor in
                    vm.statusMessage = msg
                    vm.refreshStatus()
                }
            }
            m.start()
            monitor = m
            isListening = true
            statusMessage = "자동 잠금 해제 감시 중 (잠금 후 복귀/깨어남 시 동작)"
        }
    }

    func clearLockout() {
        errorMessage = nil
        var state = GuardState.load()
        state.clearLockout()
        try? state.save()
        statusMessage = "쿨다운과 연속 실패 횟수를 초기화했습니다."
        refreshStatus()
    }

    func resetAll() {
        errorMessage = nil
        if isListening { toggleListening() }
        do {
            try templateStore.delete()
            try keychain.deletePassword()
            var state = GuardState.load()
            state.clearLockout()
            state.lastEvent = "reset_full_gui"
            try? state.save()
            lastEnrollSummary = nil
            lastVerifySummary = nil
            resetCaptureUI(hint: "")
            statusMessage = "앱 데이터(템플릿·Keychain·쿨다운)를 삭제했습니다. (TCC 권한은 시스템 설정에서 직접 관리)"
            refreshStatus()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func goNext() {
        guard let next = WizardStep(rawValue: currentStep.rawValue + 1) else { return }
        errorMessage = nil
        statusMessage = ""
        captureSuccess = false
        captureHint = ""
        currentStep = next
    }

    func goBack() {
        guard let prev = WizardStep(rawValue: currentStep.rawValue - 1) else { return }
        errorMessage = nil
        statusMessage = ""
        captureSuccess = false
        captureHint = ""
        currentStep = prev
    }

    func checkForUpdates(silent: Bool = false) {
        guard !isCheckingUpdate else { return }
        isCheckingUpdate = true
        if !silent {
            errorMessage = nil
            updateStatusText = "업데이트 확인 중..."
        }
        let vm = self
        let checker = updateChecker
        let ver = currentVersion
        Task.detached {
            let result = await checker.check(currentVersion: ver)
            await MainActor.run {
                vm.isCheckingUpdate = false
                switch result {
                case .updateAvailable(let current, let latest, let url):
                    vm.availableUpdateVersion = latest
                    vm.availableUpdateURL = url
                    vm.updateStatusText = "새 버전 있음 (v\(current) → v\(latest))"
                case .upToDate(let current, _):
                    vm.availableUpdateVersion = nil
                    vm.availableUpdateURL = nil
                    if !silent {
                        vm.updateStatusText = "최신 버전입니다 (v\(current))"
                    }
                case .failed(let msg):
                    if !silent {
                        vm.updateStatusText = msg
                    }
                }
            }
        }
    }

    func openUpdatePage() {
        let target = availableUpdateURL ?? UpdateChecker.fallbackReleasesPage
        NSWorkspace.shared.open(target)
    }
}
