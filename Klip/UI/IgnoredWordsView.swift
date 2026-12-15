import SwiftUI

struct IgnoredWordsView: View {
    @Bindable var model: AppModel
    @State private var newWord: String = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Ignored Words")
                    .font(.title2.weight(.semibold))
                Text("Words listed here are never auto-fixed. Reverted auto-fixes are learned automatically.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding([.top, .horizontal], 16)

            HStack(spacing: 8) {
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

            Divider()

            if model.settings.value.ignoreList.entries.isEmpty {
                ContentUnavailableView(
                    "No Ignored Words",
                    systemImage: "text.badge.minus",
                    description: Text("Words you revert with ⇧⌫ or add manually appear here.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    ForEach(model.settings.value.ignoreList.entries) { entry in
                        HStack(spacing: 8) {
                            Text(entry.text)
                                .font(.body.monospaced())
                                .lineLimit(1)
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
                        .padding(.vertical, 2)
                    }
                }
                .listStyle(.inset(alternatesRowBackgrounds: true))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            Divider()

            HStack {
                Text("\(model.settings.value.ignoreList.entries.count) ignored")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Spacer()

                Button("Clear All") {
                    model.settings.mutate { $0.ignoreList = IgnoreList() }
                }
                .disabled(model.settings.value.ignoreList.entries.isEmpty)
            }
            .padding([.horizontal, .bottom], 16)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func addWord() {
        let trimmed = newWord.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        model.ignoreWord(trimmed, learned: false)
        newWord = ""
    }
}
