import AppKit
import SwiftUI

struct HotkeyRecorderView: View {
    @Binding var hotkey: Hotkey
    @State private var isRecording = false
    @State private var hintMessage: String?
    @State private var monitor: Any?

    var body: some View {
        VStack(alignment: .trailing, spacing: 4) {
            HStack(spacing: 8) {
                Group {
                    if isRecording {
                        Button("Press shortcut…") {
                            stopRecording()
                        }
                        .buttonStyle(.borderedProminent)
                        .help("Press Esc to cancel")
                    } else {
                        Button(hotkey.displayString) {
                            startRecording()
                        }
                        .buttonStyle(.bordered)
                    }
                }
                .font(.body.monospaced())

                Menu("Presets") {
                    Button("⇧⌫ (Recommended)") { selectPreset(.shiftBackspace) }
                    Button("⌥⌘K") { selectPreset(.optionCommandK) }
                    Button("⌃⇧Space") { selectPreset(.ctrlShiftSpace) }
                }
                .controlSize(.small)
            }

            if let hintMessage {
                Text(hintMessage)
                    .font(.caption2)
                    .foregroundStyle(.orange)
            }
        }
        .onDisappear {
            stopRecording()
        }
    }

    private func selectPreset(_ preset: Hotkey) {
        stopRecording()
        hotkey = preset
    }

    private func startRecording() {
        stopRecording()
        hintMessage = nil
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
            guard !mods.isEmpty else {
                hintMessage = "Include ⇧, ⌃, ⌥, or ⌘"
                return nil
            }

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
        hintMessage = nil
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
