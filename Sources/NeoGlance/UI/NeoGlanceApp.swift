import AppKit
import SwiftUI

struct NeoGlanceApp: App {
    @State private var vm = AppViewModel()

    var body: some Scene {
        Window("NeoGlance 설정", id: "wizard") {
            SetupWizardView(vm: vm)
        }
        .windowResizability(.contentSize)

        MenuBarExtra(
            "NeoGlance",
            systemImage: vm.isListening ? "lock.open.display" : "viewfinder"
        ) {
            MenuBarView(vm: vm)
        }
    }
}
