import Foundation

nonisolated enum Violation: Sendable, Hashable, CustomStringConvertible {
    case markWithoutBase(Unicode.Scalar)
    case stackedMarks(Unicode.Scalar, Unicode.Scalar)
    case leadingVowelNotFollowedByConsonant(Unicode.Scalar)
    case followingVowelMisplaced(Unicode.Scalar)
    case thaiDigitInsideWord
    case unmatchedSymbolInThai(Unicode.Scalar)
    case symbolBetweenLetters(Unicode.Scalar)
    case digitBetweenLetters

    var description: String {
        switch self {
        case .markWithoutBase(let s):
            return "combining mark '\(s)' without base consonant"
        case .stackedMarks(let a, let b):
            return "invalid mark sequence '\(a)\(b)'"
        case .leadingVowelNotFollowedByConsonant(let s):
            return "leading vowel '\(s)' is not followed by a consonant"
        case .followingVowelMisplaced(let s):
            return "following vowel '\(s)' in invalid position"
        case .thaiDigitInsideWord:
            return "Thai digits mixed with Thai letters"
        case .unmatchedSymbolInThai(let s):
            return "ASCII symbol '\(s)' inside Thai token"
        case .symbolBetweenLetters(let s):
            return "symbol '\(s)' inside Latin word"
        case .digitBetweenLetters:
            return "digits mixed into Latin letters"
        }
    }
}

nonisolated enum StructureVerdict: Sendable, Hashable {
    case valid
    case violation(Violation)

    var isValid: Bool {
        if case .valid = self { return true }
        return false
    }
}

