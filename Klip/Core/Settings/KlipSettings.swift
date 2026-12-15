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
    var showConversionPopup: Bool = true
    var autoFixThreshold: Confidence = .medium
    var revertOnBackspace: Bool = true
    var switchInputSourceAfterFix: Bool = true
    var layoutPair: LayoutPair = .kedmanee
    var convertHotkey: Hotkey = .defaultConvert
    var appRules: [AppRule] = AppRule.defaults
    var ignoreList: IgnoreList = IgnoreList()

    static let `default` = KlipSettings()

    init(
        schemaVersion: Int = 2,
        autoFixEnabled: Bool = true,
        instantAutoFix: Bool = true,
        showConversionPopup: Bool = true,
        autoFixThreshold: Confidence = .medium,
        revertOnBackspace: Bool = true,
        switchInputSourceAfterFix: Bool = true,
        layoutPair: LayoutPair = .kedmanee,
        convertHotkey: Hotkey = .defaultConvert,
        appRules: [AppRule] = AppRule.defaults,
        ignoreList: IgnoreList = IgnoreList()
    ) {
        self.schemaVersion = schemaVersion
        self.autoFixEnabled = autoFixEnabled
        self.instantAutoFix = instantAutoFix
        self.showConversionPopup = showConversionPopup
        self.autoFixThreshold = autoFixThreshold
        self.revertOnBackspace = revertOnBackspace
        self.switchInputSourceAfterFix = switchInputSourceAfterFix
        self.layoutPair = layoutPair
        self.convertHotkey = convertHotkey
        self.appRules = appRules
        self.ignoreList = ignoreList
    }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 2
        self.autoFixEnabled = try c.decodeIfPresent(Bool.self, forKey: .autoFixEnabled) ?? true
        self.instantAutoFix = try c.decodeIfPresent(Bool.self, forKey: .instantAutoFix) ?? true
        self.showConversionPopup = try c.decodeIfPresent(Bool.self, forKey: .showConversionPopup) ?? true
        self.autoFixThreshold = try c.decodeIfPresent(Confidence.self, forKey: .autoFixThreshold) ?? .medium
        self.revertOnBackspace = try c.decodeIfPresent(Bool.self, forKey: .revertOnBackspace) ?? true
        self.switchInputSourceAfterFix = try c.decodeIfPresent(Bool.self, forKey: .switchInputSourceAfterFix) ?? true
        self.layoutPair = try c.decodeIfPresent(LayoutPair.self, forKey: .layoutPair) ?? .kedmanee
        self.convertHotkey = try c.decodeIfPresent(Hotkey.self, forKey: .convertHotkey) ?? .defaultConvert
        self.appRules = try c.decodeIfPresent([AppRule].self, forKey: .appRules) ?? AppRule.defaults
        self.ignoreList = try c.decodeIfPresent(IgnoreList.self, forKey: .ignoreList) ?? IgnoreList()
    }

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
