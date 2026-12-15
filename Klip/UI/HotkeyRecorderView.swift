import AppKit
import SwiftUI

struct HotkeyRecorderView: View {
    @Binding var hotkey: Hotkey
    @State private var isRecording = false
    @State private var monitor: Any?

    var body: some View {
        HStack(spacing: 8) {
            Button(isRecording ? "Press shortcut…" : hotkey.displayString) {
                if isRecording {
                    stopRecording()
                } else {
                    startRecording()
                }
            }
            .buttonStyle(.bordered)
            .font(.body.monospaced())

            Menu("Presets") {
                Button("⇧⌫ (Default)") { hotkey = .shiftBackspace }
                Button("⌥⌘K") { hotkey = .optionCommandK }
                Button("⌃⇧Space") { hotkey = .ctrlShiftSpace }
            }
            .controlSize(.small)
        }
        .onDisappear {
            stopRecording()
        }
    }

    private func startRecording() {
        stopRecording()
        isRecording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            // Escape cancels shortcut capture.
            if event.keyCode == 53 {
                stopRecording()
                return nil
            }
            var mods: ModifierSet = []
            if event.modifierFlags.contains(.command) { mods.insert(.command) }
            if event.modifierFlags.contains(.option) { mods.insert(.option) }
            if event.modifierFlags.contains(.control) { mods.insert(.control) }
            if event.modifierFlags.contains(.shift) { mods.insert(.shift) }

            // Require at least one modifier key so plain letters never steal normal typing.
            guard !mods.isEmpty else { return nil }

            let keyName = KeyPosition(rawValue: event.keyCode)?.displayName
                ?? Self.specialKeyName(for: event.keyCode)
                ?? event.charactersIgnoringModifiers?.uppercased()
                ?? "Key\(event.keyCode)"

            hotkey = Hotkey(keyCode: event.keyCode, modifiers: mods, keyDisplay: keyName)
            stopRecording()
            return nil
        }
    }

    private func stopRecording() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
        isRecording = false
    }

    private static func specialKeyName(for keyCode: UInt16) -> String? {
        switch keyCode {
        case 49: return "Space"
        case 51: return "⌫"
        case 36: return "↩"
        case 48: return "⇥"
        default: return nil
        }
    }
}
