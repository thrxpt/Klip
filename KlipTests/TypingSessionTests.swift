import Foundation
import Testing
@testable import Klip

struct TypingSessionTests {

    private var testDetector: LayoutDetector {
        let lex = SetLexicon(
            thai: ["สวัสดี", "ครับ", "ไป", "กด"],
            latin: ["correct", "hello", "world", "me", "ok"]
        )
        return LayoutDetector(lexicon: lex, segmenter: WhitespaceSegmenter())
    }

    private func enContext(automation: Automation = .auto, secure: Bool = false) -> InputContext {
        InputContext(automation: automation, secureInput: secure, activeLayout: .latinQWERTY)
    }

    @Test func defaultsAreInstantMidWordAndShiftBackspace() {
        #expect(KlipSettings.default.instantAutoFix == true)
        #expect(KlipSettings.default.showConversionPopup == true)
        #expect(KlipSettings.default.convertHotkey == .shiftBackspace)
    }

    @Test func plainBackspacePassesAfterInstantFixWhenRevertOnBackspaceDisabled() {
        var settings = KlipSettings.default
        settings.revertOnBackspace = false
        var session = TypingSession(detector: testDetector, settings: settings)
        let ctx = enContext()

        let keys = TypedKey.typing("l;ylfu", on: .latinQWERTY)
        for key in keys.dropLast() {
            #expect(session.handle(.key(key), in: ctx).disposition == .pass)
        }
        let triggerResp = session.handle(.key(keys.last!), in: ctx)
        #expect(triggerResp.disposition == .swallow)

        let backspaceResp = session.handle(.backspace, in: ctx.with(activeLayout: .thaiKedmanee))
        #expect(backspaceResp.disposition == .pass)
        #expect(!session.settings.ignoreList.contains("l;ylfu"))
    }

    @Test func learnedTokensPreserveEdgePunctuation() {
        var directIgnore = IgnoreList()
        directIgnore.add("8iy[", learned: true)
        #expect(directIgnore.contains("8iy["))
        #expect(!directIgnore.contains("8iy"))

        var settings = KlipSettings.default
        settings.instantAutoFix = false
        var session = TypingSession(detector: testDetector, settings: settings)
        let ctx = enContext()

        for key in TypedKey.typing("8iy[", on: .latinQWERTY) {
            #expect(session.handle(.key(key), in: ctx).disposition == .pass)
        }
        let spaceResp = session.handle(.delimiter(.space), in: ctx)
        #expect(spaceResp.disposition == .swallow)
        #expect(spaceResp.output == [.deleteBackward(4), .insertText("ครับ ")])

        let revertResp = session.handle(.backspace, in: ctx.with(activeLayout: .thaiKedmanee))
        #expect(revertResp.disposition == .swallow)
        #expect(revertResp.output == [.deleteBackward(5), .insertText("8iy[")])
        #expect(revertResp.sideEffects.contains(.learnIgnore("8iy[")))
        #expect(session.settings.ignoreList.contains("8iy["))

        for key in TypedKey.typing("8iy[", on: .latinQWERTY) {
            #expect(session.handle(.key(key), in: ctx).disposition == .pass)
        }
        let secondSpaceResp = session.handle(.delimiter(.space), in: ctx)
        #expect(secondSpaceResp.disposition == .pass)
    }

