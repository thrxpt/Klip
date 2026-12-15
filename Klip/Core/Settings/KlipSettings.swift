import Foundation

nonisolated enum Automation: String, Sendable, Codable, CaseIterable {
    case auto
    case manualOnly
    case off

    var displayName: String {
        switch self {
        case .auto: return "Auto"
        case .manualOnly: return "Manual Only"
        case .off: return "Off"
        }
    }
}

nonisolated struct AppRule: Sendable, Codable, Hashable, Identifiable {
    var bundleID: String
    var displayName: String
    var automation: Automation

    var id: String { bundleID }

    static let defaults: [AppRule] = [
        AppRule(bundleID: "com.apple.Terminal", displayName: "Terminal", automation: .manualOnly),
        AppRule(bundleID: "com.googlecode.iterm2", displayName: "iTerm2", automation: .manualOnly),
        AppRule(bundleID: "com.apple.dt.Xcode", displayName: "Xcode", automation: .manualOnly),
        AppRule(bundleID: "com.microsoft.VSCode", displayName: "Visual Studio Code", automation: .manualOnly),
        AppRule(bundleID: "com.todesktop.230313mzl4w4u92", displayName: "Cursor", automation: .manualOnly),
    ]
}

nonisolated struct ModifierSet: OptionSet, Sendable, Codable, Hashable {
    let rawValue: UInt8

    init(rawValue: UInt8) {
        self.rawValue = rawValue
    }

    static let command = ModifierSet(rawValue: 1 << 0)
    static let option = ModifierSet(rawValue: 1 << 1)
    static let control = ModifierSet(rawValue: 1 << 2)
    static let shift = ModifierSet(rawValue: 1 << 3)

    var symbolString: String {
        var out = ""
        if contains(.control) { out += "⌃" }
        if contains(.option) { out += "⌥" }
        if contains(.shift) { out += "⇧" }
        if contains(.command) { out += "⌘" }
        return out
    }
}

nonisolated struct Hotkey: Sendable, Codable, Hashable {
    var keyCode: UInt16
    var modifiers: ModifierSet
    var keyDisplay: String

    init(keyCode: UInt16, modifiers: ModifierSet, keyDisplay: String) {
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.keyDisplay = keyDisplay
    }

    init(_ position: KeyPosition, modifiers: ModifierSet) {
        self.keyCode = position.rawValue
        self.modifiers = modifiers
        self.keyDisplay = position.displayName
    }

    var displayString: String {
        modifiers.symbolString + keyDisplay
    }

    static let shiftBackspace = Hotkey(keyCode: 51, modifiers: [.shift], keyDisplay: "⌫")
    static let optionCommandK = Hotkey(.k, modifiers: [.option, .command])
    static let ctrlShiftSpace = Hotkey(keyCode: 49, modifiers: [.control, .shift], keyDisplay: "Space")
    static let defaultConvert = shiftBackspace
}

nonisolated struct IgnoreList: Sendable, Codable, Hashable {
    struct Entry: Sendable, Codable, Hashable, Identifiable {
        var text: String
        var learned: Bool
        var date: Date

        var id: String { text }
    }

    private(set) var entries: [Entry] = []

    init(entries: [Entry] = []) {
        self.entries = entries
    }

    func contains(_ text: String) -> Bool {
        let key = Self.normalize(text)
        guard !key.isEmpty else { return false }
        return entries.contains { $0.text == key }
    }

    mutating func add(_ text: String, learned: Bool, date: Date = Date()) {
        let key = Self.normalize(text)
        guard !key.isEmpty else { return }
        if let idx = entries.firstIndex(where: { $0.text == key }) {
            entries[idx] = Entry(text: key, learned: entries[idx].learned && learned, date: date)
        } else {
            entries.insert(Entry(text: key, learned: learned, date: date), at: 0)
        }
    }

    mutating func remove(_ text: String) {
        let key = Self.normalize(text)
        entries.removeAll { $0.text == key }
    }

    static func normalize(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if ScriptProfile(trimmed).thai > 0 {
            return trimmed.precomposedStringWithCanonicalMapping
        }
        return LatinOrthography.core(of: trimmed).lowercased()
    }
}

nonisolated struct KlipSettings: Sendable, Codable, Hashable {
    var schemaVersion: Int = 2
    var autoFixEnabled: Bool = true
    var instantAutoFix: Bool = true
    var autoFixThreshold: Confidence = .medium
    var revertOnBackspace: Bool = true
    var switchInputSourceAfterFix: Bool = true
    var layoutPair: LayoutPair = .kedmanee
    var convertHotkey: Hotkey = .defaultConvert
    var appRules: [AppRule] = AppRule.defaults
    var ignoreList: IgnoreList = IgnoreList()

    static let `default` = KlipSettings()

    func automation(for bundleID: String?) -> Automation {
        let ruleAutomation: Automation
        if let bundleID,
           let rule = appRules.first(where: { $0.bundleID == bundleID }) {
            ruleAutomation = rule.automation
        } else {
            ruleAutomation = .auto
        }

        if !autoFixEnabled && ruleAutomation == .auto {
            return .manualOnly
        }
        return ruleAutomation
    }
}
