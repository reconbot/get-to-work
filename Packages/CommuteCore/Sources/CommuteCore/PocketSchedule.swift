import Foundation

/// What the Watch has in place of the Schedule: the Trains the iPhone would list for your Trips over the next hours, and
/// the Stations they call at. The Watch runs the same rules on it, so it comes to the same answers with the iPhone out of
/// reach (docs/adr/0015-the-watch-asks-the-iphone.md).
public struct PocketSchedule: Sendable, Hashable, Codable {
    public let madeAt: Date
    /// The Trip on the iPhone, and when you picked it. That Trip is the answer to the same pick on the Watch.
    public let ends: TripEnds
    let picksMadeAt: Date?
    /// Those it has Trains for, even if none are running.
    public let trips: [Trip]
    /// What the iPhone says is missing, since only it has the whole Schedule.
    public let warning: String?
    let packed: Data

    public func schedule() throws -> Schedule { try Schedule(packed: packed) }

}

/// The Watch, asking for a Pocket Schedule.
public struct PocketRequest: Sendable, Hashable, Codable {
    /// The iPhone may not have heard of these yet.
    public let picks: Picks?
    /// Where the Watch is, for an iPhone that hasn't looked lately.
    public let fix: Fix?

    public init(picks: Picks?, fix: Fix?) { (self.picks, self.fix) = (picks, fix) }
}

/// Stations to pick from on the Watch, by name or else the nearest.
public struct StationRequest: Sendable, Hashable, Codable {
    public let words: String
    public let position: Coordinate?

    public init(words: String, near position: Coordinate?) { (self.words, self.position) = (words, position) }
}

public struct FoundStation: Sendable, Hashable, Codable, Identifiable {
    public let station: Station
    public let lines: [String]
    public var id: Station.ID { station.id }
}

extension Schedule {
    /// As many as you'd turn the crown through.
    static let mostFound = 30, mostNear = 10

    /// `lines` are `linesByStation()`, which takes a while.
    public func answer(_ request: StationRequest, lines: [Station.ID: [String]]) -> [FoundStation] {
        let found: [Station]
        if !request.words.trimmingCharacters(in: .whitespaces).isEmpty {
            found = Array(stations(named: request.words).prefix(Self.mostFound))
        } else if let position = request.position {
            found = stations.map { (station: $0, metres: $0.coordinate.metres(to: position)) }.sorted { $0.metres < $1.metres }.prefix(Self.mostNear).map(\.station)
        } else {
            found = []
        }
        return found.map { FoundStation(station: $0, lines: lines[$0.id] ?? []) }
    }

    /// Before the iPhone has sent any. It covers no day anyone would ask about.
    public static let empty = try! Schedule(stations: [], lines: [], headsigns: [], numbers: [], tracks: [], paths: [LinePath([])], daysByService: [[20_000_101]],
                                           trains: Trains(), patterns: Patterns(), heldConnections: [], changes: [], aliases: [:])

