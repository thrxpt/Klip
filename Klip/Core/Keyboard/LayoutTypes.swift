import Foundation

nonisolated enum Script: String, Sendable, Hashable, Codable, CaseIterable {
    case latin
    case thai
}

nonisolated enum LayoutID: String, Sendable, Hashable, Codable, CaseIterable {
    case latinQWERTY
    case thaiKedmanee
    case thaiPattaChote

    var script: Script {
        self == .latinQWERTY ? .latin : .thai
    }

    var displayName: String {
        switch self {
        case .latinQWERTY: return "ABC (US)"
        case .thaiKedmanee: return "Thai Kedmanee"
        case .thaiPattaChote: return "Thai Pattachote"
        }
    }

    var tisSourceIDs: [String] {
        switch self {
        case .latinQWERTY:
            return ["com.apple.keylayout.ABC", "com.apple.keylayout.US"]
        case .thaiKedmanee:
            return ["com.apple.keylayout.Thai"]
        case .thaiPattaChote:
            return ["com.apple.keylayout.Thai-PattaChote"]
        }
    }

    static let thaiVariants: [LayoutID] = [.thaiKedmanee, .thaiPattaChote]
}

nonisolated struct LayoutPair: Sendable, Hashable, Codable {
    var latin: LayoutID = .latinQWERTY
    var thai: LayoutID

    init(latin: LayoutID = .latinQWERTY, thai: LayoutID = .thaiKedmanee) {
        self.latin = latin
        self.thai = thai
    }

    static let kedmanee = LayoutPair(thai: .thaiKedmanee)
    static let pattaChote = LayoutPair(thai: .thaiPattaChote)

    func other(than layout: LayoutID) -> LayoutID {
        layout.script == .latin ? thai : latin
    }

    func layout(for script: Script) -> LayoutID {
        script == .latin ? latin : thai
    }
}

nonisolated struct KeyStroke: Sendable, Hashable, Codable {
    var position: KeyPosition
    var shift: Bool
    var capsLock: Bool

    init(_ position: KeyPosition, shift: Bool = false, capsLock: Bool = false) {
        self.position = position
        self.shift = shift
        self.capsLock = capsLock
    }
}

nonisolated enum ConversionDirection: String, Sendable, Hashable, Codable {
    case latinToThai
    case thaiToLatin

    func sourceLayout(in pair: LayoutPair) -> LayoutID {
        self == .latinToThai ? pair.latin : pair.thai
    }

    func targetLayout(in pair: LayoutPair) -> LayoutID {
        self == .latinToThai ? pair.thai : pair.latin
    }
}
