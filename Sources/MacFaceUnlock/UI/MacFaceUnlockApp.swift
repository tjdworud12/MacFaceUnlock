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
            systemImage: vm.isListening ? "lock.open.display" : "viewfinder"
        ) {
            MenuBarView(vm: vm)
        }
    }
}
