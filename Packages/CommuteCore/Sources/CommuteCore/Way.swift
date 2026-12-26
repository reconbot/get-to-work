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
    let count: Int
    /// The typical time on the Trains, with any wait to change.
    public let ride: TimeInterval
    /// What a missed Train costs, if any that runs can be missed.
    public internal(set) var setback: Setback?

    /// How much later you get in on the next Train, after missing one or its change. By the Schedule
    /// alone, over the rush to work and the one home.
    public struct Setback: Sendable, Hashable {
        /// The middle of them all, and the most.
        public let usual, worst: TimeInterval

        var usualMinutes: Int { Int((usual / 60).rounded()) }
        var worstMinutes: Int { Int((worst / 60).rounded()) }

        /// "Miss a train: usually 16 min late, 34 min at worst".
        public var words: String {
            let usual = Self.length(usualMinutes), worst = Self.length(worstMinutes)
            return usual == worst ? "Miss a train: \(usual) late" : "Miss a train: usually \(usual) late, \(worst) at worst"
        }

        /// The next Train can be tomorrow's.
        private static func length(_ minutes: Int) -> String {
            minutes < 120 ? "\(minutes) min" : "\(Int((Double(minutes) / 60).rounded())) hours"
        }
    }

    public var id: Trip { trip }
    public var trip: Trip { Trip(from: home.id, to: work.id) }
    public var rideMinutes: Int { Int((ride / 60).rounded()) }
    /// Door to door, when you leave in time for a Train. The sum of the parts as shown.
    public var minutes: Int { homeWalk.minutes + rideMinutes + workWalk.minutes }

    /// Counts the wait for a Train too, so a slower Way with many more of them can be the better one.
    fileprivate var cost: Double { Double(minutes) + Schedule.rush / 60 / Double(count) / 2 }
}

extension [Way] {
    /// The Way whose worst Setback stands out from the others', if one does.
    public var riskiest: Way? {
        let ranked = filter { $0.setback != nil }.sorted { $0.setback!.worst > $1.setback!.worst }
        guard ranked.count > 1, ranked[0].setback!.worst - ranked[1].setback!.worst >= Way.clearlyWorse else { return nil }
        return ranked[0]
    }
}

extension Way {
    /// Less than this apart, neither is the one to avoid.
    fileprivate static let clearlyWorse: TimeInterval = 600
}

extension Schedule {
    /// 6 to 10 AM, and 4 to 8 PM.
    fileprivate static let rush: TimeInterval = 14_400
    private static let eveningRushHour = 16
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
        return addSetbacks(to: ways.filter { $0.minutes <= ways[0].minutes + Self.worstDelay }, on: morning)
    }

    private func addSetbacks(to ways: [Way], on morning: ClosedRange<Date>) -> [Way] {
        let evening = Self.calendar.date(bySettingHour: Self.eveningRushHour, minute: 0, second: 0, of: morning.lowerBound)!
        // Past a day's last Train, the next is tomorrow's.
        let untilTomorrow = morning.lowerBound...morning.upperBound.addingTimeInterval(86_400)
        // Setting up a search takes longest, and it depends only on where you're going.
        var searches: [Station.ID: ConnectionSearch] = [:]
        return ways.map { way in
            var costs: [TimeInterval] = []
            for (trip, rush) in [(way.trip, morning), (way.trip.reversed, evening...evening.addingTimeInterval(Self.rush))] {
                guard let origin = index(of: trip.origin), let destination = index(of: trip.destination) else { continue }
                var search = searches.removeValue(forKey: trip.destination)
                    ?? ConnectionSearch(self, from: origin, to: destination, legs: Self.mostLegs, around: untilTomorrow)
                costs += options(for: trip, leaving: rush).compactMap { cost(ofMissing: $0, search: &search) }
                searches[trip.destination] = search
            }
            costs.sort()
            var way = way
            way.setback = costs.last.map { Way.Setback(usual: costs[costs.count / 2], worst: $0) }
            return way
        }
    }

    /// How much later you get in after missing the Train of `option` that costs the most.
    private func cost(ofMissing option: Option, search: inout ConnectionSearch) -> TimeInterval? {
        option.legs.compactMap { leg in
            index(of: leg.origin.id).flatMap { search.soonestArrival(from: $0, after: Int(leg.departure.timeIntervalSince1970)) }
        }.max().map { max(0, TimeInterval($0) - option.arrival.timeIntervalSince1970) }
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
