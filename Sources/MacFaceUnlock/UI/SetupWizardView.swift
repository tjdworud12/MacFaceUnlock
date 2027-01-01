import MacFaceUnlockCore
import SwiftUI

struct SetupWizardView: View {
    @Bindable var vm: AppViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    stepContent
                    feedbackBanner
                }
                .padding(28)
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            Divider()
            footerBar
        }
        .frame(width: 620, height: 630)
        .background(Color(nsColor: .windowBackgroundColor))
        .task {
            vm.refreshStatus()
        }
        .onAppear {
            // Show Dock icon and enable Cmd+Tab while the Setup Wizard is open.
            NSApp.setActivationPolicy(.regular)
            NSApp.activate(ignoringOtherApps: true)
        }
        .onDisappear {
            // Return to menu-bar-only accessory mode once the Setup Wizard closes.
            NSApp.setActivationPolicy(.accessory)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            vm.refreshStatus()
        }
    }

    // MARK: - Header

    private var headerBar: some View {
        HStack(spacing: 12) {
            Image(systemName: "viewfinder")
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(.primary)

            VStack(alignment: .leading, spacing: 1) {
                Text("MacFaceUnlock")
                    .font(.headline)
                Text(L10n.t("macOS 로컬 얼굴 인식 잠금 해제 설정", "Local face-recognition unlock setup for macOS"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Picker(
                "",
                selection: Binding(
                    get: { vm.language },
                    set: { vm.setLanguage($0) }
                )
            ) {
                ForEach(AppLanguage.allCases) { lang in
                    Text(lang.shortLabel).tag(lang)
                }
            }
            .pickerStyle(.segmented)
            .frame(width: 112)
            .controlSize(.small)

            HStack(spacing: 6) {
                ForEach(WizardStep.allCases) { step in
                    Circle()
                        .fill(step == vm.currentStep ? Color.primary : (step.rawValue < vm.currentStep.rawValue ? Color.primary.opacity(0.45) : Color.secondary.opacity(0.25)))
                        .frame(width: 7, height: 7)
                        .accessibilityLabel(step.title)
                }
            }
            .padding(.leading, 6)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 16)
    }

    // MARK: - Steps

    @ViewBuilder
    private var stepContent: some View {
        switch vm.currentStep {
        case .welcome:
            WelcomeStepView()
        case .permissions:
            PermissionsStepView(vm: vm)
        case .enroll:
            EnrollStepView(vm: vm)
        case .password:
            PasswordStepView(vm: vm)
        case .finish:
            FinishStepView(vm: vm)
        }
    }

    // MARK: - Feedback

    @ViewBuilder
    private var feedbackBanner: some View {
        if let err = vm.errorMessage {
            Label(err, systemImage: "exclamationmark.triangle")
                .font(.callout)
                .foregroundStyle(.red)
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
        } else if !vm.statusMessage.isEmpty {
            HStack(spacing: 8) {
                if vm.isBusy {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Image(systemName: "info.circle")
                        .foregroundStyle(.secondary)
                }
                Text(vm.statusMessage)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
        }
    }

    // MARK: - Footer

    private var footerBar: some View {
        HStack {
            if vm.currentStep != .welcome {
                Button(L10n.t("이전", "Back")) {
                    if reduceMotion {
                        vm.goBack()
                    } else {
                        withAnimation(.easeInOut(duration: 0.18)) { vm.goBack() }
                    }
                }
                .disabled(vm.isBusy)
            }

            Spacer()

            Text("\(vm.currentStep.rawValue + 1) / \(WizardStep.allCases.count) · \(vm.currentStep.title)")
                .font(.caption)
                .foregroundStyle(.secondary)

            Spacer()

            if vm.currentStep != .finish {
                Button(
                    vm.currentStep == .welcome
                        ? L10n.t("시작하기", "Get Started")
                        : L10n.t("다음", "Next")
                ) {
                    if reduceMotion {
                        vm.goNext()
                    } else {
                        withAnimation(.easeInOut(duration: 0.18)) { vm.goNext() }
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(vm.isBusy)
            } else {
                Button(L10n.t("창 닫기 (메뉴 막대에서 유지)", "Close (Keep in Menu Bar)")) {
                    NSApp.keyWindow?.close()
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 14)
    }
}

// MARK: - Step 1: Welcome

private struct WelcomeStepView: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(L10n.t("터미널 없이 5단계로 설정합니다.", "Set up in 5 simple steps — no terminal required."))
                .font(.title2.weight(.semibold))

            Text(
                L10n.t(
                    "Touch ID가 없는 Mac, 구형 MacBook, 클램셸(외부 모니터) 환경에서 전면 카메라와 Apple Vision만으로 로컬 잠금 해제를 구성합니다.",
                    "Configure local face-recognition unlock using only your webcam and Apple Vision — designed for Touch ID-less Macs and external display setups."
                )
            )
            .font(.body)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 10) {
                InfoRow(
                    icon: "lock.shield",
                    title: L10n.t("100% 로컬 처리", "100% Local Processing"),
                    detail: L10n.t(
                        "Python/OpenCV 없이 Swift·Apple 프레임워크만 사용하며 영상은 저장·전송되지 않습니다.",
                        "Pure Swift & Apple Frameworks — no Python/OpenCV, no frames saved or uploaded."
                    )
                )
                InfoRow(
                    icon: "key",
                    title: L10n.t("암호화 저장", "Encrypted Storage"),
                    detail: L10n.t(
                        "얼굴 특징 벡터는 AES-256-GCM, 암호는 Keychain(WhenUnlockedThisDeviceOnly)에 저장합니다.",
                        "Facial descriptor is encrypted with AES-256-GCM; password is stored in macOS Keychain (WhenUnlockedThisDeviceOnly)."
                    )
                )
                InfoRow(
                    icon: "exclamationmark.circle",
                    title: L10n.t("보안 한계 안내", "Security Limitations"),
                    detail: L10n.t(
                        "2D 웹캠 기반 프로토타입 휴리스틱이며, FileVault 부팅 전·완전 로그아웃 상태에서는 동작하지 않습니다.",
                        "2D webcam heuristic prototype. Does not work before FileVault boot or after full logout."
                    )
                )
            }
            .padding(.top, 4)
        }
    }
}

private struct InfoRow: View {
    let icon: String
    let title: String
    let detail: String

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.body)
                .foregroundStyle(.primary)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.medium))
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - Step 2: Permissions

private struct PermissionsStepView: View {
    @Bindable var vm: AppViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(L10n.t("필수 권한 확인", "Permissions"))
                .font(.title2.weight(.semibold))
            Text(
                L10n.t(
                    "카메라와 손쉬운 사용(Accessibility) 권한이 모두 허용되어야 자동 잠금 해제가 동작합니다.",
                    "Both Camera and Accessibility permissions are required for automatic unlock."
                )
            )
            .font(.callout)
            .foregroundStyle(.secondary)

            VStack(spacing: 12) {
                PermissionCard(
                    title: L10n.t("카메라", "Camera"),
                    subtitle: L10n.t("로컬 얼굴 특징 등록 및 검증 (자동 종료)", "Local face enrollment & matching (auto-closes)"),
                    statusText: vm.cameraStatusText,
                    isReady: vm.cameraAuthorized
                ) {
                    if !vm.cameraAuthorized && vm.cameraStatusText == L10n.t("미결정", "Not Determined") {
                        Button(L10n.t("권한 요청", "Request")) { vm.requestCameraPermission() }
                    }
                    Button(L10n.t("설정 열기", "Open Settings")) { vm.openCameraSettings() }
                }

                PermissionCard(
                    title: L10n.t("손쉬운 사용 (Accessibility)", "Accessibility"),
                    subtitle: L10n.t("잠금 화면 비밀번호 유니코드 입력 및 Return 전송", "Type password and press Return on the lock screen"),
                    statusText: vm.axTrusted ? L10n.t("허용됨", "Allowed") : L10n.t("미허용", "Not Allowed"),
                    isReady: vm.axTrusted
                ) {
                    Button(L10n.t("Finder에서 앱 보기", "Reveal App")) { vm.revealAppInFinder() }
                    Button(L10n.t("설정 열기", "Open Settings")) { vm.openAccessibilitySettings() }
                }

                if !vm.axTrusted {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "info.circle")
                            .foregroundStyle(.secondary)
                            .font(.caption)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(
                                L10n.t(
                                    "앱 업데이트(ad-hoc 재서명) 후 시스템 설정에서 이미 켜져 있어도 '미허용'으로 보일 수 있습니다. 목록에서 제거(-) 후 다시 추가하거나 아래 버튼으로 권한 캐시를 초기화하세요.",
                                    "After updating an ad-hoc signed build, macOS may still report 'Not Allowed' even if the toggle is ON. Remove (-) and re-add it, or reset the permission cache below."
                                )
                            )
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            Button(L10n.t("손쉬운 사용 권한 캐시 초기화", "Reset Accessibility Cache")) {
                                vm.resetAccessibilityPermission()
                            }
                            .controlSize(.mini)
                        }
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                }
            }

            HStack {
                Button(L10n.t("권한 다시 확인", "Re-check")) { vm.refreshStatus() }
                Spacer()
                if vm.allPermissionsReady {
                    Label(L10n.t("모든 권한 준비 완료", "All permissions ready"), systemImage: "checkmark.circle.fill")
                        .font(.callout.weight(.medium))
                        .foregroundStyle(.primary)
                }
            }
            .padding(.top, 4)
        }
    }
}

