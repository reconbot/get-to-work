import Foundation

/// Turns libFuzzer's bytes into choices, so that a mutation of the bytes is a mutation of the choices.
struct Bytes {
    private var rest: ArraySlice<UInt8>

    init(_ bytes: [UInt8]) { rest = bytes[...] }

    var isEmpty: Bool { rest.isEmpty }

    mutating func byte() -> UInt8 { rest.popFirst() ?? 0 }

    mutating func integer() -> UInt64 { (0..<8).reduce(0) { value, _ in value << 8 | UInt64(byte()) } }

    /// Up to but not including `count`, which isn't 0.
    mutating func index(_ count: Int) -> Int {
        let value = count > 256 ? Int(byte()) << 8 | Int(byte()) : Int(byte())
        return value % count
    }

    mutating func pick<Element>(_ choices: [Element]) -> Element { choices[index(choices.count)] }

    mutating func remainder() -> [UInt8] {
        defer { rest = [] }
        return Array(rest)
    }

    static let numbers: [Double] = [
        0, -0.0, 1, -1, 0.5, 59, 60, 61, 90, -90, 90.000001, 180, 181, 360, 1_440, 65_535, 65_536, 86_400, 1e6, 1e9, -1e9, 1.8e9, 2_147_483_648, 4_294_967_296,
        1e12, 1e15, 9.007199254740993e15, 1e17, 9.2e18, 9.223372036854775807e18, 9.3e18, -9.3e18, 1.8446744073709552e19, 1e40, 1e300, -1e300,
        .greatestFiniteMagnitude, -.greatestFiniteMagnitude, .leastNonzeroMagnitude, .infinity, -.infinity, .nan,
    ]

    /// One that breaks things, a small one, or any bits at all.
    mutating func number() -> Double {
        switch byte() % 4 {
        case 0, 1: pick(Self.numbers)
        case 2: Double(Int(byte()) - 128)
        default: Double(bitPattern: integer())
        }
    }

    static let strings: [String] = [
        "", " ", "\n", "\0", "1", "74", "4", "BUS", "Canceled", "Departed", ":", "subway:", "subway:631", "lirr:1", "metro-north:1", "0.13:home", "../..", "%00%n%s",
        "👨‍👩‍👧‍👦", "e\u{301}\u{301}\u{301}", "\u{202E}drawkcab", "\u{FFFD}", String(repeating: "a", count: 10_000), String(repeating: "\u{301}", count: 2_000), "99999999", "-20261223", "٣",
    ]

    mutating func string() -> String {
        byte() % 4 > 0 ? pick(Self.strings) : String(decoding: (0..<index(12)).map { _ in byte() }, as: UTF8.self)
    }
}
