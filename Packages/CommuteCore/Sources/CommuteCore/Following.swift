import Foundation

/// The Ride as the widget reads it, kept where both can reach.
public struct Following: Sendable, Hashable, Codable {
    public let ride: Ride
    public let presence: Boarding.Presence?
    /// You're on your way to the first Train. Optional because copies saved before it lack it.
    private let isOnTheWay: Bool?
    public var hasSetOff: Bool { isOnTheWay ?? false }

    public init(ride: Ride, presence: Boarding.Presence?, hasSetOff: Bool = false) {
        (self.ride, self.presence, isOnTheWay) = (ride, presence, hasSetOff)
    }
}

/// When the widget shows the Ride in place of the next Trains: every minute until you arrive.
public struct FollowedTimeline: Sendable {
    /// With the latest delay.
    public let ride: Ride
    public let dates: [Date]
    /// You've arrived, and the next Trains are worth knowing about again.
    public let end: Date

    /// iOS gives a widget little memory, and runs it again long before this.
    private static let most = 240

    /// Nil once it's over, and while it's hours off, like tomorrow's Train followed tonight.
    public init?(from now: Date, following: Following, realtime: Realtime?, places: Places) {
        var ride = following.ride
        // A saved copy can be older than what GPS has said since.
        if let realtime, realtime.asOf > ride.delay(at: now)?.measuredAt ?? .distantPast { ride.update(from: realtime) }
        end = Plan(ride, realtime: realtime, places: places).arrival
        guard now < end, ride.option.departure.timeIntervalSince(now) <= Ride.followedAhead else { return nil }
        self.ride = ride
        let nextMinute = Date(timeIntervalSince1970: (now.timeIntervalSince1970 / 60).rounded(.down) * 60 + 60)
        dates = [now] + (0..<Self.most).map { nextMinute.addingTimeInterval(Double($0) * 60) }.prefix { [end] in $0 < end }
    }
}

extension Ride {
    /// How far along its Stations the Train is, from 0 to 1, each as far from the next. Nil before it leaves.
    public func fraction(at now: Date) -> Double? {
        let stops = stops(at: now), passed = stops.prefix { $0.isPassed }.count
        guard passed > 0, stops.count > 1 else { return nil }
        guard passed < stops.count else { return 1 }
        let from = stops[passed - 1].time, time = stops[passed].time.timeIntervalSince(from)
        let along = time > 0 ? min(1, now.timeIntervalSince(from) / time) : 0
        return (Double(passed - 1) + along) / Double(stops.count - 1)
    }
}
