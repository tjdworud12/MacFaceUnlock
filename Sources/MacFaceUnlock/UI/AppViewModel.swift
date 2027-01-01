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
        case .welcome: return L10n.t("시작", "Welcome")
        case .permissions: return L10n.t("권한", "Permissions")
        case .enroll: return L10n.t("얼굴 등록", "Enroll")
        case .password: return L10n.t("암호 저장", "Password")
        case .finish: return L10n.t("완료", "Finish")
        }
    }
}

@MainActor
@Observable
final class AppViewModel {
    var currentStep: WizardStep = .welcome
    var language: AppLanguage = L10n.current {
        didSet {
            L10n.current = language
            refreshStatus()
        }
    }

    // Live status
    var hasTemplate = false
    var hasPassword = false
    var cameraAuthorized = false
    var cameraStatusText = ""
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

    // Trusted Network guard state (SHA-256 gateway IP+MAC, zero Location permission)
    var trustedNetworkEnabled = false
    var trustedNetworkEntries: [TrustedNetworkEntry] = []

    private let keychain = KeychainStore()
    private let templateStore = FaceTemplateStore()
    private let networkStore = TrustedNetworkStore()
    private let updateChecker = UpdateChecker()
    private var monitor: LockWakeMonitor?

    init() {
        refreshStatus()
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

    func setLanguage(_ lang: AppLanguage) {
        language = lang
        statusMessage = ""
        errorMessage = nil
    }

    func refreshStatus() {
        hasTemplate = templateStore.hasTemplate
        hasPassword = keychain.hasPassword()
        axTrusted = UnlockInjector.isAccessibilityTrusted(prompt: false)
        guardState = GuardState.load()
        launchAtLogin = (SMAppService.mainApp.status == .enabled)
        let netCfg = networkStore.load()
        trustedNetworkEnabled = netCfg.enabled
        trustedNetworkEntries = netCfg.entries

        let cam = AVCaptureDevice.authorizationStatus(for: .video)
        switch cam {
        case .authorized:
            cameraAuthorized = true
            cameraStatusText = L10n.t("허용됨", "Allowed")
        case .notDetermined:
            cameraAuthorized = false
            cameraStatusText = L10n.t("미결정", "Not Determined")
        case .denied:
            cameraAuthorized = false
            cameraStatusText = L10n.t("거부됨", "Denied")
        case .restricted:
            cameraAuthorized = false
            cameraStatusText = L10n.t("제한됨", "Restricted")
        @unknown default:
            cameraAuthorized = false
            cameraStatusText = L10n.t("알 수 없음", "Unknown")
        }
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        errorMessage = nil
        do {
            if enabled {
                try SMAppService.mainApp.register()
                statusMessage = L10n.t("로그인 시 자동 실행이 켜졌습니다.", "Launch at login enabled.")
            } else {
                try SMAppService.mainApp.unregister()
                statusMessage = L10n.t("로그인 시 자동 실행이 꺼졌습니다.", "Launch at login disabled.")
            }
            launchAtLogin = (SMAppService.mainApp.status == .enabled)
        } catch {
            launchAtLogin = (SMAppService.mainApp.status == .enabled)
            errorMessage = L10n.t(
                "로그인 항목 설정 실패: \(error.localizedDescription)",
                "Failed to update login item: \(error.localizedDescription)"
            )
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
        resetCaptureUI(hint: L10n.t("얼굴을 원 안에 맞춰 주세요", "Center your face in the circle"))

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

                let koSummary = String(
                    format: "샘플 %d개 · 내부 최대 거리 %.4f · 대칭 변화 %.3f",
                    result.template.sampleCount,
                    result.template.maxIntraDistance,
                    result.observedYawDelta
                )
                let enSummary = String(
                    format: "%d samples · max intra-distance %.4f · motion %.3f",
                    result.template.sampleCount,
                    result.template.maxIntraDistance,
                    result.observedYawDelta
                )
                await MainActor.run {
                    vm.previewSession = nil
                    vm.captureProgress = 1.0
                    vm.captureSuccess = true
                    vm.captureHint = L10n.t("얼굴 등록 완료", "Enrollment complete")
                    vm.lastEnrollSummary = L10n.t(koSummary, enSummary)
                    vm.statusMessage = L10n.t("얼굴 등록이 완료되었습니다.", "Face template saved securely.")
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
            errorMessage = L10n.t(
                "비밀번호를 입력하거나 [다음]으로 건너뛰세요.",
                "Enter your password or click Next to skip."
            )
            return
        }
        do {
            try keychain.savePassword(value)
            passwordInput = ""
            statusMessage = L10n.t(
                "Keychain에 암호를 안전하게 저장했습니다.",
                "Password saved securely in Keychain."
            )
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
        resetCaptureUI(hint: L10n.t("카메라 정면을 바라봐 주세요", "Look straight at the camera"))

        let vm = self
        Task.detached {
            let store = FaceTemplateStore()
            let verifier = CameraFaceVerifier()
            var state = GuardState.load()
            let block = state.isBlocked()
            if block.blocked {
                await MainActor.run {
                    vm.captureHint = ""
                    vm.errorMessage = block.reason ?? L10n.t("비활성화 상태", "Disabled")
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
                let koSummary = String(
                    format: "일치 · 연속 %d프레임 · 거리 %.4f ≤ %.4f · %.2fs",
                    res.matchedFrames,
                    res.bestDistance,
                    res.threshold,
                    res.elapsedSeconds
                )
                let enSummary = String(
                    format: "Matched · %d frames · dist %.4f ≤ %.4f · %.2fs",
                    res.matchedFrames,
                    res.bestDistance,
                    res.threshold,
                    res.elapsedSeconds
                )
                await MainActor.run {
                    vm.previewSession = nil
                    vm.captureProgress = 1.0
                    vm.captureSuccess = true
                    vm.captureHint = L10n.t("일치 확인", "Face matched")
                    vm.lastVerifySummary = L10n.t(koSummary, enSummary)
                    vm.statusMessage = L10n.t("검증 통과 (dry-run)", "Verification passed (dry-run)")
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
            statusMessage = L10n.t("자동 잠금 해제 감시가 중지되었습니다.", "Monitoring stopped.")
        } else {
            do {
                _ = try templateStore.load()
                if keychain.hasPassword() {
                    if var pw = try keychain.loadPassword() {
                        pw.removeAll(keepingCapacity: false)
                    }
                }
            } catch {
                errorMessage = L10n.t(
                    "Keychain 사전 확인 실패: \(error.localizedDescription)",
                    "Keychain pre-check failed: \(error.localizedDescription)"
                )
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
            statusMessage = L10n.t(
                "자동 잠금 해제 감시 중 (잠금 후 복귀/깨어남 시 동작)",
                "Monitoring active (triggers on wake or return while locked)"
            )
        }
    }

    func clearLockout() {
        errorMessage = nil
        var state = GuardState.load()
        state.clearLockout()
        try? state.save()
        statusMessage = L10n.t("쿨다운과 연속 실패 횟수를 초기화했습니다.", "Cooldown and failure counter cleared.")
        refreshStatus()
    }

    func setTrustedNetworkEnabled(_ enabled: Bool) {
        errorMessage = nil
        do {
            let cfg = try networkStore.setEnabled(enabled)
            trustedNetworkEnabled = cfg.enabled
            trustedNetworkEntries = cfg.entries
            statusMessage = enabled
                ? L10n.t("신뢰 네트워크 제한이 켜졌습니다.", "Trusted network restriction enabled.")
                : L10n.t("신뢰 네트워크 제한이 꺼졌습니다.", "Trusted network restriction disabled.")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func addCurrentTrustedNetwork() {
        errorMessage = nil
        do {
            guard let res = try networkStore.addCurrentNetwork() else {
                errorMessage = L10n.t(
                    "현재 네트워크 게이트웨이를 감지할 수 없습니다.",
                    "Could not detect current network gateway."
                )
                return
            }
            trustedNetworkEnabled = res.config.enabled
            trustedNetworkEntries = res.config.entries
            statusMessage = L10n.t(
                "신뢰 네트워크 등록 완료 (\(res.added.label))",
                "Added trusted network (\(res.added.label))"
            )
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func removeTrustedNetwork(id: UUID) {
        errorMessage = nil
        do {
            let cfg = try networkStore.removeEntry(id: id)
            trustedNetworkEnabled = cfg.enabled
            trustedNetworkEntries = cfg.entries
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func resetAll() {
        errorMessage = nil
        if isListening { toggleListening() }
        do {
            try templateStore.delete()
            try keychain.deletePassword()
            networkStore.clearAll()
            trustedNetworkEnabled = false
            trustedNetworkEntries = []
            var state = GuardState.load()
            state.clearLockout()
            state.lastEvent = "reset_full_gui"
            try? state.save()
            lastEnrollSummary = nil
            lastVerifySummary = nil
            resetCaptureUI(hint: "")
            statusMessage = L10n.t(
                "앱 데이터(템플릿·Keychain·쿨다운)를 삭제했습니다. (TCC 권한은 시스템 설정에서 직접 관리)",
                "App data deleted (template, Keychain, cooldown). Manage TCC permissions in System Settings."
            )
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
            updateStatusText = L10n.t("업데이트 확인 중...", "Checking for updates...")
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
                    vm.updateStatusText = L10n.t(
                        "새 버전 있음 (v\(current) → v\(latest))",
                        "Update available (v\(current) → v\(latest))"
                    )
                case .upToDate(let current, _):
                    vm.availableUpdateVersion = nil
                    vm.availableUpdateURL = nil
                    if !silent {
                        vm.updateStatusText = L10n.t("최신 버전입니다 (v\(current))", "Up to date (v\(current))")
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
