import Foundation

/// The Ride you last chose, or the app chose for you, or nil if you ended it, and when. The iPhone and the Watch each keep one
/// and send it to the other, and the later one stands on both.
public struct Choice: Sendable, Hashable, Codable {
    public let ride: Ride?
    public let madeAt: Date
    /// Set when the app chose it. Optional because an earlier version sends none.
    public let switched: Switch?
    /// When the Switch stops being news: a while after you've seen it, or once you clear it. Nil until then.
    public internal(set) var newsEnds: Date?

    public init(_ ride: Ride?, at now: Date, switched: Switch? = nil) {
        self.ride = ride
        self.switched = switched
        madeAt = now
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        ride = try values.decodeIfPresent(Ride.self, forKey: .ride)
        madeAt = try values.decode(Date.self, forKey: .madeAt)
        switched = try values.decodeIfPresent(Switch.self, forKey: .switched)
        newsEnds = try values.decodeIfPresent(Date.self, forKey: .newsEnds)
        if let switched, ride?.option.legs.indices.contains(switched.leg) != true {
            throw DecodingError.unsound(decoder.codingPath, "A switch to a Train that isn't in the Ride")
        }
    }

    /// WatchConnectivity hands over the same one at every launch, and an old one after a while apart.
    public func replaces(_ other: Choice?) -> Bool { madeAt > other?.madeAt ?? .distantPast }

    /// The same one, whose news you've seen or cleared on the other device.
    public func endsNews(of other: Choice?) -> Bool {
        guard let other, madeAt == other.madeAt, let newsEnds else { return false }
        return newsEnds < other.newsEnds ?? .distantFuture
    }
}
