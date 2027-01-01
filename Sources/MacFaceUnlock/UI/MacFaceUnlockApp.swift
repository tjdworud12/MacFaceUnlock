import AppKit
import SwiftUI

struct MacFaceUnlockApp: App {
    @State private var vm = AppViewModel()

    var body: some Scene {
        Window("MacFaceUnlock 설정", id: "wizard") {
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
