import Foundation
import Testing
@testable import Klip

struct DetectorTests {

    private let testLexicon = SetLexicon(
        thai: [
            "สวัสดี", "ครับ", "เข้าใจ", "เหมือนกัน", "ไป", "มา", "ดี",
            "ทำ", "นา", "น้ำ", "กินข้าว", "พรุ่งนี้", "เกือบ", "สิทธิ์", "ทุกข์", "กด", "ได้",
        ],
        latin: [
            "correct", "world", "hello", "react", "rare", "ok", "me", "if", "so", "cd",
            "don't", "e-mail", "well-known", "fixes", "apps", "users", "apple",
        ]
    )

    private var detector: LayoutDetector {
        LayoutDetector(lexicon: testLexicon, segmenter: WhitespaceSegmenter())
    }

    @Test func thaiOrthographyRules() {
        let validWords = ["สวัสดี", "น้ำ", "กินข้าว", "พรุ่งนี้", "เกือบ", "สิทธิ์", "ทุกข์", "ก็", "ก๋วยเตี๋ยว", "\"สวัสดี\""]
        for word in validWords {
            #expect(ThaiOrthography.check(word).isValid, "Expected valid Thai: \(word)")
        }

        let invalidWords = ["แนพพำแะ", "้ำสสน", "แะ", "เ่", "ก่้", "าา", "\"นพสก", "ก๑"]
        for word in invalidWords {
            #expect(!ThaiOrthography.check(word).isValid, "Expected invalid Thai: \(word)")
        }
    }

    @Test func latinOrthographyAndProtectedPatterns() {
        let protectedSamples = [
            "https://apple.com",
            "user@test.com",
            "/usr/local/bin",
            "5555",
            "JSON",
            "WFH",
            "foo_bar",
            "myVar",
            "iPhone",
            "แอปKlip",
        ]
        for sample in protectedSamples {
            #expect(LatinOrthography.isProtected(sample) != nil, "Expected protected token: \(sample)")
        }

        let validExemptions = ["don't", "e-mail", "well-known", "e.g.", "hello!"]
        for sample in validExemptions {
            #expect(LatinOrthography.check(sample).isValid, "Expected valid Latin: \(sample)")
        }

        let violations = ["l;ylfu", "8iy[", "g-hk.0", "dyo["]
        for sample in violations {
            #expect(!LatinOrthography.check(sample).isValid, "Expected Latin violation: \(sample)")
        }
    }

    @Test func layoutDetectorPositiveAndZeroFalsePositiveMatrix() throws {
        let det = detector

        let shouldFixHigh = ["l;ylfu", "แนพพำแะ", "\"นพสก", "8iy[", "g-hk.0", "้ำสสน", "้ำสสน+", "พำฟแะ"]
        for input in shouldFixHigh {
            let verdict = det.evaluateText(input, pair: .kedmanee)
            #expect(verdict.decision == .fix(confidence: .high), "Expected high-confidence fix for \(input), got \(verdict.decision)")
        }

        let shouldFixMedium = ["wx", "ไนพสก", "พฟพำ"]
        for input in shouldFixMedium {
            let verdict = det.evaluateText(input, pair: .kedmanee)
            #expect(verdict.decision == .fix(confidence: .medium), "Expected medium-confidence fix for \(input), got \(verdict.decision)")
        }

        // Golden rule: valid words in source language and protected patterns must never convert.
        let keepInputs = [
            "ok", "me", "if", "so", "cd",
            "ทำ", "นา", "กินข้าว", "สวัสดี", "น้ำ",
            "JSON", "foo_bar", "https://apple.com", "5555", "แอปKlip",
            "don't", "e-mail",
        ]
        for input in keepInputs {
            let verdict = det.evaluateText(input, pair: .kedmanee)
            #expect(!verdict.decision.shouldFix, "Must keep \(input), got \(verdict.decision)")
        }

        // Ignore list suppresses conversion.
        var ignore = IgnoreList()
        ignore.add("l;ylfu", learned: true)
        let ignoredVerdict = det.evaluateText("l;ylfu", pair: .kedmanee, ignore: ignore)
        #expect(ignoredVerdict.decision == .keep(.ignored))
    }