    /// Only the Trains of `options`, from where they're boarded to where they're left, and each on its own days alone, so a day that wasn't asked about has none rather than a few.
    /// `days` are those it says it covers. The Stations of `stops` stay too. Nil when it has none of `days`.
    func keeping(_ options: [Option], stops: Set<Station.ID>, days wanted: ClosedRange<Int>) -> Schedule? {
        guard self.days.overlaps(wanted) else { return nil }
        let covered = self.days.clamped(to: wanted)
        struct Departure: Hashable { let station: Int, time: Int }
        /// By the Train's line and sign, the most calls that anyone stays on for.
        var kept: [Departure: [String: Int]] = [:]
        for leg in options.lazy.flatMap(\.legs) {
            guard let station = index(of: leg.origin.id) else { continue }
            kept[Departure(station: station, time: Int(bounded: leg.departure.timeIntervalSince1970)), default: [:]]["\(leg.line) \(leg.headsign)", default: 0].raise(to: leg.calls.count)
        }
        let origins = Set(kept.keys.map(\.station))
        let boarding = (0..<self.patterns.count).map { pattern in
            self.patterns.calls(of: pattern).filter { origins.contains(Int(self.patterns.station[$0])) }.map { (call: $0, station: Int(self.patterns.station[$0]), offset: Int(self.patterns.departure[$0])) }
        }

        // From the day before, whose last Trains run past midnight.
        let running = serviceDays(in: Self.noon(of: covered.lowerBound)...Self.noon(of: covered.upperBound))

        var numbers = Table<String>(), headsigns = Table<String>(), lines = Table<String>(), tracks = Table<String>()
        var trains = Trains(), patterns = Patterns(), newPattern: [Range<Int>: UInt16] = [:], new: [UInt64: Int] = [:]
        for (service, (day, start)) in running.enumerated() {
            guard let today = services[day] else { continue }
            let start = Int(start.timeIntervalSince1970)
            for train in 0..<self.trains.count where today.contains(self.trains.service[train]) {
                let calls = boarding[Int(self.trains.pattern[train])]
                guard !calls.isEmpty else { continue }
                let setsOut = start + Int(self.trains.start[train])
                let line = self.lines[Int(self.trains.line[train])], headsign = self.headsigns[Int(self.trains.headsign[train])]
                let used = calls.compactMap { call in kept[Departure(station: call.station, time: setsOut + call.offset)]?["\(line) \(headsign)"].map { (call.call, call.call + $0) } }
                guard let first = used.map(\.0).min(), let end = used.map(\.1).max() else { continue }
                let ridden = first..<min(end, self.calls(of: train).upperBound)
                new[Self.connection(service, train)] = trains.count
                trains.service.append(UInt16(service))
                trains.number.append(numbers.index(of: self.numbers[Int(self.trains.number[train])]))
                trains.headsign.append(headsigns.index(of: headsign))
                trains.line.append(lines.index(of: line))
                trains.isPeak.append(self.trains.isPeak[train])
                trains.path.append(0)
                trains.start.append(self.trains.start[train])
                if newPattern[ridden] == nil {
                    newPattern[ridden] = UInt16(patterns.count)
                    patterns.append(ridden.map { call in
                        var call = self.patterns[call]
                        call.track = tracks.index(of: self.tracks[Int(call.track)])
                        return call
                    })
                }
                trains.pattern.append(newPattern[ridden]!)
            }
        }

        let called = Set(patterns.station.map(Int.init)).union(stops.compactMap(index(of:))).sorted()
        let newStation = Dictionary(uniqueKeysWithValues: called.enumerated().map { (UInt16($1), UInt16($0)) })
        patterns.station = patterns.station.map { newStation[$0]! }
        let changes = self.changes.compactMap { change in
            newStation[change.from].flatMap { from in newStation[change.to].map { Change(from: from, to: $0, seconds: change.seconds) } }
        }
        let held = heldConnections.flatMap { pair in
            running.indices.compactMap { service -> UInt64? in
                guard let from = new[Self.connection(service, Int(pair >> 32))], let to = new[Self.connection(service, Int(pair & 0xFFFF_FFFF))] else { return nil }
                return Self.connection(from, to)
            }
        }
        let stations = called.map { self.stations[$0] }, ids = Set(stations.map(\.id))
        var small = try? Schedule(stations: stations, lines: lines.values, headsigns: headsigns.values, numbers: numbers.values, tracks: tracks.values, paths: [LinePath([])],
                                  daysByService: running.map { [$0.day] }, trains: trains, patterns: patterns, heldConnections: Set(held), changes: changes,
                                  aliases: aliases.filter { ids.contains($0.value) })
        small?.asOf = asOf
        return small
    }

    /// With `new` among its Stations, though no Train here calls at them.
    func knowing(_ new: [Station]) -> Schedule {
        let new = new.filter { station($0.id) == nil && $0.coordinate.isSound }
        guard !new.isEmpty, stations.count + new.count <= Int(UInt16.max) else { return self }
        var known = try? Schedule(stations: stations + new, lines: lines, headsigns: headsigns, numbers: numbers, tracks: tracks, paths: paths, daysByService: daysByService,
                                  trains: trains, patterns: patterns, heldConnections: heldConnections, changes: changes, aliases: aliases)
        known?.asOf = asOf
        return known ?? self
    }

    private static func noon(of day: Int) -> Date {
        calendar.date(from: DateComponents(year: day / 10_000, month: day / 100 % 100, day: day % 100, hour: 12))!
    }
}

private extension Int {
    mutating func raise(to other: Int) { self = Swift.max(self, other) }
}

/// Each value once, numbered as it's first asked for.
private struct Table<Value: Hashable> {
    private(set) var values: [Value] = []
    private var indexes: [Value: UInt16] = [:]

    mutating func index(of value: Value) -> UInt16 {
        if let index = indexes[value] { return index }
        let index = UInt16(values.count)
        indexes[value] = index
        values.append(value)
        return index
    }
}

// MARK: - On the iPhone

