import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct AppRulesView: View {
    @Bindable var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Application Rules")
                        .font(.title2.weight(.semibold))
                    Text("Control whether Klip fixes automatically, only via hotkey, or stays off per application.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
            }
            .padding([.top, .horizontal], 16)

            if model.settings.value.appRules.isEmpty {
                ContentUnavailableView(
                    "No Application Rules",
                    systemImage: "app.badge.checkmark",
                    description: Text("All apps use automatic mode by default. Add an app below to restrict it.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    ForEach(model.settings.value.appRules) { rule in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(rule.displayName)
                                    .font(.body.weight(.medium))
                                Text(rule.bundleID)
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.secondary)
                            }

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
                                ForEach(Automation.allCases, id: \.self) { mode in
                                    Text(mode.displayName).tag(mode)
                                }
                            }
                            .labelsHidden()
                            .frame(width: 130)

                            Button(role: .destructive) {
                                model.settings.mutate { cfg in
                                    cfg.appRules.removeAll { $0.bundleID == rule.bundleID }
                                }
                            } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.borderless)
                        }
                        .padding(.vertical, 2)
                    }
                }
                .listStyle(.inset(alternatesRowBackgrounds: true))
            }

            HStack {
                Menu("Add Running App…") {
                    let apps = model.frontmostApps.runningUserApps().filter { app in
                        guard let bundleID = app.bundleID else { return false }
                        return bundleID != Bundle.main.bundleIdentifier &&
                            !model.settings.value.appRules.contains(where: { $0.bundleID == bundleID })
                    }
                    if apps.isEmpty {
                        Text("All running apps already have rules")
                    } else {
                        ForEach(apps, id: \.bundleID) { app in
                            Button(app.name) {
                                model.setAutomation(.manualOnly, for: app)
                            }
                        }
                    }
                }

                Button("Choose App…") {
                    chooseAppPanel()
                }

                Spacer()

                Button("Clear All") {
                    model.settings.mutate { $0.appRules.removeAll() }
                }
                .disabled(model.settings.value.appRules.isEmpty)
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
