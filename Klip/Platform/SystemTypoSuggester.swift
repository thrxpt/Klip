import AppKit
import Foundation
import os

nonisolated final class SystemTypoSuggester: TypoSuggester, @unchecked Sendable {
    private let lock = OSAllocatedUnfairLock()

    init() {}

    func suggestions(for word: String, script: Script) -> [String] {
        guard script == .latin else { return [] }
        let trimmed = word.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 3 else { return [] }

        return lock.withLock {
            let checker = NSSpellChecker.shared
            let range = NSRange(location: 0, length: (trimmed as NSString).length)
            let misspelled = checker.checkSpelling(
                of: trimmed,
                startingAt: 0,
                language: "en",
                wrap: false,
                inSpellDocumentWithTag: 0,
                wordCount: nil
            )
            guard misspelled.location != NSNotFound else {
                return []
            }

            var results: [String] = []
            if let primary = checker.correction(
                forWordRange: range,
                in: trimmed,
                language: "en",
                inSpellDocumentWithTag: 0
            ), !primary.isEmpty {
                results.append(primary)
            }
            if let guesses = checker.guesses(
                forWordRange: range,
                in: trimmed,
                language: "en",
                inSpellDocumentWithTag: 0
            ) {
                for guess in guesses where !guess.isEmpty && !results.contains(guess) {
                    results.append(guess)
                }
            }
            return results
        }
    }
}
