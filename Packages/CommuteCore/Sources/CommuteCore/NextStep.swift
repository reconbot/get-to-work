import Foundation

/// The one thing to do next on a Journey, and when.
public struct NextStep: Sendable, Hashable {
    public enum Kind: Sendable, Hashable {
        case leave(Places.Kind)
        case board(leg: Int)
        /// `isNext` once no other Station comes first.
        case getOff(leg: Int, isNext: Bool)
        case walk(Places.Kind)
        case arrived
    }

    public let kind: Kind
    /// When to do it, or for a Walk when you get there.
    public let date: Date

    public init(_ ride: Ride, journey: Journey, at now: Date) {
        let legs = ride.option.legs
        (kind, date) = switch ride.progress(at: now) {
        case .waiting:
            if let start = journey.start, let leaveBy = journey.leaveBy, now < leaveBy { (.leave(start.kind), leaveBy) } else { (.board(leg: 0), journey.departure) }
        case .riding(let leg, _, let stopsLeft):
            (.getOff(leg: leg, isNext: stopsLeft == 1), ride.expected(legs[leg].calls[legs[leg].calls.count - 1], leg: leg).arrival)
        case .changing(_, let leg): (.board(leg: leg), ride.expected(legs[leg].calls[0], leg: leg).departure)
        case .arrived:
            if let finish = journey.finish, now < journey.arrival { (.walk(finish.kind), journey.arrival) } else { (.arrived, journey.arrival) }
        }
    }
}