nonisolated enum ThaiOrthography {
    private static let leadingVowels: Set<UInt32> = [0x0E40, 0x0E41, 0x0E42, 0x0E43, 0x0E44] // เ แ โ ไ ใ
    private static let upperLowerVowels: Set<UInt32> = [0x0E31, 0x0E34, 0x0E35, 0x0E36, 0x0E37, 0x0E38, 0x0E39, 0x0E3A, 0x0E4D] // ั ิ ี ึ ื ุ ู ฺ ํ
    private static let toneMarks: Set<UInt32> = [0x0E48, 0x0E49, 0x0E4A, 0x0E4B] // ่ ้ ๊ ๋
    private static let diacritics: Set<UInt32> = [0x0E47, 0x0E4C] // ็ ์
    private static let saraAm: UInt32 = 0x0E33 // ำ
    private static let saraA: UInt32 = 0x0E30 // ะ
    private static let saraAa: UInt32 = 0x0E32 // า
    private static let lakkhangyao: UInt32 = 0x0E45 // ๅ
    private static let maiYamok: UInt32 = 0x0E46 // ๆ
    private static let paiyannoi: UInt32 = 0x0E2F // ฯ

    static func isConsonant(_ s: Unicode.Scalar) -> Bool {
        (0x0E01...0x0E2E).contains(s.value)
    }

    static func isLeadingVowel(_ s: Unicode.Scalar) -> Bool {
        leadingVowels.contains(s.value)
    }

    static func isUpperLowerVowel(_ s: Unicode.Scalar) -> Bool {
        upperLowerVowels.contains(s.value)
    }

    static func isToneMark(_ s: Unicode.Scalar) -> Bool {
        toneMarks.contains(s.value)
    }

    static func isDiacritic(_ s: Unicode.Scalar) -> Bool {
        diacritics.contains(s.value)
    }

    static func isCombiningMark(_ s: Unicode.Scalar) -> Bool {
        isUpperLowerVowel(s) || isToneMark(s) || isDiacritic(s)
    }

    static func isThaiDigit(_ s: Unicode.Scalar) -> Bool {
        (0x0E50...0x0E59).contains(s.value)
    }

    /// Strips only matched outer quotes/parentheses so `"สวัสดี"` passes while `"นพสก` retains its unmatched `"`.
    static func stripBalancedOuterPunctuation(_ text: String) -> String {
        var scalars = Array(text.unicodeScalars)
        let pairs: [(Unicode.Scalar, Unicode.Scalar)] = [
            ("\"", "\""), ("(", ")"), ("[", "]"), ("'", "'")
        ]
        var changed = true
        while changed, scalars.count >= 2 {
            changed = false
            for (open, close) in pairs {
                if scalars.first == open && scalars.last == close {
                    scalars.removeFirst()
                    scalars.removeLast()
                    changed = true
                    break
                }
            }
        }
        return String(String.UnicodeScalarView(scalars))
    }

    static func check(_ text: String) -> StructureVerdict {
        validate(text, allowIncompletePrefix: false)
    }

    /// Validates partial typed input without rejecting an incomplete trailing leading vowel (e.g. `กาแ` while typing `กาแฟ`)
    /// or a single opening quote/bracket at index 0.
    static func checkPrefix(_ text: String) -> StructureVerdict {
        validate(text, allowIncompletePrefix: true)
    }

    private static func validate(_ text: String, allowIncompletePrefix: Bool) -> StructureVerdict {
        var working = stripBalancedOuterPunctuation(text)
        if allowIncompletePrefix, let first = working.unicodeScalars.first, first == "\"" || first == "(" || first == "[" {
            working = String(working.unicodeScalars.dropFirst())
        }
        let scalars = Array(working.unicodeScalars)
        guard !scalars.isEmpty else { return .valid }

        let allThaiDigits = scalars.allSatisfy(isThaiDigit)
        if allThaiDigits { return .valid }

        if scalars.contains(where: isThaiDigit) {
            return .violation(.thaiDigitInsideWord)
        }

        enum Role {
            case consonant
            case leadingVowel
            case upperLowerVowel
            case toneMark
            case diacritic
            case saraAm
            case saraAa
            case saraA
            case punctuation
        }

        var prevRole: Role?
        var prevScalar: Unicode.Scalar?

        for (index, scalar) in scalars.enumerated() {
            let v = scalar.value

            // ASCII punctuation or digits embedded in a Thai token indicate wrong-layout Latin symbols/caps (e.g. "นพสก).
            if v < 0x80 && v != 0x20 {
                return .violation(.unmatchedSymbolInThai(scalar))
            }

            if isConsonant(scalar) {
                prevRole = .consonant
                prevScalar = scalar
                continue
            }

            if isLeadingVowel(scalar) {
                if index == scalars.count - 1 {
                    if allowIncompletePrefix {
                        prevRole = .leadingVowel
                        prevScalar = scalar
                        continue
                    }
                    return .violation(.leadingVowelNotFollowedByConsonant(scalar))
                }
                let next = scalars[index + 1]
                if !isConsonant(next) {
                    return .violation(.leadingVowelNotFollowedByConsonant(scalar))
                }
                prevRole = .leadingVowel
                prevScalar = scalar
                continue
            }

            if isUpperLowerVowel(scalar) {
                guard let prev = prevRole else {
                    return .violation(.markWithoutBase(scalar))
                }
                switch prev {
                case .consonant:
                    break
                case .upperLowerVowel, .toneMark, .diacritic, .saraAm, .saraAa, .saraA, .punctuation:
                    return .violation(.stackedMarks(prevScalar!, scalar))
                case .leadingVowel:
                    return .violation(.leadingVowelNotFollowedByConsonant(prevScalar!))
                }
                prevRole = .upperLowerVowel
                prevScalar = scalar
                continue
            }

            if isToneMark(scalar) {
                guard let prev = prevRole else {
                    return .violation(.markWithoutBase(scalar))
                }
                switch prev {
                case .consonant, .upperLowerVowel:
                    break
                case .toneMark, .diacritic, .saraAm, .saraAa, .saraA, .punctuation:
                    return .violation(.stackedMarks(prevScalar!, scalar))
                case .leadingVowel:
                    return .violation(.leadingVowelNotFollowedByConsonant(prevScalar!))
                }
                prevRole = .toneMark
                prevScalar = scalar
                continue
            }

            if isDiacritic(scalar) {
                guard let prev = prevRole, let pScalar = prevScalar else {
                    return .violation(.markWithoutBase(scalar))
                }
                switch prev {
                case .consonant:
                    break
                case .upperLowerVowel:
                    // Allow Pali/Sanskrit loan endings like สิทธิ์ (ิ + ์) and พันธุ์ (ุ + ์).
                    if v == 0x0E4C && (pScalar.value == 0x0E34 || pScalar.value == 0x0E38) {
                        break
                    }
                    return .violation(.stackedMarks(pScalar, scalar))
                case .toneMark, .diacritic, .saraAm, .saraAa, .saraA, .punctuation:
                    return .violation(.stackedMarks(pScalar, scalar))
                case .leadingVowel:
                    return .violation(.leadingVowelNotFollowedByConsonant(pScalar))
                }
                prevRole = .diacritic
                prevScalar = scalar
                continue
            }

            if v == saraAm {
                guard let prev = prevRole, let pScalar = prevScalar else {
                    return .violation(.followingVowelMisplaced(scalar))
                }
                switch prev {
                case .consonant, .toneMark:
                    // Allows both ทำ (consonant + ำ) and น้ำ (consonant + toneMark + ำ).
                    break
                case .leadingVowel:
                    return .violation(.leadingVowelNotFollowedByConsonant(pScalar))
                default:
                    return .violation(.followingVowelMisplaced(scalar))
                }
                prevRole = .saraAm
                prevScalar = scalar
                continue
            }

            if v == saraAa || v == lakkhangyao {
                guard let prev = prevRole, let pScalar = prevScalar else {
                    return .violation(.followingVowelMisplaced(scalar))
                }
                switch prev {
                case .consonant, .toneMark, .diacritic:
                    break
                case .leadingVowel:
                    return .violation(.leadingVowelNotFollowedByConsonant(pScalar))
                default:
                    return .violation(.followingVowelMisplaced(scalar))
                }
                prevRole = .saraAa
                prevScalar = scalar
                continue
            }

            if v == saraA {
                guard let prev = prevRole, let pScalar = prevScalar else {
                    return .violation(.followingVowelMisplaced(scalar))
                }
                switch prev {
                case .consonant, .upperLowerVowel, .toneMark, .saraAa, .saraAm:
                    break
                case .leadingVowel:
                    return .violation(.leadingVowelNotFollowedByConsonant(pScalar))
                default:
                    return .violation(.followingVowelMisplaced(scalar))
                }
                prevRole = .saraA
                prevScalar = scalar
                continue
            }

            if v == maiYamok || v == paiyannoi {
                guard prevRole != nil else {
                    return .violation(.markWithoutBase(scalar))
                }
                prevRole = .punctuation
                prevScalar = scalar
                continue
            }

            prevRole = .punctuation
            prevScalar = scalar
        }

        return .valid
    }
}

