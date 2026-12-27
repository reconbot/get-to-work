import Foundation

/// Checks on what comes from outside, which can say anything: a server's answers, and what was saved or
/// sent by another version of the app. What passes can't stop the app later (docs/adr/0013-nothing-from-outside-is-trusted.md).

extension Int {
    /// `Int(_:)` stops the app for a number that's too big or isn't one.
    public init(bounded value: Double) { self = value.isNaN ? 0 : Int(Swift.min(Swift.max(value, -1e15), 1e15)) }
}

extension Date {
    /// Foundation's calendars and formats can hang or stop the app far outside these.
    var isSound: Bool { self >= .distantPast && self <= .distantFuture }
}

extension Coordinate {
    /// MapKit stops the app for a region around any other.
    public var isSound: Bool { (-90...90).contains(latitude) && (-180...180).contains(longitude) }
}

extension Schedule {
    /// `yyyymmdd`, for a day there is.
    static func isDay(_ day: Int) -> Bool {
        guard (19_000_101...29_991_231).contains(day) else { return false }
        let parts = DateComponents(calendar: calendar, year: day / 10_000, month: day / 100 % 100, day: day % 100)
        return parts.isValidDate
    }
}

/// How the apps read what they saved, or what the other device sent.
public enum SavedJSON {
    public static func read<Value: Decodable>(_ type: Value.Type, from data: Data) throws -> Value {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let date = Date(timeIntervalSinceReferenceDate: try decoder.singleValueContainer().decode(Double.self))
            guard date.isSound else { throw DecodingError.unsound(decoder.codingPath, "\(date.timeIntervalSinceReferenceDate) is no date") }
            return date
        }
        return try decoder.decode(type, from: data)
    }
}

extension DecodingError {
    static func unsound(_ path: [any CodingKey], _ problem: String) -> DecodingError { .dataCorrupted(Context(codingPath: path, debugDescription: problem)) }
}

/// A list without the items that can't be read, so that one bad destination doesn't lose you the others.
struct Readable<Item: Decodable>: Decodable {
    let items: [Item]

    private struct Attempt: Decodable {
        let item: Item?
        init(from decoder: any Decoder) throws { item = try? Item(from: decoder) }
    }

    init(from decoder: any Decoder) throws { items = try decoder.singleValueContainer().decode([Attempt].self).compactMap(\.item) }
}

/// An answer longer than any real one.
public struct TooLong: Error {
    public init() {}
}

extension AsyncSequence where Element == UInt8 {
    public func collected(atMost limit: Int) async throws -> Data {
        var data = Data()
        for try await byte in self {
            guard data.count < limit else { throw TooLong() }
            data.append(byte)
        }
        return data
    }
}