extension CommuteState {
    /// The Trains for where you usually go. They change slowly and take a few searches, so they're found apart from the
    /// Trip on screen, which the Watch is waiting for.
    public struct UsualTrains: Sendable {
        let trips: [Trip]
        let options: [Option]

        public static let empty = UsualTrains(trips: [], options: [])
    }

    /// Each takes a search.
    private static let mostUsual = 8

    /// Run it off the main actor.
    public func usualTrains(_ expected: [ExpectedTrip], at time: Date) -> UsualTrains {
        // The way back first, as it's one tap away.
        var wanted: [(trip: Trip, from: Date)] = trip.map { [($0.reversed, time)] } ?? []
        wanted += expected.compactMap { expected in expected.trip.map { ($0, max(expected.from, time)) } }
        wanted += destinations(from: position(at: time)).compactMap { $0.trip.map { ($0, time) } }
        var trips: [Trip] = [], options: [Option] = []
        // One expected again tomorrow counts again.
        var seen = Set(trip.map { ["\($0) true"] } ?? [])
        for (trip, start) in wanted where seen.insert("\(trip) \(start.timeIntervalSince(time) < Schedule.searchedAhead)").inserted {
            guard seen.count <= Self.mostUsual else { break }
            trips.append(trip)
            options += trains(for: trip, reach: schedule.reach(of: trip, places: places, isStartPicked: false, isEndPicked: false), from: start)
        }
        return UsualTrains(trips: trips, options: options)
    }

    /// Run it off the main actor. Nil when the Schedule has run out.
    public func pocketSchedule(with usual: UsualTrains, warning: String?, at time: Date) throws -> PocketSchedule? {
        var options = usual.options, trips = usual.trips
        if let trip {
            trips.append(trip)
            options += trains(for: trip, reach: reach(of: trip, at: time), from: time)
            // A Nearby Train may have left hours ago.
            if !trip.needsConnections {
                options += [trip, trip.reversed].flatMap { schedule.options(for: $0, leaving: time.addingTimeInterval(-10_800)...time) }
            }
        }
        if let ride {
            options.append(ride.option)
            // What the Watch would put in place of a Train you can't make.
            let end = ride.option.legs[ride.option.legs.count - 1].destination.id
            for leg in ride.option.legs where leg.arrival > time && leg.origin.id != end {
                let start = max(leg.departure, time)
                options += schedule.options(for: Trip(from: leg.origin.id, to: end), leaving: start...start.addingTimeInterval(Schedule.searchedAhead))
            }
        }
        // The Realtime Feed's Trains are matched to these.
        options += routineJourneys.filter { $0.leaveBy.timeIntervalSince(time) < Expectations.lookAhead }.map(\.option)

        let stops = [ends.origin, ends.destination].compactMap(\.self) + places.saved.map(places.station) + places.pickedStations + trips.flatMap { [$0.origin, $0.destination] }
        let day = { Schedule.day(of: Schedule.calendar.date(byAdding: .day, value: $0, to: time)!) }
        guard schedule.covers(time), let small = schedule.keeping(options, stops: Set(stops), days: day(0)...day(2)) else { return nil }
        return PocketSchedule(madeAt: time, ends: ends, picksMadeAt: picks?.madeAt, trips: trips, warning: warning, packed: try small.packed())
    }

    /// All that the list could show from `start` until it's asked for again.
    private func trains(for trip: Trip, reach: Reaches, from start: Date) -> [Option] {
        let own = trip.needsConnections ? [] : schedule.options(for: trip, leaving: Schedule.listingWithLate(from: start, for: trip))
        guard trip.needsConnections || reach.hasChoice else { return own }
        return own + search(trip, reach, from: start.addingTimeInterval(-1_800), to: start.addingTimeInterval(Schedule.searchedAhead + 3_600)).options(in: schedule)
    }

    // MARK: - On the Watch

    /// The iPhone's answer, and its Trip, unless you've picked another since.
    public mutating func received(_ pocket: PocketSchedule, _ latest: Schedule, at time: Date) {
        if pocket.picksMadeAt == picks?.madeAt { adopt(pocket.ends) }
        received(latest, at: time)
    }

    /// It answers the last pick, and has what there is to know about the Trip on screen.
    public func isAnswered(by pocket: PocketSchedule) -> Bool { pocket.picksMadeAt == picks?.madeAt && trip.map(pocket.trips.contains) ?? true }

    /// Stations the iPhone found, so that one you pick has a name before its Trains arrive.
    public mutating func met(_ stations: [Station], at time: Date) {
        let known = schedule.knowing(stations)
        if known.stations.count > schedule.stations.count { received(known, at: time) }
    }
}
