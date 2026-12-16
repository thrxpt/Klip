import AppKit
import SwiftUI

struct MenuBarContentView: View {
    @Bindable var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openSettings) private var openSettings
    @State private var shortcutMonitor: Any?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            statusHeader

            if !model.permissions.isAccessibilityGranted {
                accessibilityBanner
            }

            if !model.isThaiDictionaryReady {
                thaiDictionaryBanner
            }

            if let update = model.availableUpdate {
                updateAvailableBanner(update)
            }

            if let targetApp = model.frontmostApps.lastExternalApp,
               let bundleID = targetApp.bundleID,
               bundleID != Bundle.main.bundleIdentifier {
                Divider()
                currentAppRow(targetApp, bundleID: bundleID)
            }

            Divider()

            recentSection

            Divider()

            footerActions
        }
        .padding(14)
        .frame(width: 300)
        .onAppear {
            model.refreshOnMenuBarOpen()
            installShortcutMonitor()
        }
        .onDisappear {
            removeShortcutMonitor()
        }
    }

    private var statusHeader: some View {
        HStack(spacing: 10) {
            StatusDot(color: statusColor)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text("Klip")
                        .font(.headline)

                    if let layout = model.inputSources.currentLayout {
                        Text(layout.script == .thai ? "TH" : "EN")
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(.quaternary, in: Capsule())
                            .help("Current keyboard: \(layout.displayName)")
                    }
                }

                Text(model.statusSummary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer()

            Toggle("Auto-fix while typing", isOn: Binding(
                get: { model.settings.value.autoFixEnabled },
                set: { enabled in model.settings.mutate { $0.autoFixEnabled = enabled } }
            ))
            .toggleStyle(.switch)
            .labelsHidden()
            .controlSize(.small)
            .disabled(!model.permissions.isAccessibilityGranted)
        }
    }

    private var statusColor: Color {
        switch model.status {
        case .needsAccessibility, .failed:
            return .red
        case .running:
            return model.isAutoFixActive ? .green : .orange
        case .starting, .suspended:
            return .orange
        }
    }

    private var accessibilityBanner: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Accessibility Permission Needed")
                .font(.caption.weight(.semibold))
            Text(
                model.permissions.didRequestAccess
                    ? "Turn on Klip in Privacy & Security → Accessibility. If Klip isn't listed, click + to add it."
                    : "Grant access so Klip can monitor keystrokes and replace wrong-layout text."
            )
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)

            Button("Grant Access") {
                model.permissions.requestPrompt()
                dismiss()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private var thaiDictionaryBanner: some View {
        Label("Thai dictionary is disabled in Dictionary.app settings (พจนานุกรมภาษาไทย).", systemImage: "book.closed")
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.yellow.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func updateAvailableBanner(_ update: AvailableUpdate) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "arrow.down.circle.fill")
                .foregroundStyle(.blue)
                .font(.subheadline)

            VStack(alignment: .leading, spacing: 1) {
                Text("Update Available")
                    .font(.caption.weight(.semibold))
                Text("Klip \(update.displayTag) is ready to install.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer()

            Button("Update") {
                dismiss()
                model.updater.checkForUpdates()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.blue.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func currentAppRow(_ targetApp: AppIdentity, bundleID: String) -> some View {
        let isAutoEnabled = model.settings.value.automation(for: bundleID) == .auto
        return HStack(spacing: 8) {
            AppIconView(bundleID: bundleID, size: 18)

            Text("Auto-fix in \(targetApp.name)")
                .font(.subheadline)
                .lineLimit(1)

            Spacer()

            Toggle("Auto-fix in \(targetApp.name)", isOn: Binding(
                get: { isAutoEnabled },
                set: { enabled in
                    model.setAutomation(enabled ? .auto : .manualOnly, for: targetApp)
                }
            ))
            .toggleStyle(.switch)
            .labelsHidden()
            .controlSize(.small)
            .disabled(!model.settings.value.autoFixEnabled)
        }
    }

    private var recentSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Recent")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)

                Spacer()

                HStack(spacing: 4) {
                    Text("Switch")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    KeycapBadge(text: model.settings.value.convertHotkey.displayString)
                }
            }

            if model.history.items.isEmpty {
                Text("Press \(model.settings.value.convertHotkey.displayString) anytime to switch the last word or selection.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                VStack(spacing: 8) {
                    ForEach(Array(model.history.items.prefix(3))) { item in
                        recentConversionRow(item)
                    }
                }
            }
        }
    }

    private func recentConversionRow(_ item: FixSummary) -> some View {
        HStack(spacing: 8) {
            HStack(spacing: 5) {
                Text(item.original)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                Image(systemName: item.reverted ? "arrow.uturn.backward" : "arrow.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.tertiary)

                Text(item.replacement)
                    .fontWeight(.medium)
                    .lineLimit(1)

                if item.reverted {
                    Text("Reverted")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(.quaternary, in: Capsule())
                }
            }
            .font(.caption)

            Spacer()

            if item.origin == .auto && !item.reverted {
                let isIgnored = model.settings.value.ignoreList.contains(item.original)
                Button(isIgnored ? "Ignored" : "Ignore") {
                    model.ignoreWord(item.original, learned: false)
                }
                .controlSize(.mini)
                .buttonStyle(.bordered)
                .disabled(isIgnored)
            } else if item.origin == .manual && !item.reverted && model.canAddToCustomDictionary(item.replacement) {
                let isAdded = model.isInCustomDictionary(item.replacement)
                Button(isAdded ? "In Dict" : "+ Dict") {
                    _ = model.addCustomWords(from: item.replacement)
                }
                .controlSize(.mini)
                .buttonStyle(.bordered)
                .disabled(isAdded)
            }
        }
    }

    private var footerActions: some View {
        HStack {
            Button {
                openSettingsWindow()
            } label: {
                Label("Settings…", systemImage: "gearshape")
            }
            .controlSize(.small)
            .help("Settings (⌘,)")
            .keyboardShortcut(",", modifiers: .command)

            Spacer()

            Button("Quit") {
                NSApplication.shared.terminate(nil)
            }
            .controlSize(.small)
            .help("Quit Klip (⌘Q)")
            .keyboardShortcut("q", modifiers: .command)
        }
    }

    private func openSettingsWindow() {
        if NSApp.activationPolicy() != .regular {
            NSApp.setActivationPolicy(.regular)
        }
        openSettings()
        NSApp.activate(ignoringOtherApps: true)
        dismiss()
    }

    private func installShortcutMonitor() {
        removeShortcutMonitor()
        shortcutMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let mods = event.modifierFlags
                .intersection(.deviceIndependentFlagsMask)
                .intersection([.command, .option, .control, .shift])
            guard mods == .command else { return event }

            // Match physical keyCodes so ⌘, (43) and ⌘Q (12) work even while macOS is on a Thai keyboard layout.
            switch event.keyCode {
            case 43:
                openSettingsWindow()
                return nil
            case 12:
                NSApplication.shared.terminate(nil)
                return nil
            default:
                return event
            }
        }
    }

    private func removeShortcutMonitor() {
        if let shortcutMonitor {
            NSEvent.removeMonitor(shortcutMonitor)
            self.shortcutMonitor = nil
        }
    }
}
