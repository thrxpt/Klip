import SwiftUI

struct SettingsView: View {
    @Bindable var model: AppModel

    var body: some View {
        TabView {
            GeneralSettingsView(model: model)
                .tabItem {
                    Label("General", systemImage: "gearshape")
                }

            AppRulesView(model: model)
                .tabItem {
                    Label("Apps", systemImage: "app.badge.checkmark")
                }

            IgnoredWordsView(model: model)
                .tabItem {
                    Label("Ignored Words", systemImage: "text.badge.minus")
                }
        }
        .frame(width: 520, height: 430)
    }
}
