import Foundation
import Observation

@MainActor
@Observable
final class SettingsStore {
    private static let storageKey = "klip.settings.v1"

    private let defaults: UserDefaults
    private(set) var value: KlipSettings
    var onChange: ((KlipSettings) -> Void)?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.storageKey),
           let decoded = try? JSONDecoder().decode(KlipSettings.self, from: data) {
            self.value = decoded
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
