import Foundation

nonisolated enum LexicalVerdict: Sendable, Hashable {
    case word
    case compound([String])
    case partial(coverage: Double, segments: [String])
    case numeric
    case unknown
    case notChecked
}

nonisolated struct Analysis: Sendable, Hashable {
    let text: String
    let layout: LayoutID
    let structure: StructureVerdict
    let lexical: LexicalVerdict
    let protectedReason: String?

    var isKnownWordOrCompound: Bool {
        switch lexical {
        case .word, .compound, .numeric:
            return true
        case .partial, .unknown, .notChecked:
            return false
        }
    }
}

nonisolated enum Confidence: Int, Sendable, Comparable, Codable, CaseIterable {
    case low = 0
    case medium = 1
    case high = 2

    static func < (lhs: Confidence, rhs: Confidence) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    var label: String {
        switch self {
        case .low: return "Low"
        case .medium: return "Medium"
        case .high: return "High"
        }
    }
}

nonisolated enum KeepReason: Sendable, Hashable, CustomStringConvertible {
    case tooShort
    case ignored
    case protectedToken(String)
    case alreadyValidInSource
    case candidateInvalid
    case candidateUnknown
    case belowThreshold
    case unchanged

    var description: String {
        switch self {
        case .tooShort: return "Word is shorter than 2 characters"
        case .ignored: return "Word is in ignore list"
        case .protectedToken(let reason): return "Protected token (\(reason))"
        case .alreadyValidInSource: return "Typed text is already a valid word"
        case .candidateInvalid: return "Converted candidate fails orthography"
        case .candidateUnknown: return "Converted candidate was not found in dictionary"
        case .belowThreshold: return "Confidence below auto-fix threshold"
        case .unchanged: return "Conversion produces the same text"
        }
    }
}

nonisolated enum Decision: Sendable, Hashable {
    case keep(KeepReason)
    case fix(confidence: Confidence)

    var shouldFix: Bool {
        if case .fix = self { return true }
        return false
    }
}

nonisolated struct Verdict: Sendable, Hashable {
    let decision: Decision
    let asTyped: Analysis
    let candidate: Analysis
    let explanation: [String]
}

nonisolated struct TypedWord: Sendable, Hashable {
    enum Integrity: Sendable, Hashable {
        case exact
        case uncertain
    }

    var strokes: [KeyStroke]
    var layout: LayoutID
    var integrity: Integrity

    init(strokes: [KeyStroke], layout: LayoutID, integrity: Integrity = .exact) {
        self.strokes = strokes
        self.layout = layout
        self.integrity = integrity
    }

    init?(typing text: String, on layoutID: LayoutID) {
        guard let strokes = KeyboardLayout.named(layoutID).strokes(typing: text) else {
            return nil
        }
        self.strokes = strokes
        self.layout = layoutID
        self.integrity = .exact
    }

    func rendered() -> String {
        KeyboardLayout.named(layout).render(strokes)
    }
}

