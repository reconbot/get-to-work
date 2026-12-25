import Foundation

/// How current the train data behind an answer is. The MTA terms require showing the data's own
/// time once it lags by more than a minute (docs/adr/0002-mirror-the-mta-feeds.md).
public enum Freshness: Sendable, Equatable {
    case live
    case aged(minutes: Int)
    case scheduledOnly

    /// `asOf` is the Realtime Feed's own timestamp, never the time we fetched it.
    public init(asOf: Date?, now: Date) {
        guard let asOf else { self = .scheduledOnly; return }
        let age = now.timeIntervalSince(asOf)
        self = age <= 60 ? .live : .aged(minutes: max(1, Int(age / 60)))
    }

    /// Nil while it's live, which goes without saying.
    public var notice: String? { self == .live ? nil : label }

    public var label: String {
        switch self {
        case .live: "Live"
        case .aged(let minutes) where minutes < 60: "Live \(minutes) min ago"
        case .aged(let minutes): "Live \(minutes / 60) hr ago"
        case .scheduledOnly: "Scheduled only"
        }
    }
}

/// The Realtime Feed when the phone is online but there's nothing recent. The MTA stamps a new one about
/// twice a minute, so this isn't a slow moment: something between the trains and us has stopped.
public struct StalledFeed: Sendable, Equatable {
    /// Nil when there's no data, or none recent enough to use.
    public let minutesOld: Int?

    public init(minutesOld: Int?) { self.minutesOld = minutesOld }
}

/// One request for the Realtime Feed, good or bad, made while the phone was online. A request that
/// failed in a dead spot says nothing about the Feed, so it makes no check.
public struct FeedCheck: Sendable, Equatable {
    private let time: Date
    private let newest: Date?

    private static let limit: TimeInterval = 300
    /// The app asks every 30 seconds while it's on screen.
    private static let lifetime: TimeInterval = 120
    private static let realtimeLifetime: TimeInterval = 3_600

    /// `newest` is the timestamp of the latest Feed we hold after this request, or nil with none.
    public init(at time: Date, newest: Date?) {
        self.time = time
        self.newest = newest
    }

    /// Nil when the Feed is fine, or this check is too old to say.
    public func stalled(at now: Date) -> StalledFeed? {
        guard now.timeIntervalSince(time) <= Self.lifetime else { return nil }
        guard let newest else { return StalledFeed(minutesOld: nil) }
        guard time.timeIntervalSince(newest) > Self.limit else { return nil }
        // The app's clock ticks by the minute, so it can be behind the check.
        let age = max(now, time).timeIntervalSince(newest)
        return StalledFeed(minutesOld: age <= Self.realtimeLifetime ? Int(age / 60) : nil)
    }
}
