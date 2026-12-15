import Foundation

nonisolated struct ScriptProfile: Sendable, Hashable {
    let thai: Int
    let latin: Int
    let neutral: Int

    init(_ text: String) {
        var th = 0
        var en = 0
        var other = 0
        for scalar in text.unicodeScalars {
            if Self.isThai(scalar) {
                th += 1
            } else if Self.isLatinLetter(scalar) {
                en += 1
            } else {
                other += 1
            }
        }
        self.thai = th
        self.latin = en
        self.neutral = other
    }

    var dominant: Script? {
        if thai > latin { return .thai }
        if latin > thai { return .latin }
        return nil
    }

    var hasMixedLetters: Bool {
        thai > 0 && latin > 0
    }

    static func isThai(_ scalar: Unicode.Scalar) -> Bool {
        (0x0E01...0x0E3A).contains(scalar.value) || (0x0E3F...0x0E5B).contains(scalar.value)
    }

    static func isLatinLetter(_ scalar: Unicode.Scalar) -> Bool {
        (0x41...0x5A).contains(scalar.value) || (0x61...0x7A).contains(scalar.value)
    }
}

nonisolated struct Conversion: Sendable, Hashable {
    let text: String
    let direction: ConversionDirection
    let unmappedCount: Int
}

nonisolated struct TextConverter: Sendable {
    let pair: LayoutPair

    init(pair: LayoutPair = .kedmanee) {
        self.pair = pair
    }

    func render(_ strokes: [KeyStroke], on layout: LayoutID) -> String {
        KeyboardLayout.named(layout).render(strokes)
    }

    func inferDirection(for text: String, fallback: ConversionDirection = .latinToThai) -> ConversionDirection {
        let profile = ScriptProfile(text)
        switch profile.dominant {
        case .thai:
            return .thaiToLatin
        case .latin:
            return .latinToThai
        case nil:
            return fallback
        }
    }

    func convert(_ text: String, direction: ConversionDirection? = nil) -> Conversion {
        let resolvedDirection = direction ?? inferDirection(for: text)
        let sourceLayout = KeyboardLayout.named(resolvedDirection.sourceLayout(in: pair))
        let targetLayout = KeyboardLayout.named(resolvedDirection.targetLayout(in: pair))

        var out = String.UnicodeScalarView()
        out.reserveCapacity(text.unicodeScalars.count)
        var unmapped = 0

        for scalar in text.unicodeScalars {
            if let stroke = sourceLayout.stroke(for: scalar),
               let mapped = targetLayout.scalar(for: stroke) {
                out.append(mapped)
            } else {
                out.append(scalar)
                unmapped += 1
            }
        }

        return Conversion(
            text: String(out),
            direction: resolvedDirection,
            unmappedCount: unmapped
        )
    }
}