    @Test func ambiguousTwoCharWordsAreDowngradedUnlessCommon() {
        let customLex = SetLexicon(thai: ["ดร"], latin: [])
        let det = LayoutDetector(lexicon: customLex, segmenter: WhitespaceSegmenter())
        let typed = TypedWord(typing: "fi", on: .latinQWERTY)!
        let verdict = det.evaluate(typed, pair: .kedmanee)
        #expect(verdict.decision == .fix(confidence: .low))
    }

    @Test func prefixOrthographyAndMidWordDetectionRules() {
        #expect(ThaiOrthography.checkPrefix("กาแ").isValid)
        #expect(!ThaiOrthography.check("กาแ").isValid)
        #expect(!ThaiOrthography.checkPrefix("แนพพำแะ").isValid)
        #expect(!ThaiOrthography.checkPrefix("้ำส").isValid)

        let det = detector
        let validPrefixes = ["don'", "e-", "yes/no", "https://", "foo_bar", "ok,go"]
        for p in validPrefixes {
            #expect(LatinOrthography.checkPrefix(p, lexicon: testLexicon).isValid, "Expected valid Latin prefix: \(p)")
        }
        let invalidPrefixes = ["l;y", "w,j", "c]h", "8iy[", "g-hk.0"]
        for p in invalidPrefixes {
            #expect(!LatinOrthography.checkPrefix(p, lexicon: testLexicon).isValid, "Expected invalid Latin prefix: \(p)")
        }

        let extraLex = SetLexicon(
            thai: ["สวัสดี", "ครับ", "เข้าใจ", "เหมือนกัน", "ไม่", "แล้ว", "ฟิน", "หนี", "ไพร", "กำยำ"],
            latin: ["correct", "world", "hello", "react"]
        )
        let midDet = LayoutDetector(lexicon: extraLex, segmenter: WhitespaceSegmenter())

        let immediateFixCases: [(String, LayoutID)] = [
            ("l;ylfu", .latinQWERTY),
            ("แนพพำแะ", .thaiKedmanee),
            ("้ำสสน", .thaiKedmanee),
            ("ไนพสก", .thaiKedmanee),
            ("\"นพสก", .thaiKedmanee),
            ("8iy[", .latinQWERTY),
            ("g-hk.0", .latinQWERTY),
            ("gs,nvodyo", .latinQWERTY),
            ("พำฟแะ", .thaiKedmanee),
        ]
        for (input, layout) in immediateFixCases {
            let word = TypedWord(typing: input, on: layout)!
            #expect(midDet.evaluateMidWord(word, pair: .kedmanee).decision.shouldFix, "Expected mid-word fix for \(input)")
        }

        // Non-violating 2-4 char prefixes wait for more keys or delimiter.
        for (prefix, layout) in [("wx", LayoutID.latinQWERTY), ("abo", .latinQWERTY), ("sou", .latinQWERTY), ("wri", .latinQWERTY), ("depe", .latinQWERTY)] {
            let word = TypedWord(typing: prefix, on: layout)!
            #expect(!midDet.evaluateMidWord(word, pair: .kedmanee).decision.shouldFix, "Must wait on prefix \(prefix)")
        }
    }

    @Test func midWordImpossibleLatinPrefixConvertsShortAndCompoundThai() {
        let lex = SetLexicon(
            thai: ["ได้", "กิน", "เรา", "กัน", "ไป", "นะ", "ฟิน", "กด", "มา", "ดู", "ดี", "หา", "ขอ", "ใน", "ดร"],
            latin: ["about", "sound", "write", "depend", "full", "skip", "other"],
            strictLatinPrefixes: true
        )
        let det = LayoutDetector(lexicon: lex, segmenter: NLWordSegmenter())

        for input in ["wx", "df", "wfh", "dbo", "gik", "wxot", "wxdyo"] {
            let word = TypedWord(typing: input, on: .latinQWERTY)!
            #expect(det.evaluateMidWord(word, pair: .kedmanee).decision == .fix(confidence: .medium), "Expected medium fix for \(input)")
        }

        for input in [",k", "f^"] {
            let word = TypedWord(typing: input, on: .latinQWERTY)!
            #expect(det.evaluateMidWord(word, pair: .kedmanee).decision == .fix(confidence: .high), "Expected high fix for \(input)")
        }

        for prefix in ["fu", "sk", "ot", "abo", "-v", ".o", "fi"] {
            let word = TypedWord(typing: prefix, on: .latinQWERTY)!
            #expect(!det.evaluateMidWord(word, pair: .kedmanee).decision.shouldFix, "Must wait on prefix \(prefix)")
        }

        var custom = CustomDictionary()
        _ = custom.add("wfhdev")
        let protectedWord = TypedWord(typing: "wfh", on: .latinQWERTY)!
        #expect(!det.evaluateMidWord(protectedWord, pair: .kedmanee, customDictionary: custom).decision.shouldFix)

        _ = custom.add("ดร")
        let customTwoChar = TypedWord(typing: "fi", on: .latinQWERTY)!
        #expect(det.evaluateMidWord(customTwoChar, pair: .kedmanee, customDictionary: custom).decision == .fix(confidence: .medium))
    }

