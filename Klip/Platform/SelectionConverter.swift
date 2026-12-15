import AppKit
import ApplicationServices
import Foundation

@MainActor
final class SelectionConverter {
    enum Outcome {
        case convertedViaAX(FixSummary)
        case convertedViaPaste(FixSummary)
        case nothingSelected
    }

    private let keyboard = SyntheticKeyboard()
    private let pasteboard: PasteboardTransaction

    init(pasteboard: PasteboardTransaction? = nil) {
        self.pasteboard = pasteboard ?? PasteboardTransaction()
    }

    func convertSelection(pair: LayoutPair, appName: String?) async -> (outcome: Outcome, targetLayout: LayoutID?) {
        let converter = TextConverter(pair: pair)
        let focused = focusedUIElement()

        if let element = focused,
           let axSelected = readSelectedText(from: element),
           !axSelected.isEmpty {
            let result = converter.convert(axSelected)
            let sourceLayout = result.direction.sourceLayout(in: pair)
            let targetLayout = result.direction.targetLayout(in: pair)
            let summary = FixSummary(
                original: axSelected,
                replacement: result.text,
                sourceLayout: sourceLayout,
                targetLayout: targetLayout,
                origin: .manual,
                appName: appName,
                explanation: ["Manual conversion of selected text"]
            )

            if replaceViaVerifiedAX(element: element, replacement: result.text) {
                return (.convertedViaAX(summary), targetLayout)
            }

            pasteboard.provide(result.text) {
                keyboard.pressPaste(via: .session)
            }
            return (.convertedViaPaste(summary), targetLayout)
        }

        if let copied = await pasteboard.capture(trigger: { keyboard.pressCopy(via: .session) }),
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

    private func readSelectedText(from element: AXUIElement) -> String? {
        var value: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(element, kAXSelectedTextAttribute as CFString, &value)
        guard err == .success, let str = value as? String, !str.isEmpty else { return nil }
        return str
    }

    private func replaceViaVerifiedAX(element: AXUIElement, replacement: String) -> Bool {
        var settable = DarwinBoolean(false)
        guard AXUIElementIsAttributeSettable(element, kAXSelectedTextAttribute as CFString, &settable) == .success,
              settable.boolValue else {
            return false
        }

        var rangeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &rangeRef) == .success,
              let rangeValue = rangeRef else {
            return false
        }
        var originalRange = CFRange()
        guard AXValueGetValue(rangeValue as! AXValue, .cfRange, &originalRange) else {
            return false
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
        guard originalRange.location >= 0,
              originalRange.location + replacementLength <= nsUpdated.length else {
            return false
        }

        let slice = nsUpdated.substring(with: NSRange(location: originalRange.location, length: replacementLength))
        guard slice == replacement else {
            return false
        }

        // Re-select the replaced range so pressing the hotkey again immediately toggles back.
        var newRange = CFRange(location: originalRange.location, length: replacementLength)
        if let axRange = AXValueCreate(.cfRange, &newRange) {
            _ = AXUIElementSetAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, axRange)
        }
        return true
    }
}