    @Test func instantMidWordAutoFixSupportsFourConsecutiveShiftBackspaceToggles() {
        var session = TypingSession(detector: testDetector, settings: .default)
        let ctx = enContext()

        let keys = TypedKey.typing("l;ylfu", on: .latinQWERTY)
        for key in keys.dropLast() {
            let resp = session.handle(.key(key), in: ctx)
            #expect(resp.disposition == .pass)
        }

        let triggerResp = session.handle(.key(keys.last!), in: ctx)
        #expect(triggerResp.disposition == .swallow)
        #expect(triggerResp.output == [.deleteBackward(5), .insertText("สวัสดี")])
        #expect(triggerResp.sideEffects.contains(.selectInputSource(.thaiKedmanee)))

        var plainBackspaceSession = session
        let plainBackspace = plainBackspaceSession.handle(.backspace, in: ctx.with(activeLayout: .thaiKedmanee))
        #expect(plainBackspace.disposition == .swallow)
        #expect(plainBackspace.output == [.deleteBackward(6), .insertText("l;ylfu")])
        #expect(plainBackspace.sideEffects.contains(.selectInputSource(.latinQWERTY)))
        #expect(plainBackspace.sideEffects.contains(.learnIgnore("l;ylfu")))
        #expect(plainBackspaceSession.settings.ignoreList.contains("l;ylfu"))

        for key in TypedKey.typing("l;ylfu", on: .latinQWERTY) {
            let retypeResp = plainBackspaceSession.handle(.key(key), in: ctx)
            #expect(retypeResp.disposition == .pass)
        }
        let ignoredDelim = plainBackspaceSession.handle(.delimiter(.space), in: ctx)
        #expect(ignoredDelim.disposition == .pass)

        let toggle1 = session.handle(.hotkey, in: ctx.with(activeLayout: .thaiKedmanee))
        #expect(toggle1.disposition == .swallow)
        #expect(toggle1.output == [.deleteBackward(6), .insertText("l;ylfu")])
        #expect(toggle1.sideEffects.contains(.selectInputSource(.latinQWERTY)))
        #expect(toggle1.sideEffects.contains(.learnIgnore("l;ylfu")))

        let toggle2 = session.handle(.hotkey, in: ctx)
        #expect(toggle2.disposition == .swallow)
        #expect(toggle2.output == [.deleteBackward(6), .insertText("สวัสดี")])
        #expect(toggle2.sideEffects.contains(.selectInputSource(.thaiKedmanee)))

        var manualBackspaceSession = session
        let manualBackspace = manualBackspaceSession.handle(.backspace, in: ctx.with(activeLayout: .thaiKedmanee))
        #expect(manualBackspace.disposition == .pass)

        let toggle3 = session.handle(.hotkey, in: ctx.with(activeLayout: .thaiKedmanee))
        #expect(toggle3.disposition == .swallow)
        #expect(toggle3.output == [.deleteBackward(6), .insertText("l;ylfu")])
        #expect(toggle3.sideEffects.contains(.selectInputSource(.latinQWERTY)))
        #expect(!toggle3.sideEffects.contains(.learnIgnore("l;ylfu")))

        let toggle4 = session.handle(.hotkey, in: ctx)
        #expect(toggle4.disposition == .swallow)
        #expect(toggle4.output == [.deleteBackward(6), .insertText("สวัสดี")])
        #expect(toggle4.sideEffects.contains(.selectInputSource(.thaiKedmanee)))
    }

    @Test func instantMidWordFollowedBySpacePreservesRepeatedShiftBackspaceToggle() {
        var session = TypingSession(detector: testDetector, settings: .default)
        let ctx = enContext()

        for key in TypedKey.typing("l;ylfu", on: .latinQWERTY) {
            _ = session.handle(.key(key), in: ctx)
        }
        let spacePass = session.handle(.delimiter(.space), in: ctx.with(activeLayout: .thaiKedmanee))
        #expect(spacePass.disposition == .pass)

        let toggle1 = session.handle(.hotkey, in: ctx.with(activeLayout: .thaiKedmanee))
        #expect(toggle1.disposition == .swallow)
        #expect(toggle1.output == [.deleteBackward(7), .insertText("l;ylfu ")])
        #expect(toggle1.sideEffects.contains(.selectInputSource(.latinQWERTY)))

        let toggle2 = session.handle(.hotkey, in: ctx)
        #expect(toggle2.disposition == .swallow)
        #expect(toggle2.output == [.deleteBackward(7), .insertText("สวัสดี ")])
        #expect(toggle2.sideEffects.contains(.selectInputSource(.thaiKedmanee)))

        let toggle3 = session.handle(.hotkey, in: ctx.with(activeLayout: .thaiKedmanee))
        #expect(toggle3.disposition == .swallow)
        #expect(toggle3.output == [.deleteBackward(7), .insertText("l;ylfu ")])
    }

    @Test func seededSelectionConversionTogglesBackAndForthThreeTimes() {
        var session = TypingSession(detector: testDetector, settings: .default)
        let ctx = enContext()

        session.seedPastedConversion(
            original: "l;ylfu 8iy[",
            replacement: "สวัสดี ครับ",
            sourceLayout: .latinQWERTY,
            targetLayout: .thaiKedmanee
        )

        let toggle1 = session.handle(.hotkey, in: ctx.with(activeLayout: .thaiKedmanee))
        #expect(toggle1.disposition == .swallow)
        #expect(toggle1.output == [.deleteBackward(11), .insertText("l;ylfu 8iy[")])
        #expect(toggle1.sideEffects.contains(.selectInputSource(.latinQWERTY)))

        let toggle2 = session.handle(.hotkey, in: ctx)
        #expect(toggle2.disposition == .swallow)
        #expect(toggle2.output == [.deleteBackward(11), .insertText("สวัสดี ครับ")])
        #expect(toggle2.sideEffects.contains(.selectInputSource(.thaiKedmanee)))

        let toggle3 = session.handle(.hotkey, in: ctx.with(activeLayout: .thaiKedmanee))
        #expect(toggle3.disposition == .swallow)
        #expect(toggle3.output == [.deleteBackward(11), .insertText("l;ylfu 8iy[")])
        #expect(toggle3.sideEffects.contains(.selectInputSource(.latinQWERTY)))
    }

