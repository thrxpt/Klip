import SwiftUI

struct IgnoredWordsView: View {
    @Bindable var model: AppModel
    @State private var newWord: String = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Ignored Words")
                    .font(.title2.weight(.semibold))
                Text("Words listed here are never auto-fixed. Immediate Backspace reverts are learned automatically.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .padding([.top, .horizontal], 16)

            HStack {
                TextField("Add word or abbreviation to ignore", text: $newWord)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit {
                        addWord()
                    }
                Button("Add") {
                    addWord()
                }
                .buttonStyle(.borderedProminent)
                .disabled(newWord.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(.horizontal, 16)

            if model.settings.value.ignoreList.entries.isEmpty {
                ContentUnavailableView(
                    "No Ignored Words",
                    systemImage: "text.badge.minus",
                    description: Text("Words you revert with Backspace or add manually appear here.")
                )
            } else {
                List {
                    ForEach(model.settings.value.ignoreList.entries) { entry in
                        HStack {
                            Text(entry.text)
                                .font(.body.monospaced())
                            Spacer()
                            Text(entry.learned ? "Learned" : "Manual")
                                .font(.caption2.weight(.medium))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 2)
                                .background(entry.learned ? Color.blue.opacity(0.15) : Color.secondary.opacity(0.15), in: Capsule())

                            Button(role: .destructive) {
                                model.removeIgnoredWord(entry.text)
                            } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                }
                .listStyle(.inset(alternatesRowBackgrounds: true))
            }
        }
    }

    private func addWord() {
        let trimmed = newWord.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        model.ignoreWord(trimmed, learned: false)
        newWord = ""
    }
}
