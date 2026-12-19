import SwiftUI

@main
struct CyncMenuApp: App {
    @State private var store = CyncStore()

    var body: some Scene {
        MenuBarExtra(
            "CyncMenu",
            systemImage: store.anyLightOn ? "lightbulb.fill" : "lightbulb"
        ) {
            PopoverRootView(store: store)
        }
        .menuBarExtraStyle(.window)
    }
}
