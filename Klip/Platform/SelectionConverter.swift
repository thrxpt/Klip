import AppKit
import ApplicationServices
import Foundation

@MainActor
final class SelectionConverter {
    enum Outcome {
        case convertedViaAX(FixSummary)
        case convertedViaCaretAX(FixSummary)
        case convertedViaPaste(FixSummary)
        case nothingSelected
    }

    private struct AXToggleRecord {
        let output: String
        let original: String
        let sourceLayout: LayoutID
    }

    private let keyboard = SyntheticKeyboard()
    private let pasteboard: PasteboardTransaction
    private var lastAXToggle: AXToggleRecord?

    func recordAXToggle(output: String, original: String, sourceLayout: LayoutID) {
        lastAXToggle = AXToggleRecord(output: output, original: original, sourceLayout: sourceLayout)
    }

    init(pasteboard: PasteboardTransaction? = nil) {
        self.pasteboard = pasteboard ?? PasteboardTransaction()
    }

    func convertSelection(pair: LayoutPair, appName: String?) async -> (outcome: Outcome, targetLayout: LayoutID?) {
        let converter = TextConverter(pair: pair)
        let focused = focusedUIElement()

        if let element = focused,
           let axSelected = readSelectedText(from: element),
           !axSelected.isEmpty {
            let result = convertPreservingToggle(axSelected, converter: converter, pair: pair)
            let summary = FixSummary(
                original: axSelected,
                replacement: result.text,
                sourceLayout: result.sourceLayout,
                targetLayout: result.targetLayout,
                origin: .manual,
                appName: appName,
                explanation: ["Manual conversion of selected text"]
            )

            if replaceViaVerifiedAX(element: element, replacement: result.text, keepSelected: true) {
                lastAXToggle = AXToggleRecord(output: result.text, original: axSelected, sourceLayout: result.sourceLayout)
                return (.convertedViaAX(summary), result.targetLayout)
            }

            if readSelectedText(from: element) == axSelected {
                pasteboard.provide(result.text) {
                    keyboard.pressPaste(via: .session)
                }
                return (.convertedViaPaste(summary), result.targetLayout)
            }
            lastAXToggle = AXToggleRecord(output: result.text, original: axSelected, sourceLayout: result.sourceLayout)
            return (.convertedViaAX(summary), result.targetLayout)
        }

        if let element = focused,
           let (wordRange, wordText) = readWordBeforeCaret(from: element) {
            let result = convertPreservingToggle(wordText, converter: converter, pair: pair)
            let summary = FixSummary(
                original: wordText,
                replacement: result.text,
                sourceLayout: result.sourceLayout,
                targetLayout: result.targetLayout,
                origin: .manual,
                appName: appName,
                explanation: ["Manual conversion of word before caret"]
            )

            if replaceRangeViaVerifiedAX(element: element, range: wordRange, replacement: result.text, keepSelected: false) {
                lastAXToggle = nil
                return (.convertedViaCaretAX(summary), result.targetLayout)
            }
        }

        let confirmedEmptySelection = focused.map(hasZeroLengthSelection(in:)) ?? false
        if !confirmedEmptySelection,
           let copied = await pasteboard.capture(trigger: { keyboard.pressCopy(via: .session) }),
           !copied.isEmpty {
            let result = converter.convert(copied)
            let sourceLayout = result.direction.sourceLayout(in: pair)
            let targetLayout = result.direction.targetLayout(in: pair)
            let summary = FixSummary(
                original: copied,
                replacement: result.text,
                sourceLayout: sourceLayout,
                targetLayout: targetLayout,
                origin: .manual,
                appName: appName,
                explanation: ["Manual conversion of copied selection"]
            )
            pasteboard.provide(result.text) {
                keyboard.pressPaste(via: .session)
            }
            return (.convertedViaPaste(summary), targetLayout)
        }

        NSSound.beep()
        return (.nothingSelected, nil)
    }

    func convertPreservingToggle(
        _ input: String,
        converter: TextConverter,
        pair: LayoutPair
    ) -> (text: String, sourceLayout: LayoutID, targetLayout: LayoutID) {
        if let last = lastAXToggle, last.output == input {
            let sourceLayout = pair.other(than: last.sourceLayout)
            return (last.original, sourceLayout, last.sourceLayout)
        }
        let converted = converter.convert(input)
        return (
            converted.text,
            converted.direction.sourceLayout(in: pair),
            converted.direction.targetLayout(in: pair)
        )
    }

