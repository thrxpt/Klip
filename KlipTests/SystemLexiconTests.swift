import Foundation
import Testing
@testable import Klip

struct SystemLexiconTests {

    private var realDetector: LayoutDetector {
        LayoutDetector(lexicon: DictionaryServicesLexicon.shared, segmenter: NLWordSegmenter())
    }

    @Test func realLexiconPositiveAutoFixes() {
        let det = realDetector

        let positives: [(input: String, expected: String)] = [
            ("l;ylfu", "สวัสดี"),
            ("แนพพำแะ", "correct"),
            ("\"นพสก", "World"),
            ("8iy[", "ครับ"),
            ("g-hk.0", "เข้าใจ"),
            ("้ำสสน", "hello"),
            ("้ำสสน+", "hello!"),
            ("gs,nvodyo", "เหมือนกัน"),
            ("wfh", "ได้"),
            ("df", "กด"),
            ("พำฟแะ", "react"),
            ("wx", "ไป"),
        ]

        for item in positives {
            let verdict = det.evaluateText(item.input, pair: .kedmanee)
            #expect(
                verdict.decision.shouldFix,
                "Expected fix for \(item.input) -> \(item.expected), got \(verdict.decision): \(verdict.explanation)"
            )
            #expect(verdict.candidate.text == item.expected)
        }
    }

    @Test func realLexiconZeroFalsePositives() {
        let det = realDetector

        let keepOriginal = [
            "ok", "me", "if", "so", "cd",
            "ทำ", "นา", "กินข้าว", "เจอกัน", "มั้ย", "เนอะ",
            "สวัสดี", "ขอบคุณ", "น้ำ",
            "JSON", "WFH", "foo_bar", "https://apple.com", "user@test.com",
            "5555", "แอปKlip", "don't", "e-mail",
            "fixes", "apps", "users", "corrected", "running",
        ]

        for input in keepOriginal {
            let verdict = det.evaluateText(input, pair: .kedmanee)
            #expect(
                !verdict.decision.shouldFix,
                "False positive on '\(input)' -> '\(verdict.candidate.text)' (\(verdict.decision)): \(verdict.explanation)"
            )
        }
    }

    @MainActor
    @Test func settingsStoreJSONRoundTrip() throws {
        let suiteName = "klip.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store1 = SettingsStore(defaults: defaults)
        store1.mutate { cfg in
            cfg.autoFixEnabled = false
            cfg.layoutPair = .pattaChote
            cfg.ignoreList.add("l;ylfu", learned: false)
            cfg.appRules.append(AppRule(bundleID: "com.example.App", displayName: "Example", automation: .off))
        }

        let store2 = SettingsStore(defaults: defaults)
        #expect(store2.value.autoFixEnabled == false)
        #expect(store2.value.layoutPair == .pattaChote)
        #expect(store2.value.ignoreList.contains("l;ylfu"))
        #expect(store2.value.automation(for: "com.example.App") == .off)
    }
}
