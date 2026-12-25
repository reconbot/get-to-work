import Foundation

/// Door to door: the Walk to the Train, the Option or Ride, and the Walk at the other end. An end
/// with no Place set starts or finishes at the Station.
public struct Journey: Sendable, Hashable {
    public let start: End?
    public let finish: End?
    /// When the first Train leaves.
    public let departure: Date
    /// When the last Train gets in.
    public let trainArrival: Date
    /// When to walk out of the door.
    public let leaveBy: Date?

    public struct End: Sendable, Hashable {
        public let kind: Places.Kind
        public let place: Place

        /// How much nearer the Station than home or work you have to be to count as on your way.
        private static let onYourWay = 250.0

        /// You've set off: `position` is well on the way from here to the Station.
        func isBehind(_ position: Coordinate, headingFor station: Station) -> Bool {
            position.metres(to: station.coordinate) < place.coordinate.metres(to: station.coordinate) - Self.onYourWay
        }
    }

    public enum Stage: Sendable, Hashable { case beforeLeaving, walkingToTrain, onTrain, walkingFromTrain, arrived }

    public init(_ outlook: Outlook, places: Places) {
        self.init(outlook, trainArrival: outlook.arrival, places: places)
    }

    /// `realtime` corrects the departure; the arrival is the Ride's, which also knows the GPS delay.
    public init(_ ride: Ride, realtime: Realtime?, places: Places) {
        self.init(Outlook(ride.option, realtime: realtime), trainArrival: ride.arrival, places: places)
    }

    private init(_ outlook: Outlook, trainArrival: Date, places: Places) {
        let legs = outlook.option.legs
        start = places.end(at: legs[0].origin.id)
        finish = places.end(at: legs[legs.count - 1].destination.id)
        departure = outlook.departure
        self.trainArrival = trainArrival
        // The timetable's note H lets it go 5 minutes early, until the Feed says when it will.
        let earliest = legs[0].mayLeaveEarly && !outlook.isLive ? departure.addingTimeInterval(-300) : departure
        leaveBy = start.map { earliest.addingTimeInterval(-$0.place.walk.duration - Double(places.minutesToSpare) * 60) }
    }

    public var arrival: Date { trainArrival.addingTimeInterval(finish?.place.walk.duration ?? 0) }

    /// By the clock alone: with no Place at the start, waiting for the Train counts as `onTrain`.
    public func stage(at now: Date) -> Stage {
        if let leaveBy {
            if now < leaveBy { return .beforeLeaving }
            if now < departure { return .walkingToTrain }
        }
        if now < trainArrival { return .onTrain }
        return now < arrival ? .walkingFromTrain : .arrived
    }
}

private extension Places {
    func end(at station: Station.ID) -> Journey.End? {
        kind(at: station).flatMap { kind in self[kind].map { Journey.End(kind: kind, place: $0) } }
    }
}

// MARK: - Where the Train is

/// A Train on the map.
public struct TrainPosition: Sendable, Hashable {
    public let coordinate: Coordinate
    /// The Realtime Feed's own position, rather than where the Schedule and the delay put it.
    public let isLive: Bool
    /// Which way it's heading along the track, in degrees clockwise from north.
    public let bearing: Double?
}

extension Ride {
    /// The Train you're on, or the next one you'll board once the Feed can see it.
    public func trainPosition(at now: Date, realtime: Realtime?, schedule: Schedule) -> TrainPosition? {
        let progress = progress(at: now)
        let leg: Int
        var isRiding = false
        switch progress {
        case .waiting: leg = 0
        case .changing(_, let next): leg = next
        case .riding(let current, _, _): (leg, isRiding) = (current, true)
        case .arrived: return nil
        }
        // While you're on it, it has to be on your stretch. Before that it can be anywhere up its line.
        let (origin, destination) = (option.legs[leg].origin.coordinate, option.legs[leg].destination.coordinate)
        let track = isRiding
            ? schedule.path(of: option.legs[leg])
            : schedule.trainPath(of: option.legs[leg])?.directed(from: origin, to: destination)
        if let realtime, abs(now.timeIntervalSince(realtime.asOf)) < Self.realtimeLifetime, let position = realtime.position(of: option.legs[leg]),
           // On 2026-12-23 the Feed put one Train in 42 about 26 miles from where it was due.
           track.map({ $0.distance(to: position) < 1_000 }) ?? true {
            return TrainPosition(coordinate: position, isLive: true, bearing: track?.bearing(at: position))
        }
        guard isRiding, let track else { return nil }
        let calls = option.legs[leg].calls.map { expected($0, leg: leg) }
        guard let next = calls.dropFirst().firstIndex(where: { now < $0.arrival }) else { return nil }
        let (from, to) = (calls[next - 1], calls[next])
        let time = to.arrival.timeIntervalSince(from.departure)
        let fraction = time > 0 ? now.timeIntervalSince(from.departure) / time : 1
        return track.between(from.station.coordinate, to.station.coordinate).point(at: fraction)
            .map { TrainPosition(coordinate: $0, isLive: false, bearing: track.bearing(at: $0)) }
    }
}
