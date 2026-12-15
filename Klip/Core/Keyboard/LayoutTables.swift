import Foundation

nonisolated struct KeySlot: Sendable, Hashable {
    let position: KeyPosition
    let base: Unicode.Scalar?
    let shift: Unicode.Scalar?
}

/// Authoritative key position -> Unicode scalar tables matching macOS ABC, Thai Kedmanee, and Thai Pattachote.
/// Iterates `unicodeScalars` rather than `Character` because Thai combining marks would otherwise coalesce.
nonisolated enum LayoutTables {
    private static let latinBaseScalars: [Unicode.Scalar?] = "`1234567890-=qwertyuiop[]\\asdfghjkl;'zxcvbnm,./".unicodeScalars.map { $0 }
    private static let latinShiftScalars: [Unicode.Scalar?] = "~!@#$%^&*()_+QWERTYUIOP{}|ASDFGHJKL:\"ZXCVBNM<>?".unicodeScalars.map { $0 }

    private static let kedmaneeBaseScalars: [Unicode.Scalar?] = "-ๅ/_ภถุึคตจขชๆไำพะัีรนยบลฃฟหกดเ้่าสวงผปแอิืทมใฝ".unicodeScalars.map { $0 }
    private static let kedmaneeShiftScalars: [Unicode.Scalar?] = "%+๑๒๓๔ู฿๕๖๗๘๙๐\"ฎฑธํ๊ณฯญฐ,ฅฤฆฏโฌ็๋ษศซ.()ฉฮฺ์?ฒฬฦ".unicodeScalars.map { $0 }

    private static let pattaChoteBaseScalars: [Unicode.Scalar?] = [
        scalar("฿"), nil, scalar("๒"), scalar("๓"), scalar("๔"), scalar("๕"), scalar("ู"), scalar("๗"), scalar("๘"), scalar("๙"), scalar("๐"), scalar("๑"), scalar("๖"),
        scalar("็"), scalar("ต"), scalar("ย"), scalar("อ"), scalar("ร"), scalar("่"), scalar("ด"), scalar("ม"), scalar("ว"), scalar("แ"), scalar("ใ"), scalar("ฌ"), scalar("ฃ"),
        scalar("้"), scalar("ท"), scalar("ง"), scalar("ก"), scalar("ั"), scalar("ี"), scalar("า"), scalar("น"), scalar("เ"), scalar("ไ"), scalar("ข"),
        scalar("บ"), scalar("ป"), scalar("ล"), scalar("ห"), scalar("ิ"), scalar("ค"), scalar("ส"), scalar("ะ"), scalar("จ"), scalar("พ"),
    ]

    private static let pattaChoteShiftScalars: [Unicode.Scalar?] = [
        nil, nil, scalar("\""), scalar("/"), scalar(","), scalar("?"), scalar("ุ"), scalar("_"), scalar("."), scalar("("), scalar(")"), scalar("-"), scalar("%"),
        scalar("๊"), scalar("ฤ"), scalar("ๆ"), scalar("ญ"), scalar("ษ"), scalar("ึ"), scalar("ฝ"), scalar("ซ"), scalar("ถ"), scalar("ฒ"), scalar("ฯ"), scalar("ฦ"), scalar("ฅ"),
        scalar("๋"), scalar("ธ"), scalar("ำ"), scalar("ณ"), scalar("์"), scalar("ื"), scalar("ผ"), scalar("ช"), scalar("โ"), scalar("ฆ"), scalar("ฑ"),
        scalar("ฎ"), scalar("ฏ"), scalar("ฐ"), scalar("ภ"), scalar("ั"), scalar("ศ"), scalar("ฮ"), scalar("ฟ"), scalar("ฉ"), scalar("ฬ"),
    ]

    private static func scalar(_ s: String) -> Unicode.Scalar {
        precondition(s.unicodeScalars.count == 1)
        return s.unicodeScalars.first!
    }

    static func slots(for id: LayoutID) -> [KeySlot] {
        let base: [Unicode.Scalar?]
        let shift: [Unicode.Scalar?]
        switch id {
        case .latinQWERTY:
            base = latinBaseScalars
            shift = latinShiftScalars
        case .thaiKedmanee:
            base = kedmaneeBaseScalars
            shift = kedmaneeShiftScalars
        case .thaiPattaChote:
            base = pattaChoteBaseScalars
            shift = pattaChoteShiftScalars
        }
        precondition(base.count == KeyPosition.tableOrder.count && shift.count == KeyPosition.tableOrder.count)
        return KeyPosition.tableOrder.enumerated().map { idx, position in
            KeySlot(position: position, base: base[idx], shift: shift[idx])
        }
    }
}

nonisolated struct KeyboardLayout: Sendable {
    let id: LayoutID
    let slots: [KeySlot]
    private let forward: [KeyPosition: (base: Unicode.Scalar?, shift: Unicode.Scalar?)]
    private let reverse: [Unicode.Scalar: KeyStroke]

    private static let cachedLatin = KeyboardLayout(building: .latinQWERTY)
    private static let cachedKedmanee = KeyboardLayout(building: .thaiKedmanee)
    private static let cachedPattaChote = KeyboardLayout(building: .thaiPattaChote)

    static func named(_ id: LayoutID) -> KeyboardLayout {
        switch id {
        case .latinQWERTY: return cachedLatin
        case .thaiKedmanee: return cachedKedmanee
        case .thaiPattaChote: return cachedPattaChote
        }
    }

    private init(building id: LayoutID) {
        self.id = id
        let slots = LayoutTables.slots(for: id)
        self.slots = slots

        var fwd: [KeyPosition: (base: Unicode.Scalar?, shift: Unicode.Scalar?)] = [:]
        fwd.reserveCapacity(slots.count)
        var rev: [Unicode.Scalar: KeyStroke] = [:]
        rev.reserveCapacity(slots.count * 2)

        for slot in slots {
            fwd[slot.position] = (slot.base, slot.shift)
        }
        // Populate base entries before shifted entries so duplicate scalars (e.g. Pattachote ั) map to unshifted keys.
        for slot in slots {
            if let b = slot.base, rev[b] == nil {
                rev[b] = KeyStroke(slot.position, shift: false)
            }
        }
        for slot in slots {
            if let s = slot.shift, rev[s] == nil {
                rev[s] = KeyStroke(slot.position, shift: true)
            }
        }

        self.forward = fwd
        self.reverse = rev
    }

    func scalar(for stroke: KeyStroke) -> Unicode.Scalar? {
        guard let pair = forward[stroke.position] else { return nil }
        let useShift: Bool
        if id.script == .latin && stroke.position.isLatinLetterKey {
            useShift = stroke.shift != stroke.capsLock
        } else {
            useShift = stroke.shift
        }
        return useShift ? pair.shift : pair.base
    }

    func stroke(for scalar: Unicode.Scalar) -> KeyStroke? {
        reverse[scalar]
    }

    func render(_ strokes: [KeyStroke]) -> String {
        var view = String.UnicodeScalarView()
        view.reserveCapacity(strokes.count)
        for stroke in strokes {
            if let scalar = scalar(for: stroke) {
                view.append(scalar)
            }
        }
        return String(view)
    }

    func strokes(typing text: String) -> [KeyStroke]? {
        var result: [KeyStroke] = []
        result.reserveCapacity(text.unicodeScalars.count)
        for scalar in text.unicodeScalars {
            guard let stroke = reverse[scalar] else { return nil }
            result.append(stroke)
        }
        return result
    }
}