    @Test func camelCaseProtectionAllowsShiftedThaiAndProtectsIdentifiers() {
        let lex = SetLexicon(
            thai: ["เป็น", "เย็น", "เห็น", "เด็ก", "แอร์", "เธอ", "ก๊อก", "สัญญา", "พิเศษ"],
            latin: ["my", "var", "phone", "pad", "mac", "swift", "get", "user", "tv", "gs", "ho"],
            strictLatinPrefixes: true
        )
        let det = LayoutDetector(lexicon: lex, segmenter: NLWordSegmenter())

        for input in ["gxHo", "gpHo", "gsHo", "gfHd", "cviN", "gTv", "dUvd", "lyPPk", "rbgLK"] {
            let word = TypedWord(typing: input, on: .latinQWERTY)!
            #expect(det.evaluate(word, pair: .kedmanee).decision.shouldFix, "Expected delimiter fix for \(input)")
            #expect(det.evaluateMidWord(word, pair: .kedmanee).decision.shouldFix, "Expected mid-word fix for \(input)")
        }

        for identifier in ["myVar", "myVa", "iPhone", "iPh", "iPad", "macOS", "SwiftUI", "getUserID"] {
            let word = TypedWord(typing: identifier, on: .latinQWERTY)!
            #expect(!det.evaluate(word, pair: .kedmanee).decision.shouldFix, "Must protect \(identifier)")
            #expect(!det.evaluateMidWord(word, pair: .kedmanee).decision.shouldFix, "Must protect mid-word \(identifier)")
        }
    }

    @Test func customDictionaryValidationAndIndexBehavior() throws {
        var dict = CustomDictionary()
        #expect(dict.isEmpty)

        if case .success(let entry) = dict.add("Klip") {
            #expect(entry.text == "Klip")
            #expect(entry.script == .latin)
        } else {
            Issue.record("Expected adding 'Klip' to succeed")
        }
        #expect(dict.contains("klip", script: .latin))
        #expect(dict.contains("KLIP", script: .latin))
        #expect(!dict.contains("klip", script: .thai))

        _ = dict.add("klip")
        #expect(dict.entries.count == 1)
        #expect(dict.entries.first?.text == "klip")

        #expect(dict.add("") == .failure(.empty))
        #expect(dict.add("   ") == .failure(.empty))
        #expect(dict.add("a") == .failure(.tooShort))
        #expect(dict.add("ก") == .failure(.tooShort))
        #expect(dict.add("12345") == .failure(.noLetters))
        #expect(dict.add("!@#") == .failure(.noLetters))
        #expect(dict.add("แอปKlip") == .failure(.mixedScript))
        #expect(dict.add("hello world") == .failure(.containsWhitespace))

        let bulk = dict.addBulk("supabase, งื้อ, a, next.js\nweb3")
        #expect(bulk.added.map(\.text) == ["supabase", "งื้อ", "next.js", "web3"])
        #expect(bulk.rejected.count == 1)
        #expect(bulk.rejected[0].token == "a")
        #expect(bulk.rejected[0].error == .tooShort)
        #expect(dict.contains("งื้อ", script: .thai))
        #expect(dict.contains("NEXT.JS", script: .latin))

        let encoded = try JSONEncoder().encode(dict)
        let decoded = try JSONDecoder().decode(CustomDictionary.self, from: encoded)
        #expect(decoded.contains("supabase", script: .latin))
        #expect(decoded.contains("งื้อ", script: .thai))
        #expect(decoded.contains("web3", script: .latin))

        dict.remove("klip")
        #expect(!dict.contains("klip", script: .latin))
        dict.removeAll()
        #expect(dict.isEmpty)
    }

