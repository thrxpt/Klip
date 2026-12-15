import SwiftUI

struct CustomDictionaryView: View {
    @Bindable var model: AppModel
    @State private var newWord: String = ""
    @State private var validationMessage: String?

    var body: some View {
        let entries = model.settings.value.customDictionary.entries
        let thaiCount = entries.filter { $0.script == .thai }.count
        let englishCount = entries.count - thaiCount

        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Custom Dictionary")
                    .font(.title2.weight(.semibold))
                Text("Words you add here are recognized as valid Thai or English words and will be auto-fixed when typed on the wrong layout.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding([.top, .horizontal], 16)

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    TextField(
                        "Add Thai or English words (comma or space separated)",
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
                }
            }
            .padding(.horizontal, 16)

            Divider()

            if entries.isEmpty {
                ContentUnavailableView(
                    "No Custom Words",
                    systemImage: "character.book.closed",
                    description: Text("Add nicknames, slang, or project terms so Klip recognizes and converts them.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    ForEach(entries) { entry in
                        HStack(spacing: 8) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(entry.text)
                                    .font(.body.weight(.medium))
                                    .lineLimit(1)

                                if let preview = wrongLayoutPreview(for: entry) {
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
                        }
                        .padding(.vertical, 2)
                    }
                }
                .listStyle(.inset(alternatesRowBackgrounds: true))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            Divider()

            HStack {
                Text("\(entries.count) words (\(thaiCount) Thai, \(englishCount) English)")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Spacer()

                Button("Clear All") {
                    model.clearCustomDictionary()
                }
                .disabled(entries.isEmpty)
            }
            .padding([.horizontal, .bottom], 16)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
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

    private func wrongLayoutPreview(for entry: CustomDictionary.Entry) -> String? {
        let converter = TextConverter(pair: model.settings.value.layoutPair)
        let direction: ConversionDirection = entry.script == .latin ? .latinToThai : .thaiToLatin
        let converted = converter.convert(entry.text, direction: direction)
        guard converted.unmappedCount == 0, converted.text != entry.text else {
            return nil
        }
        return converted.text
    }
}
