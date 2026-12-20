import Foundation
import os
import Testing
@testable import Klip

struct SystemLexiconTests {
    private final class MockThaiDictionaryState: Sendable {
        struct Snapshot: Sendable {
            var available: Bool = false
            var invalidationCount: Int = 0
            var lookupCalls: [String] = []
        }

        private let storage = OSAllocatedUnfairLock(initialState: Snapshot())

        var available: Bool {
            get { storage.withLock { $0.available } }
            set { storage.withLock { $0.available = newValue } }
        }

        var invalidationCount: Int {
            storage.withLock { $0.invalidationCount }
        }

        func invalidate() {
            storage.withLock { $0.invalidationCount += 1 }
        }

        func lookup(_ word: String) -> Bool {
            storage.withLock { state in
                state.lookupCalls.append(word)
                return state.available
            }
        }
    }

    private var realDetector: LayoutDetector {
        DictionaryServicesLexicon.shared.warmUp()
        return LayoutDetector(lexicon: DictionaryServicesLexicon.shared, segmenter: NLWordSegmenter())
    }

    @Test func realLexiconEnglishPositiveAutoFixes() {
        assertPositiveAutoFixes([
            ("แนพพำแะ", "correct"),
            ("\"นพสก", "World"),
            ("้ำสสน", "hello"),
            ("้ำสสน+", "hello!"),
            ("พำฟแะ", "react"),
        ])
    }

    @Test(.enabled(if: DictionaryServicesLexicon.shared.isThaiDictionaryAvailable, "Requires macOS Thai dictionary (พจนานุกรมภาษาไทย)"))
    func realLexiconThaiPositiveAutoFixes() {
        assertPositiveAutoFixes([
            ("l;ylfu", "สวัสดี"),
            ("8iy[", "ครับ"),
            ("g-hk.0", "เข้าใจ"),
            ("gs,nvodyo", "เหมือนกัน"),
            ("wfh", "ได้"),
            ("df", "กด"),
            ("wx", "ไป"),
            ("gxHo", "เป็น"),
            ("gpHo", "เย็น"),
            ("gsHo", "เห็น"),
            ("gfHd", "เด็ก"),
            ("cviN", "แอร์"),
            ("gTv", "เธอ"),
            ("dkiNf", "การ์ด"),
            ("glkiN", "เสาร์"),
        ])
    }

