import AppKit
import SwiftUI

struct AboutSettingsView: View {
    @Bindable var model: AppModel
    @Environment(\.openURL) private var openURL

    var body: some View {
        Form {
            Section {
                HStack(spacing: 14) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 56, height: 56)
                        .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: 3) {
                        Text("Klip")
                            .font(.title2.weight(.semibold))
                        Text("Version \(model.updater.formattedCurrentVersion) (\(model.updater.currentBuildString))")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        Text("Fix Thai & English text typed on the wrong keyboard layout.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 4)
            }

            Section("Updates") {
                HStack(spacing: 10) {
                    updateStatusRow
                    Spacer()
                    Button("Check for Updates") {
                        model.updater.checkForUpdates()
                    }
                    .disabled(!model.updater.canCheckForUpdates || model.updater.isChecking)
                }

                if case .updateAvailable(let update, _) = model.updater.status {
                    HStack {
                        Text("Latest release: \(update.displayTag)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Install Update") {
                            model.updater.checkForUpdates()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }
                }

                Toggle(isOn: Binding(
                    get: { model.settings.value.automaticallyCheckForUpdates },
                    set: { enabled in model.settings.mutate { $0.automaticallyCheckForUpdates = enabled } }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Automatically check for updates")
                        Text("Periodically checks for updates in the background.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .disabled(!model.updater.isConfigured)
            }

            Section("Links") {
                HStack {
                    Text("GitHub Repository")
                    Spacer()
                    Button("Open") {
                        openURL(UpdateChecker.repositoryURL)
                    }
                    .buttonStyle(.link)
                }

                HStack {
                    Text("Release Notes")
                    Spacer()
                    Button("View Releases") {
                        openURL(UpdateChecker.releasesPageURL)
                    }
                    .buttonStyle(.link)
                }
            }
        }
        .formStyle(.grouped)
        .padding(.vertical, 8)
    }

    @ViewBuilder
    private var updateStatusRow: some View {
        switch model.updater.status {
        case .idle:
            VStack(alignment: .leading, spacing: 2) {
                Text("Software Update")
                if let lastCheckedAt = model.updater.lastCheckedAt {
                    Text("Last checked \(lastCheckedAt.formatted(date: .abbreviated, time: .shortened))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Text("Not checked yet")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

        case .checking:
            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                Text("Checking for updates…")
                    .foregroundStyle(.secondary)
            }

        case .upToDate(let current, let checkedAt):
            HStack(spacing: 8) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Klip v\(current) is up to date")
                    Text("Checked \(checkedAt.formatted(date: .abbreviated, time: .shortened))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

        case .updateAvailable(let update, let checkedAt):
            HStack(spacing: 8) {
                Image(systemName: "arrow.down.circle.fill")
                    .foregroundStyle(.blue)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Update available (\(update.displayTag))")
                    Text("Checked \(checkedAt.formatted(date: .abbreviated, time: .shortened))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

        case .notConfigured:
            HStack(spacing: 8) {
                Image(systemName: "info.circle")
                    .foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Automatic updates unavailable")
                    Text("This build does not have a Sparkle signing key configured.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

        case .failed(let message):
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Update check failed")
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}
