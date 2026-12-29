import Foundation

nonisolated enum Delimiter: String, Sendable, Hashable, Codable {
    case space
    case returnKey
    case tab

    var keyCode: UInt16 {
        switch self {
        case .space: return 49
        case .returnKey: return 36
        case .tab: return 48
        }
    }

    var insertedText: String? {
        self == .space ? " " : nil
    }

    /// Return often submits or executes the current input with no safe undo window, so auto-fix stays off for it.
    var triggersAutoFix: Bool {
        switch self {
        case .space, .tab: return true
        case .returnKey: return false
        }
    }

    /// Only Space keeps the cursor immediately adjacent inside the same field; Return/Tab may submit or move focus.
    var allowsBackspaceRevert: Bool {
        self == .space
    }
}

nonisolated struct TypedKey: Sendable, Hashable {
    var stroke: KeyStroke
    var produced: Unicode.Scalar?

    init(stroke: KeyStroke, produced: Unicode.Scalar? = nil) {
        self.stroke = stroke
        self.produced = produced
    }

    static func typing(_ text: String, on layoutID: LayoutID) -> [TypedKey] {
        let layout = KeyboardLayout.named(layoutID)
        return (layout.strokes(typing: text) ?? []).map { stroke in
            TypedKey(stroke: stroke, produced: layout.scalar(for: stroke))
        }
    }
}

nonisolated enum SessionInput: Sendable, Hashable {
    case key(TypedKey)
    case backspace
    case delimiter(Delimiter)
    case hotkey
    case caretMoved
}

nonisolated struct InputContext: Sendable, Hashable {
    var automation: Automation
    var secureInput: Bool
    var activeLayout: LayoutID?

    func with(activeLayout: LayoutID?) -> InputContext {
        var copy = self
        copy.activeLayout = activeLayout
        return copy
    }
}

nonisolated enum OutputStep: Sendable, Hashable {
    case deleteBackward(Int)
    case insertText(String)
    case pressDelimiter(Delimiter)
}

nonisolated enum FixOrigin: String, Sendable, Hashable, Codable {
    case auto
    case manual
}

nonisolated enum FixKind: String, Sendable, Hashable, Codable {
    case layoutSwitch
    case typoCorrection
}

nonisolated enum IgnoreListChange: String, Sendable, Hashable, Codable {
    case none
    case learned
    case unlearned
}

nonisolated struct FixSummary: Sendable, Hashable, Codable, Identifiable {
    let id: UUID
    let timestamp: Date
    let original: String
    let replacement: String
    let sourceLayout: LayoutID
    let targetLayout: LayoutID
    let origin: FixOrigin
    let kind: FixKind
    var reverted: Bool
    var ignoreChange: IgnoreListChange
    let appName: String?
    let explanation: [String]

    init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        original: String,
        replacement: String,
        sourceLayout: LayoutID,
        targetLayout: LayoutID,
        origin: FixOrigin,
        kind: FixKind = .layoutSwitch,
        reverted: Bool = false,
        ignoreChange: IgnoreListChange = .none,
        appName: String? = nil,
        explanation: [String] = []
    ) {
        self.id = id
        self.timestamp = timestamp
        self.original = original
        self.replacement = replacement
        self.sourceLayout = sourceLayout
        self.targetLayout = targetLayout
        self.origin = origin
        self.kind = kind
        self.reverted = reverted
        self.ignoreChange = ignoreChange
        self.appName = appName
        self.explanation = explanation
    }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(UUID.self, forKey: .id)
        self.timestamp = try c.decode(Date.self, forKey: .timestamp)
        self.original = try c.decode(String.self, forKey: .original)
        self.replacement = try c.decode(String.self, forKey: .replacement)
        self.sourceLayout = try c.decode(LayoutID.self, forKey: .sourceLayout)
        self.targetLayout = try c.decode(LayoutID.self, forKey: .targetLayout)
        self.origin = try c.decode(FixOrigin.self, forKey: .origin)
        self.kind = try c.decodeIfPresent(FixKind.self, forKey: .kind) ?? .layoutSwitch
        self.reverted = try c.decodeIfPresent(Bool.self, forKey: .reverted) ?? false
        self.ignoreChange = try c.decodeIfPresent(IgnoreListChange.self, forKey: .ignoreChange) ?? .none
        self.appName = try c.decodeIfPresent(String.self, forKey: .appName)
        self.explanation = try c.decodeIfPresent([String].self, forKey: .explanation) ?? []
    }
}