    @Test func instantMidWordThaiToEnglishConvertsBeforeSpace() {
        var session = TypingSession(detector: testDetector, settings: .default)
        let thaiCtx = InputContext(automation: .auto, secureInput: false, activeLayout: .thaiKedmanee)

        let keys = TypedKey.typing("แนพพำแะ", on: .thaiKedmanee)
        for key in keys.dropLast() {
            #expect(session.handle(.key(key), in: thaiCtx).disposition == .pass)
        }
        let triggerResp = session.handle(.key(keys.last!), in: thaiCtx)
        #expect(triggerResp.disposition == .swallow)
        #expect(triggerResp.output == [.deleteBackward(6), .insertText("correct")])
        #expect(triggerResp.sideEffects.contains(.selectInputSource(.latinQWERTY)))
    }

    @Test func spaceAutoFixAndBackspaceRevertLearnsIgnore() {
        var settings = KlipSettings.default
        settings.instantAutoFix = false
        var session = TypingSession(detector: testDetector, settings: settings)
        let ctx = enContext()

        for key in TypedKey.typing("l;ylfu", on: .latinQWERTY) {
            let r = session.handle(.key(key), in: ctx)
            #expect(r.disposition == .pass)
        }

        let spaceResp = session.handle(.delimiter(.space), in: ctx)
        #expect(spaceResp.disposition == .swallow)
        #expect(spaceResp.output == [.deleteBackward(6), .insertText("สวัสดี ")])
        #expect(spaceResp.sideEffects.contains(.selectInputSource(.thaiKedmanee)))
        if case .fixed(let record) = session.state {
            #expect(record.replacementText == "สวัสดี")
        } else {
            Issue.record("Expected .fixed state after Space auto-fix")
        }

        // Pressing Backspace immediately after reverts, switches layout back, and learns ignore.
        let revertResp = session.handle(.backspace, in: ctx.with(activeLayout: .thaiKedmanee))
        #expect(revertResp.disposition == .swallow)
        #expect(revertResp.output == [.deleteBackward(7), .insertText("l;ylfu")])
        #expect(revertResp.sideEffects.contains(.selectInputSource(.latinQWERTY)))
        #expect(revertResp.sideEffects.contains(.learnIgnore("l;ylfu")))

        // Re-pressing Space does not re-fix because autoFixSuppressed is true.
        let secondSpace = session.handle(.delimiter(.space), in: ctx)
        #expect(secondSpace.disposition == .pass)
    }

    @Test func tabAutoFixResetsToIdleSoBackspaceDoesNotCorrupt() {
        var settings = KlipSettings.default
        settings.instantAutoFix = false
        var session = TypingSession(detector: testDetector, settings: settings)
        let ctx = enContext()

        for key in TypedKey.typing("l;ylfu", on: .latinQWERTY) {
            _ = session.handle(.key(key), in: ctx)
        }

        let resp = session.handle(.delimiter(.tab), in: ctx)
        #expect(resp.disposition == .swallow)
        #expect(resp.output == [.deleteBackward(6), .insertText("สวัสดี"), .pressDelimiter(.tab)])
        #expect(session.state == .idle)

        let afterBackspace = session.handle(.backspace, in: ctx.with(activeLayout: .thaiKedmanee))
        #expect(afterBackspace == .pass)
    }