    private func assertPositiveAutoFixes(_ positives: [(input: String, expected: String)]) {
        let det = realDetector
        for item in positives {
            let verdict = det.evaluateText(item.input, pair: .kedmanee)
            #expect(
                verdict.decision.shouldFix,
                "Expected fix for \(item.input) -> \(item.expected), got \(verdict.decision): \(verdict.explanation)"
            )
            #expect(verdict.candidate.text == item.expected)
        }
    }

    @Test func realLexiconEnglishZeroFalsePositives() {
        assertZeroFalsePositives([
            "ok", "me", "if", "so", "cd",
            "JSON", "WFH", "foo_bar", "myVar", "iPhone", "iPad", "macOS", "SwiftUI", "getUserID", "https://apple.com", "user@test.com",
            "5555", "แอปKlip", "don't", "e-mail",
            "fixes", "apps", "users", "corrected", "running",
        ])
    }

    @Test(.enabled(if: DictionaryServicesLexicon.shared.isThaiDictionaryAvailable, "Requires macOS Thai dictionary (พจนานุกรมภาษาไทย)"))
    func realLexiconThaiZeroFalsePositives() {
        assertZeroFalsePositives([
            "ทำ", "นา", "กินข้าว", "เจอกัน", "มั้ย", "เนอะ",
            "สวัสดี", "ขอบคุณ", "น้ำ",
        ])
    }

    private func assertZeroFalsePositives(_ keepOriginal: [String]) {
        let det = realDetector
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
            cfg.showConversionPopup = false
            cfg.layoutPair = .pattaChote
            cfg.ignoreList.add("l;ylfu", learned: false)
            cfg.appRules.append(AppRule(bundleID: "com.example.App", displayName: "Example", automation: .off))
        }

        let store2 = SettingsStore(defaults: defaults)
        #expect(store2.value.autoFixEnabled == false)
        #expect(store2.value.showConversionPopup == false)
        #expect(store2.value.layoutPair == .pattaChote)
        #expect(store2.value.ignoreList.contains("l;ylfu"))
        #expect(store2.value.automation(for: "com.example.App") == .off)

        // Decoding legacy JSON that lacks newer keys falls back to defaults cleanly.
        let legacyJSON = Data("{\"schemaVersion\":2,\"autoFixEnabled\":false}".utf8)
        let decodedLegacy = try JSONDecoder().decode(KlipSettings.self, from: legacyJSON)
        #expect(decodedLegacy.autoFixEnabled == false)
        #expect(decodedLegacy.showConversionPopup == true)
        #expect(decodedLegacy.instantAutoFix == true)
        #expect(decodedLegacy.convertHotkey == .shiftBackspace)

        let freshSuite = "klip.defaults.\(UUID().uuidString)"
        let freshDefaults = try #require(UserDefaults(suiteName: freshSuite))
        defer { freshDefaults.removePersistentDomain(forName: freshSuite) }
        let freshStore = SettingsStore(defaults: freshDefaults)
        #expect(freshStore.value.instantAutoFix == true)
        #expect(freshStore.value.showConversionPopup == true)
        #expect(freshStore.value.convertHotkey == .shiftBackspace)
        #expect(KlipSettings.default.appRules.isEmpty)
        #expect(KlipSettings.default.automation(for: "com.apple.Terminal") == .auto)

        // Migrating v2 settings clears legacy default .manualOnly rules while keeping custom app rules and user options.
        let v2Suite = "klip.v2migration.\(UUID().uuidString)"
        let v2Defaults = try #require(UserDefaults(suiteName: v2Suite))
        defer { v2Defaults.removePersistentDomain(forName: v2Suite) }
        var v2Settings = KlipSettings(
            schemaVersion: 2,
            convertHotkey: .optionCommandK,
            appRules: [
                AppRule(bundleID: "com.apple.Terminal", displayName: "Terminal", automation: .manualOnly),
                AppRule(bundleID: "com.apple.dt.Xcode", displayName: "Xcode", automation: .off),
                AppRule(bundleID: "com.custom.App", displayName: "Custom", automation: .manualOnly),
            ]
        )
        v2Settings.ignoreList.add("customword", learned: false)
        v2Defaults.set(try JSONEncoder().encode(v2Settings), forKey: "klip.settings.v2")

        let migrated = SettingsStore(defaults: v2Defaults)
        #expect(migrated.value.schemaVersion == 3)
        #expect(migrated.value.convertHotkey == .optionCommandK)
        #expect(migrated.value.ignoreList.contains("customword"))
        #expect(migrated.value.automation(for: "com.apple.Terminal") == .auto)
        #expect(migrated.value.automation(for: "com.apple.dt.Xcode") == .off)
        #expect(migrated.value.automation(for: "com.custom.App") == .manualOnly)
    }

    @Test func realLexiconEnglishInstantMidWordKeyByKeyPositives() {
        assertInstantMidWordPositives([
            ("แนพพำแะ", .thaiKedmanee, "correct"),
            ("้ำสสน", .thaiKedmanee, "hello"),
            ("ไนพสก", .thaiKedmanee, "world"),
            ("\"นพสก", .thaiKedmanee, "World"),
            ("พำฟแะ", .thaiKedmanee, "react"),
        ])
    }

    @Test(.enabled(if: DictionaryServicesLexicon.shared.isThaiDictionaryAvailable, "Requires macOS Thai dictionary (พจนานุกรมภาษาไทย)"))
    func realLexiconThaiInstantMidWordKeyByKeyPositives() {
        assertInstantMidWordPositives([
            ("l;ylfu", .latinQWERTY, "สวัสดี"),
            ("8iy[", .latinQWERTY, "ครับ"),
            ("g-hk.0", .latinQWERTY, "เข้าใจ"),
            ("w,j", .latinQWERTY, "ไม่"),
            ("c]h;", .latinQWERTY, "แล้ว"),
            ("wfh", .latinQWERTY, "ได้"),
            ("dbo", .latinQWERTY, "กิน"),
            ("gik", .latinQWERTY, "เรา"),
            ("iyd", .latinQWERTY, "รัก"),
            ("gvk", .latinQWERTY, "เอา"),
            ("wfhot", .latinQWERTY, "ได้นะ"),
            ("dbovtwi", .latinQWERTY, "กินอะไร"),
            ("dyowx", .latinQWERTY, "กันไป"),
            ("ovowx", .latinQWERTY, "นอนไป"),
            ("wx", .latinQWERTY, "ไป"),
            ("df", .latinQWERTY, "กด"),
            (",k", .latinQWERTY, "มา"),
            (",u", .latinQWERTY, "มี"),
            ("f^", .latinQWERTY, "ดู"),
            ("gxHo", .latinQWERTY, "เป็น"),
            ("gpHo", .latinQWERTY, "เย็น"),
            ("gsHo", .latinQWERTY, "เห็น"),
            ("gfHd", .latinQWERTY, "เด็ก"),
            ("cviN", .latinQWERTY, "แอร์"),
            ("gTv", .latinQWERTY, "เธอ"),
            ("dkiNf", .latinQWERTY, "การ์ด"),
            ("glkiN", .latinQWERTY, "เสาร์"),
            ("wxdyo", .latinQWERTY, "ไปกัน"),
            ("wxot", .latinQWERTY, "ไปนะ"),
        ])
    }

    private func assertInstantMidWordPositives(_ cases: [(input: String, layout: LayoutID, expected: String)]) {
        let det = realDetector

        for item in cases {
            var session = TypingSession(detector: det, settings: .default)
            var activeLayout = item.layout
            let keys = TypedKey.typing(item.input, on: item.layout)
            #expect(keys.count == item.input.unicodeScalars.count)

            var screenScalars: [Unicode.Scalar] = []
            var didAutoFix = false

            for key in keys {
                let currentLayout = KeyboardLayout.named(activeLayout)
                let produced = currentLayout.scalar(for: key.stroke)
                let ctx = InputContext(automation: .auto, secureInput: false, activeLayout: activeLayout)
                let resp = session.handle(.key(TypedKey(stroke: key.stroke, produced: produced)), in: ctx)

                if resp.disposition == .pass, let produced {
                    screenScalars.append(produced)
                }
                for step in resp.output {
                    switch step {
                    case .deleteBackward(let count):
                        screenScalars.removeLast(min(count, screenScalars.count))
                    case .insertText(let text):
                        screenScalars.append(contentsOf: text.unicodeScalars)
                    case .pressDelimiter(let delimiter):
                        if let text = delimiter.insertedText {
                            screenScalars.append(contentsOf: text.unicodeScalars)
                        }
                    }
                }
                for effect in resp.sideEffects {
                    if case .selectInputSource(let nextLayout) = effect {
                        activeLayout = nextLayout
                    }
                    if case .report(.autoFixed) = effect {
                        didAutoFix = true
                    }
                }
            }

            let screenText = String(String.UnicodeScalarView(screenScalars))
            #expect(didAutoFix, "Expected instant mid-word fix for \(item.input)")
            #expect(screenText == item.expected, "Expected '\(item.expected)' on screen for '\(item.input)', got '\(screenText)'")
        }
    }

    @Test func realLexiconZeroMidWordFalsePositivesKeyByKey() {
        let det = realDetector

        let englishWords = [
            "about", "another", "different", "depend", "global", "google",
            "little", "option", "sound", "write", "morning", "local",
            "don't", "e-mail", "yes/no", "foo_bar", "https://apple.com",
            "mkdir", "grpc", "firestore", "localhost", "stderr", "stdin",
            "workflow", "workflows", "github", "xcode", "vscode", "supabase",
            "full", "skip", "-v", ".o",
            "myVar", "iPhone", "iPad", "macOS", "SwiftUI", "getUserID",
        ]
        for word in englishWords {
            var session = TypingSession(detector: det, settings: .default)
            let ctx = InputContext(automation: .auto, secureInput: false, activeLayout: .latinQWERTY)
            for key in TypedKey.typing(word, on: .latinQWERTY) {
                let resp = session.handle(.key(key), in: ctx)
                #expect(resp.disposition == .pass, "False mid-word conversion while typing EN '\(word)'")
            }
        }

        let thaiWords = [
            "กาแฟ", "สวัสดี", "ประเทศไทย", "ทำไม", "พนัน", "กินข้าว",
        ]
        for word in thaiWords {
            var session = TypingSession(detector: det, settings: .default)
            let ctx = InputContext(automation: .auto, secureInput: false, activeLayout: .thaiKedmanee)
            for key in TypedKey.typing(word, on: .thaiKedmanee) {
                let resp = session.handle(.key(key), in: ctx)
                #expect(resp.disposition == .pass, "False mid-word conversion while typing TH '\(word)'")
            }
        }
    }

    @Test func realLexiconLearnWordOnInstantRevertPreventsSubsequentAutoFix() {
        var session = TypingSession(detector: realDetector, settings: .default)
        let thCtx = InputContext(automation: .auto, secureInput: false, activeLayout: .thaiKedmanee)
        let enCtx = InputContext(automation: .auto, secureInput: false, activeLayout: .latinQWERTY)

        let keys = TypedKey.typing("แนพพำแะ", on: .thaiKedmanee)
        for key in keys.dropLast() {
            let resp = session.handle(.key(key), in: thCtx)
            #expect(resp.disposition == .pass)
        }

        let triggerResp = session.handle(.key(keys.last!), in: thCtx)
        #expect(triggerResp.disposition == .swallow)
        #expect(triggerResp.output == [.deleteBackward(6), .insertText("correct")])
        #expect(triggerResp.sideEffects.contains(.selectInputSource(.latinQWERTY)))

        let revertResp = session.handle(.backspace, in: enCtx)
        #expect(revertResp.disposition == .swallow)
        #expect(revertResp.output == [.deleteBackward(7), .insertText("แนพพำแะ")])
        #expect(revertResp.sideEffects.contains(.selectInputSource(.thaiKedmanee)))
        #expect(revertResp.sideEffects.contains(.learnIgnore("แนพพำแะ")))
        #expect(session.settings.ignoreList.contains("แนพพำแะ"))

        for key in TypedKey.typing("แนพพำแะ", on: .thaiKedmanee) {
            let retypeResp = session.handle(.key(key), in: thCtx)
            #expect(retypeResp.disposition == .pass)
        }
        let delimResp = session.handle(.delimiter(.space), in: thCtx)
        #expect(delimResp.disposition == .pass)
    }

    @MainActor
    @Test func customDictionaryPersistsThroughSettingsStoreAndRealDetector() throws {
        let suiteName = "klip.customdict.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store1 = SettingsStore(defaults: defaults)
        store1.mutate { cfg in
            _ = cfg.customDictionary.addBulk("supabase, งื้อ")
        }

        let store2 = SettingsStore(defaults: defaults)
        #expect(store2.value.customDictionary.entries.count == 2)
        #expect(store2.value.customDictionary.contains("Supabase", script: .latin))
        #expect(store2.value.customDictionary.contains("งื้อ", script: .thai))

        let legacyJSON = Data("{\"schemaVersion\":3,\"autoFixEnabled\":true}".utf8)
        let decodedLegacy = try JSONDecoder().decode(KlipSettings.self, from: legacyJSON)
        #expect(decodedLegacy.customDictionary.isEmpty)

        let det = realDetector
        #expect(!det.evaluateText("หียฟิฟหำ", pair: .kedmanee).decision.shouldFix)
        #expect(!det.evaluateText("'nhv", pair: .kedmanee).decision.shouldFix)

        let custom = store2.value.customDictionary
        let supabaseVerdict = det.evaluateText("หียฟิฟหำ", pair: .kedmanee, customDictionary: custom)
        #expect(supabaseVerdict.decision.shouldFix)
        #expect(supabaseVerdict.candidate.text == "supabase")

        let thaiVerdict = det.evaluateText("'nhv", pair: .kedmanee, customDictionary: custom)
        #expect(thaiVerdict.decision.shouldFix)
        #expect(thaiVerdict.candidate.text == "งื้อ")

        #expect(det.evaluateText("supabase", pair: .kedmanee, customDictionary: custom).decision == .keep(.alreadyValidInSource))
        #expect(det.evaluateText("งื้อ", pair: .kedmanee, customDictionary: custom).decision == .keep(.alreadyValidInSource))
    }

    @MainActor
    @Test func inputSourceControllerRefreshAndObservedSync() {
        let controller = InputSourceController()
        let initial = controller.currentLayout
        controller.refresh()
        #expect(controller.currentLayout == initial)

        controller.syncObserved(.thaiKedmanee)
        #expect(controller.currentLayout == .thaiKedmanee)

        controller.syncObserved(.latinQWERTY)
        #expect(controller.currentLayout == .latinQWERTY)

        controller.refresh()
        #expect(controller.currentLayout == initial)
    }

    @Test func thaiDictionaryRefreshClearsStaleThaiCacheAndPreservesLatinCache() {
        let state = MockThaiDictionaryState()
        let lexicon = DictionaryServicesLexicon(
            capacity: 64,
            thaiExactLookup: { word in state.lookup(word) },
            systemCacheInvalidator: { state.invalidate() }
        )

        #expect(!lexicon.isThaiDictionaryAvailable)
        #expect(!lexicon.contains("สวัสดี", script: .thai))
        #expect(!lexicon.contains("ขอบคุณ", script: .thai))
        #expect(lexicon.contains("correct", script: .latin))

        state.available = true
        let refreshed = lexicon.refreshThaiDictionaryAvailability()

        #expect(state.invalidationCount == 1)
        #expect(refreshed)
        #expect(lexicon.isThaiDictionaryAvailable)
        #expect(lexicon.contains("สวัสดี", script: .thai))
        #expect(lexicon.contains("ขอบคุณ", script: .thai))
        #expect(lexicon.contains("correct", script: .latin))

        state.available = false
        let disabled = lexicon.refreshThaiDictionaryAvailability()

        #expect(state.invalidationCount == 2)
        #expect(!disabled)
        #expect(!lexicon.isThaiDictionaryAvailable)
        #expect(!lexicon.contains("สวัสดี", script: .thai))
        #expect(lexicon.contains("correct", script: .latin))
    }

    @MainActor
    @Test func systemTypoCorrectorFixesRealEnglishAndThaiTypos() throws {
        let lexicon = DictionaryServicesLexicon.shared
        lexicon.warmUp()
        let suggester = SystemTypoSuggester()
        let corrector = TypoCorrector(
            lexicon: lexicon,
            segmenter: NLWordSegmenter(),
            suggester: suggester
        )

        for (typed, expected) in [("teh", "the"), ("wrold", "world"), ("hrllo", "hello"), ("definately", "definitely")] {
            let word = try #require(TypedWord(typing: typed, on: .latinQWERTY))
            let verdict = corrector.evaluate(word)
            #expect(verdict.decision.shouldFix, "Expected fix for \(typed)")
            #expect(verdict.candidate == expected, "Expected \(expected) for \(typed), got \(String(describing: verdict.candidate))")
        }

        #expect(suggester.suggestions(for: "สัวสดี", script: .thai).isEmpty)

        if lexicon.isThaiDictionaryAvailable {
            for (typed, expected) in [("สัวสดี", "สวัสดี"), ("คัรบ", "ครับ"), ("สวัสดร", "สวัสดี")] {
                let word = try #require(TypedWord(typing: typed, on: .thaiKedmanee))
                let verdict = corrector.evaluate(word)
                #expect(verdict.decision.shouldFix, "Expected Thai fix for \(typed)")
                #expect(verdict.candidate == expected, "Expected \(expected) for \(typed), got \(String(describing: verdict.candidate))")
            }
        }
    }
}
