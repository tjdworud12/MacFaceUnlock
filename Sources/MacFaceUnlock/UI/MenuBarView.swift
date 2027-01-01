import MacFaceUnlockCore
import SwiftUI

struct MenuBarView: View {
    @Bindable var vm: AppViewModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(statusHeaderText)
                .font(.caption.weight(.semibold))
                .foregroundStyle(vm.isBlocked ? .red : .secondary)

            if vm.isBlocked, let reason = vm.blockReason {
                Text(reason)
                    .font(.caption2)
                    .foregroundStyle(.red)
            }

            if vm.isTrustedNetworkEmptyAndEnabled {
                Text(
                    L10n.t(
                        "⚠ 신뢰 네트워크가 비어 있어 자동 해제가 차단됩니다.",
                        "⚠ Trusted network list is empty — auto-unlock is blocked."
                    )
                )
                .font(.caption2)
                .foregroundStyle(.red)
            } else if let skipReason = vm.lastNetworkSkipReason {
                Text(skipReason)
                    .font(.caption2)
                    .foregroundStyle(.orange)
            }

            Divider()

            Button(
                vm.isListening
                    ? L10n.t("자동 감시 중지", "Stop Monitoring")
                    : L10n.t("자동 감시 시작", "Start Monitoring")
            ) {
                vm.toggleListening()
            }

            Button(L10n.t("얼굴 검증 테스트 (dry-run)", "Test Face Match (dry-run)")) {
                vm.runDryRunVerify()
            }
            .disabled(vm.isBusy || !vm.hasTemplate)

            Button(L10n.t("설정 마법사 열기", "Open Setup Wizard")) {
                openWindow(id: "wizard")
                NSApp.activate(ignoringOtherApps: true)
            }

            Button(L10n.t("진단 로그 폴더 열기", "Open Diagnostic Logs")) {
                let logURL = AppLogger.shared.logFileURL
                if FileManager.default.fileExists(atPath: logURL.path) {
                    NSWorkspace.shared.activateFileViewerSelecting([logURL])
                } else {
                    let dir = logURL.deletingLastPathComponent()
                    try? FileManager.default.createDirectory(
                        at: dir,
                        withIntermediateDirectories: true,
                        attributes: [.posixPermissions: 0o700]
                    )
                    NSWorkspace.shared.open(dir)
                }
            }

            if let latest = vm.availableUpdateVersion {
                Button(L10n.t("새 버전 v\(latest) 다운로드 열기", "Download v\(latest)")) {
                    vm.openUpdatePage()
                }
            } else {
                Button(
                    vm.isCheckingUpdate
                        ? L10n.t("업데이트 확인 중...", "Checking updates...")
                        : L10n.t("업데이트 확인 (v\(vm.currentVersion))", "Check for Updates (v\(vm.currentVersion))")
                ) {
                    vm.currentStep = .finish
                    openWindow(id: "wizard")
                    NSApp.setActivationPolicy(.regular)
                    NSApp.activate(ignoringOtherApps: true)
                    vm.checkForUpdates(silent: false)
                }
                .disabled(vm.isCheckingUpdate)
            }

            if vm.isBlocked || vm.guardState.consecutiveFailures > 0 {
                Button(L10n.t("쿨다운 해제", "Clear Cooldown")) {
                    vm.clearLockout()
                }
            }

            Divider()

            Button(L10n.t("종료", "Quit")) {
                if vm.isListening { vm.toggleListening() }
                NSApp.terminate(nil)
            }
        }
    }

    private var statusHeaderText: String {
        if vm.isBlocked {
            return L10n.t("MacFaceUnlock · 쿨다운 차단 중", "MacFaceUnlock · Cooldown Active")
        }
        return vm.isListening
            ? L10n.t("MacFaceUnlock · 감시 중", "MacFaceUnlock · Monitoring")
            : L10n.t("MacFaceUnlock · 대기 중", "MacFaceUnlock · Idle")
    }
}