    @Test func returnKeySkipsLayoutAutoFixAndResetsSession() {
        var settings = KlipSettings.default
        settings.instantAutoFix = false
        var session = TypingSession(detector: testDetector, settings: settings)
        let ctx = enContext()

        for key in TypedKey.typing("l;ylfu", on: .latinQWERTY) {
            #expect(session.handle(.key(key), in: ctx).disposition == .pass)
        }

        let returnResp = session.handle(.delimiter(.returnKey), in: ctx)
        #expect(returnResp == .pass)
        #expect(session.state == .idle)
        #expect(session.handle(.backspace, in: ctx) == .pass)
        #expect(!session.settings.ignoreList.contains("l;ylfu"))

        for key in TypedKey.typing("l;ylfu", on: .latinQWERTY) {
            #expect(session.handle(.key(key), in: ctx).disposition == .pass)
        }
        let nextSpace = session.handle(.delimiter(.space), in: ctx)
        #expect(nextSpace.disposition == .swallow)
        #expect(nextSpace.output == [.deleteBackward(6), .insertText("สวัสดี ")])

        let dogDetector = LayoutDetector(
            lexicon: SetLexicon(thai: ["สวัสดี"], latin: ["dog"]),
            segmenter: WhitespaceSegmenter()
        )
        var instantSession = TypingSession(detector: dogDetector, settings: .default)
        let thCtx = InputContext(automation: .auto, secureInput: false, activeLayout: .thaiKedmanee)

        for key in TypedKey.typing("กนเ", on: .thaiKedmanee) {
            #expect(instantSession.handle(.key(key), in: thCtx).disposition == .pass)
        }
        let instantReturn = instantSession.handle(.delimiter(.returnKey), in: thCtx)
        #expect(instantReturn == .pass)
        #expect(instantSession.state == .idle)

        for key in TypedKey.typing("กนเ", on: .thaiKedmanee) {
            #expect(instantSession.handle(.key(key), in: thCtx).disposition == .pass)
        }
        let controlSpace = instantSession.handle(.delimiter(.space), in: thCtx)
        #expect(controlSpace.disposition == .swallow)
        #expect(controlSpace.output == [.deleteBackward(3), .insertText("dog ")])
    }

    @Test func returnKeySkipsTypoAutoFixInEnglishAndThai() {
        var session = TypingSession(detector: testDetector, settings: .default)
        let enCtx = enContext()
        let thCtx = InputContext(automation: .auto, secureInput: false, activeLayout: .thaiKedmanee)

        for key in TypedKey.typing("wrold", on: .latinQWERTY) {
            #expect(session.handle(.key(key), in: enCtx).disposition == .pass)
        }
        #expect(session.handle(.delimiter(.returnKey), in: enCtx) == .pass)
        #expect(session.state == .idle)
        #expect(!session.settings.ignoreList.contains("wrold"))

        for key in TypedKey.typing("wrold", on: .latinQWERTY) {
            #expect(session.handle(.key(key), in: enCtx).disposition == .pass)
        }
        let enSpace = session.handle(.delimiter(.space), in: enCtx)
        #expect(enSpace.disposition == .swallow)
        #expect(enSpace.output == [.deleteBackward(5), .insertText("world ")])

        for key in TypedKey.typing("สัวสดี", on: .thaiKedmanee) {
            #expect(session.handle(.key(key), in: thCtx).disposition == .pass)
        }
        #expect(session.handle(.delimiter(.returnKey), in: thCtx) == .pass)
        #expect(session.state == .idle)

        for key in TypedKey.typing("สัวสดี", on: .thaiKedmanee) {
            #expect(session.handle(.key(key), in: thCtx).disposition == .pass)
        }
        let thSpace = session.handle(.delimiter(.space), in: thCtx)
        #expect(thSpace.disposition == .swallow)
        #expect(thSpace.output == [.deleteBackward(6), .insertText("สวัสดี ")])
    }

    @Test func hotkeyTogglesWordOrTriggersSelectionConversion() {
        var session = TypingSession(detector: testDetector, settings: .default)
        let ctx = enContext(automation: .manualOnly)

        // Manual-only app ignores delimiter auto-fix.
        for key in TypedKey.typing("l;ylfu", on: .latinQWERTY) {
            _ = session.handle(.key(key), in: ctx)
        }
        let spaceResp = session.handle(.delimiter(.space), in: ctx)
        #expect(spaceResp.disposition == .pass)

        // Pressing hotkey converts the committed word + space.
        let hotkeyResp = session.handle(.hotkey, in: ctx)
        #expect(hotkeyResp.disposition == .swallow)
        #expect(hotkeyResp.output == [.deleteBackward(7), .insertText("สวัสดี ")])

        // Pressing hotkey again toggles back and keeps space.
        let toggleBack = session.handle(.hotkey, in: ctx.with(activeLayout: .thaiKedmanee))
        #expect(toggleBack.disposition == .swallow)
        #expect(toggleBack.output == [.deleteBackward(7), .insertText("l;ylfu ")])

        // Caret move clears session; hotkey then delegates to AX selection converter.
        _ = session.handle(.caretMoved, in: ctx)
        #expect(session.state == .idle)
        let selectionResp = session.handle(.hotkey, in: ctx)
        #expect(selectionResp.disposition == .swallow)
        #expect(selectionResp.sideEffects == [.convertSelection])
    }

