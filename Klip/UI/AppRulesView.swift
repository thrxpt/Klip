import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct AppRulesView: View {
    @Bindable var model: AppModel

    var body: some View {
        let rules = model.settings.value.appRules

        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("App Rules")
                        .font(.title3.weight(.semibold))
                    Text("All apps auto-fix by default. Add an app to override its behavior.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer()

                Menu {
                    let apps = model.frontmostApps.runningUserApps().filter { app in
                        guard let bundleID = app.bundleID else { return false }
                        return bundleID != Bundle.main.bundleIdentifier &&
                            !rules.contains(where: { $0.bundleID == bundleID })
                    }

                    Section("Running Apps") {
                        if apps.isEmpty {
                            Text("No other running apps")
                        } else {
                            ForEach(apps, id: \.bundleID) { app in
                                Button(app.name) {
                                    model.setAutomation(.manualOnly, for: app)
                                }
                            }
                        }
                    }

                    Divider()

                    Button("Choose Application…") {
                        chooseAppPanel()
                    }
                } label: {
                    Label("Add App", systemImage: "plus")
                }
            }
            .padding([.top, .horizontal], 16)

            Divider()

            if rules.isEmpty {
                ContentUnavailableView(
                    "Auto-Fix Enabled Everywhere",
                    systemImage: "checkmark.circle",
                    description: Text("Use Add App above to set specific apps to Hotkey Only or Off.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    ForEach(rules) { rule in
                        HStack(spacing: 10) {
                            AppIconView(bundleID: rule.bundleID, size: 24)

                            Text(rule.displayName)
                                .font(.body.weight(.medium))
                                .lineLimit(1)
                                .help(rule.bundleID)

                            Spacer()

                            Picker("Mode", selection: Binding(
                                get: { rule.automation },
                                set: { newMode in
                                    model.settings.mutate { cfg in
                                        if let idx = cfg.appRules.firstIndex(where: { $0.bundleID == rule.bundleID }) {
                                            cfg.appRules[idx].automation = newMode
                                        }
                                    }
                                }
                            )) {
                                Text("Auto-fix").tag(Automation.auto)
                                Text("Hotkey Only").tag(Automation.manualOnly)
                                Text("Off").tag(Automation.off)
                            }
                            .labelsHidden()
                            .frame(width: 120)

                            Button(role: .destructive) {
                                model.settings.mutate { cfg in
                                    cfg.appRules.removeAll { $0.bundleID == rule.bundleID }
                                }
                            } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.borderless)
                            .help("Remove rule")
                        }
                        .padding(.vertical, 2)
                    }
                }
                .listStyle(.inset(alternatesRowBackgrounds: true))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            Divider()

            HStack {
                Text("\(rules.count) custom \(rules.count == 1 ? "rule" : "rules")")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Spacer()

                Button("Clear All") {
                    model.settings.mutate { $0.appRules.removeAll() }
                }
                .disabled(rules.isEmpty)
            }
            .padding([.horizontal, .bottom], 16)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func chooseAppPanel() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.applicationBundle]
        panel.allowsMultipleSelection = false
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        guard panel.runModal() == .OK,
              let url = panel.url,
              let bundle = Bundle(url: url),
              let bundleID = bundle.bundleIdentifier else {
            return
        }
        let name = (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
            ?? url.deletingPathExtension().lastPathComponent
        model.setAutomation(.manualOnly, for: AppIdentity(pid: 0, bundleID: bundleID, name: name))
    }
}
