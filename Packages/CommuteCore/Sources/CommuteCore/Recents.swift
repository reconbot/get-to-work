import Foundation

/// The last few Spots you picked, newest first.
public struct Recents: Sendable, Hashable, Codable {
    public enum Item: Sendable, Hashable, Codable {
        case station(Station.ID)
        /// Apple's Place ID. Its terms don't let an app keep a place it found, but do let it keep the ID to look it up again:
        /// https://developer.apple.com/documentation/mapkit/identifying-unique-locations-with-place-ids
        case place(String)
        /// An address with no ID, so it can't be kept.
        case passing(Place)
    }

    public private(set) var items: [Item] = []
    static let most = 5

    public init(_ items: [Item] = []) { self.items = Array(items.prefix(Self.most)) }

    public init(from decoder: any Decoder) throws { self.init(try Readable<Item>(from: decoder).items) }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(items.filter { if case .passing = $0 { false } else { true } })
    }

    public mutating func add(_ item: Item) {
        items = Array(([item] + items.filter { $0 != item }).prefix(Self.most))
    }
}
