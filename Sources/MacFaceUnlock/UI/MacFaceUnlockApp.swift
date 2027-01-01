import AppKit
import MacFaceUnlockCore
import SwiftUI

struct MacFaceUnlockApp: App {
    @State private var vm = AppViewModel()

    var body: some Scene {
        Window(L10n.t("MacFaceUnlock 설정", "MacFaceUnlock Setup"), id: "wizard") {
            SetupWizardView(vm: vm)
        }
        .windowResizability(.contentSize)

        MenuBarExtra(
            "MacFaceUnlock",
            systemImage: menuBarIcon
        ) {
            MenuBarView(vm: vm)
        }
    }

    private var menuBarIcon: String {
        if vm.isBlocked {
            return "lock.slash"
        }
        if vm.isTrustedNetworkEmptyAndEnabled {
            return "exclamationmark.shield"
        }
        return vm.isListening ? "lock.open.display" : "viewfinder"
    }
}
