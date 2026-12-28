import Foundation

/// The next Trains from a Station that go the same way, for when there's nowhere to go yet.
public struct Departures: Sendable, Hashable, Identifiable {
    /// Each to the end of its line, soonest first, and only a few. Never empty.
    public let outlooks: [Outlook]
    /// Where the Trains that way end, the most common first.
    public let headsigns: [String]
    public var id: String { outlooks[0].id }

    /// One for each way out of the Station. Trains go the same way when they share a Station further on, or
    /// each shares one with a third. They keep their order as Trains leave.
    static func byDirection(_ outlooks: [Outlook], most: Int) -> [Departures] {
        var ways: [(stations: Set<Station.ID>, outlooks: [Outlook])] = []
        for outlook in outlooks {
            let calls = outlook.option.legs[0].calls
            // One that loops comes back to where it began.
            var way = (stations: Set(calls.dropFirst().map(\.station.id)).subtracting([calls[0].station.id]), outlooks: [outlook])
            ways.removeAll { other in
                guard !other.stations.isDisjoint(with: way.stations) else { return false }
                way = (way.stations.union(other.stations), other.outlooks + way.outlooks)
                return true
            }
            ways.append(way)
        }
        return ways.map { way in
            let counts = Dictionary(grouping: way.outlooks) { $0.option.legs[0].headsign }.mapValues(\.count)
            return Departures(outlooks: Array(way.outlooks.sorted { $0.departure < $1.departure }.prefix(most)),
                              headsigns: counts.sorted { ($1.value, $0.key) < ($0.value, $1.key) }.map(\.key))
        }.sorted { ($0.headsigns.first ?? "") < ($1.headsigns.first ?? "") }
    }
}

/// Those of one Station.
public struct StationDepartures: Sendable, Hashable, Identifiable {
    public let station: Station
    /// How long it takes to walk there, or 0 when you picked it.
    public let walk: TimeInterval
    public let ways: [Departures]
    public var id: Station.ID { station.id }

    /// More would bury the ones you'd use.
    private static let most = 5

    /// Your own Station, then the nearest of each System and the nearest of the rest, in order of the Walk.
    static func worthListing(_ reaches: [Schedule.Reach]) -> [Schedule.Reach] {
        guard let own = reaches.first else { return [] }
        let others = reaches.dropFirst().sorted { ($0.walk, $0.station) < ($1.walk, $1.station) }
        var seen: Set<System> = [System(of: own.station)]
        let nearest = others.filter { seen.insert(System(of: $0.station)).inserted }
        let kept = (nearest + others.filter { !nearest.contains($0) }).prefix(most - 1)
        return [own] + others.filter(kept.contains)
    }
}

extension Option {
    /// The same Train, but only as far as one of its calls.
    public func gettingOff(at call: Int) -> Option? {
        guard legs.count == 1, legs[0].calls.indices.dropFirst().contains(call) else { return nil }
        let leg = legs[0]
        return Option(legs: [Leg(train: leg.train, headsign: leg.headsign, line: leg.line, isPeak: leg.isPeak, track: leg.track,
                                 mayLeaveEarly: leg.mayLeaveEarly, calls: Array(leg.calls[...call]))])
    }
}

extension Schedule {
    /// Every Train you can board at each of `ids` from `start` on, to the end of its line, soonest first. The
    /// subway's and the buses' come often, so those are for the next hours, but a railroad's next may be tomorrow's.
    func departures(from ids: [Station.ID], after start: Date, lookingBack: TimeInterval = 0) -> [[Option]] {
        let stations = ids.map { id in
            (index: index(of: id).map(UInt16.init),
             window: start.addingTimeInterval(-lookingBack)...(!System(of: id).isRailroad ? start.addingTimeInterval(Self.searchedAhead) : Self.listing(from: start).upperBound))
        }
        guard let end = stations.map(\.window.upperBound).max() else { return [] }
        // All Stations in one pass over the Trains, which is what takes the time.
        let boards = (0..<patterns.count).map { pattern in
            let range = patterns.calls(of: pattern).dropLast()
            return stations.indices.compactMap { station in
                range.first { patterns.station[$0] == stations[station].index && patterns.flags[$0] & Flag.noBoarding == 0 }.map { (station: station, call: $0) }
            }
        }
        var found = [[Option]](repeating: [], count: ids.count)
        for (day, dayStart) in serviceDays(in: start.addingTimeInterval(-lookingBack)...end) {
            guard let running = services[day] else { continue }
            for train in 0..<trains.count where running.contains(trains.service[train]) {
                for board in boards[Int(trains.pattern[train])]
                where stations[board.station].window.contains(dayStart.addingTimeInterval(Double(departure(of: train, at: board.call)))) {
                    found[board.station].append(Option(legs: [leg(ride(train, from: board.call, to: calls(of: train).upperBound - 1), start: dayStart)]))
                }
            }
        }
        return found.map { $0.sorted { ($0.departure, $0.arrival) < ($1.departure, $1.arrival) } }
    }
}
