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
}