private struct PermissionCard<Actions: View>: View {
    let title: String
    let subtitle: String
    let statusText: String
    let isReady: Bool
    @ViewBuilder let actions: () -> Actions

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: isReady ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(isReady ? .primary : .secondary)
                .font(.title3)

            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(subtitle).font(.caption).foregroundStyle(.secondary)
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 6) {
                Text(statusText)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(isReady ? .primary : .secondary)
                HStack(spacing: 6) {
                    actions()
                }
                .controlSize(.small)
            }
        }
        .padding(14)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
    }
}

// MARK: - Step 3: Enroll

private struct EnrollStepView: View {
    @Bindable var vm: AppViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L10n.t("얼굴 등록", "Enroll Face"))
                .font(.title2.weight(.semibold))
            Text(
                L10n.t(
                    "원 안에 얼굴을 맞추고 정면을 유지한 채 고개를 좌우로 살짝(2~5°) 움직여 주세요. 20개 정면 샘플이 AES-256-GCM으로 암호화 저장됩니다.",
                    "Center your face inside the circle and gently turn 2–5°. Twenty frontal samples are encrypted with AES-256-GCM."
                )
            )
            .font(.callout)
            .foregroundStyle(.secondary)

            CameraPreviewRingView(
                session: vm.previewSession,
                progress: vm.captureProgress,
                faceDetected: vm.captureFaceDetected,
                isSuccess: vm.captureSuccess || (vm.hasTemplate && !vm.isBusy),
                hint: vm.isBusy
                    ? vm.captureHint
                    : (vm.lastEnrollSummary ?? (vm.hasTemplate
                        ? L10n.t("등록된 얼굴 템플릿이 있습니다.", "Face template is enrolled.")
                        : L10n.t("준비되면 아래 버튼을 눌러 시작하세요.", "Click below when you're ready.")))
            )

            HStack {
                Spacer()
                Button(vm.hasTemplate ? L10n.t("다시 등록", "Re-enroll") : L10n.t("얼굴 등록 시작", "Start Enrollment")) {
                    vm.runEnroll()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(vm.isBusy || !vm.cameraAuthorized)
                Spacer()
            }

            if !vm.cameraAuthorized {
                Text(L10n.t("먼저 [권한] 단계에서 카메라 권한을 허용해 주세요.", "Allow Camera access in the Permissions step first."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
            }
        }
    }
}

