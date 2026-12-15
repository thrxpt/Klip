import SwiftUI

struct GeneralSettingsView: View {
    @Bindable var model: AppModel

    var body: some View {
        Form {
            Section("Permissions & System Status") {
                HStack {
                    Image(systemName: model.permissions.isAccessibilityGranted ? "checkmark.shield.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(model.permissions.isAccessibilityGranted ? .green : .orange)
                        .font(.title3)

                    VStack(alignment: .leading, spacing: 2) {
                        Text("Accessibility Permission")
                            .font(.headline)
                        Text(model.permissions.isAccessibilityGranted
                             ? "Granted. Klip is monitoring typing globally."
                             : "Required to watch keystrokes and replace garbled text.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    if !model.permissions.isAccessibilityGranted {
                        Button("Grant…") {
                            model.permissions.requestPrompt()
                        }
                        .buttonStyle(.borderedProminent)
                        Button("Open Settings") {
                            model.permissions.openSystemSettings()
                        }
                    } else {
                        Button("Refresh") {
                            model.restartEngine()
                        }
                        .controlSize(.small)
                    }
                }

                if !model.isThaiDictionaryReady {
                    Label(
                        "Thai dictionary in Dictionary.app appears disabled. Open Dictionary.app → Settings and enable พจนานุกรมภาษาไทย.",
                        systemImage: "book.closed"
                    )
                    .font(.caption)
                    .foregroundStyle(.orange)
                }
            }

            Section("Auto-Correction Behavior") {
                Toggle("Automatically fix wrong-layout words", isOn: Binding(
                    get: { model.settings.value.autoFixEnabled },
                    set: { enabled in model.settings.mutate { $0.autoFixEnabled = enabled } }
                ))

                Toggle("Fix immediately while typing (before Space)", isOn: Binding(
                    get: { model.settings.value.instantAutoFix },
                    set: { enabled in model.settings.mutate { $0.instantAutoFix = enabled } }
                ))
                .disabled(!model.settings.value.autoFixEnabled)

                Picker("Confidence sensitivity", selection: Binding(
                    get: { model.settings.value.autoFixThreshold },
                    set: { level in model.settings.mutate { $0.autoFixThreshold = level } }
                )) {
                    Text("High confidence only (safest)").tag(Confidence.high)
                    Text("Medium & High (recommended)").tag(Confidence.medium)
                    Text("Include partial Thai matches").tag(Confidence.low)
                }

                Toggle("Switch macOS keyboard layout automatically after fixing", isOn: Binding(
                    get: { model.settings.value.switchInputSourceAfterFix },
                    set: { enabled in model.settings.mutate { $0.switchInputSourceAfterFix = enabled } }
                ))

                Toggle("Pressing Backspace right after an auto-fix reverts & learns word", isOn: Binding(
                    get: { model.settings.value.revertOnBackspace },
                    set: { enabled in model.settings.mutate { $0.revertOnBackspace = enabled } }
                ))

                HStack {
                    Toggle("Show pop-up notification when converting", isOn: Binding(
                        get: { model.settings.value.showConversionPopup },
                        set: { enabled in model.settings.mutate { $0.showConversionPopup = enabled } }
                    ))
                    Spacer()
                    Button("Test") {
                        model.previewPopup()
                    }
                    .controlSize(.small)
                }
            }

            Section("Keyboard Layout Pair") {
                Picker("Thai Layout", selection: Binding(
                    get: { model.settings.value.layoutPair.thai },
                    set: { layout in model.settings.mutate { $0.layoutPair.thai = layout } }
                )) {
                    ForEach(LayoutID.thaiVariants, id: \.self) { variant in
                        let installed = model.inputSources.isInstalled(variant)
                        Text(installed ? variant.displayName : "\(variant.displayName) (not enabled in System Settings)")
                            .tag(variant)
                    }
                }
            }

            Section("Manual Convert & Toggle Shortcut") {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Convert last word or selection")
                        Text("Default ⇧⌫ (Shift + Backspace). Press immediately after a fix to revert & ignore.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    HotkeyRecorderView(hotkey: Binding(
                        get: { model.settings.value.convertHotkey },
                        set: { hk in model.settings.mutate { $0.convertHotkey = hk } }
                    ))
                }
            }

            Section("Startup") {
                Toggle("Launch Klip at login", isOn: Binding(
                    get: { model.launchAtLogin },
                    set: { enabled in model.setLaunchAtLogin(enabled) }
                ))
            }
        }
        .formStyle(.grouped)
        .padding(.vertical, 8)
    }
}
