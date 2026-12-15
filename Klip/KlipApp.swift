import SwiftUI

@main
struct KlipApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        MenuBarExtra("Klip", systemImage: model.menuBarSymbolName) {
            MenuBarContentView(model: model)
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView(model: model)
        }
    }
}
