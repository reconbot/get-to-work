import Foundation

/// The Stations a Trip could use: those around where you start, and around where you're going. Each time,
/// the Trains decide which.
public struct Reaches: Sendable, Equatable {
    public let starts, ends: [Schedule.Reach]
    /// Where you were, when `starts` go by that.
    let from: Coordinate?

    /// Walking this far, other Stations may have come near.
    private static let moved = 400.0
    /// Another Station has to save you this many seconds door to door.
    private static let worthAnotherStation: TimeInterval = 600

    var hasChoice: Bool { starts.count > 1 || ends.count > 1 }
    var longestWalk: TimeInterval { starts.map(\.walk).max() ?? 0 }

    func isLike(_ other: Reaches) -> Bool {
        guard ends == other.ends else { return false }
        guard let from, let there = other.from else { return starts == other.starts }
        return from.metres(to: there) < Self.moved
    }

    func covers(_ option: Option) -> Bool {
        starts.contains { $0.station == option.legs[0].origin.id } && ends.contains { $0.station == option.legs[option.legs.count - 1].destination.id }
    }

    /// Those that leave the door later or get there sooner than every one of the Trip's `own`, by enough to matter.
    func betterThan(_ own: [Option], among found: [Option], realtime: Realtime?) -> [Option] {
        guard let first = found.first, let last = found.last else { return [] }
        let hours = first.departure.addingTimeInterval(-3_600)...last.departure.addingTimeInterval(3_600)
        // A canceled Train is no reason to leave out another way there.
        let rivals = own.filter { hours.contains($0.departure) && !Outlook($0, realtime: realtime).isCanceled }.compactMap(doorToDoor)
        let usual = Set(own.map(\.id))
        return found.filter { option in
            guard !usual.contains(option.id), let mine = doorToDoor(option) else { return false }
            return !rivals.contains { its in
                max(0, mine.leave.timeIntervalSince(its.leave)) + max(0, its.arrive.timeIntervalSince(mine.arrive)) < Self.worthAnotherStation
            }
        }
    }

    private func doorToDoor(_ option: Option) -> (leave: Date, arrive: Date)? {
        guard let start = starts.first(where: { $0.station == option.legs[0].origin.id }),
              let end = ends.first(where: { $0.station == option.legs[option.legs.count - 1].destination.id }) else { return nil }
        return (option.departure.addingTimeInterval(-start.walk), option.arrival.addingTimeInterval(end.walk))
    }
}

extension Schedule {
    /// A few of each System's, as the nearest subway Station says little about the railroad.
    private static let mostAround = 5

    /// The Stations you could walk to from `coordinate`, nearest first.
    func stations(around coordinate: Coordinate) -> [Reach] {
        let near = stations
            .map { (system: $0.system, place: $0.coordinate, reach: Reach(station: $0.id, walk: Walk.estimated(from: coordinate, to: $0.coordinate).duration)) }
            .filter { $0.reach.walk <= Walk.longest && !Water.isBetween(coordinate, $0.place) }
            .sorted { ($0.reach.walk, $0.reach.station) < ($1.reach.walk, $1.reach.station) }
        // The nearest five bus stops are often five of one line, so a stop counts only for a line that no nearer one has.
        var lines: Set<UInt16> = []
        return System.allCases.flatMap { system in
            near.filter { $0.system == system && (!system.isBus || hasNewLine($0.reach.station, &lines)) }.prefix(Self.mostAround).map(\.reach)
        }
    }

    /// Whether `system` stops within a walk of `coordinate`.
    public func hasStop(of system: System, near coordinate: Coordinate) -> Bool {
        stations.contains { $0.system == system && Walk.estimated(from: coordinate, to: $0.coordinate).duration <= Walk.longest }
    }

    private func hasNewLine(_ stop: Station.ID, _ seen: inout Set<UInt16>) -> Bool {
        let own = index(of: stop).flatMap { busLines[$0] } ?? []
        defer { seen.formUnion(own) }
        return !own.isSubset(of: seen)
    }
}

extension CommuteState {
    func reach(of trip: Trip, at time: Date) -> Reaches {
        schedule.reach(of: trip, places: places, position: position(at: time), isStartPicked: startPick?.isStation == true,
                       isEndPicked: (destinationPick ?? (hasPicks ? nil : expected?.destination))?.isStation == true)
    }
}

extension Schedule {
    /// A Station you picked is the only one, with those you could change to from it. Around a Place, or where you are, it's every one in reach.
    func reach(of trip: Trip, places: Places, position: Coordinate? = nil, isStartPicked: Bool, isEndPicked: Bool) -> Reaches {
        var start = reach(around: trip.origin, places: places, position: position, isPicked: isStartPicked)
        var end = reach(around: trip.destination, places: places, position: nil, isPicked: isEndPicked)
        // Within a railroad, the Trip's own Trains are the answer.
        if trip.needsConnections {
            if start.reaches.count == 1 { start.reaches = reachOnFoot(from: trip.origin) }
            if end.reaches.count == 1 { end.reaches = reachOnFoot(from: trip.destination) }
        }
        // From somewhere that's also near where you're going, you'd walk.
        let ends = Set(end.reaches.map(\.station))
        let starts = start.reaches.filter { $0.station == trip.origin || !ends.contains($0.station) }
        let startStations = Set(starts.map(\.station))
        return Reaches(starts: starts, ends: end.reaches.filter { $0.station == trip.destination || !startStations.contains($0.station) }, from: start.from)
    }

    /// `station` first, then the others around the Place that uses it, or around `position` when it's a walk from there.
    func reach(around station: Station.ID, places: Places, position: Coordinate?, isPicked: Bool) -> (reaches: [Reach], from: Coordinate?) {
        func with(_ own: Reach, _ others: [Reach]) -> [Reach] { [own] + others.filter { $0.station != own.station } }
        guard !isPicked else { return ([Reach(station: station)], nil) }
        if let own = places.end(atOwn: station) { return (with(Reach(station: station, walk: own.walk.duration), stations(around: own.coordinate)), nil) }
        guard let position, let start = self.station(station) else { return ([Reach(station: station)], nil) }
        let walk = Walk.estimated(from: position, to: start.coordinate).duration
        // Too far to walk there, so not somewhere to choose between Stations from.
        guard walk <= Walk.longest else { return ([Reach(station: station)], nil) }
        return (with(Reach(station: station, walk: walk), stations(around: position)), position)
    }
}

extension Places {
    /// The Place that uses this very Station.
    fileprivate func end(atOwn station: Station.ID) -> Place? {
        switch spot(at: station) {
        case .address(let place): place
        case .station: nil
        }
    }
}
