import Foundation

nonisolated protocol Lexicon: Sendable {
    func contains(_ word: String, script: Script) -> Bool
}

nonisolated protocol WordSegmenter: Sendable {
    func segments(of text: String, script: Script) -> [String]
}

nonisolated struct SetLexicon: Lexicon {
    let thai: Set<String>
    let latin: Set<String>

    init(thai: Set<String> = [], latin: Set<String> = []) {
        self.thai = Set(thai.map { $0.precomposedStringWithCanonicalMapping })
        self.latin = Set(latin.map { $0.lowercased() })
    }

    func contains(_ word: String, script: Script) -> Bool {
        switch script {
        case .thai:
            return thai.contains(word.precomposedStringWithCanonicalMapping)
        case .latin:
            return latin.contains(word.lowercased())
        }
    }
}

nonisolated struct CompositeLexicon: Lexicon {
    let parts: [any Lexicon]

    init(_ parts: [any Lexicon]) {
        self.parts = parts
    }

    func contains(_ word: String, script: Script) -> Bool {
        for part in parts {
            if part.contains(word, script: script) {
                return true
            }
        }
        return false
    }
}

nonisolated struct WhitespaceSegmenter: WordSegmenter {
    func segments(of text: String, script: Script) -> [String] {
        text.split(whereSeparator: { $0.isWhitespace }).map(String.init)
    }
}

nonisolated enum SupplementalWords {
    static let colloquialThai: Set<String> = [
        "มั้ย", "เนอะ", "จ้า", "ป่าว", "ป่ะ", "อ่ะ", "น้า", "คับ", "ครัช",
        "หวัดดี", "โอเค", "แป๊บ", "เดี๋ยว", "กทม", "อืม", "เอ่อ", "ขอบใจ",
        "งง", "ง่วง", "หิว", "เบื่อ", "เนาะ", "เหอะ", "เว้ย", "ว่ะ", "ปะ",
        "มั้ง", "หรอ", "เหรอ", "ป้ะ", "งั้น", "งี้", "นะ", "น่ะ", "สิ", "ซิ",
        "ล่ะ", "ละ", "จัง", "โคตร", "สุดยอด", "ครับ", "ค่ะ", "คะ", "จ้ะ",
        "ไม่เป็นไร", "กินข้าว", "เจอกัน", "ตื่นนอน", "ขอบคุณ", "สวัสดี", "เข้าใจ", "เหมือนกัน",
    ]

    static let commonEnglish: Set<String> = [
        "ok", "id", "tv", "pc", "ai", "ui", "ux", "pr", "ci", "cd", "os", "ip",
        "db", "vm", "am", "pm", "hr", "qa", "api", "url", "app", "apps", "git",
        "mac", "ios", "macos", "swift", "swiftui", "xcode", "react", "docker",
        "linux", "json", "yaml", "http", "https", "html", "wifi", "sim", "sms",
        "otp", "pin", "vat", "atm", "gps", "led", "usb", "cpu", "gpu", "ram",
        "ssd", "hdd", "faq", "diy", "asap", "fyi", "tldr", "lol", "lmao", "omg",
        "wtf", "brb", "idk", "imo", "imho", "tbh", "btw", "nvm", "thx", "ty",
        "np", "gg", "wp", "afk", "dm", "bio", "pic", "vid", "doc", "msg", "pls",
        "plz", "bro", "sis", "hey", "hi", "yo", "ya", "yep", "yup", "nope",
        "nah", "yeah", "yay", "aww", "hmm", "umm", "err", "ugh", "oops", "wow",
        "whoa", "haha", "hehe", "hello", "world", "correct", "fixes", "users",
        "corrected", "running",
    ]

    static let commonShortWords: Set<String> = [
        "ไป", "มา", "ดี", "มี", "ทำ", "ดู", "ขอ", "หา", "จะ", "ก็",
        "ใน", "ที", "ที่", "นี้", "ได้", "ไม่", "คน", "วัน", "กิน", "รัก",
        "นะ", "คะ", "กด", "รอ", "พอ", "โต", "ใจ",
        "is", "it", "in", "to", "of", "on", "at", "by", "as", "we",
        "he", "be", "do", "go", "no", "up", "us", "my", "an", "or",
        "hi", "ok", "so", "me", "if",
    ]

    static let builtInLexicon = SetLexicon(thai: colloquialThai, latin: commonEnglish)
}
