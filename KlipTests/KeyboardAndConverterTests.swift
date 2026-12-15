import Carbon
import Foundation
import Testing
@testable import Klip

struct KeyboardAndConverterTests {

    @Test func tableInvariants() {
        #expect(KeyPosition.allCases.count == 47)
        #expect(KeyPosition.tableOrder.count == 47)
        #expect(Set(KeyPosition.tableOrder).count == 47)

        for layoutID in LayoutID.allCases {
            let layout = KeyboardLayout.named(layoutID)
            #expect(layout.slots.count == 47)
        }

        let latinScalars = KeyboardLayout.named(.latinQWERTY).slots.flatMap { [$0.base, $0.shift] }.compactMap { $0 }
        #expect(latinScalars.count == 94)
        #expect(Set(latinScalars).count == 94)

        let kedmaneeScalars = KeyboardLayout.named(.thaiKedmanee).slots.flatMap { [$0.base, $0.shift] }.compactMap { $0 }
        #expect(kedmaneeScalars.count == 94)
        #expect(Set(kedmaneeScalars).count == 94)
    }

    @Test func layoutTablesMatchSystemUCKeyTranslate() throws {
        let targets: [(LayoutID, String)] = [
            (.latinQWERTY, "com.apple.keylayout.ABC"),
            (.thaiKedmanee, "com.apple.keylayout.Thai"),
            (.thaiPattaChote, "com.apple.keylayout.Thai-PattaChote"),
        ]

        for (layoutID, sourceID) in targets {
            let systemSlots = try dumpSystemLayout(sourceID: sourceID)
            let table = KeyboardLayout.named(layoutID)
            for slot in table.slots {
                let actual = try #require(systemSlots[slot.position.rawValue])
                #expect(slot.base == actual.base, "Base mismatch for \(layoutID) keyCode \(slot.position.rawValue)")
                #expect(slot.shift == actual.shift, "Shift mismatch for \(layoutID) keyCode \(slot.position.rawValue)")
            }
        }
    }

    @Test func userExamplesKedmanee() {
        let converter = TextConverter(pair: .kedmanee)

        #expect(converter.convert("l;ylfu") == Conversion(text: "สวัสดี", direction: .latinToThai, unmappedCount: 0))
        #expect(converter.convert("สวัสดี") == Conversion(text: "l;ylfu", direction: .thaiToLatin, unmappedCount: 0))
        #expect(converter.convert("แนพพำแะ") == Conversion(text: "correct", direction: .thaiToLatin, unmappedCount: 0))
        #expect(converter.convert("correct") == Conversion(text: "แนพพำแะ", direction: .latinToThai, unmappedCount: 0))
        #expect(converter.convert("\"นพสก") == Conversion(text: "World", direction: .thaiToLatin, unmappedCount: 0))
        #expect(converter.convert("8iy[", direction: .latinToThai).text == "ครับ")
        #expect(converter.convert("g-hk.0", direction: .latinToThai).text == "เข้าใจ")
        #expect(converter.convert("้ำสสน").text == "hello")
        #expect(converter.convert("้ำสสน+").text == "hello!")
        #expect(converter.convert("ไนพสก").text == "world")
        #expect(converter.convert("gs,nvodyo").text == "เหมือนกัน")
        #expect(converter.convert("l;ylfu 8iy[", direction: .latinToThai).text == "สวัสดี ครับ")
    }

    @Test func elevenAsymmetricPunctuationPairs() {
        let converter = TextConverter(pair: .kedmanee)

        let asymmetricPairs: [(en: String, enToTh: String, th: String, thToEn: String)] = [
            ("-", "ข", "-", "`"),
            ("\"", ".", "\"", "W"),
            (".", "ใ", ".", "\""),
            ("?", "ฦ", "?", "M"),
            ("(", "๖", "(", "Z"),
            (")", "๗", ")", "X"),
            (",", "ม", ",", "}"),
            ("/", "ฝ", "/", "2"),
            ("_", "๘", "_", "3"),
            ("%", "๔", "%", "~"),
            ("+", "๙", "+", "!"),
        ]

        for pair in asymmetricPairs {
            #expect(converter.convert(pair.en, direction: .latinToThai).text == pair.enToTh)
            #expect(converter.convert(pair.th, direction: .thaiToLatin).text == pair.thToEn)
        }
    }