nonisolated enum SuspendReason: Sendable, Hashable {
    case secureInput
    case appExcluded
    case unsupportedLayout
}

nonisolated enum EngineReport: Sendable, Hashable {
    case autoFixed(FixSummary)
    case manualConverted(FixSummary)
    case reverted(FixSummary)
    case suspended(SuspendReason)
}

nonisolated enum SessionSideEffect: Sendable, Hashable {
    case selectInputSource(LayoutID)
    case learnIgnore(String)
    case unlearnIgnore(String)
    case convertSelection
    case report(EngineReport)
}

nonisolated enum Disposition: Sendable, Hashable {
    case pass
    case swallow
}

nonisolated struct SessionResponse: Sendable, Hashable {
    var disposition: Disposition
    var output: [OutputStep]
    var sideEffects: [SessionSideEffect]

    static let pass = SessionResponse(disposition: .pass, output: [], sideEffects: [])
}

nonisolated enum ToggleSource: Sendable, Hashable {
    case typed(TypedWord)
    case text(String, layout: LayoutID)

    var layout: LayoutID {
        switch self {
        case .typed(let word): return word.layout
        case .text(_, let layout): return layout
        }
    }

    func rendered() -> String {
        switch self {
        case .typed(let word): return KeyboardLayout.named(word.layout).render(word.strokes)
        case .text(let text, _): return text
        }
    }
}

nonisolated struct FixRecord: Sendable, Hashable {
    var original: ToggleSource
    var replacementText: String
    var replacementLayout: LayoutID
    var delimiter: Delimiter?
    var origin: FixOrigin
    var kind: FixKind = .layoutSwitch
    var pendingUnlearn: String? = nil
}

nonisolated enum SessionState: Sendable, Hashable {
    case idle
    case composing(TypedWord, autoFixSuppressed: Bool, learnedIgnore: String? = nil)
    case committed(TypedWord, Delimiter, learnedIgnore: String? = nil)
    case fixed(FixRecord)
    case overflowing
    case suspended(SuspendReason)
}

