import AppKit
import Foundation
import Testing
@testable import Klip

@MainActor
struct PasteboardAndSelectionTests {
    private func makePrivatePasteboard() -> NSPasteboard {
        NSPasteboard(name: NSPasteboard.Name("klip.tests.\(UUID().uuidString)"))
    }

    @Test func captureLeavesUnchangedPasteboardUntouched() async {
        let pb = makePrivatePasteboard()
        pb.clearContents()
        pb.setString("keep-me", forType: .string)
        let initialChangeCount = pb.changeCount

        let tx = PasteboardTransaction(pasteboard: pb)
        let captured = await tx.capture(trigger: {})

        #expect(captured == nil)
        #expect(pb.changeCount == initialChangeCount)
        #expect(pb.string(forType: .string) == "keep-me")
    }

    @Test func captureReturnsCopiedStringAndRestoresPreviousContents() async {
        let pb = makePrivatePasteboard()
        pb.clearContents()
        pb.setString("original-clipboard", forType: .string)

        let tx = PasteboardTransaction(pasteboard: pb)
        let captured = await tx.capture {
            pb.clearContents()
            pb.setString("selected-text", forType: .string)
        }

        #expect(captured == "selected-text")
        #expect(pb.string(forType: .string) == "original-clipboard")
    }

    @Test func provideWritesTransientTextAndRestoresOriginalClipboard() async {
        let pb = makePrivatePasteboard()
        pb.clearContents()
        pb.setString("before-paste", forType: .string)

        let tx = PasteboardTransaction(pasteboard: pb)
        var sawPastedText: String?
        var sawTransientType = false
        tx.provide("สวัสดี") {
            sawPastedText = pb.string(forType: .string)
            sawTransientType = pb.types?.contains(NSPasteboard.PasteboardType("org.nspasteboard.TransientType")) == true
        }

        #expect(sawPastedText == "สวัสดี")
        #expect(sawTransientType)

        var restored = false
        for _ in 0..<50 {
            try? await Task.sleep(for: .milliseconds(20))
            if pb.string(forType: .string) == "before-paste" {
                restored = true
                break
            }
        }
        _ = tx
        #expect(restored)
        #expect(pb.string(forType: .string) == "before-paste")
    }

    @Test func selectionConverterWordBeforeCaretHandlesTrailingSpaceAndBounds() {
        let withSpace = SelectionConverter.wordRangeBeforeCaret(in: "hello l;ylfu ", caretLocation: 13)
        #expect(withSpace?.0.location == 6)
        #expect(withSpace?.0.length == 7)
        #expect(withSpace?.1 == "l;ylfu ")

        let midWord = SelectionConverter.wordRangeBeforeCaret(in: "hello l;ylfu", caretLocation: 12)
        #expect(midWord?.0.location == 6)
        #expect(midWord?.0.length == 6)
        #expect(midWord?.1 == "l;ylfu")

        #expect(SelectionConverter.wordRangeBeforeCaret(in: "hello", caretLocation: 0) == nil)
        #expect(SelectionConverter.wordRangeBeforeCaret(in: "hello   ", caretLocation: 8) == nil)
        let tooLong = String(repeating: "a", count: 70)
        #expect(SelectionConverter.wordRangeBeforeCaret(in: tooLong, caretLocation: 70) == nil)
    }

    @Test func selectionConverterPreservesExactToggleRoundTrip() {
        let converter = TextConverter(pair: .kedmanee)
        let sel = SelectionConverter(pasteboard: PasteboardTransaction(pasteboard: makePrivatePasteboard()))

        let first = sel.convertPreservingToggle("l;ylfu", converter: converter, pair: .kedmanee)
        #expect(first.text == "สวัสดี")
        #expect(first.sourceLayout == .latinQWERTY)
        #expect(first.targetLayout == .thaiKedmanee)

        sel.recordAXToggle(output: first.text, original: "l;ylfu", sourceLayout: first.sourceLayout)
        let second = sel.convertPreservingToggle(first.text, converter: converter, pair: .kedmanee)
        #expect(second.text == "l;ylfu")
        #expect(second.sourceLayout == .thaiKedmanee)
        #expect(second.targetLayout == .latinQWERTY)
    }
}
