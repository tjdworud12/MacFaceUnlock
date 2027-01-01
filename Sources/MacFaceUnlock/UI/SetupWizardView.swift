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
        .frame(width: 620, height: 590)
        .background(Color(nsColor: .windowBackgroundColor))
        .task {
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
                Text("macOS 로컬 얼굴 인식 잠금 해제 설정")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            HStack(spacing: 6) {
                ForEach(WizardStep.allCases) { step in
                    Circle()
                        .fill(step == vm.currentStep ? Color.primary : (step.rawValue < vm.currentStep.rawValue ? Color.primary.opacity(0.45) : Color.secondary.opacity(0.25)))
                        .frame(width: 7, height: 7)
                        .accessibilityLabel("\(step.title) 단계")
                }
            }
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
                Button("이전") {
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
                Button(vm.currentStep == .welcome ? "시작하기" : "다음") {
                    if reduceMotion {
                        vm.goNext()
                    } else {
                        withAnimation(.easeInOut(duration: 0.18)) { vm.goNext() }
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(.primary)
                .disabled(vm.isBusy)
            } else {
                Button("창 닫기 (메뉴 막대에서 유지)") {
                    NSApp.keyWindow?.close()
                }
                .buttonStyle(.borderedProminent)
                .tint(.primary)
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
            Text("터미널 없이 5단계로 설정합니다.")
                .font(.title2.weight(.semibold))

            Text("Touch ID가 없는 MacBook Neo, 구형 MacBook, 클램셸(외부 모니터) 환경에서 전면 카메라와 Apple Vision만으로 로컬 잠금 해제를 구성합니다.")
                .font(.body)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 10) {
                InfoRow(icon: "lock.shield", title: "100% 로컬 처리", detail: "Python/OpenCV 없이 Swift·Apple 프레임워크만 사용하며 영상은 저장·전송되지 않습니다.")
                InfoRow(icon: "key", title: "암호화 저장", detail: "얼굴 특징 벡터는 AES-256-GCM, 암호는 Keychain(WhenUnlockedThisDeviceOnly)에 저장합니다.")
                InfoRow(icon: "exclamationmark.circle", title: "보안 한계 안내", detail: "2D 웹캠 기반 프로토타입 휴리스틱이며, FileVault 부팅 전·완전 로그아웃 상태에서는 동작하지 않습니다.")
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
            Text("필수 권한 확인")
                .font(.title2.weight(.semibold))
            Text("카메라와 손쉬운 사용(Accessibility) 권한이 모두 허용되어야 자동 잠금 해제가 동작합니다.")
                .font(.callout)
                .foregroundStyle(.secondary)

            VStack(spacing: 12) {
                PermissionCard(
                    title: "카메라",
                    subtitle: "로컬 얼굴 특징 등록 및 검증 (자동 종료)",
                    statusText: vm.cameraStatusText,
                    isReady: vm.cameraAuthorized
                ) {
                    if vm.cameraStatusText == "미결정" {
                        Button("권한 요청") { vm.requestCameraPermission() }
                    }
                    Button("설정 열기") { vm.openCameraSettings() }
                }

                PermissionCard(
                    title: "손쉬운 사용 (Accessibility)",
                    subtitle: "잠금 화면 비밀번호 유니코드 입력 및 Return 전송",
                    statusText: vm.axTrusted ? "허용됨" : "미허용",
                    isReady: vm.axTrusted
                ) {
                    Button("Finder에서 앱 보기") { vm.revealAppInFinder() }
                    Button("설정 열기") { vm.openAccessibilitySettings() }
                }
            }

            HStack {
                Button("권한 다시 확인") { vm.refreshStatus() }
                Spacer()
                if vm.allPermissionsReady {
                    Label("모든 권한 준비 완료", systemImage: "checkmark.circle.fill")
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
            Text("얼굴 등록")
                .font(.title2.weight(.semibold))
            Text("원 안에 얼굴을 맞추고 정면을 유지한 채 고개를 좌우로 살짝(2~5°) 움직여 주세요. 12개 정면 샘플이 AES-256-GCM으로 암호화 저장됩니다.")
                .font(.callout)
                .foregroundStyle(.secondary)

            CameraPreviewRingView(
                session: vm.previewSession,
                progress: vm.captureProgress,
                faceDetected: vm.captureFaceDetected,
                isSuccess: vm.captureSuccess || (vm.hasTemplate && !vm.isBusy),
                hint: vm.isBusy ? vm.captureHint : (vm.lastEnrollSummary ?? (vm.hasTemplate ? "등록된 얼굴 템플릿이 있습니다." : "준비되면 아래 버튼을 눌러 시작하세요."))
            )

            HStack {
                Spacer()
                Button(vm.hasTemplate ? "다시 등록" : "얼굴 등록 시작") {
                    vm.runEnroll()
                }
                .buttonStyle(.borderedProminent)
                .tint(.primary)
                .controlSize(.large)
                .disabled(vm.isBusy || !vm.cameraAuthorized)
                Spacer()
            }

            if !vm.cameraAuthorized {
                Text("먼저 [권한] 단계에서 카메라 권한을 허용해 주세요.")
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
            Text("macOS 로그인 암호 저장")
                .font(.title2.weight(.semibold))
            Text("잠금 해제 시 입력할 macOS 암호를 Keychain(kSecAttrAccessibleWhenUnlockedThisDeviceOnly)에 저장합니다. 로그나 파일에는 절대 평문으로 기록되지 않습니다.")
                .font(.callout)
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    SecureField("macOS 로그인 암호", text: $vm.passwordInput)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { vm.savePassword() }

                    Button("저장") { vm.savePassword() }
                        .buttonStyle(.borderedProminent)
                        .tint(.primary)
                }

                Label(
                    vm.hasPassword ? "현재 Keychain에 암호가 저장되어 있습니다." : "저장된 암호가 없습니다. (dry-run 검증만 가능)",
                    systemImage: vm.hasPassword ? "checkmark.circle.fill" : "circle"
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            .padding(16)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
        }
    }
}

// MARK: - Step 5: Finish

private struct FinishStepView: View {
    @Bindable var vm: AppViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("테스트 및 활성화")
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
                Section("안전 검증") {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("얼굴 검증 테스트 (dry-run)")
                            Text(vm.lastVerifySummary ?? "키 입력 없이 카메라·특징 일치만 확인합니다.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("테스트") { vm.runDryRunVerify() }
                            .disabled(vm.isBusy || !vm.hasTemplate)
                    }
                }

                Section("자동 잠금 해제 · 시작 설정") {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(vm.isListening ? "감시 중" : "중지됨")
                            Text("잠금 후 화면 켜짐 또는 키보드·트랙패드 복귀 시 자동 검증합니다.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button(vm.isListening ? "중지" : "감시 시작") {
                            vm.toggleListening()
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.primary)
                    }

                    Toggle(
                        "로그인 시 MacFaceUnlock 자동 실행",
                        isOn: Binding(
                            get: { vm.launchAtLogin },
                            set: { vm.setLaunchAtLogin($0) }
                        )
                    )
                }

                Section("안전장치 · 업데이트 · 초기화") {
                    HStack {
                        Text("버전 v\(vm.currentVersion)")
                            .font(.callout)
                        if let text = vm.updateStatusText {
                            Text("· \(text)")
                                .font(.caption)
                                .foregroundStyle(vm.availableUpdateVersion != nil ? .primary : .secondary)
                        }
                        Spacer()
                        if vm.availableUpdateVersion != nil {
                            Button("다운로드 열기") { vm.openUpdatePage() }
                                .buttonStyle(.borderedProminent)
                                .tint(.primary)
                        } else {
                            Button(vm.isCheckingUpdate ? "확인 중..." : "업데이트 확인") {
                                vm.checkForUpdates(silent: false)
                            }
                            .disabled(vm.isCheckingUpdate)
                        }
                    }

                    HStack {
                        Text("연속 실패: \(vm.guardState.consecutiveFailures) / \(GuardState.maxConsecutiveFailures)")
                            .font(.callout)
                        Spacer()
                        Button("쿨다운 해제") { vm.clearLockout() }
                        Button("전체 삭제", role: .destructive) { vm.resetAll() }
                    }
                }
            }
            .formStyle(.grouped)
            .frame(minHeight: 240)
        }
    }
}
