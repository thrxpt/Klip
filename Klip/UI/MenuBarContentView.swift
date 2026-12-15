import AppKit
import SwiftUI

struct MenuBarContentView: View {
    @Bindable var model: AppModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            statusHeader

            if !model.permissions.isAccessibilityGranted {
                accessibilityBanner
            }

            if !model.isThaiDictionaryReady {
                thaiDictionaryBanner
            }

            Divider()

            togglesSection

            if let latest = model.history.items.first {
                Divider()
                latestConversionRow(latest)
            }

            Divider()

            footerActions
        }
        .padding(14)
        .frame(width: 295)
    }

    private var statusHeader: some View {
        HStack(spacing: 10) {
            Image(systemName: model.status.symbolName)
                .font(.title3)
                .foregroundStyle(statusColor)
                .frame(width: 22)

            VStack(alignment: .leading, spacing: 2) {
                Text("Klip")
                    .font(.headline)
                Text(model.status.label)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            if let layout = model.inputSources.currentLayout {
                Text(layout.displayName)
                    .font(.caption2.weight(.medium))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(.quaternary, in: Capsule())
            }
        }
    }

    private var statusColor: Color {
        switch model.status {
        case .running: return .green
        case .starting: return .orange
        case .needsAccessibility, .failed: return .red
        case .suspended: return .orange
        }
    }

    private var accessibilityBanner: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Enable Accessibility so Klip can watch keystrokes and replace wrong-layout text.")
                .font(.caption)
                .foregroundStyle(.secondary)

            HStack(spacing: 8) {
                Button("Grant Permission") {
                    model.permissions.requestPrompt()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)

                Button("Open Privacy") {
                    model.permissions.openSystemSettings()
                }
                .controlSize(.small)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
    }

    private var thaiDictionaryBanner: some View {
        Text("Thai system dictionary was not detected. Enable พจนานุกรมภาษาไทย in Dictionary.app settings.")
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.yellow.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
    }

    private var togglesSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle("Auto-fix while typing", isOn: Binding(
                get: { model.settings.value.autoFixEnabled },
                set: { enabled in model.settings.mutate { $0.autoFixEnabled = enabled } }
            ))

            Toggle("Instant mid-word fix", isOn: Binding(
                get: { model.settings.value.instantAutoFix },
                set: { enabled in model.settings.mutate { $0.instantAutoFix = enabled } }
            ))
            .disabled(!model.settings.value.autoFixEnabled)

            Toggle("Auto-switch keyboard layout", isOn: Binding(
                get: { model.settings.value.switchInputSourceAfterFix },
                set: { enabled in model.settings.mutate { $0.switchInputSourceAfterFix = enabled } }
            ))

            if let targetApp = model.frontmostApps.lastExternalApp,
               let bundleID = targetApp.bundleID,
               bundleID != Bundle.main.bundleIdentifier {
                let isManualOnly = model.settings.value.automation(for: bundleID) == .manualOnly
                Toggle("Manual only in \(targetApp.name)", isOn: Binding(
                    get: { isManualOnly },
                    set: { _ in model.toggleManualOnlyForFrontmostApp() }
                ))
            }

            HStack {
                Text("Manual hotkey")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Text(model.settings.value.convertHotkey.displayString)
                    .font(.caption.monospaced())
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 4))
            }
        }
    }

    private func latestConversionRow(_ item: FixSummary) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text("\(item.original) → \(item.replacement)")
                    .font(.caption.weight(.medium))
                    .lineLimit(1)
                Text(item.reverted ? "Reverted" : (item.origin == .auto ? "Auto-fixed" : "Manual"))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Ignore") {
                model.ignoreWord(item.original, learned: false)
            }
            .controlSize(.mini)
            .buttonStyle(.bordered)
            .disabled(model.settings.value.ignoreList.contains(item.original))
        }
    }

    private var footerActions: some View {
        HStack {
            SettingsLink {
                Text("Settings…")
            }
            .simultaneousGesture(TapGesture().onEnded {
                dismiss()
                NSApp.activate(ignoringOtherApps: true)
            })
            .controlSize(.small)

            Spacer()

            Button("Quit") {
                NSApplication.shared.terminate(nil)
            }
            .controlSize(.small)
        }
    }
}
