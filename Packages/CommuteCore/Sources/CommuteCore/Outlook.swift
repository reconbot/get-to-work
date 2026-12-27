import Foundation

/// An Option as it's expected to run: the Schedule, corrected by what the Realtime Feed last said.
public struct Outlook: Sendable, Hashable, Identifiable {
    public let option: Option
    public let legs: [Leg]
    /// How far back a list looks, so a Train running that late is still coming.
    static let mostLate: TimeInterval = 7_200

    public struct Leg: Sendable, Hashable {
        public let departure: Date
        public let arrival: Date
        public let track: Track?
        public let isCanceled: Bool
        /// The Realtime Feed knows this Train.
        public let isLive: Bool
        let hasDeparted: Bool
    }

    public enum Track: Sendable, Hashable {
        case posted(String), planned(String)
    }

    public init(_ option: Option, realtime: Realtime?) {
        self.option = option
        legs = option.legs.map { leg in
            // A call the Feed leaves out runs as late as the one before it.
            var delay: TimeInterval = 0
            var arrivalDelay: TimeInterval = 0
            var isLive = false
            var ends: [Realtime.Call?] = []
            for (index, call) in leg.calls.enumerated() {
                let live = realtime?.call(call, of: leg.train)
                if let live {
                    isLive = true
                    arrivalDelay = live.arrivalDelay
                    delay = live.departureDelay
                } else {
                    arrivalDelay = delay
                }
                if index == 0 || index == leg.calls.count - 1 { ends.append(live) }
            }
            let board = ends[0]
            return Leg(
                departure: leg.departure.addingTimeInterval(board?.departureDelay ?? 0),
                arrival: leg.arrival.addingTimeInterval(arrivalDelay),
                track: board?.track.map(Track.posted) ?? leg.track.map(Track.planned),
                isCanceled: ends.contains { $0?.isCanceled == true },
                isLive: isLive,
                hasDeparted: board?.hasDeparted ?? false
            )
        }
    }

    public var id: String { option.id }
    public var departure: Date { legs[0].departure }
    public var arrival: Date { legs[legs.count - 1].arrival }
    public var isCanceled: Bool { legs.contains(where: \.isCanceled) }
    public var isLive: Bool { legs[0].isLive }

    /// Whole minutes late leaving. Negative when early.
    public var minutesLate: Int { minutesLate(leg: 0) }

    public func minutesLate(leg: Int) -> Int { Int(bounded: (legs[leg].departure.timeIntervalSince(option.legs[leg].departure) / 60).rounded()) }

    /// A Train is due to leave before the one feeding it arrives.
    public var mayMissChange: Bool {
        legs.indices.dropFirst().contains { legs[$0 - 1].arrival.addingTimeInterval(option.legs[$0].walk ?? 0) > legs[$0].departure }
    }

    public func hasLeft(at now: Date) -> Bool {
        legs[0].hasDeparted || Int(bounded: departure.timeIntervalSince1970 / 60) < Int(bounded: now.timeIntervalSince1970 / 60)
    }
}