// MARK: - Step 4: Password

private struct PasswordStepView: View {
    @Bindable var vm: AppViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(L10n.t("macOS 로그인 암호 저장", "Save macOS Password"))
                .font(.title2.weight(.semibold))
            Text(
                L10n.t(
                    "잠금 해제 시 입력할 macOS 암호를 Keychain(kSecAttrAccessibleWhenUnlockedThisDeviceOnly)에 저장합니다. 로그나 파일에는 절대 평문으로 기록되지 않습니다.",
                    "Stores your macOS login password in Keychain (kSecAttrAccessibleWhenUnlockedThisDeviceOnly). Never written to logs or plaintext files."
                )
            )
            .font(.callout)
            .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    SecureField(L10n.t("macOS 로그인 암호", "macOS Login Password"), text: $vm.passwordInput)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { vm.savePassword() }

                    Button(L10n.t("저장", "Save")) { vm.savePassword() }
                        .buttonStyle(.borderedProminent)
                        .disabled(vm.passwordContainsNonASCII)
                }

                if vm.passwordContainsNonASCII {
                    Label(
                        L10n.t(
                            "한글 등 비ASCII 문자가 감지되었습니다. 영문(ABC)으로 전환 후 다시 입력해 주세요.",
                            "Non-ASCII characters detected. Switch to an English (ABC) input source and re-enter."
                        ),
                        systemImage: "exclamationmark.triangle.fill"
                    )
                    .font(.caption)
                    .foregroundStyle(.orange)
                }

                Label(
                    vm.hasPassword
                        ? L10n.t("현재 Keychain에 암호가 저장되어 있습니다.", "Password is saved in Keychain.")
                        : L10n.t("저장된 암호가 없습니다. (dry-run 검증만 가능)", "No password saved yet (dry-run testing only)."),
                    systemImage: vm.hasPassword ? "checkmark.circle.fill" : "circle"
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            .padding(16)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
            .onAppear {
                vm.switchInputSourceToASCIIForPassword()
            }
        }
    }
}

