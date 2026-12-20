import Foundation

nonisolated enum KeyAdjacency {
    struct Coordinate: Sendable, Hashable {
        let row: Double
        let col: Double
    }

    private static let maxNeighborDistance: Double = 1.45

    private static let coordinates: [KeyPosition: Coordinate] = [
        .grave: Coordinate(row: 0, col: 0.0),
        .n1: Coordinate(row: 0, col: 1.0),
        .n2: Coordinate(row: 0, col: 2.0),
        .n3: Coordinate(row: 0, col: 3.0),
        .n4: Coordinate(row: 0, col: 4.0),
        .n5: Coordinate(row: 0, col: 5.0),
        .n6: Coordinate(row: 0, col: 6.0),
        .n7: Coordinate(row: 0, col: 7.0),
        .n8: Coordinate(row: 0, col: 8.0),
        .n9: Coordinate(row: 0, col: 9.0),
        .n0: Coordinate(row: 0, col: 10.0),
        .minus: Coordinate(row: 0, col: 11.0),
        .equal: Coordinate(row: 0, col: 12.0),

        .q: Coordinate(row: 1, col: 1.5),
        .w: Coordinate(row: 1, col: 2.5),
        .e: Coordinate(row: 1, col: 3.5),
        .r: Coordinate(row: 1, col: 4.5),
        .t: Coordinate(row: 1, col: 5.5),
        .y: Coordinate(row: 1, col: 6.5),
        .u: Coordinate(row: 1, col: 7.5),
        .i: Coordinate(row: 1, col: 8.5),
        .o: Coordinate(row: 1, col: 9.5),
        .p: Coordinate(row: 1, col: 10.5),
        .leftBracket: Coordinate(row: 1, col: 11.5),
        .rightBracket: Coordinate(row: 1, col: 12.5),
        .backslash: Coordinate(row: 1, col: 13.5),

        .a: Coordinate(row: 2, col: 1.75),
        .s: Coordinate(row: 2, col: 2.75),
        .d: Coordinate(row: 2, col: 3.75),
        .f: Coordinate(row: 2, col: 4.75),
        .g: Coordinate(row: 2, col: 5.75),
        .h: Coordinate(row: 2, col: 6.75),
        .j: Coordinate(row: 2, col: 7.75),
        .k: Coordinate(row: 2, col: 8.75),
        .l: Coordinate(row: 2, col: 9.75),
        .semicolon: Coordinate(row: 2, col: 10.75),
        .quote: Coordinate(row: 2, col: 11.75),

        .z: Coordinate(row: 3, col: 2.25),
        .x: Coordinate(row: 3, col: 3.25),
        .c: Coordinate(row: 3, col: 4.25),
        .v: Coordinate(row: 3, col: 5.25),
        .b: Coordinate(row: 3, col: 6.25),
        .n: Coordinate(row: 3, col: 7.25),
        .m: Coordinate(row: 3, col: 8.25),
        .comma: Coordinate(row: 3, col: 9.25),
        .period: Coordinate(row: 3, col: 10.25),
        .slash: Coordinate(row: 3, col: 11.25),
    ]

    private static let neighborTable: [KeyPosition: [KeyPosition]] = {
        var table: [KeyPosition: [KeyPosition]] = [:]
        for key in KeyPosition.allCases {
            let nearby = KeyPosition.allCases
                .filter { $0 != key }
                .compactMap { candidate -> (KeyPosition, Double)? in
                    let dist = distance(from: key, to: candidate)
                    return dist <= maxNeighborDistance ? (candidate, dist) : nil
                }
                .sorted { lhs, rhs in
                    if abs(lhs.1 - rhs.1) > 1e-6 {
                        return lhs.1 < rhs.1
                    }
                    return lhs.0.rawValue < rhs.0.rawValue
                }
                .map(\.0)
            table[key] = nearby
        }
        return table
    }()

    static func coordinate(of position: KeyPosition) -> Coordinate {
        coordinates[position] ?? Coordinate(row: 0, col: 0)
    }

    static func distance(from lhs: KeyPosition, to rhs: KeyPosition) -> Double {
        if lhs == rhs { return 0 }
        let a = coordinate(of: lhs)
        let b = coordinate(of: rhs)
        let dr = a.row - b.row
        let dc = a.col - b.col
        return (dr * dr + dc * dc).squareRoot()
    }

    static func neighbors(of position: KeyPosition) -> [KeyPosition] {
        neighborTable[position] ?? []
    }

    static func areAdjacent(_ lhs: KeyPosition, _ rhs: KeyPosition) -> Bool {
        lhs != rhs && distance(from: lhs, to: rhs) <= maxNeighborDistance
    }
}
