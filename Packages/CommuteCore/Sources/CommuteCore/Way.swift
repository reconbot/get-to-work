import Foundation

/// A pair of Stations that gets you between home and work, to pick from. The one you pick is the
/// Usual Trip.
public struct Way: Sendable, Hashable, Identifiable {
    public let home, work: Station
    /// The Walk at each end: as measured for the Stations you use now, else a guess.
    public let homeWalk, workWalk: Walk
    /// The line most Trains start on, and where you'd change.
    public let line: String
    public let change: Station?
    /// How many Options there are to work in the morning rush.
    public let count: Int
    /// The typical time on the Trains, with any wait to change.
    public let ride: TimeInterval

    public var id: Trip { trip }
    public var trip: Trip { Trip(from: home.id, to: work.id) }
    public var rideMinutes: Int { Int((ride / 60).rounded()) }
    /// Door to door, when you leave in time for a Train. The sum of the parts as shown.
    public var minutes: Int { homeWalk.minutes + rideMinutes + workWalk.minutes }

    /// Counts the wait for a Train too, so a slower Way with many more of them can be the better one.
    fileprivate var cost: Double { Double(minutes) + Schedule.rush / 60 / Double(count) / 2 }
}

extension Schedule {
    /// 6 to 10 AM.
    fileprivate static let rush: TimeInterval = 14_400
    /// About as far as anyone walks to a Train every day.
    private static let farthestWalk = 2_000.0

    /// Nobody picks a Way that's slower than the best by more than this.
    private static let worstDelay = 30

    /// The Ways between home and work, best first. Judged on the coming week's busiest morning: on a
    /// holiday the Trains say little about your commute.
    public func ways(from home: Place, to work: Place, at now: Date) -> [Way] {
        guard let morning = usualMorning(after: now) else { return [] }
        let ends = (stationsInReach(of: home.coordinate), stationsInReach(of: work.coordinate))
        let ways = ends.0.flatMap { from in ends.1.compactMap { to in way(from, to, home: home, work: work, on: morning) } }
            .sorted { $0.cost < $1.cost }
        return ways.filter { $0.minutes <= ways[0].minutes + Self.worstDelay }
    }

    private func way(_ from: Station, _ to: Station, home: Place, work: Place, on morning: ClosedRange<Date>) -> Way? {
        let options = options(for: Trip(from: from.id, to: to.id), leaving: morning)
        guard !options.isEmpty else { return nil }
        // Described by what most of them do: a lone change among direct Trains would mislead.
        let typical = Dictionary(grouping: options) { $0.legs.map(\.line) + $0.legs.dropFirst().map(\.origin.id) }
            .max { ($0.value.count, $1.key.count) < ($1.value.count, $0.key.count) }!.value[0]
        return Way(home: from, work: to, homeWalk: home.walk(to: from), workWalk: work.walk(to: to),
                   line: typical.legs[0].line, change: typical.legs.dropFirst().first?.origin,
                   count: options.count, ride: options.map(\.duration).sorted()[options.count / 2])
    }

    /// Of each System, the nearest you could walk to: a railroad's few Stations would be lost among the
    /// subway's. When none is that near, those not much farther than the nearest.
    private func stationsInReach(of place: Coordinate) -> [Station] {
        let nearest = stations.map { $0.coordinate.metres(to: place) }.min() ?? 0
        return System.allCases.flatMap { system in
            stationsInReach(of: place, on: system).filter { $0.coordinate.metres(to: place) <= max(Self.farthestWalk, nearest * 1.5) }
        }
    }

    private func stationsInReach(of place: Coordinate, on system: System) -> ArraySlice<Station> {
        stations.filter { $0.system == system }.sorted { $0.coordinate.metres(to: place) < $1.coordinate.metres(to: place) }
            .prefix(system == .subway ? 2 : 3)
    }

    /// The rush of the weekday with the most Trains in the coming week.
    private func usualMorning(after now: Date) -> ClosedRange<Date>? {
        var trainsByService: [UInt16: Int] = [:]
        for service in trains.service { trainsByService[service, default: 0] += 1 }
        let today = Self.calendar.startOfDay(for: now)
        let mornings = (1...7).compactMap { days -> Date? in
            let day = Self.calendar.date(byAdding: .day, value: days, to: today)!
            guard (2...6).contains(Self.calendar.component(.weekday, from: day)) else { return nil }
            return Self.calendar.date(bySettingHour: 6, minute: 0, second: 0, of: day)
        }
        let running = { (day: Date) in self.services[Self.day(of: day), default: []].reduce(0) { $0 + trainsByService[$1, default: 0] } }
        guard let best = mornings.max(by: { running($0) < running($1) }), running(best) > 0 else { return nil }
        return best...best.addingTimeInterval(Self.rush)
    }
}

extension Place {
    fileprivate func walk(to station: Station) -> Walk {
        station.id == self.station ? walk : .estimated(from: coordinate, to: station.coordinate)
    }
}

extension Places {
    /// Takes the Stations of `way`. A Walk to the same Station as before stays as measured.
    public mutating func take(_ way: Way) {
        for (kind, station) in [(Kind.home, way.home), (.work, way.work)] {
            guard let place = self[kind], place.station != station.id else { continue }
            self[kind] = Place(address: place.address, coordinate: place.coordinate, station: station)
        }
    }
}