nonisolated enum LatinOrthography {
    private static let leadingEdgeScalars: Set<UInt32> = Set("\"'([{".unicodeScalars.map(\.value))
    private static let trailingEdgeScalars: Set<UInt32> = Set(".,!?;:'\")]}".unicodeScalars.map(\.value))

    static func core(of text: String) -> String {
        var scalars = Array(text.unicodeScalars)
        while let first = scalars.first, leadingEdgeScalars.contains(first.value) {
            scalars.removeFirst()
        }
        while let last = scalars.last, trailingEdgeScalars.contains(last.value) {
            scalars.removeLast()
        }
        return String(String.UnicodeScalarView(scalars))
    }

    static func isProtected(_ text: String, lexicon: (any Lexicon)? = nil) -> String? {
        if ScriptProfile(text).hasMixedLetters {
            return "mixed Thai and Latin letters"
        }

        let lowered = text.lowercased()
        if lowered.contains("://") || lowered.hasPrefix("www.") {
            return "URL"
        }
        if let atIndex = text.firstIndex(of: "@"),
           atIndex != text.startIndex,
           text.index(after: atIndex) != text.endIndex {
            return "email"
        }
        if text.hasPrefix("/") || text.hasPrefix("./") || text.hasPrefix("../") || text.hasPrefix("~/") {
            return "file path"
        }

        let trimmed = core(of: text)
        let scalars = Array(trimmed.unicodeScalars)
        guard !scalars.isEmpty else { return nil }

        // Pure numbers and formatted versions/decimals (e.g. 5555, 1,234.56).
        let isNumericLike = scalars.allSatisfy { s in
            (0x30...0x39).contains(s.value) || s == "." || s == "," || s == ":" || s == "-" || s == "%"
        } && scalars.contains { (0x30...0x39).contains($0.value) }
        if isNumericLike {
            return "numeric value"
        }

        // ALL-CAPS acronyms (JSON, API, URL, WFH). Single uppercase letter is not protected.
        let letterScalars = scalars.filter { ScriptProfile.isLatinLetter($0) }
        if letterScalars.count >= 2 && letterScalars.count <= 10 &&
            scalars.allSatisfy({ (0x41...0x5A).contains($0.value) || (0x30...0x39).contains($0.value) }) {
            return "ALL-CAPS acronym"
        }

        // snake_case identifier (e.g. foo_bar) when '_' joins pure ASCII alphanumeric segments.
        if trimmed.contains("_") && !trimmed.hasPrefix("_") && !trimmed.hasSuffix("_") {
            let parts = trimmed.split(separator: "_", omittingEmptySubsequences: false)
            if parts.count >= 2 && parts.allSatisfy({ part in
                !part.isEmpty && part.unicodeScalars.allSatisfy { ScriptProfile.isLatinLetter($0) || (0x30...0x39).contains($0.value) }
            }) {
                return "snake_case identifier"
            }
        }

        // camelCase or brand capitalization (myVar, iPhone, macOS, SwiftUI).
        if scalars.allSatisfy(ScriptProfile.isLatinLetter), scalars.count >= 3,
           isProtectedCamelCase(scalars, lexicon: lexicon) {
            return "camelCase identifier"
        }

        return nil
    }

    private static func isProtectedCamelCase(_ scalars: [Unicode.Scalar], lexicon: (any Lexicon)?) -> Bool {
        var sawLower = false
        var hasCamelBoundary = false
        for scalar in scalars {
            if (0x61...0x7A).contains(scalar.value) {
                sawLower = true
            } else if sawLower && (0x41...0x5A).contains(scalar.value) {
                hasCamelBoundary = true
                break
            }
        }
        guard hasCamelBoundary else { return false }
        guard let lexicon else { return true }

        let full = String(String.UnicodeScalarView(scalars))
        if lexicon.contains(full, script: .latin) {
            return true
        }

        let segments = camelCaseSegments(of: scalars)
        guard segments.count >= 2 else { return false }

        let first = segments[0]
        let firstLower = first.lowercased()
        let isBrandSinglePrefix = first.unicodeScalars.count == 1 && (firstLower == "i" || firstLower == "e")
        if !isBrandSinglePrefix {
            let isAllowedTwoChar = first.unicodeScalars.count == 2 &&
                (SupplementalWords.commonShortWords.contains(firstLower) ||
                 SupplementalWords.commonEnglish.contains(firstLower))
            guard (first.unicodeScalars.count >= 3 || isAllowedTwoChar),
                  lexicon.contains(first, script: .latin) else {
                return false
            }
        }

        for (offset, segment) in segments.dropFirst().enumerated() {
            let isLast = offset == segments.count - 2
            let segScalars = Array(segment.unicodeScalars)
            let allUpper = segScalars.allSatisfy { (0x41...0x5A).contains($0.value) }
            if allUpper {
                if segScalars.count >= 2 {
                    continue
                }
                if isLast && !isBrandSinglePrefix {
                    continue
                }
                return false
            }
            if isBrandSinglePrefix && offset == 0 && !isLast && segScalars.count < 3 {
                return false
            }
            if lexicon.contains(segment, script: .latin) {
                continue
            }
            if isLast && lexicon.hasLatinPrefix(segment) {
                continue
            }
            return false
        }
        return true
    }

    private static func camelCaseSegments(of scalars: [Unicode.Scalar]) -> [String] {
        var segments: [String] = []
        var start = 0
        for index in 1..<scalars.count {
            let prev = scalars[index - 1]
            let curr = scalars[index]
            let prevIsLower = (0x61...0x7A).contains(prev.value)
            let currIsUpper = (0x41...0x5A).contains(curr.value)
            let prevIsUpper = (0x41...0x5A).contains(prev.value)
            let nextIsLower = (index + 1 < scalars.count) && (0x61...0x7A).contains(scalars[index + 1].value)

            if (prevIsLower && currIsUpper) || (prevIsUpper && currIsUpper && nextIsLower) {
                segments.append(String(String.UnicodeScalarView(scalars[start..<index])))
                start = index
            }
        }
        segments.append(String(String.UnicodeScalarView(scalars[start..<scalars.count])))
        return segments
    }

    static func check(_ text: String) -> StructureVerdict {
        let trimmed = core(of: text)
        let scalars = Array(trimmed.unicodeScalars)
        guard !scalars.isEmpty else { return .valid }

        let allDigits = scalars.allSatisfy { (0x30...0x39).contains($0.value) }
        if allDigits { return .valid }

        if isValidContractionOrAbbreviation(trimmed) {
            return .valid
        }

        let hasLetters = scalars.contains(where: ScriptProfile.isLatinLetter)
        for scalar in scalars {
            if ScriptProfile.isLatinLetter(scalar) {
                continue
            }
            if (0x30...0x39).contains(scalar.value) {
                if hasLetters {
                    return .violation(.digitBetweenLetters)
                }
                continue
            }
            return .violation(.symbolBetweenLetters(scalar))
        }

        return .valid
    }

    /// Validates partial typed Latin tokens mid-word, rejecting only irreversible wrong-layout patterns
    /// such as mid-word `;`, `[`, `]`, unmatched `[` (e.g. `[vd`, `8iy[`), or `g-hk.0` while protecting URLs,
    /// contractions (`don'`), hyphens (`e-`), slashes (`yes/no`), alphanumeric tokens (`mp3`), and `word,word`.
    static func checkPrefix(_ text: String, lexicon: (any Lexicon)? = nil) -> StructureVerdict {
        if isProtected(text, lexicon: lexicon) != nil {
            return .valid
        }
        let lowered = text.lowercased()
        if lowered.hasPrefix("http:") || lowered.hasPrefix("https:") || lowered.hasPrefix("www.") {
            return .valid
        }
        if text.contains("@") || text.hasPrefix("/") || text.hasPrefix("./") || text.hasPrefix("../") || text.hasPrefix("~/") {
            return .valid
        }

        let scalars = Array(text.unicodeScalars)
        guard !scalars.isEmpty else { return .valid }

        // Pure ASCII alphanumerics without symbols (e.g. v2, mp3, k8s, iOS18) are treated as legal prefixes.
        let isPureAlphanumeric = scalars.allSatisfy {
            ScriptProfile.isLatinLetter($0) || (0x30...0x39).contains($0.value)
        }
        if isPureAlphanumeric {
            return .valid
        }

        // Unmatched opening `[` or `{` with letters (e.g. `[vd` for `บอก`) never starts a normal English word.
        if (scalars.first == "[" || scalars.first == "{") &&
            scalars.contains(where: ScriptProfile.isLatinLetter) &&
            !scalars.contains("]") && !scalars.contains("}") {
            return .violation(.symbolBetweenLetters(scalars.first!))
        }

        // Trailing `[` or `\` with letters (e.g. `8iy[` for `ครับ`) cannot close an English word or bracket.
        if let last = scalars.last, (last == "[" || last == "{" || last == "\\"),
           scalars.contains(where: ScriptProfile.isLatinLetter) {
            return .violation(.symbolBetweenLetters(last))
        }

        let trimmed = core(of: text)
        let trimmedScalars = Array(trimmed.unicodeScalars)
        guard !trimmedScalars.isEmpty else { return .valid }

        if isValidContractionOrAbbreviation(trimmed) {
            return .valid
        }

        // Incomplete contraction (`don'`) or hyphenated prefix (`e-`).
        if (trimmedScalars.last == "'" || trimmedScalars.last == "-"),
           trimmedScalars.dropLast().allSatisfy(ScriptProfile.isLatinLetter),
           trimmedScalars.count >= 2 {
            return .valid
        }

        if trimmed.contains("/") {
            let parts = trimmed.split(separator: "/", omittingEmptySubsequences: false)
            if parts.count >= 2 && parts.allSatisfy({ $0.unicodeScalars.allSatisfy(ScriptProfile.isLatinLetter) }) {
                return .valid
            }
        }

        // Comma between letters stays valid when the left word is real English (e.g. `ok,go`).
        if let commaIdx = trimmed.firstIndex(of: ",") {
            let left = String(trimmed[..<commaIdx])
            let right = String(trimmed[trimmed.index(after: commaIdx)...])
            if !left.isEmpty && left.unicodeScalars.allSatisfy(ScriptProfile.isLatinLetter) &&
                right.unicodeScalars.allSatisfy(ScriptProfile.isLatinLetter) {
                if lexicon?.contains(left, script: .latin) == true {
                    return .valid
                }
                return .violation(.symbolBetweenLetters(","))
            }
        }

        let hasLetters = trimmedScalars.contains(where: ScriptProfile.isLatinLetter)
        for (idx, scalar) in trimmedScalars.enumerated() {
            if ScriptProfile.isLatinLetter(scalar) {
                continue
            }
            if (0x30...0x39).contains(scalar.value) {
                if hasLetters {
                    return .violation(.digitBetweenLetters)
                }
                continue
            }
            if scalar == "'", idx == trimmedScalars.count - 1 {
                continue
            }
            return .violation(.symbolBetweenLetters(scalar))
        }

        return .valid
    }

    private static func isValidContractionOrAbbreviation(_ trimmed: String) -> Bool {
        // Apostrophe contractions: don't, it's, user's, we're.
        let apostropheParts = trimmed.split(separator: "'", omittingEmptySubsequences: false)
        if apostropheParts.count == 2 &&
            !apostropheParts[0].isEmpty &&
            !apostropheParts[1].isEmpty &&
            apostropheParts.allSatisfy({ $0.unicodeScalars.allSatisfy(ScriptProfile.isLatinLetter) }) {
            let suffix = apostropheParts[1].lowercased()
            if ["s", "t", "d", "m", "re", "ve", "ll"].contains(suffix) {
                return true
            }
        }

        // Hyphenated English compounds: e-mail, well-known, co-op (letters on both sides, <= 2 hyphens).
        if trimmed.contains("-") {
            let parts = trimmed.split(separator: "-", omittingEmptySubsequences: false)
            if parts.count >= 2 && parts.count <= 3 &&
                parts.allSatisfy({ !$0.isEmpty && $0.unicodeScalars.allSatisfy(ScriptProfile.isLatinLetter) }) {
                return true
            }
        }

        // Dotted Latin abbreviations: e.g. or i.e. (trimmed already stripped trailing '.').
        let lower = trimmed.lowercased()
        if lower == "e.g" || lower == "i.e" || lower == "u.s" || lower == "e.g." || lower == "i.e." {
            return true
        }

        return false
    }
}