nonisolated enum DecisionPolicy {
    static func decide(
        asTyped: Analysis,
        candidate: Analysis,
        scalarCount: Int,
        isIgnored: Bool,
        customDictionary: CustomDictionary = .init(),
        commonShortWords: Set<String> = SupplementalWords.commonShortWords
    ) -> Decision {
        if scalarCount < 2 {
            return .keep(.tooShort)
        }
        if isIgnored {
            return .keep(.ignored)
        }
        if let protected = asTyped.protectedReason {
            return .keep(.protectedToken(protected))
        }
        if asTyped.text == candidate.text {
            return .keep(.unchanged)
        }
        if asTyped.isKnownWordOrCompound {
            return .keep(.alreadyValidInSource)
        }
        if case .violation = candidate.structure {
            return .keep(.candidateInvalid)
        }

        let baseConfidence: Confidence?
        switch (asTyped.structure, candidate.lexical) {
        case (.violation, .word), (.violation, .compound):
            baseConfidence = .high
        case (.valid, .word), (.valid, .compound):
            baseConfidence = .medium
        case (.violation, .numeric):
            baseConfidence = .medium
        case (.violation, .partial(let coverage, _)) where coverage >= 0.75:
            baseConfidence = .low
        default:
            baseConfidence = nil
        }

        guard let confidence = baseConfidence else {
            return .keep(.candidateUnknown)
        }

        // Apply 2-character safety dampening unless the candidate is a high-frequency 2-letter word or custom word.
        if scalarCount == 2 {
            let core = candidateCore(candidate.text, script: candidate.layout.script)
            let isCommonShort = commonShortWords.contains(core) ||
                commonShortWords.contains(core.lowercased()) ||
                customDictionary.contains(core, script: candidate.layout.script) ||
                customDictionary.contains(candidate.text, script: candidate.layout.script)
            if isCommonShort {
                return .fix(confidence: confidence)
            }
            let downgraded = Confidence(rawValue: max(0, confidence.rawValue - 1)) ?? .low
            return .fix(confidence: downgraded)
        }

        return .fix(confidence: confidence)
    }

    static func candidateCore(_ text: String, script: Script) -> String {
        switch script {
        case .latin:
            return LatinOrthography.core(of: text)
        case .thai:
            return ThaiOrthography.stripBalancedOuterPunctuation(text)
        }
    }
}

nonisolated private struct OverlayLexicon: Lexicon {
    let custom: CustomDictionary
    let base: any Lexicon

    func contains(_ word: String, script: Script) -> Bool {
        custom.contains(word, script: script) || base.contains(word, script: script)
    }

    func hasLatinPrefix(_ prefix: String) -> Bool {
        custom.hasLatinPrefix(prefix) || base.hasLatinPrefix(prefix)
    }
}

