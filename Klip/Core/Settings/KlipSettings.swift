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

    static let defaults: [AppRule] = []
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

    @discardableResult
    mutating func add(_ text: String, learned: Bool, date: Date = Date()) -> Bool {
        let key = Self.normalize(text)
        guard !key.isEmpty else { return false }
        if let idx = entries.firstIndex(where: { $0.text == key }) {
            entries[idx] = Entry(text: key, learned: entries[idx].learned && learned, date: date)
            return false
        } else {
            entries.insert(Entry(text: key, learned: learned, date: date), at: 0)
            return true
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
        return trimmed.lowercased()
    }
}

nonisolated struct CustomDictionary: Sendable, Codable, Hashable, Lexicon {
    nonisolated enum ValidationError: Error, Sendable, Hashable {
        case empty
        case tooShort
        case noLetters
        case mixedScript
        case containsWhitespace

        var message: String {
            switch self {
            case .empty:
                return "Enter a word to add."
            case .tooShort:
                return "Word must be at least 2 characters."
            case .noLetters:
                return "Word must contain Thai or English letters."
            case .mixedScript:
                return "Mix of Thai and English letters is not supported."
            case .containsWhitespace:
                return "Spaces are not allowed inside a single dictionary word."
            }
        }
    }

    nonisolated struct Entry: Sendable, Codable, Hashable, Identifiable {
        var text: String
        var script: Script
        var date: Date

        var id: String {
            "\(script.rawValue):\(CustomDictionary.normalize(text, script: script))"
        }
    }

    private enum CodingKeys: String, CodingKey {
        case entries
    }

    private(set) var entries: [Entry] = []
    private var thaiIndex: Set<String> = []
    private var latinIndex: Set<String> = []

    var isEmpty: Bool {
        entries.isEmpty
    }

    init(entries: [Entry] = []) {
        self.entries = entries
        rebuildIndex()
    }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.entries = try c.decodeIfPresent([Entry].self, forKey: .entries) ?? []
        rebuildIndex()
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(entries, forKey: .entries)
    }

    static func == (lhs: CustomDictionary, rhs: CustomDictionary) -> Bool {
        lhs.entries == rhs.entries
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(entries)
    }

    func contains(_ word: String, script: Script) -> Bool {
        if isEmpty { return false }
        let key = Self.normalize(word, script: script)
        guard !key.isEmpty else { return false }
        switch script {
        case .thai:
            return thaiIndex.contains(key)
        case .latin:
            return latinIndex.contains(key)
        }
    }

    func hasLatinPrefix(_ prefix: String) -> Bool {
        guard !latinIndex.isEmpty else { return false }
        let key = Self.normalize(prefix, script: .latin)
        guard !key.isEmpty else { return false }
        return latinIndex.contains { $0.hasPrefix(key) }
    }

    @discardableResult
    mutating func add(_ raw: String, date: Date = Date()) -> Result<Entry, ValidationError> {
        switch Self.validate(raw) {
        case .failure(let error):
            return .failure(error)
        case .success(let (displayText, script)):
            let key = Self.normalize(displayText, script: script)
            let entry = Entry(text: displayText, script: script, date: date)
            if let idx = entries.firstIndex(where: { $0.script == script && Self.normalize($0.text, script: script) == key }) {
                entries[idx] = entry
            } else {
                entries.insert(entry, at: 0)
            }
            insertIntoIndex(key, script: script)
            return .success(entry)
        }
    }

    mutating func addBulk(
        _ rawInput: String,
        date: Date = Date()
    ) -> (added: [Entry], rejected: [(token: String, error: ValidationError)]) {
        let separators = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ","))
        let tokens = rawInput.components(separatedBy: separators).filter { !$0.isEmpty }
        var added: [Entry] = []
        var rejected: [(token: String, error: ValidationError)] = []

        for token in tokens {
            switch add(token, date: date) {
            case .success(let entry):
                added.append(entry)
            case .failure(let error):
                rejected.append((token: token, error: error))
            }
        }
        return (added, rejected)
    }

    mutating func remove(_ text: String, script: Script? = nil) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if let script {
            let key = Self.normalize(trimmed, script: script)
            entries.removeAll { $0.script == script && Self.normalize($0.text, script: script) == key }
        } else {
            let thaiKey = Self.normalize(trimmed, script: .thai)
            let latinKey = Self.normalize(trimmed, script: .latin)
            entries.removeAll { entry in
                let key = entry.script == .thai ? thaiKey : latinKey
                return Self.normalize(entry.text, script: entry.script) == key
            }
        }
        rebuildIndex()
    }

    mutating func removeAll() {
        entries.removeAll()
        thaiIndex.removeAll()
        latinIndex.removeAll()
    }

    static func normalize(_ text: String, script: Script) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        switch script {
        case .thai:
            return trimmed.precomposedStringWithCanonicalMapping
        case .latin:
            return trimmed.lowercased()
        }
    }

    static func validate(_ raw: String) -> Result<(displayText: String, script: Script), ValidationError> {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return .failure(.empty)
        }
        if trimmed.unicodeScalars.contains(where: { CharacterSet.whitespacesAndNewlines.contains($0) }) {
            return .failure(.containsWhitespace)
        }
        guard trimmed.unicodeScalars.count >= 2 else {
            return .failure(.tooShort)
        }
        let profile = ScriptProfile(trimmed)
        if profile.hasMixedLetters {
            return .failure(.mixedScript)
        }
        if profile.thai > 0 {
            return .success((trimmed.precomposedStringWithCanonicalMapping, .thai))
        }
        if profile.latin > 0 {
            return .success((trimmed, .latin))
        }
        return .failure(.noLetters)
    }

    private mutating func insertIntoIndex(_ key: String, script: Script) {
        switch script {
        case .thai:
            thaiIndex.insert(key)
        case .latin:
            latinIndex.insert(key)
        }
    }

    private mutating func rebuildIndex() {
        thaiIndex.removeAll(keepingCapacity: true)
        latinIndex.removeAll(keepingCapacity: true)
        for entry in entries {
            insertIntoIndex(Self.normalize(entry.text, script: entry.script), script: entry.script)
        }
    }
}

