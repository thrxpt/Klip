import SwiftUI

struct WordsSettingsView: View {
    private enum Section: Hashable {
        case dictionary
        case ignored
    }

    @Bindable var model: AppModel
    @State private var section: Section = .dictionary

    var body: some View {
        let dictCount = model.settings.value.customDictionary.entries.count
        let ignoredCount = model.settings.value.ignoreList.entries.count

        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 8) {
                Picker("Word List", selection: $section) {
                    Text("Custom Dictionary (\(dictCount))")
                        .tag(Section.dictionary)
                    Text("Ignored Words (\(ignoredCount))")
                        .tag(Section.ignored)
                }
                .pickerStyle(.segmented)
                .labelsHidden()

                Text(sectionSubtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding([.top, .horizontal], 16)

            Divider()

            switch section {
            case .dictionary:
                CustomDictionaryView(model: model)
            case .ignored:
                IgnoredWordsView(model: model)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var sectionSubtitle: String {
        switch section {
        case .dictionary:
            return "Words Klip recognizes as real Thai or English and auto-fixes when typed on the wrong layout."
        case .ignored:
            return "Words Klip skips and never auto-fixes. Reverting an auto-fix adds words here automatically."
        }
    }
}