    @Test func customDictionaryEnablesAutoFixAndSourceProtection() {
        let det = detector
        var custom = CustomDictionary()
        _ = custom.addBulk("klip, Supabase, งื้อ, web3, next.js, ts")

        for wrong in ["าสรย", "หียฟิฟหำ", "'nhv", "ไำิ_", "ืำปะใ่ห", "ะห"] {
            #expect(!det.evaluateText(wrong, pair: .kedmanee).decision.shouldFix, "Baseline should not fix \(wrong)")
        }

        let klipVerdict = det.evaluateText("าสรย", pair: .kedmanee, customDictionary: custom)
        #expect(klipVerdict.decision == .fix(confidence: .high))
        #expect(klipVerdict.candidate.text == "klip")

        let supabaseVerdict = det.evaluateText("หียฟิฟหำ", pair: .kedmanee, customDictionary: custom)
        #expect(supabaseVerdict.decision == .fix(confidence: .medium))
        #expect(supabaseVerdict.candidate.text == "supabase")

        let thaiSlangVerdict = det.evaluateText("'nhv", pair: .kedmanee, customDictionary: custom)
        #expect(thaiSlangVerdict.decision == .fix(confidence: .medium))
        #expect(thaiSlangVerdict.candidate.text == "งื้อ")

        let web3Verdict = det.evaluateText("ไำิ_", pair: .kedmanee, customDictionary: custom)
        #expect(web3Verdict.decision == .fix(confidence: .high))
        #expect(web3Verdict.candidate.text == "web3")

        let nextJsVerdict = det.evaluateText("ืำปะใ่ห", pair: .kedmanee, customDictionary: custom)
        #expect(nextJsVerdict.decision == .fix(confidence: .high))
        #expect(nextJsVerdict.candidate.text == "next.js")

        // 2-letter custom words stay at full confidence rather than being downgraded like unknown short words.
        let twoCharVerdict = det.evaluateText("ะห", pair: .kedmanee, customDictionary: custom)
        #expect(twoCharVerdict.decision == .fix(confidence: .high))
        #expect(twoCharVerdict.candidate.text == "ts")

        for nativeWord in ["klip", "Supabase", "งื้อ", "web3", "next.js", "next.js."] {
            let keepVerdict = det.evaluateText(nativeWord, pair: .kedmanee, customDictionary: custom)
            #expect(keepVerdict.decision == .keep(.alreadyValidInSource), "Expected source protection for \(nativeWord)")
        }

        // Unmatched leading brackets must never be stripped to match a custom dictionary entry.
        let unmatchedAnalysis = det.analyze("[web3", layout: .latinQWERTY, customDictionary: custom)
        #expect(unmatchedAnalysis.lexical == .notChecked)

        // IgnoreList still takes precedence over custom dictionary fixes.
        var ignore = IgnoreList()
        ignore.add("าสรย", learned: true)
        let ignoredVerdict = det.evaluateText("าสรย", pair: .kedmanee, ignore: ignore, customDictionary: custom)
        #expect(ignoredVerdict.decision == .keep(.ignored))
    }

    @Test func supplementalWordTablesMatchLookupInvariants() {
        for word in SupplementalWords.commonShortWords {
            #expect(word.unicodeScalars.count == 2, "commonShortWords is only queried at scalarCount == 2: \(word)")
        }
        for word in SupplementalWords.colloquialThai {
            #expect(word == word.precomposedStringWithCanonicalMapping, "colloquialThai entry must be NFC-precomposed: \(word)")
            #expect(word.unicodeScalars.count >= 2, "colloquialThai entry must have at least 2 scalars: \(word)")
        }
        for word in SupplementalWords.commonEnglish {
            #expect(word == word.lowercased(), "commonEnglish entry must be lowercase: \(word)")
            #expect(word.unicodeScalars.count >= 2, "commonEnglish entry must have at least 2 scalars: \(word)")
        }
    }
}
