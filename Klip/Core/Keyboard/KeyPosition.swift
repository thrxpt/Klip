import Foundation

nonisolated enum KeyPosition: UInt16, CaseIterable, Sendable, Codable, Hashable {
    case grave = 50, n1 = 18, n2 = 19, n3 = 20, n4 = 21, n5 = 23, n6 = 22, n7 = 26, n8 = 28, n9 = 25, n0 = 29, minus = 27, equal = 24
    case q = 12, w = 13, e = 14, r = 15, t = 17, y = 16, u = 32, i = 34, o = 31, p = 35, leftBracket = 33, rightBracket = 30, backslash = 42
    case a = 0, s = 1, d = 2, f = 3, g = 5, h = 4, j = 38, k = 40, l = 37, semicolon = 41, quote = 39
    case z = 6, x = 7, c = 8, v = 9, b = 11, n = 45, m = 46, comma = 43, period = 47, slash = 44

    /// Canonical ANSI row order aligned with `LayoutTables` definitions. Do not reorder.
    static let tableOrder: [KeyPosition] = [
        .grave, .n1, .n2, .n3, .n4, .n5, .n6, .n7, .n8, .n9, .n0, .minus, .equal,
        .q, .w, .e, .r, .t, .y, .u, .i, .o, .p, .leftBracket, .rightBracket, .backslash,
        .a, .s, .d, .f, .g, .h, .j, .k, .l, .semicolon, .quote,
        .z, .x, .c, .v, .b, .n, .m, .comma, .period, .slash,
    ]

    var isLatinLetterKey: Bool {
        switch self {
        case .a, .b, .c, .d, .e, .f, .g, .h, .i, .j, .k, .l, .m,
             .n, .o, .p, .q, .r, .s, .t, .u, .v, .w, .x, .y, .z:
            return true
        default:
            return false
        }
    }

    var displayName: String {
        switch self {
        case .grave: return "`"
        case .n1: return "1"
        case .n2: return "2"
        case .n3: return "3"
        case .n4: return "4"
        case .n5: return "5"
        case .n6: return "6"
        case .n7: return "7"
        case .n8: return "8"
        case .n9: return "9"
        case .n0: return "0"
        case .minus: return "-"
        case .equal: return "="
        case .q: return "Q"
        case .w: return "W"
        case .e: return "E"
        case .r: return "R"
        case .t: return "T"
        case .y: return "Y"
        case .u: return "U"
        case .i: return "I"
        case .o: return "O"
        case .p: return "P"
        case .leftBracket: return "["
        case .rightBracket: return "]"
        case .backslash: return "\\"
        case .a: return "A"
        case .s: return "S"
        case .d: return "D"
        case .f: return "F"
        case .g: return "G"
        case .h: return "H"
        case .j: return "J"
        case .k: return "K"
        case .l: return "L"
        case .semicolon: return ";"
        case .quote: return "'"
        case .z: return "Z"
        case .x: return "X"
        case .c: return "C"
        case .v: return "V"
        case .b: return "B"
        case .n: return "N"
        case .m: return "M"
        case .comma: return ","
        case .period: return "."
        case .slash: return "/"
        }
    }
}
