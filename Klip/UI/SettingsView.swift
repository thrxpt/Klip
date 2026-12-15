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

            CustomDictionaryView(model: model)
                .tabItem {
                    Label("Dictionary", systemImage: "character.book.closed")
                }

            IgnoredWordsView(model: model)
                .tabItem {
                    Label("Ignored Words", systemImage: "text.badge.minus")
                }
        }
        .frame(width: 540, height: 440)
    }
}
