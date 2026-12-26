import Foundation

/// The Ride you last chose, or the app chose for you, or nil if you ended it, and when. The iPhone and the Watch each keep one
/// and send it to the other, and the later one stands on both.
public struct Choice: Sendable, Hashable, Codable {
    public let ride: Ride?
    public let madeAt: Date
    /// Set when the app chose it. Optional because an earlier version sends none.
    public let switched: Switch?

    public init(_ ride: Ride?, at now: Date, switched: Switch? = nil) {
        self.ride = ride
        self.switched = switched
        madeAt = now
    }

    /// WatchConnectivity hands over the same one at every launch, and an old one after a while apart.
    public func replaces(_ other: Choice?) -> Bool { madeAt > other?.madeAt ?? .distantPast }
}
