import Foundation

/// The next Trains from a Station that go the same way, for when there's nowhere to go yet.
public struct Departures: Sendable, Hashable, Identifiable {
    /// Each to the end of its line, soonest first, and only a few. Never empty.
    public let outlooks: [Outlook]
    /// Where the Trains that way end, the most common first.
    public let headsigns: [String]
    public var id: String { outlooks[0].id }

    static let most = 3

    /// One for each way out of the Station. Trains go the same way when they share a Station further on, or
    /// each shares one with a third. They keep their order as Trains leave.
    static func byDirection(_ outlooks: [Outlook]) -> [Departures] {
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

extension Schedule {
    /// Every Train you can board at a Station within `window`, to the end of its line, soonest first.
    func departures(from station: Station.ID, leaving window: ClosedRange<Date>) -> [Option] {
        guard let origin = index(of: station).map(UInt16.init) else { return [] }
        let boards = (0..<patterns.count).map { pattern in
            patterns.calls(of: pattern).dropLast().first { patterns.station[$0] == origin && patterns.flags[$0] & Flag.noBoarding == 0 }
        }
        return serviceDays(in: window).flatMap { day, start -> [Option] in
            guard let running = services[day] else { return [] }
            return (0..<trains.count).compactMap { train in
                guard running.contains(trains.service[train]), let board = boards[Int(trains.pattern[train])],
                      window.contains(start.addingTimeInterval(Double(departure(of: train, at: board)))) else { return nil }
                return Option(legs: [leg(ride(train, from: board, to: calls(of: train).upperBound - 1), start: start)])
            }
        }.sorted { ($0.departure, $0.arrival) < ($1.departure, $1.arrival) }
    }
}