    @Test func thaiCombiningMarkBackspaceMarksWordUncertain() {
        var session = TypingSession(detector: testDetector, settings: .default)
        let thaiCtx = InputContext(automation: .auto, secureInput: false, activeLayout: .thaiKedmanee)

        for key in TypedKey.typing("แนพพำ", on: .thaiKedmanee) {
            _ = session.handle(.key(key), in: thaiCtx)
        }
        // Deleting a combining mark sets .uncertain in case the target app deletes the entire Thai cluster.
        _ = session.handle(.backspace, in: thaiCtx)
        if case .composing(let word, _, _) = session.state {
            #expect(word.integrity == .uncertain)
        } else {
            Issue.record("Expected .composing state")
        }

        for key in TypedKey.typing("พำแะ", on: .thaiKedmanee) {
            _ = session.handle(.key(key), in: thaiCtx)
        }
        let spaceResp = session.handle(.delimiter(.space), in: thaiCtx)
        #expect(spaceResp.disposition == .pass)
    }

    @Test func secureInputAndExcludedAppSuspendSession() {
        var session = TypingSession(detector: testDetector, settings: .default)
        let ctx = enContext()

        for key in TypedKey.typing("l;y", on: .latinQWERTY) {
            _ = session.handle(.key(key), in: ctx)
        }

        let secResp = session.handle(.key(TypedKey(stroke: KeyStroke(.l))), in: enContext(secure: true))
        #expect(secResp.disposition == .pass)
        #expect(session.state == .suspended(.secureInput))
        #expect(secResp.sideEffects == [.report(.suspended(.secureInput))])

        // Recover when secure input ends.
        let recoverResp = session.handle(.key(TypedKey(stroke: KeyStroke(.a))), in: ctx)
        #expect(recoverResp.disposition == .pass)
        if case .composing(let word, _, _) = session.state {
            #expect(word.strokes.count == 1)
        } else {
            Issue.record("Expected recovery to .composing with 1 stroke")
        }

        let offResp = session.handle(.delimiter(.space), in: enContext(automation: .off))
        #expect(offResp.disposition == .pass)
        #expect(session.state == .suspended(.appExcluded))
    }

    @Test func customDictionaryWorksInLiveTypingSessionMidWordAndOnSpace() {
        var settings = KlipSettings.default
        _ = settings.customDictionary.addBulk("klip, งื้อ")

        var session = TypingSession(detector: testDetector, settings: settings)
        let enCtx = enContext()
        let thCtx = InputContext(automation: .auto, secureInput: false, activeLayout: .thaiKedmanee)

        // "าสรย" -> "klip" triggers instant mid-word fix because Thai leading vowel at index 0 violates Thai orthography.
        let klipKeys = TypedKey.typing("าสรย", on: .thaiKedmanee)
        for key in klipKeys.dropLast() {
            #expect(session.handle(.key(key), in: thCtx).disposition == .pass)
        }
        let triggerResp = session.handle(.key(klipKeys.last!), in: thCtx)
        #expect(triggerResp.disposition == .swallow)
        #expect(triggerResp.output == [.deleteBackward(3), .insertText("klip")])
        #expect(triggerResp.sideEffects.contains(.selectInputSource(.latinQWERTY)))

        // Reverting immediately teaches ignoreList, which wins over the custom dictionary.
        let revertResp = session.handle(.backspace, in: enCtx)
        #expect(revertResp.disposition == .swallow)
        #expect(revertResp.output == [.deleteBackward(4), .insertText("าสรย")])
        #expect(revertResp.sideEffects.contains(.learnIgnore("าสรย")))
        #expect(session.settings.ignoreList.contains("าสรย"))

        for key in TypedKey.typing("าสรย", on: .thaiKedmanee) {
            #expect(session.handle(.key(key), in: thCtx).disposition == .pass)
        }
        #expect(session.handle(.delimiter(.space), in: thCtx).disposition == .pass)

        // "'nhv" -> "งื้อ" fixes on Space delimiter cleanly in a live session.
        var spaceSession = TypingSession(detector: testDetector, settings: settings)
        for key in TypedKey.typing("'nhv", on: .latinQWERTY) {
            #expect(spaceSession.handle(.key(key), in: enCtx).disposition == .pass)
        }
        let spaceResp = spaceSession.handle(.delimiter(.space), in: enCtx)
        #expect(spaceResp.disposition == .swallow)
        #expect(spaceResp.output == [.deleteBackward(4), .insertText("งื้อ ")])
        #expect(spaceResp.sideEffects.contains(.selectInputSource(.thaiKedmanee)))

        // Removing "klip" from customDictionary disables future conversion of "าสรย".
        spaceSession.settings.customDictionary.remove("klip")
        for key in TypedKey.typing("าสรย", on: .thaiKedmanee) {
            #expect(spaceSession.handle(.key(key), in: thCtx).disposition == .pass)
        }
        #expect(spaceSession.handle(.delimiter(.space), in: thCtx).disposition == .pass)
    }