    private func focusedUIElement() -> AXUIElement? {
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.25)
        var rawElement: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &rawElement)
        guard err == .success, let element = rawElement else { return nil }
        let axElement = element as! AXUIElement
        AXUIElementSetMessagingTimeout(axElement, 0.25)
        return axElement
    }

    private func hasZeroLengthSelection(in element: AXUIElement) -> Bool {
        var rangeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &rangeRef) == .success,
              let rangeValue = rangeRef else {
            return false
        }
        var range = CFRange()
        guard AXValueGetValue(rangeValue as! AXValue, .cfRange, &range) else {
            return false
        }
        return range.length == 0
    }

    private func readSelectedText(from element: AXUIElement) -> String? {
        var value: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(element, kAXSelectedTextAttribute as CFString, &value)
        guard err == .success, let str = value as? String, !str.isEmpty else { return nil }
        return str
    }

    private func readWordBeforeCaret(from element: AXUIElement) -> (CFRange, String)? {
        var rangeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &rangeRef) == .success,
              let rangeValue = rangeRef else {
            return nil
        }
        var caretRange = CFRange()
        guard AXValueGetValue(rangeValue as! AXValue, .cfRange, &caretRange),
              caretRange.length == 0,
              caretRange.location > 0 else {
            return nil
        }

        var valueRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &valueRef) == .success,
              let fullText = valueRef as? String else {
            return nil
        }

        return Self.wordRangeBeforeCaret(in: fullText, caretLocation: caretRange.location)
    }

    nonisolated static func wordRangeBeforeCaret(in fullText: String, caretLocation: Int) -> (CFRange, String)? {
        let nsText = fullText as NSString
        guard caretLocation > 0, caretLocation <= nsText.length else { return nil }

        var cursor = caretLocation
        // Allow one trailing space so pressing the hotkey after Space converts the preceding word.
        if cursor > 0 && nsText.character(at: cursor - 1) == 0x20 {
            cursor -= 1
        }
        let wordEnd = cursor
        while cursor > 0 {
            let ch = nsText.character(at: cursor - 1)
            if let scalar = Unicode.Scalar(ch), CharacterSet.whitespacesAndNewlines.contains(scalar) {
                break
            }
            if caretLocation - (cursor - 1) > 64 {
                return nil
            }
            cursor -= 1
        }

        guard wordEnd > cursor else { return nil }
        let span = CFRange(location: cursor, length: caretLocation - cursor)
        let word = nsText.substring(with: NSRange(location: span.location, length: span.length))
        return (span, word)
    }

    private func replaceViaVerifiedAX(element: AXUIElement, replacement: String, keepSelected: Bool) -> Bool {
        var rangeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &rangeRef) == .success,
              let rangeValue = rangeRef else {
            return false
        }
        var originalRange = CFRange()
        guard AXValueGetValue(rangeValue as! AXValue, .cfRange, &originalRange) else {
            return false
        }
        return replaceRangeViaVerifiedAX(element: element, range: originalRange, replacement: replacement, keepSelected: keepSelected)
    }

    private func replaceRangeViaVerifiedAX(
        element: AXUIElement,
        range targetRange: CFRange,
        replacement: String,
        keepSelected: Bool
    ) -> Bool {
        var settable = DarwinBoolean(false)
        guard AXUIElementIsAttributeSettable(element, kAXSelectedTextAttribute as CFString, &settable) == .success,
              settable.boolValue else {
            return false
        }

        var mutableTarget = targetRange
        if let axTargetRange = AXValueCreate(.cfRange, &mutableTarget) {
            _ = AXUIElementSetAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, axTargetRange)
        }

        guard AXUIElementSetAttributeValue(element, kAXSelectedTextAttribute as CFString, replacement as CFTypeRef) == .success else {
            return false
        }

        var updatedValueRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &updatedValueRef) == .success,
              let updatedText = updatedValueRef as? String else {
            return false
        }

        let nsUpdated = updatedText as NSString
        let replacementLength = (replacement as NSString).length
        guard targetRange.location >= 0,
              targetRange.location + replacementLength <= nsUpdated.length else {
            return false
        }

        let slice = nsUpdated.substring(with: NSRange(location: targetRange.location, length: replacementLength))
        guard slice == replacement else {
            return false
        }

        var nextRange = keepSelected
            ? CFRange(location: targetRange.location, length: replacementLength)
            : CFRange(location: targetRange.location + replacementLength, length: 0)
        if let axRange = AXValueCreate(.cfRange, &nextRange) {
            _ = AXUIElementSetAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, axRange)
        }
        return true
    }
}
