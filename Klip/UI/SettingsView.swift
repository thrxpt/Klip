import SwiftUI

struct SettingsView: View {
    @Bindable var model: AppModel

    var body: some View {
        TabView {
            GeneralSettingsView(model: model)
                .tabItem {
                    Label("General", systemImage: "gearshape")
                }

            WordsSettingsView(model: model)
                .tabItem {
                    Label("Words", systemImage: "character.book.closed")
                }

            AppRulesView(model: model)
                .tabItem {
                    Label("Apps", systemImage: "app.badge.checkmark")
                }
        }
        .frame(width: 520, height: 460)
    }
}
