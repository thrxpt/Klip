import Foundation
import os
import Testing
@testable import Klip

private struct MockTypoSuggester: TypoSuggester {
    let table: [String: [String]]

    func suggestions(for word: String, script: Script) -> [String] {
        table[word.lowercased()] ?? []
    }
}

private final class CountingTypoSuggester: TypoSuggester, @unchecked Sendable {
    private let countLock = OSAllocatedUnfairLock(initialState: 0)
    let table: [String: [String]]

    init(table: [String: [String]] = [:]) {
        self.table = table
    }

    var callCount: Int {
        countLock.withLock { $0 }
    }

    func suggestions(for word: String, script: Script) -> [String] {
        countLock.withLock { $0 += 1 }
        return table[word.lowercased()] ?? []
    }
}

struct TypoCorrectorTests {
    private let testLexicon = SetLexicon(
        thai: ["สวัสดี", "ครับ", "ขอบคุณ", "เข้าใจ", "กิน", "ข้าว", "ทำงาน"],
        latin: ["the", "this", "hello", "world", "computer", "receive", "definitely", "dot", "got", "apple"]
    )

    private func makeCorrector(suggester: any TypoSuggester = EmptyTypoSuggester()) -> TypoCorrector {
        TypoCorrector(lexicon: testLexicon, segmenter: WhitespaceSegmenter(), suggester: suggester)
    }

    @Test func keyAdjacencyMatchesPhysicalANSILayout() {
        #expect(KeyAdjacency.areAdjacent(.u, .i))
        #expect(KeyAdjacency.areAdjacent(.f, .d))
        #expect(KeyAdjacency.areAdjacent(.f, .g))
        #expect(abs(KeyAdjacency.distance(from: .f, to: .d) - KeyAdjacency.distance(from: .f, to: .g)) < 1e-6)
        #expect(!KeyAdjacency.areAdjacent(.q, .p))
        #expect(!KeyAdjacency.areAdjacent(.a, .a))
    }

    @Test func correctsEnglishAndThaiTranspositions() throws {
        let corrector = makeCorrector()

        for (typed, expected) in [("teh", "the"), ("wrold", "world"), ("thsi", "this")] {
            let word = try #require(TypedWord(typing: typed, on: .latinQWERTY))
            let verdict = corrector.evaluate(word)
            #expect(verdict.decision == .fix(confidence: .high), "Expected transposition fix for \(typed)")
            #expect(verdict.candidate == expected)
            #expect(verdict.editKind == .transposition)
        }

        for (typed, expected) in [("สัวสดี", "สวัสดี"), ("คัรบ", "ครับ"), ("ขบอคุณ", "ขอบคุณ")] {
            let word = try #require(TypedWord(typing: typed, on: .thaiKedmanee))
            let verdict = corrector.evaluate(word)
            #expect(verdict.decision == .fix(confidence: .high), "Expected Thai transposition fix for \(typed)")
            #expect(verdict.candidate == expected)
            #expect(verdict.editKind == .transposition)
        }
    }

    @Test func correctsAdjacentKeyHitsInEnglishAndThai() throws {
        let corrector = makeCorrector()

        for (typed, expected) in [("hrllo", "hello"), ("fomputer", "computer")] {
            let word = try #require(TypedWord(typing: typed, on: .latinQWERTY))
            let verdict = corrector.evaluate(word)
            #expect(verdict.decision == .fix(confidence: .high), "Expected adjacent-key fix for \(typed)")
            #expect(verdict.candidate == expected)
            #expect(verdict.editKind == .adjacentKey)
        }

        for (typed, expected) in [("สวัสดร", "สวัสดี"), ("ขอบคุร", "ขอบคุณ")] {
            let word = try #require(TypedWord(typing: typed, on: .thaiKedmanee))
            let verdict = corrector.evaluate(word)
            #expect(verdict.decision == .fix(confidence: .high), "Expected Thai adjacent-key fix for \(typed)")
            #expect(verdict.candidate == expected)
            #expect(verdict.editKind == .adjacentKey)
        }
    }

    @Test func correctsAccidentalExtraKeyTypos() throws {
        let corrector = makeCorrector()

        let enWord = try #require(TypedWord(typing: "helllo", on: .latinQWERTY))
        let enVerdict = corrector.evaluate(enWord)
        #expect(enVerdict.decision == .fix(confidence: .high))
        #expect(enVerdict.candidate == "hello")
        #expect(enVerdict.editKind == .extraKey)

        let thWord = try #require(TypedWord(typing: "สวัสดดี", on: .thaiKedmanee))
        let thVerdict = corrector.evaluate(thWord)
        #expect(thVerdict.decision == .fix(confidence: .high))
        #expect(thVerdict.candidate == "สวัสดี")
        #expect(thVerdict.editKind == .extraKey)
    }

