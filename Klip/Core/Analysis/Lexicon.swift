import Foundation

nonisolated protocol Lexicon: Sendable {
    func contains(_ word: String, script: Script) -> Bool
    func hasLatinPrefix(_ prefix: String) -> Bool
}

extension Lexicon {
    nonisolated func hasLatinPrefix(_ prefix: String) -> Bool {
        true
    }
}

nonisolated protocol WordSegmenter: Sendable {
    func segments(of text: String, script: Script) -> [String]
}

nonisolated struct SetLexicon: Lexicon {
    let thai: Set<String>
    let latin: Set<String>
    let strictLatinPrefixes: Bool

    init(thai: Set<String> = [], latin: Set<String> = [], strictLatinPrefixes: Bool = false) {
        self.thai = Set(thai.map { $0.precomposedStringWithCanonicalMapping })
        self.latin = Set(latin.map { $0.lowercased() })
        self.strictLatinPrefixes = strictLatinPrefixes
    }

    func contains(_ word: String, script: Script) -> Bool {
        switch script {
        case .thai:
            return thai.contains(word.precomposedStringWithCanonicalMapping)
        case .latin:
            return latin.contains(word.lowercased())
        }
    }

    func hasLatinPrefix(_ prefix: String) -> Bool {
        guard strictLatinPrefixes else { return true }
        let lower = prefix.lowercased()
        return latin.contains { $0.hasPrefix(lower) }
    }
}

nonisolated struct WhitespaceSegmenter: WordSegmenter {
    func segments(of text: String, script: Script) -> [String] {
        text.split(whereSeparator: { $0.isWhitespace }).map(String.init)
    }
}

nonisolated enum SupplementalWords {
    static let colloquialThai: Set<String> = [
        "มั้ย", "ป่ะ", "อ่ะ", "ครัช", "กทม", "อืม", "เนาะ", "ว่ะ",
        "มั้ง", "ป้ะ", "งั้น", "งี้", "น่ะ",
        "ไม่เป็นไร", "กินข้าว", "เจอกัน", "ตื่นนอน",
    ]

    static let commonEnglish: Set<String> = [
        "vm", "json", "yaml", "https", "otp", "umm",
        "ok", "tv", "ui", "ux", "ip", "qa", "api", "url", "http", "html",
        "sms", "usb", "cpu", "gpu", "ssd", "hdd", "faq", "diy", "asap", "fyi",
        "lol", "lmao", "omg", "wtf", "brb", "idk", "imo", "imho", "tbh", "btw",
        "nvm", "gg", "afk", "msg",
        "pm", "wifi", "np", "wp", "pls", "haha", "hehe",
    ]

    static let commonShortWords: Set<String> = [
        "ไป", "มา", "ดี", "มี", "ทำ", "ดู", "ขอ", "หา", "จะ", "ก็",
        "ใน", "ที", "คน", "นะ", "คะ", "กด", "รอ", "พอ", "โต", "ใจ",
        "is", "it", "in", "to", "of", "on", "at", "by", "as", "we",
        "he", "be", "do", "go", "no", "up", "us", "my", "an", "or",
        "hi", "ok", "so", "me", "if",
    ]
}
