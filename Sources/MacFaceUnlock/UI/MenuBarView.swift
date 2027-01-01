import SwiftUI

struct MenuBarView: View {
    @Bindable var vm: AppViewModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(vm.isListening ? "MacFaceUnlock · 감시 중" : "MacFaceUnlock · 대기 중")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            if vm.isBlocked, let reason = vm.blockReason {
                Text(reason)
                    .font(.caption2)
                    .foregroundStyle(.red)
            }

            Divider()

            Button(vm.isListening ? "자동 감시 중지" : "자동 감시 시작") {
                vm.toggleListening()
            }

            Button("얼굴 검증 테스트 (dry-run)") {
                vm.runDryRunVerify()
            }
            .disabled(vm.isBusy || !vm.hasTemplate)

            Button("설정 마법사 열기") {
                openWindow(id: "wizard")
                NSApp.activate(ignoringOtherApps: true)
            }

            if let latest = vm.availableUpdateVersion {
                Button("새 버전 v\(latest) 다운로드 열기") {
                    vm.openUpdatePage()
                }
            } else {
                Button(vm.isCheckingUpdate ? "업데이트 확인 중..." : "업데이트 확인 (v\(vm.currentVersion))") {
                    vm.checkForUpdates(silent: false)
                }
                .disabled(vm.isCheckingUpdate)
            }

            if vm.isBlocked || vm.guardState.consecutiveFailures > 0 {
                Button("쿨다운 해제") {
                    vm.clearLockout()
                }
            }

            Divider()

            Button("종료") {
                if vm.isListening { vm.toggleListening() }
                NSApp.terminate(nil)
            }
        }
    }
}
