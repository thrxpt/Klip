import SwiftUI

@main
struct KlipApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        MenuBarExtra {
            MenuBarContentView(model: model)
        } label: {
            MenuBarIconView(
                symbolName: model.menuBarSymbolName,
                showsUpdateBadge: model.hasAvailableUpdate
            )
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView(model: model)
        }
    }
}
