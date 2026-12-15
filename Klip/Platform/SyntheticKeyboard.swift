import Carbon
import CoreGraphics
import Foundation

nonisolated enum KlipEventTag: Int64, Sendable {
    case synthetic = 0x4B4C_4950_0001
    case replayed = 0x4B4C_4950_0002

    static func from(_ event: CGEvent) -> KlipEventTag? {
        KlipEventTag(rawValue: event.getIntegerValueField(.eventSourceUserData))
    }
}

nonisolated struct SyntheticKeyboard: Sendable {
    enum Route {
        case tapProxy(CGEventTapProxy)
        case session
    }

    func post(_ steps: [OutputStep], via route: Route) {
        guard let source = CGEventSource(stateID: .privateState) else { return }

        for step in steps {
            switch step {
            case .deleteBackward(let count):
                guard count > 0 else { continue }
                for index in 0..<count {
                    postVirtualKey(UInt16(kVK_Delete), flags: [], source: source, route: route)
                    if count > 12 && index % 4 == 3 {
                        usleep(1000)
                    }
                }

            case .insertText(let text):
                guard !text.isEmpty else { continue }
                postUnicodeText(text, source: source, route: route)

            case .pressDelimiter(let delimiter):
                // Small settle pause helps web/Electron inputs finish processing the inserted string before Return/Tab.
                usleep(3000)
                postVirtualKey(delimiter.keyCode, flags: [], source: source, route: route)
            }
        }
    }

    func pressCopy(via route: Route = .session) {
        guard let source = CGEventSource(stateID: .privateState) else { return }
        postVirtualKey(UInt16(kVK_ANSI_C), flags: .maskCommand, source: source, route: route)
    }

    func pressPaste(via route: Route = .session) {
        guard let source = CGEventSource(stateID: .privateState) else { return }
        postVirtualKey(UInt16(kVK_ANSI_V), flags: .maskCommand, source: source, route: route)
    }

    private func postUnicodeText(_ text: String, source: CGEventSource, route: Route) {
        var utf16Buffer: [UniChar] = []
        utf16Buffer.reserveCapacity(20)

        func flush() {
            guard !utf16Buffer.isEmpty else { return }
            if let down = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: true),
               let up = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: false) {
                down.flags = []
                up.flags = []
                down.setIntegerValueField(.eventSourceUserData, value: KlipEventTag.synthetic.rawValue)
                up.setIntegerValueField(.eventSourceUserData, value: KlipEventTag.synthetic.rawValue)
                utf16Buffer.withUnsafeBufferPointer { ptr in
                    guard let base = ptr.baseAddress else { return }
                    down.keyboardSetUnicodeString(stringLength: ptr.count, unicodeString: base)
                    up.keyboardSetUnicodeString(stringLength: ptr.count, unicodeString: base)
                }
                deliver(down, route: route)
                deliver(up, route: route)
            }
            utf16Buffer.removeAll(keepingCapacity: true)
        }

        // Split on Unicode.Scalar boundaries in <= 20 UTF-16 code units (CGEventKeyboardSetUnicodeString limit).
        for scalar in text.unicodeScalars {
            let units = Array(scalar.utf16)
            if utf16Buffer.count + units.count > 20 {
                flush()
            }
            utf16Buffer.append(contentsOf: units)
        }
        flush()
    }

    private func postVirtualKey(
        _ keyCode: UInt16,
        flags: CGEventFlags,
        source: CGEventSource,
        route: Route
    ) {
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false) else {
            return
        }
        // Clear ambient flags (like physically held Shift) unless explicitly requested.
        down.flags = flags
        up.flags = flags
        down.setIntegerValueField(.eventSourceUserData, value: KlipEventTag.synthetic.rawValue)
        up.setIntegerValueField(.eventSourceUserData, value: KlipEventTag.synthetic.rawValue)
        deliver(down, route: route)
        deliver(up, route: route)
    }

    private func deliver(_ event: CGEvent, route: Route) {
        switch route {
        case .tapProxy(let proxy):
            event.tapPostEvent(proxy)
        case .session:
            event.post(tap: .cgSessionEventTap)
        }
    }
}