    @Test func longTokenOverMaxScalarsStaysSuppressedUntilDelimiter() {
        var session = TypingSession(detector: testDetector, settings: .default)
        let enCtx = enContext()
        let longURL = "https://example.com/" + String(repeating: "a", count: 46) + "l;ylfu"
        #expect(longURL.unicodeScalars.count > 64)

        for key in TypedKey.typing(longURL, on: .latinQWERTY) {
            let resp = session.handle(.key(key), in: enCtx)
            #expect(resp.disposition == .pass)
        }
        let spaceResp = session.handle(.delimiter(.space), in: enCtx)
        #expect(spaceResp.disposition == .pass)

        // Subsequent normal word after the delimiter still auto-fixes.
        var didFixNextWord = false
        for key in TypedKey.typing("l;ylfu", on: .latinQWERTY) {
            let resp = session.handle(.key(key), in: enCtx)
            if resp.disposition == .swallow {
                didFixNextWord = true
            }
        }
        #expect(didFixNextWord)
    }

    @Test func midWordLayoutSwitchStartsNewWordWithoutDroppingFirstKey() {
        var session = TypingSession(detector: testDetector, settings: .default)
        let enCtx = enContext()
        let thCtx = InputContext(automation: .auto, secureInput: false, activeLayout: .thaiKedmanee)

        for key in TypedKey.typing("ab", on: .latinQWERTY) {
            #expect(session.handle(.key(key), in: enCtx).disposition == .pass)
        }

        // Switch to Thai mid-word and type "แนพพำแะ" ("correct") without a delimiter.
        var didFix = false
        for key in TypedKey.typing("แนพพำแะ", on: .thaiKedmanee) {
            let resp = session.handle(.key(key), in: thCtx)
            if resp.disposition == .swallow {
                #expect(resp.output.contains(.insertText("correct")))
                didFix = true
                break
            }
        }
        #expect(didFix)
    }

    @Test func hotkeyRevertThenImmediateToggleBackUnlearnsIgnore() {
        var session = TypingSession(detector: testDetector, settings: .default)
        let ctx = enContext()

        for key in TypedKey.typing("l;ylfu", on: .latinQWERTY) {
            _ = session.handle(.key(key), in: ctx)
        }

        let revert = session.handle(.hotkey, in: ctx.with(activeLayout: .thaiKedmanee))
        #expect(revert.sideEffects.contains(.learnIgnore("l;ylfu")))
        #expect(session.settings.ignoreList.contains("l;ylfu"))
        if case .report(.reverted(let summary)) = revert.sideEffects.last {
            #expect(summary.ignoreChange == .learned)
        } else {
            Issue.record("Expected .reverted report with .learned")
        }

        let toggleBack = session.handle(.hotkey, in: ctx)
        #expect(toggleBack.disposition == .swallow)
        #expect(toggleBack.output == [.deleteBackward(6), .insertText("สวัสดี")])
        #expect(toggleBack.sideEffects.contains(.unlearnIgnore("l;ylfu")))
        #expect(!session.settings.ignoreList.contains("l;ylfu"))
        if case .report(.manualConverted(let summary)) = toggleBack.sideEffects.last {
            #expect(summary.ignoreChange == .unlearned)
        } else {
            Issue.record("Expected .manualConverted report with .unlearned")
        }

        _ = session.handle(.caretMoved, in: ctx)
        let keys = TypedKey.typing("l;ylfu", on: .latinQWERTY)
        for key in keys.dropLast() {
            #expect(session.handle(.key(key), in: ctx).disposition == .pass)
        }
        let reFix = session.handle(.key(keys.last!), in: ctx)
        #expect(reFix.disposition == .swallow)
        #expect(reFix.output == [.deleteBackward(5), .insertText("สวัสดี")])
    }

