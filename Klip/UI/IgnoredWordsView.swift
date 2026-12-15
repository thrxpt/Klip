import SwiftUI

struct IgnoredWordsView: View {
    @Bindable var model: AppModel
    @State private var newWord: String = ""
    @State private var searchText: String = ""

    var body: some View {
        let entries = model.settings.value.ignoreList.entries
        let visibleEntries = filteredEntries(from: entries)

        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    TextField("Add word to ignore (e.g. l;ylfu, brb)", text: $newWord)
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

                if entries.count >= 6 {
                    TextField("Filter ignored words…", text: $searchText)
                        .textFieldStyle(.roundedBorder)
                }
            }
            .padding([.top, .horizontal], 16)

            Divider()

            if entries.isEmpty {
                ContentUnavailableView(
                    "No Ignored Words",
                    systemImage: "text.badge.minus",
                    description: Text("Words you revert with \(model.settings.value.convertHotkey.displayString) or add manually appear here.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if visibleEntries.isEmpty {
                ContentUnavailableView(
                    "No Matching Words",
                    systemImage: "magnifyingglass",
                    description: Text("No entries match \"\(searchText)\".")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    ForEach(visibleEntries) { entry in
                        HStack(spacing: 8) {
                            Text(entry.text)
                                .font(.body.monospaced())
                                .lineLimit(1)

                            Spacer()

                            Text(entry.learned ? "Learned" : "Manual")
                                .font(.caption2.weight(.medium))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 2)
                                .background(
                                    (entry.learned ? Color.blue : Color.secondary).opacity(0.15),
                                    in: Capsule()
                                )

                            Button(role: .destructive) {
                                model.removeIgnoredWord(entry.text)
                            } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.borderless)
                            .help("Remove ignored word")
                        }
                        .padding(.vertical, 2)
                    }
                }
                .listStyle(.inset(alternatesRowBackgrounds: true))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            Divider()

            HStack {
                Text("\(entries.count) ignored")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Spacer()

                Button("Clear All") {
                    searchText = ""
                    model.settings.mutate { $0.ignoreList = IgnoreList() }
                }
                .disabled(entries.isEmpty)
            }
            .padding([.horizontal, .bottom], 16)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func filteredEntries(from entries: [IgnoreList.Entry]) -> [IgnoreList.Entry] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard entries.count >= 6, !query.isEmpty else {
            return entries
        }
        return entries.filter { $0.text.localizedCaseInsensitiveContains(query) }
    }

    private func addWord() {
        let trimmed = newWord.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        model.ignoreWord(trimmed, learned: false)
        newWord = ""
    }
}
