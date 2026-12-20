import SwiftUI

struct GeneralSettingsView: View {
    @Bindable var model: AppModel
    @State private var showAdvanced = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Form {
            if !model.permissions.isAccessibilityGranted || !model.isThaiDictionaryAvailable {
                Section("Setup Required") {
                    if !model.permissions.isAccessibilityGranted {
                        let guidance = model.permissions.accessState.guidance
                        HStack(spacing: 10) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(.orange)
                                .font(.title3)

                            VStack(alignment: .leading, spacing: 2) {
                                Text(guidance.title)
                                    .font(.headline)
                                Text(guidance.message)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }

                            Spacer()

                            Button(guidance.actionTitle) {
                                model.permissions.requestPrompt()
                            }
                            .buttonStyle(.borderedProminent)
                        }
                    }

                    if !model.isThaiDictionaryAvailable {
                        Label(
                            "Thai dictionary appears disabled. Open Dictionary.app → Settings and enable พจนานุกรมภาษาไทย.",
                            systemImage: "book.closed"
                        )
                        .font(.caption)
                        .foregroundStyle(.orange)
                    }
                }
            }

            Section("Typing") {
                if model.permissions.isAccessibilityGranted {
                    HStack(spacing: 8) {
                        StatusDot(color: statusDotColor)
                        Text(model.statusSummary)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button {
                            model.restartEngine()
                        } label: {
                            Image(systemName: "arrow.clockwise")
                        }
                        .buttonStyle(.borderless)
                        .help("Restart keyboard monitor")
                    }
                }

                Toggle("Auto-fix wrong language", isOn: Binding(
                    get: { model.settings.value.autoFixEnabled },
                    set: { enabled in model.settings.mutate { $0.autoFixEnabled = enabled } }
                ))

                Toggle(isOn: Binding(
                    get: { model.settings.value.instantAutoFix },
                    set: { enabled in model.settings.mutate { $0.instantAutoFix = enabled } }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Fix immediately while typing")
                        Text("Replaces as soon as the word is clear, before Space")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .disabled(!model.settings.value.autoFixEnabled)

                Toggle(isOn: Binding(
                    get: { model.settings.value.typoAutoFixEnabled },
                    set: { enabled in model.settings.mutate { $0.typoAutoFixEnabled = enabled } }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Auto-fix fast-typing typos")
                        Text("Corrects swapped or adjacent keys in Thai and English on Space")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .disabled(!model.settings.value.autoFixEnabled)

                Toggle("Switch keyboard layout after fixing", isOn: Binding(
                    get: { model.settings.value.switchInputSourceAfterFix },
                    set: { enabled in model.settings.mutate { $0.switchInputSourceAfterFix = enabled } }
                ))

                HStack {
                    Toggle("Show notification pop-up", isOn: Binding(
                        get: { model.settings.value.showConversionPopup },
                        set: { enabled in model.settings.mutate { $0.showConversionPopup = enabled } }
                    ))
                    Spacer()
                    Button("Preview") {
                        model.previewPopup()
                    }
                    .controlSize(.small)
                }

                Toggle("Notify when a word is auto-ignored", isOn: Binding(
                    get: { model.settings.value.notifyOnAutoLearn },
                    set: { enabled in model.settings.mutate { $0.notifyOnAutoLearn = enabled } }
                ))
            }

            Section("Shortcut & Keyboard") {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Switch last word or selection")
                        Text("Press again to toggle back and forth")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    HotkeyRecorderView(hotkey: Binding(
                        get: { model.settings.value.convertHotkey },
                        set: { hk in model.settings.mutate { $0.convertHotkey = hk } }
                    ))
                }

                Picker("Thai layout", selection: Binding(
                    get: { model.settings.value.layoutPair.thai },
                    set: { layout in model.settings.mutate { $0.layoutPair.thai = layout } }
                )) {
                    ForEach(LayoutID.thaiVariants, id: \.self) { variant in
                        let installed = model.inputSources.isInstalled(variant)
                        Text(installed ? variant.displayName : "\(variant.displayName) (Not Installed)")
                            .tag(variant)
                    }
                }

                Toggle("Launch Klip at login", isOn: Binding(
                    get: { model.launchAtLogin },
                    set: { enabled in model.setLaunchAtLogin(enabled) }
                ))
            }

            Section {
                Button {
                    if reduceMotion {
                        showAdvanced.toggle()
                    } else {
                        withAnimation(.easeOut(duration: 0.16)) {
                            showAdvanced.toggle()
                        }
                    }
                } label: {
                    HStack {
                        Text("Advanced")
                            .foregroundStyle(.primary)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .rotationEffect(.degrees(showAdvanced ? 90 : 0))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if showAdvanced {
                    Toggle(isOn: Binding(
                        get: { model.settings.value.revertOnBackspace },
                        set: { enabled in model.settings.mutate { $0.revertOnBackspace = enabled } }
                    )) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Backspace reverts & ignores word")
                            Text("Pressing Backspace right after an auto-fix restores your typing and ignores it.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }

                    Picker("Auto-fix strictness", selection: Binding(
                        get: { model.settings.value.autoFixThreshold },
                        set: { level in model.settings.mutate { $0.autoFixThreshold = level } }
                    )) {
                        Text("Strict (safest)").tag(Confidence.high)
                        Text("Balanced (recommended)").tag(Confidence.medium)
                        Text("Broad (includes partial Thai)").tag(Confidence.low)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .padding(.vertical, 8)
    }

    private var statusDotColor: Color {
        switch model.status {
        case .running:
            return model.isAutoFixActive ? .green : .orange
        case .needsAccessibility, .failed:
            return .red
        case .starting, .suspended:
            return .orange
        }
    }
}
