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

    public var label: String {
        switch self {
        case .live: "Live"
        case .aged(let minutes) where minutes < 60: "Live \(minutes) min ago"
        case .aged(let minutes): "Live \(minutes / 60) hr ago"
        case .scheduledOnly: "Scheduled only"
        }
    }
}
