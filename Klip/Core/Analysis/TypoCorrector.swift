import Foundation

nonisolated protocol TypoSuggester: Sendable {
    func suggestions(for word: String, script: Script) -> [String]
}

nonisolated struct EmptyTypoSuggester: TypoSuggester {
    init() {}

    func suggestions(for word: String, script: Script) -> [String] {
        []
    }
}

nonisolated enum TypoEditKind: String, Sendable, Hashable, Codable {
    case transposition
    case adjacentKey
    case extraKey
    case spellChecker
}

nonisolated struct TypoVerdict: Sendable, Hashable {
    let decision: Decision
    let original: String
    let candidate: String?
    let editKind: TypoEditKind?
    let explanation: [String]
}

nonisolated private struct TypoOverlayLexicon: Lexicon {
    let custom: CustomDictionary
    let base: any Lexicon

    func contains(_ word: String, script: Script) -> Bool {
        custom.contains(word, script: script) || base.contains(word, script: script)
    }

    func hasLatinPrefix(_ prefix: String) -> Bool {
        custom.hasLatinPrefix(prefix) || base.hasLatinPrefix(prefix)
    }
}

nonisolated struct TypoCorrector: Sendable {
    private struct RankedCandidate {
        let text: String
        let editKind: TypoEditKind
        let cost: Double
        let isExactWord: Bool
    }

    private static let tieEpsilon: Double = 0.05
    private static let maxWordScalars: Int = 32

    let lexicon: any Lexicon
    let segmenter: any WordSegmenter
    let suggester: any TypoSuggester

    init(
        lexicon: any Lexicon,
        segmenter: any WordSegmenter,
        suggester: any TypoSuggester = EmptyTypoSuggester()
    ) {
        self.lexicon = lexicon
        self.segmenter = segmenter
        self.suggester = suggester
    }

    func evaluate(
        _ word: TypedWord,
        ignore: IgnoreList = .init(),
        customDictionary: CustomDictionary = .init()
    ) -> TypoVerdict {
        let layout = KeyboardLayout.named(word.layout)
        let typedText = layout.render(word.strokes)
        let script = word.layout.script
        let effectiveLexicon = TypoOverlayLexicon(custom: customDictionary, base: lexicon)

        guard word.strokes.count >= 3 else {
            return keep(.tooShort, original: typedText, reason: "Word is shorter than 3 characters")
        }
        guard word.strokes.count <= Self.maxWordScalars else {
            return keep(.tooShort, original: typedText, reason: "Word exceeds typo correction length limit")
        }
        if ignore.contains(typedText) {
            return keep(.ignored, original: typedText, reason: "Word is in ignore list")
        }
        if let protectedReason = protectedReason(for: typedText, script: script) {
            return keep(.protectedToken(protectedReason), original: typedText, reason: "Protected token (\(protectedReason))")
        }
        if isNumericOrPunctuationOnly(typedText, script: script) {
            return keep(.alreadyValidInSource, original: typedText, reason: "Numeric or punctuation token")
        }
        let sourceMatch = isValidKnownWord(typedText, script: script, lexicon: effectiveLexicon, customDictionary: customDictionary)
        if let sourceMatch, sourceMatch.isExactWord {
            return keep(.alreadyValidInSource, original: typedText, reason: "Typed text is already a valid word")
        }
        let sourceIsCompoundOnly = (sourceMatch != nil)

        var bestByText: [String: RankedCandidate] = [:]

        func consider(_ text: String, editKind: TypoEditKind, baseCost: Double) {
            guard text != typedText, !ignore.contains(text) else { return }
            if sourceIsCompoundOnly && editKind != .transposition {
                return
            }
            guard let match = isValidKnownWord(
                text,
                script: script,
                lexicon: effectiveLexicon,
                customDictionary: customDictionary
            ) else {
                return
            }
            if sourceIsCompoundOnly && !match.isExactWord {
                return
            }
            if !match.isExactWord && text.unicodeScalars.count < 5 {
                return
            }
            let totalCost = baseCost + (match.isExactWord ? 0.0 : 0.35)
            if let existing = bestByText[text], existing.cost <= totalCost {
                return
            }
            bestByText[text] = RankedCandidate(
                text: text,
                editKind: editKind,
                cost: totalCost,
                isExactWord: match.isExactWord
            )
        }

        let strokes = word.strokes

        for index in 0..<(strokes.count - 1) {
            guard strokes[index] != strokes[index + 1] else { continue }
            var swapped = strokes
            swapped.swapAt(index, index + 1)
            let rendered = layout.render(swapped)
            let normalized = script == .latin ? applyCasing(of: typedText, to: rendered) : rendered
            consider(normalized, editKind: .transposition, baseCost: 1.0)
        }

        for index in 0..<strokes.count {
            let originalStroke = strokes[index]
            if script == .thai {
                var shiftToggled = strokes
                shiftToggled[index] = KeyStroke(
                    originalStroke.position,
                    shift: !originalStroke.shift,
                    capsLock: originalStroke.capsLock
                )
                consider(layout.render(shiftToggled), editKind: .adjacentKey, baseCost: 1.15)
            }
            for neighbor in KeyAdjacency.neighbors(of: originalStroke.position) {
                var mutated = strokes
                mutated[index] = KeyStroke(
                    neighbor,
                    shift: originalStroke.shift,
                    capsLock: originalStroke.capsLock
                )
                let rendered = layout.render(mutated)
                let normalized = script == .latin ? applyCasing(of: typedText, to: rendered) : rendered
                let dist = KeyAdjacency.distance(from: originalStroke.position, to: neighbor)
                consider(normalized, editKind: .adjacentKey, baseCost: 1.1 + 0.25 * dist)
            }
        }

        if strokes.count >= 4 {
            for index in 0..<strokes.count {
                let current = strokes[index]
                let isDuplicate =
                    (index > 0 && strokes[index - 1] == current) ||
                    (index + 1 < strokes.count && strokes[index + 1] == current)
                let isAdjacentToNeighbor =
                    (index > 0 && KeyAdjacency.areAdjacent(strokes[index - 1].position, current.position)) ||
                    (index + 1 < strokes.count && KeyAdjacency.areAdjacent(strokes[index + 1].position, current.position))
                guard isDuplicate || isAdjacentToNeighbor else { continue }
                var shortened = strokes
                shortened.remove(at: index)
                let rendered = layout.render(shortened)
                let normalized = script == .latin ? applyCasing(of: typedText, to: rendered) : rendered
                let cost = isDuplicate ? 1.25 : 1.45
                consider(normalized, editKind: .extraKey, baseCost: cost)
            }
        }

        let initialRanked = bestByText.values.sorted { lhs, rhs in
            if abs(lhs.cost - rhs.cost) > 1e-6 {
                return lhs.cost < rhs.cost
            }
            return lhs.text < rhs.text
        }
        let hasAmbiguousTie = initialRanked.count >= 2 && (initialRanked[1].cost - initialRanked[0].cost) < Self.tieEpsilon
        let hadNoKeyboardMatch = bestByText.isEmpty

        if (hadNoKeyboardMatch || hasAmbiguousTie) && !sourceIsCompoundOnly {
            let (leading, queryText, trailing) = script == .latin
                ? splitLatinPunctuation(typedText)
                : ("", typedText, "")
            if queryText.unicodeScalars.count >= 3 {
                let rawSuggestions = suggester.suggestions(for: queryText, script: script)
                let maxAllowedDistance = queryText.unicodeScalars.count <= 3 ? 1 : 2
                for (rank, rawSuggestion) in rawSuggestions.prefix(6).enumerated() {
                    let trimmed = rawSuggestion.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty, !trimmed.contains(where: { $0.isWhitespace }) else { continue }
                    let adjustedCore = script == .latin ? applyCasing(of: queryText, to: trimmed) : trimmed
                    let adjusted = leading + adjustedCore + trailing
                    guard adjusted != typedText, !ignore.contains(adjusted) else { continue }

                    let editDist = Self.damerauLevenshteinDistance(
                        queryText.lowercased(),
                        adjustedCore.lowercased()
                    )
                    guard editDist >= 1, editDist <= maxAllowedDistance else { continue }

                    if let existing = bestByText[adjusted] {
                        let bonus = max(0.05, 0.20 - Double(rank) * 0.04)
                        bestByText[adjusted] = RankedCandidate(
                            text: existing.text,
                            editKind: existing.editKind,
                            cost: max(0.5, existing.cost - bonus),
                            isExactWord: existing.isExactWord
                        )
                    } else if hadNoKeyboardMatch {
                        let baseCost = 1.50 + Double(editDist - 1) * 0.35 + Double(rank) * 0.15
                        consider(adjusted, editKind: .spellChecker, baseCost: baseCost)
                    }
                }
            }
        }

        let ranked = bestByText.values.sorted { lhs, rhs in
            if abs(lhs.cost - rhs.cost) > 1e-6 {
                return lhs.cost < rhs.cost
            }
            return lhs.text < rhs.text
        }

        guard let best = ranked.first else {
            if sourceIsCompoundOnly {
                return keep(.alreadyValidInSource, original: typedText, reason: "Typed text is already a valid compound")
            }
            return keep(.candidateUnknown, original: typedText, reason: "No valid same-layout typo candidate found")
        }

        if ranked.count >= 2, (ranked[1].cost - best.cost) < Self.tieEpsilon {
            return TypoVerdict(
                decision: .keep(.belowThreshold),
                original: typedText,
                candidate: nil,
                editKind: nil,
                explanation: [
                    "Ambiguous typo candidates for '\(typedText)': '\(best.text)' vs '\(ranked[1].text)'"
                ]
            )
        }

        let confidence: Confidence
        if !best.isExactWord {
            confidence = .medium
        } else {
            switch best.editKind {
            case .transposition:
                confidence = .high
            case .adjacentKey, .extraKey:
                confidence = strokes.count >= 4 ? .high : .medium
            case .spellChecker:
                confidence = .medium
            }
        }

        return TypoVerdict(
            decision: .fix(confidence: confidence),
            original: typedText,
            candidate: best.text,
            editKind: best.editKind,
            explanation: [
                "Typo correction (\(best.editKind.rawValue)): '\(typedText)' -> '\(best.text)' (\(confidence.label.lowercased()) confidence)"
            ]
        )
    }

    private func keep(_ reason: KeepReason, original: String, reason detail: String) -> TypoVerdict {
        TypoVerdict(
            decision: .keep(reason),
            original: original,
            candidate: nil,
            editKind: nil,
            explanation: ["Keep '\(original)': \(detail)"]
        )
    }

    private func protectedReason(for text: String, script: Script) -> String? {
        switch script {
        case .latin:
            return LatinOrthography.isProtected(text, lexicon: nil)
        case .thai:
            return ScriptProfile(text).hasMixedLetters ? "mixed Thai and Latin letters" : nil
        }
    }

    private func isNumericOrPunctuationOnly(_ text: String, script: Script) -> Bool {
        switch script {
        case .latin:
            let core = LatinOrthography.core(of: text)
            return core.isEmpty || core.unicodeScalars.allSatisfy { (0x30...0x39).contains($0.value) }
        case .thai:
            let core = ThaiOrthography.stripBalancedOuterPunctuation(text)
            return core.isEmpty || core.unicodeScalars.allSatisfy(ThaiOrthography.isThaiDigit)
        }
    }

    private func isValidKnownWord(
        _ text: String,
        script: Script,
        lexicon: any Lexicon,
        customDictionary: CustomDictionary
    ) -> (isExactWord: Bool, core: String)? {
        switch script {
        case .latin:
            let core = LatinOrthography.core(of: text)
            guard !core.isEmpty else { return nil }
            if customDictionary.contains(text, script: .latin) || customDictionary.contains(core, script: .latin) {
                return (true, core)
            }
            guard LatinOrthography.check(text).isValid else { return nil }
            if lexicon.contains(core, script: .latin) {
                return (true, core)
            }
            if core.contains("-") {
                let parts = core.split(separator: "-").map(String.init)
                if parts.count >= 2 && parts.allSatisfy({ lexicon.contains($0, script: .latin) }) {
                    return (false, core)
                }
            }
            if let quoteIdx = core.firstIndex(of: "'") {
                let stem = String(core[..<quoteIdx])
                if lexicon.contains(stem, script: .latin) {
                    return (false, core)
                }
            }
            return nil

        case .thai:
            let core = ThaiOrthography.stripBalancedOuterPunctuation(text)
            guard !core.isEmpty else { return nil }
            if customDictionary.contains(text, script: .thai) || customDictionary.contains(core, script: .thai) {
                return (true, core)
            }
            guard ThaiOrthography.check(text).isValid else { return nil }
            if lexicon.contains(core, script: .thai) {
                return (true, core)
            }
            let parts = segmenter.segments(of: core, script: .thai).filter { !$0.isEmpty }
            if parts.count >= 2 && parts.allSatisfy({ $0.unicodeScalars.count >= 2 && lexicon.contains($0, script: .thai) }) {
                return (false, core)
            }
            return nil
        }
    }

    private func splitLatinPunctuation(_ text: String) -> (leading: String, core: String, trailing: String) {
        let core = LatinOrthography.core(of: text)
        guard !core.isEmpty, let range = text.range(of: core) else {
            return ("", text, "")
        }
        return (String(text[..<range.lowerBound]), core, String(text[range.upperBound...]))
    }

    private func applyCasing(of original: String, to candidate: String) -> String {
        let origScalars = Array(original.unicodeScalars)
        let letters = origScalars.filter(ScriptProfile.isLatinLetter)
        guard !letters.isEmpty else { return candidate }
        if letters.allSatisfy({ (0x41...0x5A).contains($0.value) }) && letters.count >= 2 {
            return candidate.uppercased()
        }
        let lowered = candidate.lowercased()
        if let first = letters.first, (0x41...0x5A).contains(first.value) {
            var result = String.UnicodeScalarView()
            var capitalized = false
            for scalar in lowered.unicodeScalars {
                if !capitalized && ScriptProfile.isLatinLetter(scalar) {
                    for upper in String(scalar).uppercased().unicodeScalars {
                        result.append(upper)
                    }
                    capitalized = true
                } else {
                    result.append(scalar)
                }
            }
            return String(result)
        }
        return lowered
    }

    static func damerauLevenshteinDistance(_ lhs: String, _ rhs: String) -> Int {
        let a = Array(lhs.unicodeScalars)
        let b = Array(rhs.unicodeScalars)
        let m = a.count
        let n = b.count
        if m == 0 { return n }
        if n == 0 { return m }

        var dp = Array(repeating: Array(repeating: 0, count: n + 1), count: m + 1)
        for i in 0...m { dp[i][0] = i }
        for j in 0...n { dp[0][j] = j }

        for i in 1...m {
            for j in 1...n {
                let cost = a[i - 1] == b[j - 1] ? 0 : 1
                var best = min(
                    dp[i - 1][j] + 1,
                    dp[i][j - 1] + 1,
                    dp[i - 1][j - 1] + cost
                )
                if i > 1 && j > 1 && a[i - 1] == b[j - 2] && a[i - 2] == b[j - 1] {
                    best = min(best, dp[i - 2][j - 2] + 1)
                }
                dp[i][j] = best
            }
        }
        return dp[m][n]
    }
}
