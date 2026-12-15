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

        // Plain Backspace after an instant fix passes through so normal editing still works.
        var plainBackspaceSession = session
        let plainBackspace = plainBackspaceSession.handle(.backspace, in: ctx.with(activeLayout: .thaiKedmanee))
        #expect(plainBackspace.disposition == .pass)

        let toggle1 = session.handle(.hotkey, in: ctx.with(activeLayout: .thaiKedmanee))
        #expect(toggle1.disposition == .swallow)
        #expect(toggle1.output == [.deleteBackward(6), .insertText("l;ylfu")])
        #expect(toggle1.sideEffects.contains(.selectInputSource(.latinQWERTY)))
        #expect(toggle1.sideEffects.contains(.learnIgnore("l;ylfu")))

        let toggle2 = session.handle(.hotkey, in: ctx)
        #expect(toggle2.disposition == .swallow)
        #expect(toggle2.output == [.deleteBackward(6), .insertText("สวัสดี")])
        #expect(toggle2.sideEffects.contains(.selectInputSource(.thaiKedmanee)))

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

    @Test func returnAndTabAutoFixResetToIdleSoBackspaceDoesNotCorrupt() {
        for delimiter in [Delimiter.returnKey, Delimiter.tab] {
            var settings = KlipSettings.default
            settings.instantAutoFix = false
            var session = TypingSession(detector: testDetector, settings: settings)
            let ctx = enContext()

            for key in TypedKey.typing("l;ylfu", on: .latinQWERTY) {
                _ = session.handle(.key(key), in: ctx)
            }

            let resp = session.handle(.delimiter(delimiter), in: ctx)
            #expect(resp.disposition == .swallow)
            #expect(resp.output == [.deleteBackward(6), .insertText("สวัสดี"), .pressDelimiter(delimiter)])
            #expect(session.state == .idle)

            let afterBackspace = session.handle(.backspace, in: ctx.with(activeLayout: .thaiKedmanee))
            #expect(afterBackspace == .pass)
        }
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
        if case .composing(let word, _) = session.state {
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
        if case .composing(let word, _) = session.state {
            #expect(word.strokes.count == 1)
        } else {
            Issue.record("Expected recovery to .composing with 1 stroke")
        }

        let offResp = session.handle(.delimiter(.space), in: enContext(automation: .off))
        #expect(offResp.disposition == .pass)
        #expect(session.state == .suspended(.appExcluded))
    }
}
