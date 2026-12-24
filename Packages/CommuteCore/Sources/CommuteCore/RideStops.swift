import Foundation

/// A Station of the Ride, for drawing it as a line.
public struct RideStop: Sendable, Hashable, Identifiable {
    /// A change is two: getting off one Train, then boarding the next.
    public enum Kind: Sendable { case board, pass, alight }

    public let station: Station
    public let leg: Int
    public let kind: Kind
    /// As the Ride is running: leaving where you board, arriving everywhere else.
    public let time: Date
    public let isPassed: Bool

    public var id: String { "\(leg)-\(station.id)" }
}

extension Ride {
    /// Every Station in order. The Train is between the last one passed and the next.
    public func stops(at now: Date) -> [RideStop] {
        option.legs.enumerated().flatMap { index, leg in
            leg.calls.enumerated().map { position, call in
                let kind: RideStop.Kind = position == 0 ? .board : position == leg.calls.count - 1 ? .alight : .pass
                let expected = expected(call, leg: index)
                let time = kind == .board ? expected.departure : expected.arrival
                return RideStop(station: call.station, leg: index, kind: kind, time: time, isPassed: time <= now)
            }
        }
    }

    /// What's still to come, short enough for a small screen: of a long run of Stations the Train
    /// only passes through, the next one and how many more.
    public func stepsAhead(at now: Date) -> [RideStep] {
        let ahead = stops(at: now).filter { !$0.isPassed }
        var steps: [RideStep] = []
        var index = 0
        while index < ahead.count {
            let passing = ahead[index...].prefix { $0.kind == .pass }
            if passing.count > 2 {
                steps += [.stop(ahead[index]), .more(passing.count - 1, leg: ahead[index].leg)]
                index += passing.count
            } else {
                steps.append(.stop(ahead[index]))
                index += 1
            }
        }
        return steps
    }
}

public enum RideStep: Sendable, Hashable, Identifiable {
    case stop(RideStop)
    case more(Int, leg: Int)

    public var id: String {
        switch self {
        case .stop(let stop): stop.id
        case .more(_, let leg): "more-\(leg)"
        }
    }
}
