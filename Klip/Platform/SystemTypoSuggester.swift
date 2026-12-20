import AppKit
import Foundation
import os

nonisolated final class SystemTypoSuggester: TypoSuggester, @unchecked Sendable {
    private static let mainThreadTimeout: DispatchTimeInterval = .milliseconds(50)

    init() {}

    func suggestions(for word: String, script: Script) -> [String] {
        guard script == .latin else { return [] }
        let trimmed = word.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 3 else { return [] }

        if Thread.isMainThread {
            return MainActor.assumeIsolated {
                Self.lookupEnglishOnMainThread(trimmed)
            }
        }

        let box = OSAllocatedUnfairLock<[String]>(initialState: [])
        let semaphore = DispatchSemaphore(value: 0)
        DispatchQueue.main.async {
            let found = MainActor.assumeIsolated {
                Self.lookupEnglishOnMainThread(trimmed)
            }
            box.withLock { $0 = found }
            semaphore.signal()
        }

        guard semaphore.wait(timeout: .now() + Self.mainThreadTimeout) == .success else {
            return []
        }
        return box.withLock { $0 }
    }

    @MainActor
    private static func lookupEnglishOnMainThread(_ word: String) -> [String] {
        let checker = NSSpellChecker.shared
        let misspelled = checker.checkSpelling(
            of: word,
            startingAt: 0,
            language: "en",
            wrap: false,
            inSpellDocumentWithTag: 0,
            wordCount: nil
        )
        guard misspelled.location != NSNotFound, misspelled.length > 0 else {
            return []
        }

        var results: [String] = []
        if let primary = checker.correction(
            forWordRange: misspelled,
            in: word,
            language: "en",
            inSpellDocumentWithTag: 0
        ), !primary.isEmpty {
            results.append(primary)
        }
        if let guesses = checker.guesses(
            forWordRange: misspelled,
            in: word,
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