    @Test func rejectsAmbiguousTiedCandidates() throws {
        let corrector = makeCorrector()
        let word = try #require(TypedWord(typing: "fot", on: .latinQWERTY))
        let verdict = corrector.evaluate(word)
        #expect(verdict.decision == .keep(.belowThreshold))
        #expect(verdict.candidate == nil)
    }

    @Test func preservesValidShortProtectedAndIgnoredWords() throws {
        let corrector = makeCorrector()

        let validEn = try #require(TypedWord(typing: "hello", on: .latinQWERTY))
        #expect(corrector.evaluate(validEn).decision == .keep(.alreadyValidInSource))

        let validTh = try #require(TypedWord(typing: "สวัสดี", on: .thaiKedmanee))
        #expect(corrector.evaluate(validTh).decision == .keep(.alreadyValidInSource))

        let shortEn = try #require(TypedWord(typing: "th", on: .latinQWERTY))
        #expect(corrector.evaluate(shortEn).decision == .keep(.tooShort))

        for token in ["foo_bar", "myVar", "JSON", "user@test.com"] {
            let word = try #require(TypedWord(typing: token, on: .latinQWERTY))
            if case .keep(.protectedToken) = corrector.evaluate(word).decision {
            } else {
                Issue.record("Expected protected token keep for \(token)")
            }
        }

        var ignore = IgnoreList()
        ignore.add("teh", learned: true)
        let ignoredWord = try #require(TypedWord(typing: "teh", on: .latinQWERTY))
        #expect(corrector.evaluate(ignoredWord, ignore: ignore).decision == .keep(.ignored))
    }

    @Test func usesSuggesterFallbackAndPreservesCapitalization() throws {
        let suggester = MockTypoSuggester(table: [
            "definately": ["definitely"],
            "recieve": ["receive"],
        ])
        let corrector = makeCorrector(suggester: suggester)

        let word = try #require(TypedWord(typing: "Definately", on: .latinQWERTY))
        let verdict = corrector.evaluate(word)
        #expect(verdict.decision == .fix(confidence: .medium))
        #expect(verdict.candidate == "Definitely")
        #expect(verdict.editKind == .spellChecker)
    }

    @Test func preservesCapitalizationForTranspositionAndLeadingExtraKey() throws {
        let corrector = makeCorrector()

        for (typed, expected, kind) in [
            ("Hte", "The", TypoEditKind.transposition),
            ("Ehllo", "Hello", TypoEditKind.transposition),
            ("Rthe", "The", TypoEditKind.extraKey),
        ] {
            let word = try #require(TypedWord(typing: typed, on: .latinQWERTY))
            let verdict = corrector.evaluate(word)
            #expect(verdict.decision == .fix(confidence: .high), "Expected capitalized fix for \(typed)")
            #expect(verdict.candidate == expected)
            #expect(verdict.editKind == kind)
        }
    }

    @Test func preservesOuterPunctuationForSuggesterCorrections() throws {
        let suggester = MockTypoSuggester(table: [
            "definately": ["definitely"],
            "recieve": ["receive"],
        ])
        let corrector = makeCorrector(suggester: suggester)

        for (typed, expected) in [
            ("definately.", "definitely."),
            ("Definately!", "Definitely!"),
            ("\"definately,\"", "\"definitely,\""),
        ] {
            let word = try #require(TypedWord(typing: typed, on: .latinQWERTY))
            let verdict = corrector.evaluate(word)
            #expect(verdict.decision == .fix(confidence: .medium), "Expected punctuated fix for \(typed)")
            #expect(verdict.candidate == expected)
            #expect(verdict.editKind == .spellChecker)
        }
    }

    @Test func skipsSuggesterWhenKeyboardEditUnambiguouslyMatches() throws {
        let suggester = CountingTypoSuggester(table: ["teh": ["the"]])
        let corrector = makeCorrector(suggester: suggester)

        let word = try #require(TypedWord(typing: "teh", on: .latinQWERTY))
        let verdict = corrector.evaluate(word)
        #expect(verdict.decision == .fix(confidence: .high))
        #expect(verdict.candidate == "the")
        #expect(suggester.callCount == 0)
    }

    @Test func usesSuggesterToBreakTiedKeyboardCandidates() throws {
        let suggester = CountingTypoSuggester(table: ["fot": ["got"]])
        let corrector = makeCorrector(suggester: suggester)

        let word = try #require(TypedWord(typing: "fot", on: .latinQWERTY))
        let verdict = corrector.evaluate(word)
        #expect(verdict.decision == .fix(confidence: .medium))
        #expect(verdict.candidate == "got")
        #expect(verdict.editKind == .adjacentKey)
        #expect(suggester.callCount == 1)
    }
}