    @Test func backspaceRevertThenImmediateHotkeyToggleBackUnlearnsIgnore() {
        var settings = KlipSettings.default
        settings.instantAutoFix = false
        var session = TypingSession(detector: testDetector, settings: settings)
        let ctx = enContext()

        for key in TypedKey.typing("l;ylfu", on: .latinQWERTY) {
            _ = session.handle(.key(key), in: ctx)
        }
        _ = session.handle(.delimiter(.space), in: ctx)

        let revert = session.handle(.backspace, in: ctx.with(activeLayout: .thaiKedmanee))
        #expect(revert.sideEffects.contains(.learnIgnore("l;ylfu")))
        #expect(session.settings.ignoreList.contains("l;ylfu"))

        let toggleBack = session.handle(.hotkey, in: ctx)
        #expect(toggleBack.disposition == .swallow)
        #expect(toggleBack.output == [.deleteBackward(6), .insertText("สวัสดี")])
        #expect(toggleBack.sideEffects.contains(.unlearnIgnore("l;ylfu")))
        #expect(!session.settings.ignoreList.contains("l;ylfu"))
    }

    @Test func editingAfterRevertClearsPendingUnlearn() {
        var session = TypingSession(detector: testDetector, settings: .default)
        let ctx = enContext()

        for key in TypedKey.typing("l;ylfu", on: .latinQWERTY) {
            _ = session.handle(.key(key), in: ctx)
        }
        let revert = session.handle(.backspace, in: ctx.with(activeLayout: .thaiKedmanee))
        #expect(revert.sideEffects.contains(.learnIgnore("l;ylfu")))
        #expect(session.settings.ignoreList.contains("l;ylfu"))

        _ = session.handle(.backspace, in: ctx)
        let manualFix = session.handle(.hotkey, in: ctx)
        #expect(!manualFix.sideEffects.contains(.unlearnIgnore("l;ylfu")))
        #expect(session.settings.ignoreList.contains("l;ylfu"))
    }

    @Test func preExistingIgnoreIsNotReportedAsNewlyLearnedOrUnlearned() {
        var list = IgnoreList()
        #expect(list.add("l;ylfu", learned: false) == true)
        #expect(list.add("l;ylfu", learned: true) == false)
        #expect(list.entries.first?.learned == false)

        var session = TypingSession(detector: testDetector, settings: .default)
        let ctx = enContext()
        for key in TypedKey.typing("l;ylfu", on: .latinQWERTY) {
            _ = session.handle(.key(key), in: ctx)
        }
        _ = session.settings.ignoreList.add("l;ylfu", learned: false)

        let revert = session.handle(.hotkey, in: ctx.with(activeLayout: .thaiKedmanee))
        #expect(!revert.sideEffects.contains(.learnIgnore("l;ylfu")))
        if case .report(.reverted(let summary)) = revert.sideEffects.last {
            #expect(summary.ignoreChange == .none)
        } else {
            Issue.record("Expected .reverted report with .none")
        }

        let toggleBack = session.handle(.hotkey, in: ctx)
        #expect(!toggleBack.sideEffects.contains(.unlearnIgnore("l;ylfu")))
        #expect(session.settings.ignoreList.contains("l;ylfu"))
    }

    @Test func seededConversionWithPendingUnlearnRemovesIgnoreOnToggleBack() {
        var settings = KlipSettings.default
        _ = settings.ignoreList.add("l;ylfu", learned: true)
        var session = TypingSession(detector: testDetector, settings: settings)
        let ctx = enContext()

        session.seedPastedConversion(
            original: "สวัสดี",
            replacement: "l;ylfu",
            sourceLayout: .thaiKedmanee,
            targetLayout: .latinQWERTY,
            pendingUnlearn: "l;ylfu"
        )

        let toggleBack = session.handle(.hotkey, in: ctx)
        #expect(toggleBack.sideEffects.contains(.unlearnIgnore("l;ylfu")))
        #expect(!session.settings.ignoreList.contains("l;ylfu"))
    }