// MARK: - Step 5: Finish

private struct FinishStepView: View {
    @Bindable var vm: AppViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L10n.t("테스트 및 활성화", "Test & Activate"))
                .font(.title2.weight(.semibold))

            if vm.isBusy || vm.previewSession != nil || vm.captureSuccess {
                CameraPreviewRingView(
                    session: vm.previewSession,
                    progress: vm.captureProgress,
                    faceDetected: vm.captureFaceDetected,
                    isSuccess: vm.captureSuccess,
                    hint: vm.captureHint
                )
            }

            Form {
                Section(L10n.t("안전 검증", "Safe Test")) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(L10n.t("얼굴 검증 테스트 (dry-run)", "Test Face Match (dry-run)"))
                            Text(
                                vm.lastVerifySummary
                                    ?? L10n.t("키 입력 없이 카메라·특징 일치만 확인합니다.", "Checks camera & face matching without typing.")
                            )
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button(L10n.t("테스트", "Run Test")) { vm.runDryRunVerify() }
                            .disabled(vm.isBusy || !vm.hasTemplate)
                    }
                }

                Section(L10n.t("자동 잠금 해제 · 시작 설정", "Monitoring & Startup")) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(vm.isListening ? L10n.t("감시 중", "Monitoring") : L10n.t("중지됨", "Stopped"))
                            Text(
                                L10n.t(
                                    "잠금 후 화면 켜짐 또는 키보드·트랙패드 복귀 시 자동 검증합니다.",
                                    "Automatically verifies on display wake or input after lock."
                                )
                            )
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button(vm.isListening ? L10n.t("중지", "Stop") : L10n.t("감시 시작", "Start Monitoring")) {
                            vm.toggleListening()
                        }
                        .buttonStyle(.borderedProminent)
                    }

                    Toggle(
                        L10n.t("로그인 시 MacFaceUnlock 자동 실행", "Launch MacFaceUnlock at Login"),
                        isOn: Binding(
                            get: { vm.launchAtLogin },
                            set: { vm.setLaunchAtLogin($0) }
                        )
                    )
                }

                Section(L10n.t("신뢰 네트워크 (외부 Wi-Fi 자동 차단)", "Trusted Network Guard")) {
                    Toggle(
                        L10n.t("등록된 신뢰 네트워크에서만 자동 해제", "Allow only on trusted networks"),
                        isOn: Binding(
                            get: { vm.trustedNetworkEnabled },
                            set: { vm.setTrustedNetworkEnabled($0) }
                        )
                    )

                    HStack {
                        Text(
                            L10n.t(
                                "위치 권한 불필요 · 공유기 IP+MAC 해시(SHA-256) 저장",
                                "No Location permission · SHA-256 gateway IP+MAC hash"
                            )
                        )
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        Spacer()
                        Button(L10n.t("현재 네트워크 등록", "Add Current Network")) {
                            vm.addCurrentTrustedNetwork()
                        }
                        .controlSize(.small)
                    }

                    if vm.isTrustedNetworkEmptyAndEnabled {
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(.orange)
                                .font(.caption)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(
                                    L10n.t(
                                        "등록된 신뢰 네트워크가 없어 자동 잠금 해제가 차단(Fail-closed) 상태입니다. 현재 네트워크를 등록하거나 제한을 끄세요.",
                                        "No trusted networks registered — auto-unlock is blocked (fail-closed). Add the current network or turn the guard off."
                                    )
                                )
                                .font(.caption)
                                .foregroundStyle(.primary)
                                Button(L10n.t("신뢰 네트워크 제한 끄기", "Disable Guard")) {
                                    vm.setTrustedNetworkEnabled(false)
                                }
                                .controlSize(.mini)
                            }
                        }
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 6))
                    }

                    ForEach(vm.trustedNetworkEntries) { entry in
                        HStack {
                            Image(systemName: "wifi")
                                .foregroundStyle(.secondary)
                            Text(entry.label)
                                .font(.caption)
                            Spacer()
                            Button(L10n.t("삭제", "Remove"), role: .destructive) {
                                vm.removeTrustedNetwork(id: entry.id)
                            }
                            .controlSize(.mini)
                        }
                    }
                }

                Section(L10n.t("안전장치 · 업데이트 · 초기화", "Safety, Updates & Reset")) {
                    HStack {
                        Text(L10n.t("버전 v\(vm.currentVersion)", "Version v\(vm.currentVersion)"))
                            .font(.callout)
                        if let text = vm.updateStatusText {
                            Text("· \(text)")
                                .font(.caption)
                                .foregroundStyle(vm.availableUpdateVersion != nil ? .primary : .secondary)
                        }
                        Spacer()
                        if vm.availableUpdateVersion != nil {
                            Button(L10n.t("다운로드 열기", "Open Release")) { vm.openUpdatePage() }
                                .buttonStyle(.borderedProminent)
                        } else {
                            Button(
                                vm.isCheckingUpdate
                                    ? L10n.t("확인 중...", "Checking...")
                                    : L10n.t("업데이트 확인", "Check Updates")
                            ) {
                                vm.checkForUpdates(silent: false)
                            }
                            .disabled(vm.isCheckingUpdate)
                        }
                    }

                    HStack {
                        Text(
                            L10n.t(
                                "연속 실패: \(vm.guardState.consecutiveFailures) / \(GuardState.maxConsecutiveFailures)",
                                "Failures: \(vm.guardState.consecutiveFailures) / \(GuardState.maxConsecutiveFailures)"
                            )
                        )
                        .font(.callout)
                        Spacer()
                        Button(L10n.t("쿨다운 해제", "Clear Cooldown")) { vm.clearLockout() }
                        Button(L10n.t("전체 삭제", "Reset All"), role: .destructive) { vm.resetAll() }
                    }
                }
            }
            .formStyle(.grouped)
            .frame(minHeight: 240)
        }
    }
}