nonisolated struct TypingSession: Sendable {
    private static let maxWordScalars = 64

    private(set) var state: SessionState = .idle
    var settings: KlipSettings
    let detector: LayoutDetector
    let typoCorrector: TypoCorrector

    init(
        detector: LayoutDetector,
        typoCorrector: TypoCorrector? = nil,
        settings: KlipSettings = .default
    ) {
        self.detector = detector
        self.typoCorrector = typoCorrector ?? TypoCorrector(lexicon: detector.lexicon, segmenter: detector.segmenter)
        self.settings = settings
    }

    mutating func handle(_ input: SessionInput, in context: InputContext) -> SessionResponse {
        if let suspendReason = suspensionReason(for: context) {
            let changed = state != .suspended(suspendReason)
            state = .suspended(suspendReason)
            let effects: [SessionSideEffect] = changed ? [.report(.suspended(suspendReason))] : []
            return SessionResponse(disposition: .pass, output: [], sideEffects: effects)
        }

        if case .suspended = state {
            state = .idle
        }

        switch input {
        case .caretMoved:
            state = .idle
            return .pass

        case .key(let typedKey):
            return handleKey(typedKey, in: context)

        case .backspace:
            return handleBackspace()

        case .delimiter(let delimiter):
            return handleDelimiter(delimiter, in: context)

        case .hotkey:
            return handleHotkey(in: context)
        }
    }

    private func suspensionReason(for context: InputContext) -> SuspendReason? {
        if context.secureInput {
            return .secureInput
        }
        if context.automation == .off {
            return .appExcluded
        }
        if context.activeLayout == nil {
            return .unsupportedLayout
        }
        return nil
    }

    private mutating func handleKey(_ typedKey: TypedKey, in context: InputContext) -> SessionResponse {
        guard let activeLayout = context.activeLayout else {
            state = .idle
            return .pass
        }

        let word: TypedWord
        let suppressed: Bool

        switch state {
        case .overflowing:
            return .pass

        case .composing(var existing, let wasSuppressed, _):
            if existing.strokes.count >= Self.maxWordScalars {
                state = .overflowing
                return .pass
            }
            if existing.layout != activeLayout {
                word = TypedWord(strokes: [typedKey.stroke], layout: activeLayout, integrity: .exact)
                suppressed = false
            } else {
                existing.strokes.append(typedKey.stroke)
                word = existing
                suppressed = wasSuppressed
            }

        case .idle, .committed, .fixed, .suspended:
            word = TypedWord(strokes: [typedKey.stroke], layout: activeLayout, integrity: .exact)
            suppressed = false
        }

        if context.automation == .auto,
           settings.instantAutoFix,
           !suppressed,
           word.integrity == .exact,
           word.strokes.count >= 2 {
            let verdict = detector.evaluateMidWord(
                word,
                pair: settings.layoutPair,
                ignore: settings.ignoreList,
                customDictionary: settings.customDictionary
            )
            if case .fix(let confidence) = verdict.decision,
               confidence >= settings.autoFixThreshold {
                let originalText = verdict.asTyped.text
                let replacementText = verdict.candidate.text
                let targetLayout = verdict.candidate.layout
                // Triggering key is swallowed below, so only the preceding strokes are on screen.
                let deleteCount = word.strokes.count - 1

                let output: [OutputStep] = [
                    .deleteBackward(deleteCount),
                    .insertText(replacementText),
                ]

                var sideEffects: [SessionSideEffect] = []
                if settings.switchInputSourceAfterFix {
                    sideEffects.append(.selectInputSource(targetLayout))
                }
                let summary = FixSummary(
                    original: originalText,
                    replacement: replacementText,
                    sourceLayout: word.layout,
                    targetLayout: targetLayout,
                    origin: .auto,
                    explanation: verdict.explanation
                )
                sideEffects.append(.report(.autoFixed(summary)))

                let record = FixRecord(
                    original: .typed(word),
                    replacementText: replacementText,
                    replacementLayout: targetLayout,
                    delimiter: nil,
                    origin: .auto
                )
                state = .fixed(record)
                return SessionResponse(disposition: .swallow, output: output, sideEffects: sideEffects)
            }
        }

        state = .composing(word, autoFixSuppressed: suppressed, learnedIgnore: nil)
        return .pass
    }

    /// Records a selection or caret-based replacement from MainActor so pressing the hotkey again immediately toggles it back.
    mutating func seedPastedConversion(
        original: String,
        replacement: String,
        sourceLayout: LayoutID,
        targetLayout: LayoutID,
        pendingUnlearn: String? = nil
    ) {
        let record = FixRecord(
            original: .text(original, layout: sourceLayout),
            replacementText: replacement,
            replacementLayout: targetLayout,
            delimiter: nil,
            origin: .manual,
            pendingUnlearn: pendingUnlearn
        )
        state = .fixed(record)
    }

    private mutating func handleBackspace() -> SessionResponse {
        switch state {
        case .composing(var word, let suppressed, _):
            guard let popped = word.strokes.popLast() else {
                state = .idle
                return .pass
            }
            if word.strokes.isEmpty {
                state = .idle
                return .pass
            }
            // Some macOS/third-party apps delete an entire Thai grapheme cluster on one Backspace instead of one scalar.
            if word.layout.script == .thai,
               let scalar = KeyboardLayout.named(word.layout).scalar(for: popped),
               ThaiOrthography.isCombiningMark(scalar) || scalar.value == 0x0E33 {
                word.integrity = .uncertain
            }
            state = .composing(word, autoFixSuppressed: suppressed, learnedIgnore: nil)
            return .pass

        case .committed(let word, let delimiter, _):
            if delimiter == .space {
                state = .composing(word, autoFixSuppressed: false, learnedIgnore: nil)
            } else {
                state = .idle
            }
            return .pass

        case .fixed(let record):
            // Revert-and-learn fires only immediately after an automatic fix, not after manual Shift+Backspace toggles.
            guard settings.revertOnBackspace, record.origin == .auto else {
                state = .idle
                return .pass
            }
            return performRevert(record, keepDelimiter: false)

        case .idle, .overflowing, .suspended:
            return .pass
        }
    }

    private mutating func handleDelimiter(_ delimiter: Delimiter, in context: InputContext) -> SessionResponse {
        switch state {
        case .composing(let word, let suppressed, let learnedIgnore):
            guard delimiter.triggersAutoFix,
                  context.automation == .auto,
                  !suppressed,
                  word.integrity == .exact else {
                state = delimiter == .space ? .committed(word, delimiter, learnedIgnore: learnedIgnore) : .idle
                return .pass
            }

            let verdict = detector.evaluate(
                word,
                pair: settings.layoutPair,
                ignore: settings.ignoreList,
                customDictionary: settings.customDictionary
            )
            if case .fix(let confidence) = verdict.decision,
               confidence >= settings.autoFixThreshold {
                return performDelimiterAutoFix(
                    word: word,
                    delimiter: delimiter,
                    originalText: verdict.asTyped.text,
                    replacementText: verdict.candidate.text,
                    targetLayout: verdict.candidate.layout,
                    kind: .layoutSwitch,
                    explanation: verdict.explanation
                )
            }

            if settings.typoAutoFixEnabled, word.strokes.count >= 3 {
                let typoVerdict = typoCorrector.evaluate(
                    word,
                    ignore: settings.ignoreList,
                    customDictionary: settings.customDictionary
                )
                if case .fix(let confidence) = typoVerdict.decision,
                   confidence >= settings.autoFixThreshold,
                   let replacementText = typoVerdict.candidate {
                    return performDelimiterAutoFix(
                        word: word,
                        delimiter: delimiter,
                        originalText: typoVerdict.original,
                        replacementText: replacementText,
                        targetLayout: word.layout,
                        kind: .typoCorrection,
                        explanation: typoVerdict.explanation
                    )
                }
            }

            state = delimiter == .space ? .committed(word, delimiter, learnedIgnore: learnedIgnore) : .idle
            return .pass

        case .fixed(var record) where delimiter == .space && record.delimiter == nil:
            // Keep the toggle window open when the user types Space immediately after an instant mid-word fix.
            record.delimiter = .space
            state = .fixed(record)
            return .pass

        case .idle, .committed, .fixed, .overflowing, .suspended:
            state = .idle
            return .pass
        }
    }

    private mutating func performDelimiterAutoFix(
        word: TypedWord,
        delimiter: Delimiter,
        originalText: String,
        replacementText: String,
        targetLayout: LayoutID,
        kind: FixKind,
        explanation: [String]
    ) -> SessionResponse {
        let deleteCount = word.strokes.count

        var output: [OutputStep] = [.deleteBackward(deleteCount)]
        if let insertedDelimiter = delimiter.insertedText {
            output.append(.insertText(replacementText + insertedDelimiter))
        } else {
            output.append(.insertText(replacementText))
            output.append(.pressDelimiter(delimiter))
        }

        var sideEffects: [SessionSideEffect] = []
        if kind == .layoutSwitch && settings.switchInputSourceAfterFix {
            sideEffects.append(.selectInputSource(targetLayout))
        }

        let summary = FixSummary(
            original: originalText,
            replacement: replacementText,
            sourceLayout: word.layout,
            targetLayout: targetLayout,
            origin: .auto,
            kind: kind,
            explanation: explanation
        )
        sideEffects.append(.report(.autoFixed(summary)))

        if delimiter.allowsBackspaceRevert {
            let record = FixRecord(
                original: .typed(word),
                replacementText: replacementText,
                replacementLayout: targetLayout,
                delimiter: delimiter,
                origin: .auto,
                kind: kind
            )
            state = .fixed(record)
        } else {
            state = .idle
        }

        return SessionResponse(disposition: .swallow, output: output, sideEffects: sideEffects)
    }

    private mutating func handleHotkey(in context: InputContext) -> SessionResponse {
        switch state {
        case .fixed(let record):
            return performRevert(record, keepDelimiter: true)

        case .composing(let word, _, let learnedIgnore):
            return performManualWordFix(word, delimiter: nil, learnedIgnore: learnedIgnore)

        case .committed(let word, let delimiter, let learnedIgnore) where delimiter == .space:
            return performManualWordFix(word, delimiter: delimiter, learnedIgnore: learnedIgnore)

        case .idle, .committed, .overflowing, .suspended:
            state = .idle
            return SessionResponse(disposition: .swallow, output: [], sideEffects: [.convertSelection])
        }
    }

    private mutating func performManualWordFix(
        _ word: TypedWord,
        delimiter: Delimiter?,
        learnedIgnore: String?
    ) -> SessionResponse {
        let converter = TextConverter(pair: settings.layoutPair)
        let originalText = converter.render(word.strokes, on: word.layout)
        let targetLayout = settings.layoutPair.other(than: word.layout)
        let replacementText = converter.render(word.strokes, on: targetLayout)

        let delimiterCount = (delimiter == .space) ? 1 : 0
        let output: [OutputStep] = [
            .deleteBackward(word.strokes.count + delimiterCount),
            .insertText(replacementText + (delimiter?.insertedText ?? "")),
        ]

        var sideEffects: [SessionSideEffect] = []
        if settings.switchInputSourceAfterFix {
            sideEffects.append(.selectInputSource(targetLayout))
        }
        var ignoreChange: IgnoreListChange = .none
        if let learnedIgnore {
            settings.ignoreList.remove(learnedIgnore)
            sideEffects.append(.unlearnIgnore(learnedIgnore))
            ignoreChange = .unlearned
        }
        let summary = FixSummary(
            original: originalText,
            replacement: replacementText,
            sourceLayout: word.layout,
            targetLayout: targetLayout,
            origin: .manual,
            ignoreChange: ignoreChange,
            explanation: ["Manual conversion of typed word '\(originalText)' -> '\(replacementText)'"]
        )
        sideEffects.append(.report(.manualConverted(summary)))

        let record = FixRecord(
            original: .typed(word),
            replacementText: replacementText,
            replacementLayout: targetLayout,
            delimiter: delimiter,
            origin: .manual
        )
        state = .fixed(record)

        return SessionResponse(disposition: .swallow, output: output, sideEffects: sideEffects)
    }

    private mutating func performRevert(_ record: FixRecord, keepDelimiter: Bool) -> SessionResponse {
        let originalText = record.original.rendered()
        let originalLayout = record.original.layout
        let delimiterScalarCount = record.delimiter?.insertedText?.unicodeScalars.count ?? 0
        let deleteCount = record.replacementText.unicodeScalars.count + delimiterScalarCount
        let delimiterSuffix = keepDelimiter ? (record.delimiter?.insertedText ?? "") : ""

        let output: [OutputStep] = [
            .deleteBackward(deleteCount),
            .insertText(originalText + delimiterSuffix),
        ]

        var sideEffects: [SessionSideEffect] = []
        if record.kind == .layoutSwitch && settings.switchInputSourceAfterFix {
            sideEffects.append(.selectInputSource(originalLayout))
        }
        var ignoreChange: IgnoreListChange = .none
        var newlyLearnedWord: String? = nil
        if record.origin == .auto {
            if settings.ignoreList.add(originalText, learned: true) {
                sideEffects.append(.learnIgnore(originalText))
                ignoreChange = .learned
                newlyLearnedWord = originalText
            }
        } else if let pendingUnlearn = record.pendingUnlearn {
            settings.ignoreList.remove(pendingUnlearn)
            sideEffects.append(.unlearnIgnore(pendingUnlearn))
            ignoreChange = .unlearned
        }
        let summary = FixSummary(
            original: record.replacementText,
            replacement: originalText,
            sourceLayout: record.replacementLayout,
            targetLayout: originalLayout,
            origin: record.origin,
            kind: record.kind,
            reverted: true,
            ignoreChange: ignoreChange,
            explanation: ["Reverted '\(record.replacementText)' back to '\(originalText)'"]
        )
        sideEffects.append(.report(.reverted(summary)))

        switch record.original {
        case .typed(let word):
            if keepDelimiter && record.delimiter == .space {
                state = .committed(word, .space, learnedIgnore: newlyLearnedWord)
            } else {
                state = .composing(word, autoFixSuppressed: true, learnedIgnore: newlyLearnedWord)
            }
        case .text:
            state = .fixed(FixRecord(
                original: .text(record.replacementText, layout: record.replacementLayout),
                replacementText: originalText,
                replacementLayout: originalLayout,
                delimiter: keepDelimiter ? record.delimiter : nil,
                origin: .manual,
                pendingUnlearn: newlyLearnedWord
            ))
        }

        return SessionResponse(disposition: .swallow, output: output, sideEffects: sideEffects)
    }
}
