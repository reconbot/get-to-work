import Foundation

/// Where the phone is and how it's moving. `speed` is in metres a second, and `course` in degrees
/// clockwise from north; each is nil when the phone can't tell.
public struct Fix: Sendable, Hashable, Codable {
    public let coordinate: Coordinate
    public let accuracy: Double
    public let speed: Double?
    public let course: Double?
    public let time: Date

    public init(coordinate: Coordinate, accuracy: Double, speed: Double?, course: Double?, time: Date) {
        self.coordinate = coordinate
        self.accuracy = accuracy
        self.speed = speed
        self.course = course
        self.time = time
    }
}

extension [Outlook] {
    /// The Option you seem to be on: its track is under you, it's going your way, and it's due about
    /// here now. Nil when nothing fits, or when you may only be standing near the line.
    public func nearby(to fix: Fix, realtime: Realtime?, in schedule: Schedule) -> Option? {
        guard fix.accuracy <= 100 else { return nil }
        let matches = flatMap { $0.matches(fix, realtime: realtime, in: schedule) }
        guard let best = matches.min(by: { $0.secondsApart < $1.secondsApart }) else { return nil }
        // Stopped at a Station, both directions can be there at once.
        guard fix.course != nil || matches.allSatisfy({ $0.heading.isAlong(best.heading) }) else { return nil }
        return best.option
    }
}

private struct Match {
    let option: Option
    /// Between you and where the Train should be.
    let secondsApart: TimeInterval
    let heading: Heading
}

private struct Heading {
    let east, north: Double

    func isAlong(_ other: Heading) -> Bool { east * other.east + north * other.north > 0 }
}

private extension Outlook {
    /// Faster than walking or running, in metres a second.
    static let ridingSpeed = 5.0
    /// About what a Train averages between Stations, and its top speed.
    static let trainSpeed = 20.0, topSpeed = 40.0

    func matches(_ fix: Fix, realtime: Realtime?, in schedule: Schedule) -> [Match] {
        guard !isCanceled, hasLeft(at: fix.time) else { return [] }
        return zip(option.legs, legs).compactMap { leg, live in
            guard fix.time >= leg.departure, let planned = leg.planned(at: fix.coordinate) else { return nil }
            let heading = Heading(east: planned.heading.east, north: planned.heading.north)
            if let course = fix.course {
                let radians = course * .pi / 180
                guard heading.isAlong(Heading(east: sin(radians), north: cos(radians))) else { return nil }
            }
            // On the platform it left from, you more likely missed it.
            guard fix.coordinate.metres(to: leg.origin.coordinate) > 400 else { return nil }
            // Park Avenue's offices stand over the track, so being near it isn't enough.
            let isAtStop = leg.calls.dropFirst().dropLast().contains { fix.coordinate.metres(to: $0.station.coordinate) < 200 }
            guard fix.speed ?? 0 >= Self.ridingSpeed || isAtStop else { return nil }
            let track = schedule.path(of: leg)
            guard track.distance(to: fix.coordinate) <= 150 else { return nil }

            if let realtime, let position = realtime.position(of: leg), track.distance(to: position) < 1_000 {
                let age = abs(fix.time.timeIntervalSince(realtime.asOf)), distance = position.metres(to: fix.coordinate)
                if age < Ride.realtimeLifetime {
                    // The Feed's positions trail its own timestamp by a minute or so.
                    guard distance <= (age + 60) * Self.topSpeed else { return nil }
                    return Match(option: option, secondsApart: distance / Self.trainSpeed, heading: heading)
                }
            }
            let lateness = fix.time.timeIntervalSince(planned.time) - live.arrival.timeIntervalSince(leg.arrival)
            // With no word from the Feed, it may be running late without us knowing.
            guard (-240...(live.isLive ? 300 : 1_200)).contains(lateness) else { return nil }
            return Match(option: option, secondsApart: abs(lateness), heading: heading)
        }
    }
}