nonisolated struct KlipSettings: Sendable, Codable, Hashable {
    var schemaVersion: Int = 3
    var autoFixEnabled: Bool = true
    var instantAutoFix: Bool = true
    var typoAutoFixEnabled: Bool = true
    var showConversionPopup: Bool = true
    var notifyOnAutoLearn: Bool = true
    var autoFixThreshold: Confidence = .medium
    var revertOnBackspace: Bool = true
    var switchInputSourceAfterFix: Bool = true
    var layoutPair: LayoutPair = .kedmanee
    var convertHotkey: Hotkey = .defaultConvert
    var appRules: [AppRule] = AppRule.defaults
    var ignoreList: IgnoreList = IgnoreList()
    var customDictionary: CustomDictionary = CustomDictionary()
    var automaticallyCheckForUpdates: Bool = true

    static let `default` = KlipSettings()

    init(
        schemaVersion: Int = 3,
        autoFixEnabled: Bool = true,
        instantAutoFix: Bool = true,
        typoAutoFixEnabled: Bool = true,
        showConversionPopup: Bool = true,
        notifyOnAutoLearn: Bool = true,
        autoFixThreshold: Confidence = .medium,
        revertOnBackspace: Bool = true,
        switchInputSourceAfterFix: Bool = true,
        layoutPair: LayoutPair = .kedmanee,
        convertHotkey: Hotkey = .defaultConvert,
        appRules: [AppRule] = AppRule.defaults,
        ignoreList: IgnoreList = IgnoreList(),
        customDictionary: CustomDictionary = CustomDictionary(),
        automaticallyCheckForUpdates: Bool = true
    ) {
        self.schemaVersion = schemaVersion
        self.autoFixEnabled = autoFixEnabled
        self.instantAutoFix = instantAutoFix
        self.typoAutoFixEnabled = typoAutoFixEnabled
        self.showConversionPopup = showConversionPopup
        self.notifyOnAutoLearn = notifyOnAutoLearn
        self.autoFixThreshold = autoFixThreshold
        self.revertOnBackspace = revertOnBackspace
        self.switchInputSourceAfterFix = switchInputSourceAfterFix
        self.layoutPair = layoutPair
        self.convertHotkey = convertHotkey
        self.appRules = appRules
        self.ignoreList = ignoreList
        self.customDictionary = customDictionary
        self.automaticallyCheckForUpdates = automaticallyCheckForUpdates
    }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 3
        self.autoFixEnabled = try c.decodeIfPresent(Bool.self, forKey: .autoFixEnabled) ?? true
        self.instantAutoFix = try c.decodeIfPresent(Bool.self, forKey: .instantAutoFix) ?? true
        self.typoAutoFixEnabled = try c.decodeIfPresent(Bool.self, forKey: .typoAutoFixEnabled) ?? true
        self.showConversionPopup = try c.decodeIfPresent(Bool.self, forKey: .showConversionPopup) ?? true
        self.notifyOnAutoLearn = try c.decodeIfPresent(Bool.self, forKey: .notifyOnAutoLearn) ?? true
        self.autoFixThreshold = try c.decodeIfPresent(Confidence.self, forKey: .autoFixThreshold) ?? .medium
        self.revertOnBackspace = try c.decodeIfPresent(Bool.self, forKey: .revertOnBackspace) ?? true
        self.switchInputSourceAfterFix = try c.decodeIfPresent(Bool.self, forKey: .switchInputSourceAfterFix) ?? true
        self.layoutPair = try c.decodeIfPresent(LayoutPair.self, forKey: .layoutPair) ?? .kedmanee
        self.convertHotkey = try c.decodeIfPresent(Hotkey.self, forKey: .convertHotkey) ?? .defaultConvert
        self.appRules = try c.decodeIfPresent([AppRule].self, forKey: .appRules) ?? AppRule.defaults
        self.ignoreList = try c.decodeIfPresent(IgnoreList.self, forKey: .ignoreList) ?? IgnoreList()
        self.customDictionary = try c.decodeIfPresent(CustomDictionary.self, forKey: .customDictionary) ?? CustomDictionary()
        self.automaticallyCheckForUpdates = try c.decodeIfPresent(Bool.self, forKey: .automaticallyCheckForUpdates) ?? true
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
