import Foundation
import Observation

@MainActor
@Observable
final class SettingsStore {
    private static let storageKey = "klip.settings.v2"
    private static let legacyDefaultBundleIDs: Set<String> = [
        "com.apple.Terminal",
        "com.googlecode.iterm2",
        "com.apple.dt.Xcode",
        "com.microsoft.VSCode",
        "com.todesktop.230313mzl4w4u92",
    ]

    private let defaults: UserDefaults
    private(set) var value: KlipSettings
    var onChange: ((KlipSettings) -> Void)?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.storageKey),
           var decoded = try? JSONDecoder().decode(KlipSettings.self, from: data) {
            var needsPersist = false
            if decoded.schemaVersion < 3 {
                decoded.appRules.removeAll { rule in
                    Self.legacyDefaultBundleIDs.contains(rule.bundleID) && rule.automation == .manualOnly
                }
                decoded.schemaVersion = 3
                needsPersist = true
            }
            self.value = decoded
            if needsPersist {
                persist()
            }
        } else {
            self.value = .default
        }
    }

    func mutate(_ transform: (inout KlipSettings) -> Void) {
        var copy = value
        transform(&copy)
        guard copy != value else { return }
        value = copy
        persist()
        onChange?(copy)
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(value) {
            defaults.set(data, forKey: Self.storageKey)
        }
    }
}