    @Test func involutionAcrossAllPrintableKeysAndMultiWordStrings() {
        let converter = TextConverter(pair: .kedmanee)
        let samples = [
            "Hello, World!",
            "swift_compiler-2026?",
            "\"Quoted\" (100%) + 1/2 = _ok_",
            "`~!@#$%^&*()-_=+[]\\{}|;':\",./<>?",
            "l;ylfu 8iy[",
        ]

        for sample in samples {
            let toThai = converter.convert(sample, direction: .latinToThai)
            let roundTrip = converter.convert(toThai.text, direction: .thaiToLatin)
            #expect(roundTrip.text == sample)
            #expect(toThai.unmappedCount == roundTrip.unmappedCount)
        }
    }

    @Test func losslessStrokeRenderingAndCapsLockBehavior() {
        let converter = TextConverter(pair: .kedmanee)
        let strokes = [
            KeyStroke(.w, shift: true),
            KeyStroke(.o),
            KeyStroke(.r),
            KeyStroke(.l),
            KeyStroke(.d),
        ]
        #expect(converter.render(strokes, on: .thaiKedmanee) == "\"นพสก")
        #expect(converter.render(strokes, on: .latinQWERTY) == "World")

        let capsLatin = KeyboardLayout.named(.latinQWERTY).scalar(for: KeyStroke(.a, shift: false, capsLock: true))
        let capsShiftLatin = KeyboardLayout.named(.latinQWERTY).scalar(for: KeyStroke(.a, shift: true, capsLock: true))
        let capsThai = KeyboardLayout.named(.thaiKedmanee).scalar(for: KeyStroke(.a, shift: false, capsLock: true))
        #expect(capsLatin == "A")
        #expect(capsShiftLatin == "a")
        #expect(capsThai == "ฟ")
    }

    @Test func pattaChoteMappingRoundTrip() {
        let converter = TextConverter(pair: .pattaChote)
        // Typing "สวัสดี" on US layout when Pattachote was intended: m=ส, o=ว, g=ั, m=ส, u=ด, h=ี
        #expect(converter.convert("mogmuh", direction: .latinToThai).text == "สวัสดี")
        #expect(converter.convert("สวัสดี", direction: .thaiToLatin).text == "mogmuh")
        // Typing "correct" on Pattachote: ค=n, ว=o, ร=t, ร=t, เ=l, ค=n, ต=w -> nottlnw? Let's test reverse:
        let toThai = converter.convert("correct", direction: .latinToThai)
        let back = converter.convert(toThai.text, direction: .thaiToLatin)
        #expect(back.text == "correct")
    }

    private func dumpSystemLayout(sourceID: String) throws -> [UInt16: (base: Unicode.Scalar?, shift: Unicode.Scalar?)] {
        let filter = [kTISPropertyInputSourceID as String: sourceID] as CFDictionary
        let rawList = TISCreateInputSourceList(filter, true)?.takeRetainedValue() as? [TISInputSource]
        let source = try #require(rawList?.first, "Missing system input source \(sourceID)")
        let ptr = try #require(TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData))
        let data = Unmanaged<CFData>.fromOpaque(ptr).takeUnretainedValue() as Data

        var result: [UInt16: (base: Unicode.Scalar?, shift: Unicode.Scalar?)] = [:]
        data.withUnsafeBytes { raw in
            let layoutPtr = raw.bindMemory(to: UCKeyboardLayout.self).baseAddress!
            func translate(_ keyCode: UInt16, shift: Bool) -> Unicode.Scalar? {
                var deadKeyState: UInt32 = 0
                var chars = [UniChar](repeating: 0, count: 4)
                var actualLen = 0
                let mod: UInt32 = shift ? UInt32(shiftKey >> 8) : 0
                let status = UCKeyTranslate(
                    layoutPtr,
                    keyCode,
                    UInt16(kUCKeyActionDown),
                    mod,
                    UInt32(LMGetKbdType()),
                    OptionBits(kUCKeyTranslateNoDeadKeysBit),
                    &deadKeyState,
                    4,
                    &actualLen,
                    &chars
                )
                guard status == noErr, actualLen == 1 else { return nil }
                return Unicode.Scalar(chars[0])
            }

            for pos in KeyPosition.tableOrder {
                result[pos.rawValue] = (translate(pos.rawValue, shift: false), translate(pos.rawValue, shift: true))
            }
        }
        return result
    }
}
