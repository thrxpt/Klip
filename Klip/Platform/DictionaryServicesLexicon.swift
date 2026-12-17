import CoreServices
import Darwin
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
        var ring: [CacheKey?]
        var head: Int = 0
        var count: Int = 0
        let capacity: Int
        var thaiDictAvailable: Bool?

        init(capacity: Int) {
            self.capacity = capacity
            self.ring = Array(repeating: nil, count: capacity)
        }

        mutating func get(_ key: CacheKey) -> Bool? {
            values[key]
        }

        mutating func set(_ value: Bool, for key: CacheKey) {
            if values[key] == nil {
                if count >= capacity {
                    if let evicted = ring[head] {
                        values.removeValue(forKey: evicted)
                    }
                    ring[head] = key
                    head = (head + 1) % capacity
                } else {
                    let tail = (head + count) % capacity
                    ring[tail] = key
                    count += 1
                }
            }
            values[key] = value
        }

        mutating func clearThaiEntries() {
            thaiDictAvailable = nil
            values = values.filter { $0.key.script != .thai }
            var kept: [CacheKey] = []
            kept.reserveCapacity(values.count)
            for offset in 0..<count {
                let idx = (head + offset) % capacity
                if let key = ring[idx], key.script != .thai {
                    kept.append(key)
                }
            }
            ring = Array(repeating: nil, count: capacity)
            for (idx, key) in kept.enumerated() {
                ring[idx] = key
            }
            head = 0
            count = kept.count
        }
    }

    static let shared = DictionaryServicesLexicon()

    private static let sharedPrefixIndex = OSAllocatedUnfairLock<LatinPrefixIndex?>(initialState: nil)

    private let cache: OSAllocatedUnfairLock<CacheState>
    private let lemmaLock = OSAllocatedUnfairLock()
    private let lemmaTagger = NLTagger(tagSchemes: [.lemma])
    private let thaiExactLookup: @Sendable (String) -> Bool
    private let systemCacheInvalidator: @Sendable () -> Void

    init(
        capacity: Int = 4096,
        thaiExactLookup: @escaping @Sendable (String) -> Bool = DictionaryServicesLexicon.defaultDCSExactThai,
        systemCacheInvalidator: @escaping @Sendable () -> Void = DictionaryServicesLexicon.invalidateSystemDictionaryCache
    ) {
        self.cache = OSAllocatedUnfairLock(initialState: CacheState(capacity: max(64, capacity)))
        self.thaiExactLookup = thaiExactLookup
        self.systemCacheInvalidator = systemCacheInvalidator
    }

    var isThaiDictionaryAvailable: Bool {
        if let cached = cache.withLock({ $0.thaiDictAvailable }) {
            return cached
        }
        let available = thaiExactLookup("สวัสดี")
        cache.withLock { $0.thaiDictAvailable = available }
        return available
    }

    @discardableResult
    func refreshThaiDictionaryAvailability() -> Bool {
        systemCacheInvalidator()
        let available = thaiExactLookup("สวัสดี")
        cache.withLock { state in
            let previous = state.thaiDictAvailable
            if previous != available || !available {
                state.clearThaiEntries()
            }
            state.thaiDictAvailable = available
        }
        return available
    }

    func warmUp() {
        if Self.sharedPrefixIndex.withLock({ $0 == nil }) {
            let loaded = LatinPrefixIndex.load()
            Self.sharedPrefixIndex.withLock { index in
                if index == nil {
                    index = loaded
                }
            }
        }
        _ = isThaiDictionaryAvailable
        _ = contains("correct", script: .latin)
        _ = contains("สวัสดี", script: .thai)
    }

    func hasLatinPrefix(_ prefix: String) -> Bool {
        guard let index = Self.sharedPrefixIndex.withLock({ $0 }) else {
            return true
        }
        return index.hasPrefix(prefix)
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

        let resolved = thaiExactLookup(word)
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
        if Self.dcsExactLatin(word) {
            return true
        }

        let lemmaRaw: String? = lemmaLock.withLock {
            lemmaTagger.string = word
            let (lemmaTag, _) = lemmaTagger.tag(at: word.startIndex, unit: .word, scheme: .lemma)
            return lemmaTag?.rawValue
        }
        if let lemma = lemmaRaw, !lemma.isEmpty, lemma.caseInsensitiveCompare(word) != .orderedSame {
            if SupplementalWords.commonEnglish.contains(lemma.lowercased()) || Self.dcsExactLatin(lemma) {
                return true
            }
        }

        let lower = word.lowercased()
        for root in latinInflectionCandidates(lower) where root.count >= 3 {
            if SupplementalWords.commonEnglish.contains(root) || Self.dcsExactLatin(root) {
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

    private static let dcsInvalidateCacheSymbol: (@convention(c) () -> Void)? = {
        let handle = UnsafeMutableRawPointer(bitPattern: -2) // RTLD_DEFAULT
        guard let sym = dlsym(handle, "DCSInvalidateDictionaryCache") else {
            return nil
        }
        return unsafeBitCast(sym, to: (@convention(c) () -> Void).self)
    }()

    private static func invalidateSystemDictionaryCache() {
        dcsInvalidateCacheSymbol?()
    }

    private static func defaultDCSExactThai(_ word: String) -> Bool {
        guard let definition = copyFullDCSDefinition(for: word) else { return false }
        // Reject bound Pali/Sanskrit root entries whose sole headword ends with '-' (e.g. "สก-").
        if definition.hasPrefix(word + "-") && !definition.hasPrefix(word + ",") {
            return false
        }
        return true
    }

    private static func dcsExactLatin(_ word: String) -> Bool {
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

    private static func copyFullDCSDefinition(for word: String) -> String? {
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

nonisolated private struct LatinPrefixIndex: Sendable {
    private static let supplementalTechnicalWords: [String] = [
        "mkdir", "rmdir", "chmod", "chown", "grpc", "kubectl", "vscode", "xcode",
        "github", "gitlab", "iphone", "ipad", "macos", "swiftui", "uikit", "appkit",
        "supabase", "nextjs", "nuxtjs", "nodejs", "typescript", "javascript",
        "webpack", "eslint", "vitest", "pytest", "stderr", "stdin", "stdout",
        "localhost", "firestore", "firebase", "klip",
    ]

    private let sortedWords: [String]
    private let isAvailable: Bool

    static func load(path: String = "/usr/share/dict/words") -> LatinPrefixIndex {
        guard let raw = try? String(contentsOfFile: path, encoding: .utf8) else {
            return LatinPrefixIndex(sortedWords: [], isAvailable: false)
        }
        var words: [String] = []
        words.reserveCapacity(240_000)
        raw.enumerateLines { line, _ in
            let lowered = line.lowercased()
            if !lowered.isEmpty {
                words.append(lowered)
            }
        }
        for extra in SupplementalWords.commonEnglish {
            words.append(extra.lowercased())
        }
        words.append(contentsOf: supplementalTechnicalWords)
        words.sort()

        var unique: [String] = []
        unique.reserveCapacity(words.count)
        for word in words where unique.last != word {
            unique.append(word)
        }
        return LatinPrefixIndex(sortedWords: unique, isAvailable: !unique.isEmpty)
    }

    func hasPrefix(_ prefix: String) -> Bool {
        guard isAvailable else { return true }
        let lowered = prefix.lowercased()
        guard !lowered.isEmpty else { return true }
        if hasExactPrefix(lowered) {
            return true
        }
        for suffix in ["s", "es", "ed", "er", "ing", "ly"] where lowered.hasSuffix(suffix) {
            let stem = String(lowered.dropLast(suffix.count))
            if stem.count >= 3 && containsWord(stem) {
                return true
            }
        }
        let chars = Array(lowered)
        if chars.count >= 5 {
            for split in 3...(chars.count - 2) {
                let left = String(chars[0..<split])
                guard containsWord(left) else { continue }
                let right = String(chars[split..<chars.count])
                if hasExactPrefix(right) {
                    return true
                }
                if right.hasSuffix("s"), right.count >= 4, containsWord(String(right.dropLast())) {
                    return true
                }
            }
        }
        return false
    }

    private func lowerBound(for lowered: String) -> Int {
        var lo = 0
        var hi = sortedWords.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if sortedWords[mid] < lowered {
                lo = mid + 1
            } else {
                hi = mid
            }
        }
        return lo
    }

    private func containsWord(_ lowered: String) -> Bool {
        let idx = lowerBound(for: lowered)
        return idx < sortedWords.count && sortedWords[idx] == lowered
    }

    private func hasExactPrefix(_ lowered: String) -> Bool {
        let idx = lowerBound(for: lowered)
        return idx < sortedWords.count && sortedWords[idx].hasPrefix(lowered)
    }
}