nonisolated struct LayoutDetector: Sendable {
    let lexicon: any Lexicon
    let segmenter: any WordSegmenter

    init(lexicon: any Lexicon, segmenter: any WordSegmenter) {
        self.lexicon = lexicon
        self.segmenter = segmenter
    }

    func evaluate(
        _ word: TypedWord,
        pair: LayoutPair,
        ignore: IgnoreList = .init(),
        customDictionary: CustomDictionary = .init()
    ) -> Verdict {
        let converter = TextConverter(pair: pair)
        let typedText = converter.render(word.strokes, on: word.layout)
        let targetLayout = pair.other(than: word.layout)
        let candidateText = converter.render(word.strokes, on: targetLayout)

        return buildVerdict(
            typedText: typedText,
            sourceLayout: word.layout,
            candidateText: candidateText,
            targetLayout: targetLayout,
            scalarCount: word.strokes.count,
            ignore: ignore,
            customDictionary: customDictionary
        )
    }

    /// Evaluates an in-progress word before a delimiter arrives.
    /// Triggers when the typed prefix cannot finish as a valid source word (len >= 3, or len == 2 for
    /// unambiguous Latin-to-Thai common short words) or reaches >= 5 keys forming a complete dictionary word
    /// on the opposite layout.
    func evaluateMidWord(
        _ word: TypedWord,
        pair: LayoutPair,
        ignore: IgnoreList = .init(),
        customDictionary: CustomDictionary = .init()
    ) -> Verdict {
        let converter = TextConverter(pair: pair)
        let typedText = converter.render(word.strokes, on: word.layout)
        let targetLayout = pair.other(than: word.layout)
        let candidateText = converter.render(word.strokes, on: targetLayout)

        let asTyped = analyze(typedText, layout: word.layout, customDictionary: customDictionary)
        let candidate = analyze(candidateText, layout: targetLayout, customDictionary: customDictionary)
        let effectiveLexicon = OverlayLexicon(custom: customDictionary, base: lexicon)

        let decision: Decision
        if word.strokes.count < 2 {
            decision = .keep(.tooShort)
        } else if ignore.contains(typedText) || ignore.contains(candidateText) {
            decision = .keep(.ignored)
        } else if let protected = asTyped.protectedReason {
            decision = .keep(.protectedToken(protected))
        } else if typedText == candidateText {
            decision = .keep(.unchanged)
        } else if asTyped.isKnownWordOrCompound {
            decision = .keep(.alreadyValidInSource)
        } else if case .violation = candidate.structure {
            decision = .keep(.candidateInvalid)
        } else {
            let prefixStructure: StructureVerdict = switch word.layout.script {
            case .latin:
                LatinOrthography.checkPrefix(typedText, lexicon: effectiveLexicon)
            case .thai:
                ThaiOrthography.checkPrefix(typedText)
            }

            let impossibleLatinPrefix = word.layout.script == .latin &&
                typedText.unicodeScalars.allSatisfy(ScriptProfile.isLatinLetter) &&
                !effectiveLexicon.hasLatinPrefix(typedText)

            if word.strokes.count == 2 {
                let candidateCore = DecisionPolicy.candidateCore(candidate.text, script: targetLayout.script)
                let isEligibleTwoCharThai = word.layout.script == .latin &&
                    targetLayout.script == .thai &&
                    candidate.lexical == .word &&
                    !typedText.hasPrefix(".") &&
                    !typedText.hasPrefix("-") &&
                    (SupplementalWords.commonShortWords.contains(candidateCore) ||
                     customDictionary.contains(candidateCore, script: .thai) ||
                     customDictionary.contains(candidate.text, script: .thai))

                if isEligibleTwoCharThai {
                    switch prefixStructure {
                    case .violation:
                        decision = .fix(confidence: .high)
                    case .valid where impossibleLatinPrefix:
                        decision = .fix(confidence: .medium)
                    default:
                        decision = .keep(.tooShort)
                    }
                } else {
                    decision = .keep(.tooShort)
                }
            } else {
                switch (prefixStructure, candidate.lexical) {
                case (.violation, .word), (.violation, .compound):
                    decision = .fix(confidence: .high)
                case (.valid, .word) where word.strokes.count >= 5 || impossibleLatinPrefix:
                    decision = .fix(confidence: .medium)
                case (.valid, .compound(let parts)) where impossibleLatinPrefix && word.strokes.count >= 4 && isStrongMidWordThaiCompound(parts):
                    decision = .fix(confidence: .medium)
                default:
                    decision = .keep(.candidateUnknown)
                }
            }
        }

        return Verdict(
            decision: decision,
            asTyped: asTyped,
            candidate: candidate,
            explanation: buildExplanation(asTyped: asTyped, candidate: candidate, decision: decision)
        )
    }

    private func isStrongMidWordThaiCompound(_ parts: [String]) -> Bool {
        guard parts.count >= 2 else { return false }
        return parts.contains { $0.unicodeScalars.count >= 3 } ||
            parts.allSatisfy { SupplementalWords.commonShortWords.contains($0) }
    }

    func evaluateText(
        _ text: String,
        pair: LayoutPair,
        directionHint: ConversionDirection? = nil,
        ignore: IgnoreList = .init(),
        customDictionary: CustomDictionary = .init()
    ) -> Verdict {
        let converter = TextConverter(pair: pair)
        let direction = directionHint ?? converter.inferDirection(for: text)
        let sourceLayout = direction.sourceLayout(in: pair)
        let targetLayout = direction.targetLayout(in: pair)
        let candidateText = converter.convert(text, direction: direction).text

        return buildVerdict(
            typedText: text,
            sourceLayout: sourceLayout,
            candidateText: candidateText,
            targetLayout: targetLayout,
            scalarCount: text.unicodeScalars.count,
            ignore: ignore,
            customDictionary: customDictionary
        )
    }

    func analyze(
        _ text: String,
        layout: LayoutID,
        customDictionary: CustomDictionary = .init()
    ) -> Analysis {
        switch layout.script {
        case .latin:
            return analyzeLatin(text, layout: layout, customDictionary: customDictionary)
        case .thai:
            return analyzeThai(text, layout: layout, customDictionary: customDictionary)
        }
    }

    private func buildVerdict(
        typedText: String,
        sourceLayout: LayoutID,
        candidateText: String,
        targetLayout: LayoutID,
        scalarCount: Int,
        ignore: IgnoreList,
        customDictionary: CustomDictionary
    ) -> Verdict {
        let asTyped = analyze(typedText, layout: sourceLayout, customDictionary: customDictionary)
        let candidate = analyze(candidateText, layout: targetLayout, customDictionary: customDictionary)
        let isIgnored = ignore.contains(typedText) || ignore.contains(candidateText)

        let decision = DecisionPolicy.decide(
            asTyped: asTyped,
            candidate: candidate,
            scalarCount: scalarCount,
            isIgnored: isIgnored,
            customDictionary: customDictionary
        )
        let explanation = buildExplanation(
            asTyped: asTyped,
            candidate: candidate,
            decision: decision
        )
        return Verdict(
            decision: decision,
            asTyped: asTyped,
            candidate: candidate,
            explanation: explanation
        )
    }

    private func matchesCustomDictionary(
        _ text: String,
        script: Script,
        in customDictionary: CustomDictionary
    ) -> Bool {
        if customDictionary.isEmpty { return false }
        if customDictionary.contains(text, script: script) {
            return true
        }
        let balanced = ThaiOrthography.stripBalancedOuterPunctuation(text)
        if balanced != text, customDictionary.contains(balanced, script: script) {
            return true
        }
        if script == .latin {
            var scalars = Array(balanced.unicodeScalars)
            while let last = scalars.last,
                  last == "." || last == "," || last == "!" || last == "?" {
                scalars.removeLast()
            }
            let strippedTrailing = String(String.UnicodeScalarView(scalars))
            if strippedTrailing != balanced,
               customDictionary.contains(strippedTrailing, script: .latin) {
                return true
            }
        }
        return false
    }

    private func analyzeLatin(
        _ text: String,
        layout: LayoutID,
        customDictionary: CustomDictionary
    ) -> Analysis {
        let effectiveLexicon = OverlayLexicon(custom: customDictionary, base: lexicon)
        let protectedReason = LatinOrthography.isProtected(text, lexicon: effectiveLexicon)
        if matchesCustomDictionary(text, script: .latin, in: customDictionary) {
            return Analysis(
                text: text,
                layout: layout,
                structure: .valid,
                lexical: .word,
                protectedReason: protectedReason
            )
        }

        let structure = LatinOrthography.check(text)

        guard structure.isValid else {
            return Analysis(
                text: text,
                layout: layout,
                structure: structure,
                lexical: .notChecked,
                protectedReason: protectedReason
            )
        }
        let core = LatinOrthography.core(of: text)
        let lexical: LexicalVerdict
        if core.isEmpty {
            lexical = .unknown
        } else if core.unicodeScalars.allSatisfy({ (0x30...0x39).contains($0.value) }) {
            lexical = .numeric
        } else if effectiveLexicon.contains(core, script: .latin) {
            lexical = .word
        } else if let compoundParts = checkLatinCompound(core, lexicon: effectiveLexicon) {
            lexical = .compound(compoundParts)
        } else {
            lexical = .unknown
        }

        return Analysis(
            text: text,
            layout: layout,
            structure: structure,
            lexical: lexical,
            protectedReason: protectedReason
        )
    }

    private func checkLatinCompound(_ core: String, lexicon: any Lexicon) -> [String]? {
        if core.contains("-") {
            let parts = core.split(separator: "-").map(String.init)
            if parts.count >= 2 && parts.allSatisfy({ lexicon.contains($0, script: .latin) }) {
                return parts
            }
        }
        if let quoteIdx = core.firstIndex(of: "'") {
            let stem = String(core[..<quoteIdx])
            if lexicon.contains(stem, script: .latin) {
                return [stem]
            }
        }
        return nil
    }

    private func analyzeThai(
        _ text: String,
        layout: LayoutID,
        customDictionary: CustomDictionary
    ) -> Analysis {
        let profile = ScriptProfile(text)
        let protectedReason = profile.hasMixedLetters ? "mixed Thai and Latin letters" : nil
        if matchesCustomDictionary(text, script: .thai, in: customDictionary) {
            return Analysis(
                text: text,
                layout: layout,
                structure: .valid,
                lexical: .word,
                protectedReason: protectedReason
            )
        }

        let structure = ThaiOrthography.check(text)

        guard structure.isValid else {
            return Analysis(
                text: text,
                layout: layout,
                structure: structure,
                lexical: .notChecked,
                protectedReason: protectedReason
            )
        }

        let core = ThaiOrthography.stripBalancedOuterPunctuation(text)
        guard !core.isEmpty else {
            return Analysis(text: text, layout: layout, structure: structure, lexical: .unknown, protectedReason: protectedReason)
        }

        if core.unicodeScalars.allSatisfy(ThaiOrthography.isThaiDigit) {
            return Analysis(text: text, layout: layout, structure: structure, lexical: .numeric, protectedReason: protectedReason)
        }

        let effectiveLexicon = OverlayLexicon(custom: customDictionary, base: lexicon)
        if effectiveLexicon.contains(core, script: .thai) {
            return Analysis(text: text, layout: layout, structure: structure, lexical: .word, protectedReason: protectedReason)
        }

        let rawSegments = segmenter.segments(of: core, script: .thai).filter { !$0.isEmpty }
        guard !rawSegments.isEmpty else {
            return Analysis(text: text, layout: layout, structure: structure, lexical: .unknown, protectedReason: protectedReason)
        }

        var knownSegments: [String] = []
        var knownScalars = 0
        let totalScalars = rawSegments.reduce(0) { $0 + $1.unicodeScalars.count }

        for segment in rawSegments {
            if effectiveLexicon.contains(segment, script: .thai) {
                knownSegments.append(segment)
                knownScalars += segment.unicodeScalars.count
            }
        }

        let lexical: LexicalVerdict
        if knownSegments.count == rawSegments.count {
            lexical = .compound(knownSegments)
        } else if knownScalars > 0 && totalScalars > 0 {
            let coverage = Double(knownScalars) / Double(totalScalars)
            lexical = .partial(coverage: coverage, segments: knownSegments)
        } else {
            lexical = .unknown
        }

        return Analysis(
            text: text,
            layout: layout,
            structure: structure,
            lexical: lexical,
            protectedReason: protectedReason
        )
    }

    private func buildExplanation(
        asTyped: Analysis,
        candidate: Analysis,
        decision: Decision
    ) -> [String] {
        var lines: [String] = []

        switch asTyped.structure {
        case .valid:
            lines.append("Typed '\(asTyped.text)' (\(asTyped.layout.displayName)): structure valid, lexical=\(describe(asTyped.lexical))")
        case .violation(let violation):
            lines.append("Typed '\(asTyped.text)' (\(asTyped.layout.displayName)): \(violation)")
        }

        switch candidate.structure {
        case .valid:
            lines.append("Candidate '\(candidate.text)' (\(candidate.layout.displayName)): structure valid, lexical=\(describe(candidate.lexical))")
        case .violation(let violation):
            lines.append("Candidate '\(candidate.text)' (\(candidate.layout.displayName)): \(violation)")
        }

        switch decision {
        case .fix(let confidence):
            lines.append("Decision: fix with \(confidence.label.lowercased()) confidence")
        case .keep(let reason):
            lines.append("Decision: keep original (\(reason))")
        }

        return lines
    }

    private func describe(_ lexical: LexicalVerdict) -> String {
        switch lexical {
        case .word: return "word"
        case .compound(let parts): return "compound(\(parts.joined(separator: "+")))"
        case .partial(let coverage, _): return String(format: "partial(%.0f%%)", coverage * 100)
        case .numeric: return "numeric"
        case .unknown: return "unknown"
        case .notChecked: return "skipped"
        }
    }
}
