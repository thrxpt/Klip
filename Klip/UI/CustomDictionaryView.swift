import SwiftUI

struct CustomDictionaryView: View {
    @Bindable var model: AppModel
    @State private var newWord: String = ""
    @State private var searchText: String = ""
    @State private var validationMessage: String?

    var body: some View {
        let entries = model.settings.value.customDictionary.entries
        let thaiCount = entries.filter { $0.script == .thai }.count
        let englishCount = entries.count - thaiCount
        let visibleEntries = filteredEntries(from: entries)

        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    TextField(
                        "Add words (e.g. klip, supabase, งื้อ)",
                        text: Binding(
                            get: { newWord },
                            set: { value in
                                newWord = value
                                validationMessage = nil
                            }
                        )
                    )
                    .textFieldStyle(.roundedBorder)
                    .onSubmit {
                        addWords()
                    }

                    Button("Add") {
                        addWords()
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(newWord.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                if let validationMessage {
                    Text(validationMessage)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                } else if let preview = liveInputPreview {
                    Text(preview)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                if entries.count >= 6 {
                    TextField("Filter dictionary…", text: $searchText)
                        .textFieldStyle(.roundedBorder)
                }
            }
            .padding([.top, .horizontal], 16)

            Divider()

            if entries.isEmpty {
                ContentUnavailableView(
                    "No Custom Words",
                    systemImage: "character.book.closed",
                    description: Text("Add nicknames, slang, or project terms so Klip recognizes and converts them.")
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
                            VStack(alignment: .leading, spacing: 2) {
                                Text(entry.text)
                                    .font(.body.weight(.medium))
                                    .lineLimit(1)

                                if let preview = wrongLayoutPreview(for: entry.text, script: entry.script) {
                                    Text("← \(preview)")
                                        .font(.caption.monospaced())
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }

                            Spacer()

                            Text(entry.script == .thai ? "Thai" : "English")
                                .font(.caption2.weight(.medium))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 2)
                                .background(
                                    (entry.script == .thai ? Color.blue : Color.teal).opacity(0.15),
                                    in: Capsule()
                                )

                            Button(role: .destructive) {
                                model.removeCustomWord(entry)
                            } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.borderless)
                            .help("Remove word")
                        }
                        .padding(.vertical, 2)
                    }
                }
                .listStyle(.inset(alternatesRowBackgrounds: true))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            Divider()

            HStack {
                Text("\(entries.count) \(entries.count == 1 ? "word" : "words") (\(thaiCount) Thai, \(englishCount) English)")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Spacer()

                Button("Clear All") {
                    searchText = ""
                    validationMessage = nil
                    model.clearCustomDictionary()
                }
                .disabled(entries.isEmpty)
            }
            .padding([.horizontal, .bottom], 16)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func filteredEntries(from entries: [CustomDictionary.Entry]) -> [CustomDictionary.Entry] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard entries.count >= 6, !query.isEmpty else {
            return entries
        }
        return entries.filter { entry in
            entry.text.localizedCaseInsensitiveContains(query) ||
                (wrongLayoutPreview(for: entry.text, script: entry.script)?.localizedCaseInsensitiveContains(query) == true)
        }
    }

    private var liveInputPreview: String? {
        let separators = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ","))
        let tokens = newWord.components(separatedBy: separators).filter { !$0.isEmpty }
        guard !tokens.isEmpty else { return nil }

        if tokens.count == 1, case .success(let validated) = CustomDictionary.validate(tokens[0]) {
            if let wrong = wrongLayoutPreview(for: validated.displayText, script: validated.script) {
                return "Preview: typing \"\(wrong)\" fixes to \"\(validated.displayText)\""
            }
            return nil
        }

        if tokens.count > 1 {
            let validCount = tokens.filter {
                if case .success = CustomDictionary.validate($0) { return true }
                return false
            }.count
            if validCount > 0 {
                return "Ready to add \(validCount) \(validCount == 1 ? "word" : "words")"
            }
        }
        return nil
    }

    private func addWords() {
        let outcome = model.addCustomWords(from: newWord)
        if !outcome.rejected.isEmpty {
            let first = outcome.rejected[0]
            let summary = outcome.rejected.map(\.token).joined(separator: ", ")
            validationMessage = "Skipped \(summary): \(first.error.message)"
            if !outcome.added.isEmpty {
                newWord = ""
            }
        } else if !outcome.added.isEmpty {
            validationMessage = nil
            newWord = ""
        } else {
            validationMessage = CustomDictionary.ValidationError.empty.message
        }
    }

    private func wrongLayoutPreview(for text: String, script: Script) -> String? {
        let converter = TextConverter(pair: model.settings.value.layoutPair)
        let direction: ConversionDirection = script == .latin ? .latinToThai : .thaiToLatin
        let converted = converter.convert(text, direction: direction)
        guard converted.unmappedCount == 0, converted.text != text else {
            return nil
        }
        return converted.text
    }
}
