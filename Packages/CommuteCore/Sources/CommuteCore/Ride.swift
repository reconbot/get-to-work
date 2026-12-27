import Foundation

/// The Option you're on, and how late it's running. The delay comes from the Realtime Feed, and
/// with no network from where the phone is against where the Schedule says the Train should be.
public struct Ride: Sendable, Hashable, Codable {
    public let option: Option
    /// One per leg.
    private var delays: [Delay?]
    /// You've been where the last Train arrives. Optional because Rides saved before it lack it.
    private var hasReachedEnd: Bool?

    public struct Delay: Sendable, Hashable, Codable {
        public enum Source: String, Sendable, Codable { case realtime, position }

        /// Negative when the Train is early.
        public let seconds: TimeInterval
        public let measuredAt: Date
        public let source: Source
    }

    public enum Progress: Sendable, Hashable {
        case waiting
        /// `next` is where the Train stops next, and `stopsLeft` counts it and your own.
        case riding(leg: Int, next: Station, stopsLeft: Int)
        case changing(at: Station, for: Int)
        case arrived
    }

    /// A position measures the delay only once the Realtime Feed has been quiet this long.
    static let realtimeLifetime: TimeInterval = 180
    /// About a platform's length, in metres.
    static let platformRadius = 300.0

    public init(_ option: Option) {
        self.option = option
        delays = option.legs.map { _ in nil }
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        option = try values.decode(Option.self, forKey: .option)
        delays = try values.decode([Delay?].self, forKey: .delays)
        hasReachedEnd = try values.decodeIfPresent(Bool.self, forKey: .hasReachedEnd)
        guard delays.count == option.legs.count, delays.allSatisfy({ Realtime.isDelay($0?.seconds ?? 0) }) else {
            throw DecodingError.unsound(decoder.codingPath, "Delays that aren't this Option's")
        }
    }

    private func seconds(late leg: Int) -> TimeInterval { delays[leg]?.seconds ?? 0 }

    /// The delay `arrival` counts, or while on an earlier Train, that Train's.
    public func delay(at now: Date) -> Delay? { delays[currentLeg(at: now) ?? 0] }

    func currentLeg(at now: Date) -> Int? { option.legs.lastIndex { $0.departure <= now } }

    /// A call as this Ride is running, by its leg's delay.
    public func expected(_ call: Option.Call, leg: Int) -> Option.Call {
        let late = seconds(late: leg)
        return Option.Call(station: call.station, arrival: call.arrival.addingTimeInterval(late), departure: call.departure.addingTimeInterval(late))
    }

    /// When you get off the last Train.
    public var arrival: Date { option.arrival.addingTimeInterval(seconds(late: option.legs.count - 1)) }

    /// A Train is running late enough to miss the next, so `arrival` can't be relied on.
    public var mayMissChange: Bool {
        option.legs.indices.dropLast().contains { leg in
            option.legs[leg].arrival.addingTimeInterval(seconds(late: leg) + (option.legs[leg + 1].walk ?? 0))
                > option.legs[leg + 1].departure.addingTimeInterval(seconds(late: leg + 1))
        }
    }

    /// How long the walk to a leg from the one before takes, or nil when there's none. The subway runs to the
    /// second and the screen shows minutes, so a walk you have time for never looks longer than the time there.
    public func walkMinutes(to leg: Int) -> Int? {
        guard leg > 0, let walk = option.legs[leg].walk else { return nil }
        let arrival = option.legs[leg - 1].arrival.addingTimeInterval(seconds(late: leg - 1))
        let departure = option.legs[leg].departure.addingTimeInterval(seconds(late: leg))
        let minutes = Walk.minutes(walk)
        return arrival.addingTimeInterval(walk) <= departure ? min(minutes, max(1, departure.minutes(from: arrival))) : minutes
    }

    public func progress(at now: Date) -> Progress {
        for (index, leg) in option.legs.enumerated() {
            let late = seconds(late: index)
            if now < leg.departure.addingTimeInterval(late) {
                return index == 0 ? .waiting : .changing(at: leg.origin, for: index)
            }
            let ahead = leg.calls.dropFirst().filter { now < $0.arrival.addingTimeInterval(late) }
            if let next = ahead.first { return .riding(leg: index, next: next.station, stopsLeft: ahead.count) }
        }
        return .arrived
    }

    /// Takes the delays the Realtime Feed gives. Trains it doesn't know keep what they had.
    public mutating func update(from realtime: Realtime) {
        for (index, (leg, live)) in zip(option.legs, Outlook(option, realtime: realtime).legs).enumerated() where live.isLive {
            delays[index] = Delay(seconds: live.arrival.timeIntervalSince(leg.arrival), measuredAt: realtime.asOf, source: .realtime)
        }
    }

    /// Measures the delay from a position. Keeps the last one when this position can't tell, as in
    /// the Park Avenue tunnel or away from the line.
    public mutating func observe(_ position: Coordinate, at now: Date) {
        // Off the Train, being near the track would count as running later and later.
        guard hasReachedEnd != true, let leg = currentLeg(at: now) else { return }
        if leg == option.legs.count - 1, position.metres(to: option.legs[leg].destination.coordinate) <= Self.platformRadius {
            hasReachedEnd = true
            // You may be meeting someone, so being there first doesn't make the Train early.
            if now < arrival { return }
        }
        if let last = delays[leg], last.source == .realtime, now.timeIntervalSince(last.measuredAt) < Self.realtimeLifetime { return }
        guard let planned = option.legs[leg].planned(at: position) else { return }
        let seconds = now.timeIntervalSince(planned.time)
        // Beyond this you're more likely on another Train, or in a car beside the line.
        guard (-300...3_600).contains(seconds) else { return }
        delays[leg] = Delay(seconds: seconds, measuredAt: now, source: .position)
    }
}

extension Ride {
    /// Another Option whose first `legs` are those of `old`, with the delays they had.
    init(_ option: Option, keeping legs: Int, of old: Ride) {
        self.init(option)
        for leg in 0..<legs { delays[leg] = old.delays[leg] }
    }
}

extension Option.Leg {
    /// When the Schedule puts the Train at `position`, by the nearest point on the straight lines
    /// between its Stations, and which way it's going there, in metres east and north.
    func planned(at position: Coordinate) -> (time: Date, heading: (east: Double, north: Double))? {
        var nearest: (distance: Double, time: Date, heading: (east: Double, north: Double))?
        for (from, to) in zip(calls, calls.dropFirst()) {
            let end = to.station.coordinate.offset(from: from.station.coordinate)
            let here = position.offset(from: from.station.coordinate)
            let lengthSquared = end.east * end.east + end.north * end.north
            guard lengthSquared > 0 else { continue }
            let along = min(1, max(0, (here.east * end.east + here.north * end.north) / lengthSquared))
            let (east, north) = (here.east - along * end.east, here.north - along * end.north)
            let distance = (east * east + north * north).squareRoot()
            // The track bends further from the straight line the further apart the Stations are.
            guard distance <= max(800, 0.15 * lengthSquared.squareRoot()), distance < nearest?.distance ?? .infinity else { continue }
            nearest = (distance, from.departure.addingTimeInterval(along * to.arrival.timeIntervalSince(from.departure)), end)
        }
        return nearest.map { ($0.time, $0.heading) }
    }
}
