import CoreServices
import Foundation
import NaturalLanguage
import os

nonisolated final class DictionaryServicesLexicon: Lexicon, @unchecked Sendable {
    private struct CacheKey: Hashable, Sendable {
        let word: String
        let script: Script
    }

    private struct CacheState {
        var values: [CacheKey: Bool] = [:]
        var order: [CacheKey] = []
        let capacity: Int
        var thaiDictAvailable: Bool?

        mutating func get(_ key: CacheKey) -> Bool? {
            values[key]
        }

        mutating func set(_ value: Bool, for key: CacheKey) {
            if values[key] == nil {
                if order.count >= capacity, let evicted = order.first {
                    order.removeFirst()
                    values.removeValue(forKey: evicted)
                }
                order.append(key)
            }
            values[key] = value
        }
    }

    static let shared = DictionaryServicesLexicon()

    private let cache: OSAllocatedUnfairLock<CacheState>

    init(capacity: Int = 4096) {
        self.cache = OSAllocatedUnfairLock(initialState: CacheState(capacity: max(64, capacity)))
    }

    var isThaiDictionaryAvailable: Bool {
        if let cached = cache.withLock({ $0.thaiDictAvailable }) {
            return cached
        }
        let available = dcsExactThai("สวัสดี")
        cache.withLock { $0.thaiDictAvailable = available }
        return available
    }

    func warmUp() {
        _ = isThaiDictionaryAvailable
        _ = contains("correct", script: .latin)
        _ = contains("สวัสดี", script: .thai)
    }

    func contains(_ word: String, script: Script) -> Bool {
        switch script {
        case .thai:
            return containsThai(word)
        case .latin:
            return containsLatin(word)
        }
    }

    private func containsThai(_ raw: String) -> Bool {
        let word = raw.precomposedStringWithCanonicalMapping
        // Standalone single-scalar Thai consonants exist as alphabet entries in DCS and must not validate fragments.
        guard word.unicodeScalars.count >= 2 else { return false }

        if SupplementalWords.colloquialThai.contains(word) {
            return true
        }

        let key = CacheKey(word: word, script: .thai)
        if let cached = cache.withLock({ $0.get(key) }) {
            return cached
        }

        var found = dcsExactThai(word)
        if !found && word.unicodeScalars.count >= 4 {
            found = matchesTwoPartThaiCompound(word)
        }

        let resolved = found
        cache.withLock { $0.set(resolved, for: key) }
        return resolved
    }

    private func containsLatin(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }

        if trimmed.count == 1 {
            let lower = trimmed.lowercased()
            return lower == "a" || lower == "i"
        }

        let lower = trimmed.lowercased()
        if SupplementalWords.commonEnglish.contains(lower) {
            return true
        }

        let key = CacheKey(word: trimmed, script: .latin)
        if let cached = cache.withLock({ $0.get(key) }) {
            return cached
        }

        let found = lookupLatinWithFallbacks(trimmed)
        cache.withLock { $0.set(found, for: key) }
        return found
    }

    private func lookupLatinWithFallbacks(_ word: String) -> Bool {
        if dcsExactLatin(word) {
            return true
        }

        let tagger = NLTagger(tagSchemes: [.lemma])
        tagger.string = word
        let (lemmaTag, _) = tagger.tag(at: word.startIndex, unit: .word, scheme: .lemma)
        if let lemma = lemmaTag?.rawValue, !lemma.isEmpty, lemma.caseInsensitiveCompare(word) != .orderedSame {
            if SupplementalWords.commonEnglish.contains(lemma.lowercased()) || dcsExactLatin(lemma) {
                return true
            }
        }

        let lower = word.lowercased()
        for root in latinInflectionCandidates(lower) where root.count >= 3 {
            if SupplementalWords.commonEnglish.contains(root) || dcsExactLatin(root) {
                return true
            }
        }
        return false
    }

    private func latinInflectionCandidates(_ lower: String) -> [String] {
        var candidates: [String] = []
        if lower.hasSuffix("ies") && lower.count > 4 {
            candidates.append(String(lower.dropLast(3)) + "y")
        }
        if lower.hasSuffix("es") && lower.count > 4 {
            candidates.append(String(lower.dropLast(2)))
        }
        if lower.hasSuffix("s") && !lower.hasSuffix("ss") && lower.count > 3 {
            candidates.append(String(lower.dropLast(1)))
        }
        if lower.hasSuffix("ed") && lower.count > 4 {
            let stem = String(lower.dropLast(2))
            candidates.append(stem)
            candidates.append(stem + "e")
            if let last = stem.last, stem.dropLast().last == last {
                candidates.append(String(stem.dropLast()))
            }
        }
        if lower.hasSuffix("ing") && lower.count > 5 {
            let stem = String(lower.dropLast(3))
            candidates.append(stem)
            candidates.append(stem + "e")
            if let last = stem.last, stem.dropLast().last == last {
                candidates.append(String(stem.dropLast()))
            }
        }
        if lower.hasSuffix("er") && lower.count > 4 {
            let stem = String(lower.dropLast(2))
            candidates.append(stem)
            candidates.append(stem + "e")
        }
        if lower.hasSuffix("est") && lower.count > 5 {
            let stem = String(lower.dropLast(3))
            candidates.append(stem)
            candidates.append(stem + "e")
        }
        if lower.hasSuffix("ly") && lower.count > 4 {
            candidates.append(String(lower.dropLast(2)))
        }
        return candidates
    }

    private func matchesTwoPartThaiCompound(_ word: String) -> Bool {
        let scalars = Array(word.unicodeScalars)
        guard scalars.count >= 4 else { return false }

        for splitIdx in 2...(scalars.count - 2) {
            let nextScalar = scalars[splitIdx]
            // Thai syllables begin on consonants or leading vowels, never mid-syllable combining marks or tone marks.
            guard ThaiOrthography.isConsonant(nextScalar) || ThaiOrthography.isLeadingVowel(nextScalar) else {
                continue
            }
            let left = String(String.UnicodeScalarView(scalars[..<splitIdx]))
            let right = String(String.UnicodeScalarView(scalars[splitIdx...]))

            guard ThaiOrthography.check(left).isValid,
                  ThaiOrthography.check(right).isValid else {
                continue
            }

            let leftOK = SupplementalWords.colloquialThai.contains(left) || dcsExactThai(left)
            guard leftOK else { continue }
            let rightOK = SupplementalWords.colloquialThai.contains(right) || dcsExactThai(right)
            if rightOK {
                return true
            }
        }
        return false
    }

    private func dcsExactThai(_ word: String) -> Bool {
        guard let definition = copyFullDCSDefinition(for: word) else { return false }
        // Reject bound Pali/Sanskrit root entries whose sole headword ends with '-' (e.g. "สก-").
        if definition.hasPrefix(word + "-") && !definition.hasPrefix(word + ",") {
            return false
        }
        return true
    }

    private func dcsExactLatin(_ word: String) -> Bool {
        guard let definition = copyFullDCSDefinition(for: word) else { return false }
        // DCS matches lowercase strings against ALL-CAPS abbreviations ("df" -> "DF abbreviation") and unrelated names ("lbj").
        let isLowercaseQuery = word == word.lowercased()
        if isLowercaseQuery {
            let upper = word.uppercased()
            if definition.hasPrefix(upper + " ") || definition.hasPrefix(upper + "\n") || definition.hasPrefix(upper + ",") {
                return false
            }
            let lead = definition.prefix(80).lowercased()
            if !lead.contains(word.lowercased()) {
                return false
            }
        }
        return true
    }

    private func copyFullDCSDefinition(for word: String) -> String? {
        let cf = word as CFString
        let length = CFStringGetLength(cf)
        guard length > 0 else { return nil }
        let termRange = DCSGetTermRangeInString(nil, cf, 0)
        guard termRange.location == 0 && termRange.length == length else {
            return nil
        }
        return DCSCopyTextDefinition(nil, cf, CFRange(location: 0, length: length))?.takeRetainedValue() as String?
    }
}