    @Test func typoCorrectionAppliesOnSpaceAndRevertsWithIgnoreOnBackspace() {
        var session = TypingSession(detector: testDetector, settings: .default)
        let ctx = enContext()

        for key in TypedKey.typing("wrold", on: .latinQWERTY) {
            let resp = session.handle(.key(key), in: ctx)
            #expect(resp.disposition == .pass)
        }

        let spaceResp = session.handle(.delimiter(.space), in: ctx)
        #expect(spaceResp.disposition == .swallow)
        #expect(spaceResp.output == [.deleteBackward(5), .insertText("world ")])
        #expect(!spaceResp.sideEffects.contains { if case .selectInputSource = $0 { return true }; return false })
        if case .report(.autoFixed(let summary)) = spaceResp.sideEffects.first {
            #expect(summary.kind == .typoCorrection)
            #expect(summary.original == "wrold")
            #expect(summary.replacement == "world")
        } else {
            Issue.record("Expected .autoFixed report with .typoCorrection")
        }

        let revertResp = session.handle(.backspace, in: ctx)
        #expect(revertResp.disposition == .swallow)
        #expect(revertResp.output == [.deleteBackward(6), .insertText("wrold")])
        #expect(!revertResp.sideEffects.contains { if case .selectInputSource = $0 { return true }; return false })
        #expect(revertResp.sideEffects.contains(.learnIgnore("wrold")))
        #expect(session.settings.ignoreList.contains("wrold"))

        for key in TypedKey.typing("wrold", on: .latinQWERTY) {
            #expect(session.handle(.key(key), in: ctx).disposition == .pass)
        }
        #expect(session.handle(.delimiter(.space), in: ctx).disposition == .pass)
    }

    @Test func typoCorrectionRespectsDisabledSetting() {
        var settings = KlipSettings.default
        settings.typoAutoFixEnabled = false
        var session = TypingSession(detector: testDetector, settings: settings)
        let ctx = enContext()

        for key in TypedKey.typing("wrold", on: .latinQWERTY) {
            #expect(session.handle(.key(key), in: ctx).disposition == .pass)
        }
        #expect(session.handle(.delimiter(.space), in: ctx).disposition == .pass)
    }

    @Test func thaiTypoCorrectionAppliesOnSpaceWithoutSwitchingLayout() {
        var session = TypingSession(detector: testDetector, settings: .default)
        let thCtx = InputContext(automation: .auto, secureInput: false, activeLayout: .thaiKedmanee)

        for key in TypedKey.typing("สัวสดี", on: .thaiKedmanee) {
            #expect(session.handle(.key(key), in: thCtx).disposition == .pass)
        }
        let spaceResp = session.handle(.delimiter(.space), in: thCtx)
        #expect(spaceResp.disposition == .swallow)
        #expect(spaceResp.output == [.deleteBackward(6), .insertText("สวัสดี ")])
        #expect(!spaceResp.sideEffects.contains { if case .selectInputSource = $0 { return true }; return false })
    }

    @Test func wrongLayoutDetectionTakesPrecedenceOverTypoCorrection() {
        var settings = KlipSettings.default
        settings.instantAutoFix = false
        var session = TypingSession(detector: testDetector, settings: settings)
        let ctx = enContext()

        for key in TypedKey.typing("l;ylfu", on: .latinQWERTY) {
            #expect(session.handle(.key(key), in: ctx).disposition == .pass)
        }
        let spaceResp = session.handle(.delimiter(.space), in: ctx)
        #expect(spaceResp.disposition == .swallow)
        #expect(spaceResp.output == [.deleteBackward(6), .insertText("สวัสดี ")])
        #expect(spaceResp.sideEffects.contains(.selectInputSource(.thaiKedmanee)))
    }

    @Test func legacySettingsAndFixSummaryDecodeWithTypoDefaults() throws {
        let settingsJSON = Data(#"{"schemaVersion":3,"autoFixEnabled":true}"#.utf8)
        let decodedSettings = try JSONDecoder().decode(KlipSettings.self, from: settingsJSON)
        #expect(decodedSettings.typoAutoFixEnabled == true)

        let summaryJSON = Data("""
        {"id":"00000000-0000-0000-0000-000000000001","timestamp":0,"original":"l;ylfu","replacement":"สวัสดี","sourceLayout":"latinQWERTY","targetLayout":"thaiKedmanee","origin":"auto"}
        """.utf8)
        let decodedSummary = try JSONDecoder().decode(FixSummary.self, from: summaryJSON)
        #expect(decodedSummary.kind == .layoutSwitch)
    }
}
