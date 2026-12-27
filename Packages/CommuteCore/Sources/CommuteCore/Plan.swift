import Foundation

/// Door to door: the Walk to the Train, the Option or Ride, and the Walk at the other end. An end
/// with no Place set starts or finishes at the Station.
public struct Plan: Sendable, Hashable {
    public let start: End?
    public let finish: End?
    /// When the first Train leaves.
    public let departure: Date
    /// When the last Train gets in.
    public let trainArrival: Date
    /// When to walk out of the door, with your Minutes to spare.
    public let leaveBy: Date?
    /// The last minute you can walk out of the door and still make it, with none to spare.
    public let lastCall: Date?
    /// Both count on the first Train leaving 5 minutes early, as the Schedule says it may.
    public let mayLeaveEarly: Bool

    public struct End: Sendable, Hashable {
        public let place: Place
        /// It's one you saved, so its name can be kept with an alert.
        let isSaved: Bool
        /// Where you are, rather than somewhere with a name.
        public var isHere = false

        /// "Home", or "Bryant Park".
        public var name: String { place.name ?? place.address }
        /// The same inside a sentence, as in "Leave home".
        public var nameInSentence: String { place.shortName ?? name }

        /// "Leave home", or only "Leave" from where you are.
        public var leaving: String { isHere ? "Leave" : "Leave \(nameInSentence)" }

        /// How much nearer the Station than home or work you have to be to count as on your way.
        private static let onYourWay = 250.0

        /// Enough to have left the building, by a good position. Less sure than `onYourWay`.
        static let outOfTheDoor = 100.0

        /// You've set off: `position` is well on the way from here to the Station.
        func isBehind(_ position: Coordinate, headingFor station: Station, by metres: Double = onYourWay) -> Bool {
            position.metres(to: station.coordinate) < place.coordinate.metres(to: station.coordinate) - metres
        }
    }

    public init(_ outlook: Outlook, places: Places) {
        self.init(outlook, trainArrival: outlook.arrival, places: places)
    }

    /// `realtime` corrects the departure; the arrival is the Ride's, which also knows the GPS delay.
    public init(_ ride: Ride, realtime: Realtime?, places: Places) {
        self.init(Outlook(ride.option, realtime: realtime), trainArrival: ride.arrival, places: places)
    }

    private init(_ outlook: Outlook, trainArrival: Date, places: Places) {
        let legs = outlook.option.legs
        start = places.end(at: legs[0].origin) ?? places.here(for: legs[0].origin)
        finish = places.end(at: legs[legs.count - 1].destination)
        departure = outlook.departure
        self.trainArrival = trainArrival
        // The Schedule's note H lets it go 5 minutes early, until the Feed says when it will.
        mayLeaveEarly = legs[0].mayLeaveEarly && !outlook.isLive
        let earliest = mayLeaveEarly ? departure.addingTimeInterval(-300) : departure
        lastCall = start.map { earliest.minuteStart.addingTimeInterval(-Double($0.place.walk.minutes) * 60) }
        leaveBy = lastCall?.addingTimeInterval(-Double(places.minutesToSpare) * 60)
    }

    /// In the whole minutes that are on screen, like `lastCall`, so that they add up there.
    public var arrival: Date { finish.map { trainArrival.minuteStart.addingTimeInterval(Double($0.place.walk.minutes) * 60) } ?? trainArrival }
}

extension Places {
    func place(at station: Station) -> Place? { end(at: station)?.place }

    /// Where you are, when that's a walk from the Station and you didn't pick it to start from.
    fileprivate func here(for station: Station) -> Plan.End? {
        guard let here, !pickedStations.contains(station.id), here.metres(to: station.coordinate) >= Walk.shortest else { return nil }
        let place = Place(address: "", coordinate: here, station: station)
        return place.walk.duration <= Walk.longest ? Plan.End(place: place, isSaved: false, isHere: true) : nil
    }

    /// The Place that uses the Station, or else the nearest one you could walk to it from.
    func end(at station: Station) -> Plan.End? {
        switch spot(at: station.id) {
        case .address(let place): return Plan.End(place: place, isSaved: isSaved(.address(place)))
        case .station:
            guard !pickedStations.contains(station.id) else { return nil }
            return (picked + usualPlaces)
                .compactMap { place in place.using(station).map { Plan.End(place: $0, isSaved: isSaved(.address(place))) } }
                .min { $0.place.walk.duration < $1.place.walk.duration }
        }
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
