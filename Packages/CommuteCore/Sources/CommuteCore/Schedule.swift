import Foundation

/// Every planned Train for the coming months, held as flat columns that load in milliseconds. Trains
/// that call at the same Stations at the same intervals share a Pattern, which is what lets the
/// subway's 2 million calls fit on a phone.
public struct Schedule: Sendable {
    public let stations: [Station]
    /// The days it covers, as `yyyymmdd`.
    public let days: ClosedRange<Int>
    /// When this was last known to be the MTA's latest.
    public var asOf: Date?

    let lines: [String]
    let headsigns: [String]
    let numbers: [String]
    let tracks: [String]
    /// The courses Trains take. The first is empty, for a Train the Schedule gives none.
    let paths: [LinePath]
    /// The services running on each day.
    let services: [Int: Set<UInt16>]
    let trains: Trains
    let patterns: Patterns
    /// Pairs of Trains the railroad holds for each other, as `from << 32 | to`.
    let heldConnections: Set<UInt64>
    /// The Stations you can change between, and those where changing takes longer or shorter than usual.
    let changes: [Change]
    /// The IDs of Stations that are part of another, and that one's.
    let aliases: [Station.ID: Station.ID]
    private let stationIndex: [Station.ID: Int]
    /// By bus stop, the lines that call there.
    let busLines: [Int: Set<UInt16>]
    /// The last day each System has Trains on. A bus company's can come before the Schedule's own.
    private let lastDays: [System: Int]

    /// How long it takes to change from a Train at one Station to a Train at another, or the same one.
    struct Change: Hashable, Sendable { var from, to, seconds: UInt16 }

    /// One row per Train.
    struct Trains: Sendable {
        var service: [UInt16] = []
        var number: [UInt16] = []
        var headsign: [UInt16] = []
        var line: [UInt16] = []
        var isPeak: [UInt16] = []
        var path: [UInt16] = []
        var pattern: [UInt16] = []
        /// When it sets out, in seconds from the start of the service day. Past 86,400 after midnight.
        var start: [UInt32] = []
        var count: Int { service.count }

        /// Every column has a row for every Train.
        fileprivate var isWhole: Bool { [number, headsign, line, isPeak, path, pattern].allSatisfy { $0.count == count } && start.count == count }
    }

    /// One row per call, the calls of Pattern `i` being `firstCall[i]..<firstCall[i + 1]`.
    struct Patterns: Sendable {
        /// Times are in seconds from when the Train sets out.
        struct Call: Hashable { var station, arrival, departure, track, flags: UInt16 }

        var firstCall: [UInt32] = [0]
        var station: [UInt16] = []
        var arrival: [UInt16] = []
        var departure: [UInt16] = []
        var track: [UInt16] = []
        var flags: [UInt16] = []
        var count: Int { firstCall.count - 1 }

        /// Every column has a row for every call, and every Pattern has calls.
        fileprivate var isWhole: Bool {
            firstCall.first == 0 && firstCall.last.map(Int.init) == station.count && zip(firstCall, firstCall.dropFirst()).allSatisfy { $0 < $1 }
                && [arrival, departure, track, flags].allSatisfy { $0.count == station.count }
        }

        func calls(of pattern: Int) -> Range<Int> { Int(firstCall[pattern])..<Int(firstCall[pattern + 1]) }

        subscript(call: Int) -> Call {
            Call(station: station[call], arrival: arrival[call], departure: departure[call], track: track[call], flags: flags[call])
        }

        mutating func append(_ calls: [Call]) {
            for call in calls {
                station.append(call.station)
                arrival.append(call.arrival)
                departure.append(call.departure)
                track.append(call.track)
                flags.append(call.flags)
            }
            firstCall.append(UInt32(station.count))
        }
    }

    func calls(of train: Int) -> Range<Int> { patterns.calls(of: Int(trains.pattern[train])) }
    func arrival(of train: Int, at call: Int) -> Int { Int(trains.start[train]) + Int(patterns.arrival[call]) }
    func departure(of train: Int, at call: Int) -> Int { Int(trains.start[train]) + Int(patterns.departure[call]) }

    enum Flag {
        static let noBoarding: UInt16 = 1
        static let noAlighting: UInt16 = 2
        /// The Schedule's note H.
        static let mayLeaveEarly: UInt16 = 4
    }

    public func station(_ id: Station.ID) -> Station? { index(of: id).map { stations[$0] } }
    func index(of id: Station.ID) -> Int? { stationIndex[aliases[id] ?? id] }

    public static let timeZone = TimeZone(identifier: "America/New_York")!
    public static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }()

    public static func day(of date: Date) -> Int {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return parts.year! * 10_000 + parts.month! * 100 + parts.day!
    }

    public func covers(_ date: Date) -> Bool { days.contains(Self.day(of: date)) }

    /// The last day `system` has Trains on, or nil when it has none.
    public func lastDay(of system: System) -> Int? { lastDays[system] }
}

// MARK: - The packed file

extension Schedule {
    /// A property list, because it stores `Data` columns as they are.
    struct Packed: Codable {
        var stations: [Station]
        var lines, headsigns, numbers, tracks: [String]
        /// Latitude then longitude, in millionths of a degree.
        var paths: [Data]
        var services: [[Int]]
        var trainColumns: [Data]
        var starts: Data
        var firstCall: Data
        var callColumns: [Data]
        var heldConnections: Data
        /// Three to a Change.
        var changes: Data
        var aliases: [String: String]
        var asOf: Date?
    }

    enum PackError: Error { case malformed }

    public init(packed data: Data) throws {
        let packed = try PropertyListDecoder().decode(Packed.self, from: data)
        guard packed.trainColumns.count == 7, packed.callColumns.count == 5 else { throw PackError.malformed }
        let train = packed.trainColumns.map { $0.integers(UInt16.self) }
        let call = packed.callColumns.map { $0.integers(UInt16.self) }
        try self.init(
            stations: packed.stations, lines: packed.lines, headsigns: packed.headsigns, numbers: packed.numbers,
            tracks: packed.tracks, paths: packed.paths.map(LinePath.init(packed:)), daysByService: packed.services,
            trains: Trains(service: train[0], number: train[1], headsign: train[2], line: train[3], isPeak: train[4], path: train[5],
                           pattern: train[6], start: packed.starts.integers(UInt32.self)),
            patterns: Patterns(firstCall: packed.firstCall.integers(UInt32.self),
                               station: call[0], arrival: call[1], departure: call[2], track: call[3], flags: call[4]),
            heldConnections: Set(packed.heldConnections.integers(UInt64.self)),
            changes: Self.changes(packed.changes.integers(UInt16.self)), aliases: packed.aliases
        )
        asOf = packed.asOf.flatMap { $0.isSound ? $0 : nil }
    }

    init(stations: [Station], lines: [String], headsigns: [String], numbers: [String], tracks: [String], paths: [LinePath],
         daysByService: [[Int]], trains: Trains, patterns: Patterns, heldConnections: Set<UInt64>, changes: [Change], aliases: [Station.ID: Station.ID]) throws {
        // Everything below is looked up without asking again, so an index past the end has to be found here.
        guard let first = daysByService.joined().min(), let last = daysByService.joined().max(),
              Set(daysByService.joined()).allSatisfy(Self.isDay), daysByService.count <= Int(UInt16.max) + 1,
              trains.isWhole, patterns.isWhole,
              trains.path.allSatisfy({ $0 < paths.count }), trains.pattern.allSatisfy({ $0 < patterns.count }),
              trains.number.allSatisfy({ $0 < numbers.count }), trains.headsign.allSatisfy({ $0 < headsigns.count }),
              trains.line.allSatisfy({ $0 < lines.count }),
              patterns.station.allSatisfy({ $0 < stations.count }), patterns.track.allSatisfy({ $0 < tracks.count }),
              changes.allSatisfy({ $0.from < stations.count && $0.to < stations.count }),
              stations.allSatisfy(\.coordinate.isSound), paths.allSatisfy({ $0.points.allSatisfy(\.isSound) }),
              Set(stations.map(\.id)).count == stations.count
        else { throw PackError.malformed }
        self.stations = stations
        self.lines = lines
        self.headsigns = headsigns
        self.numbers = numbers
        self.tracks = tracks
        self.paths = paths
        self.trains = trains
        self.patterns = patterns
        self.heldConnections = heldConnections
        // Here, so that a packed file made before this rule gets it too.
        self.changes = changes.map { change in
            guard stations[Int(change.from)].system != stations[Int(change.to)].system else { return change }
            return Change(from: change.from, to: change.to, seconds: max(change.seconds, Self.changeBetweenSystems))
        }
        self.aliases = aliases
        days = first...last
        var services: [Int: Set<UInt16>] = [:]
        for (service, days) in daysByService.enumerated() {
            for day in days { services[day, default: []].insert(UInt16(service)) }
        }
        self.services = services
        stationIndex = Dictionary(uniqueKeysWithValues: stations.enumerated().map { ($1.id, $0) })

        let systems = stations.map(\.system)
        var busLines: [Int: Set<UInt16>] = [:], lastDays: [System: Int] = [:], seen: Set<UInt32> = []
        for train in 0..<trains.count {
            let calls = patterns.calls(of: Int(trains.pattern[train])), system = systems[Int(patterns.station[calls.lowerBound])]
            if let last = daysByService[at: Int(trains.service[train])]?.last { lastDays[system] = max(last, lastDays[system] ?? 0) }
            guard system.isBus, seen.insert(UInt32(trains.pattern[train]) << 16 | UInt32(trains.line[train])).inserted else { continue }
            for call in calls { busLines[Int(patterns.station[call]), default: []].insert(trains.line[train]) }
        }
        self.busLines = busLines
        self.lastDays = lastDays
    }

    public func packed() throws -> Data {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        return try encoder.encode(Packed(
            stations: stations, lines: lines, headsigns: headsigns, numbers: numbers, tracks: tracks,
            paths: paths.map(\.packed), services: daysByService,
            trainColumns: [trains.service, trains.number, trains.headsign, trains.line, trains.isPeak, trains.path, trains.pattern]
                .map(Data.init(integers:)),
            starts: Data(integers: trains.start), firstCall: Data(integers: patterns.firstCall),
            callColumns: [patterns.station, patterns.arrival, patterns.departure, patterns.track, patterns.flags].map(Data.init(integers:)),
            heldConnections: Data(integers: heldConnections.sorted()),
            changes: Data(integers: changes.flatMap { [$0.from, $0.to, $0.seconds] }), aliases: aliases,
            asOf: asOf
        ))
    }

    private static func changes(_ values: [UInt16]) -> [Change] {
        stride(from: 0, to: values.count - 2, by: 3).map { Change(from: values[$0], to: values[$0 + 1], seconds: values[$0 + 2]) }
    }

    var daysByService: [[Int]] {
        // A Train's service can have no days at all.
        var days = [[Int]](repeating: [], count: 1 + Int(max(services.values.joined().max() ?? 0, trains.service.max() ?? 0)))
        for (day, running) in services.sorted(by: { $0.key < $1.key }) {
            for service in running { days[Int(service)].append(day) }
        }
        return days
    }

    /// Only the Trains of `days`, between every Station, and without the paths a map needs: small
    /// enough to send to the Watch. Nil when nothing runs on them.
    public func trimmed(to days: ClosedRange<Int>) -> Schedule? { trimmed(to: days, keepingPaths: false) { _ in true } }

    func trimmed(to days: ClosedRange<Int>, keepingPaths: Bool, where isKept: (Int) -> Bool) -> Schedule? {
        let kept = daysByService.map { $0.filter(days.contains) }
        var trains = Trains(), patterns = Patterns()
        var newIndex: [Int: Int] = [:], newPattern: [UInt16: UInt16] = [:]
        for train in 0..<self.trains.count where !kept[Int(self.trains.service[train])].isEmpty && isKept(train) {
            newIndex[train] = trains.count
            trains.service.append(self.trains.service[train])
            trains.number.append(self.trains.number[train])
            trains.headsign.append(self.trains.headsign[train])
            trains.line.append(self.trains.line[train])
            trains.isPeak.append(self.trains.isPeak[train])
            trains.path.append(keepingPaths ? self.trains.path[train] : 0)
            trains.start.append(self.trains.start[train])
            let pattern = self.trains.pattern[train]
            if newPattern[pattern] == nil {
                newPattern[pattern] = UInt16(patterns.count)
                patterns.append(calls(of: train).map { self.patterns[$0] })
            }
            trains.pattern.append(newPattern[pattern]!)
        }
        let held = heldConnections.compactMap { pair -> UInt64? in
            guard let from = newIndex[Int(pair >> 32)], let to = newIndex[Int(pair & 0xFFFF_FFFF)] else { return nil }
            return Self.connection(from, to)
        }
        var trimmed = try? Schedule(stations: stations, lines: lines, headsigns: headsigns, numbers: numbers, tracks: tracks,
                                    paths: keepingPaths ? paths : [LinePath([])], daysByService: kept, trains: trains, patterns: patterns, heldConnections: Set(held), changes: changes,
                                    aliases: aliases)
        trimmed?.asOf = asOf
        return trimmed
    }

    /// From the day before `date`, whose last Trains run past midnight.
    public func trimmed(from date: Date, days: Int) -> Schedule? {
        let day = { Self.day(of: date.addingTimeInterval(Double($0 as Int) * 86_400)) }
        return trimmed(to: day(-1)...day(days))
    }

    /// Those Trains that go either way on `trips`, for the widget. One within a railroad keeps all of its
    /// System. For the others it keeps the lines used through a day and a night, and all of the railroads.
    public func trimmed(for trips: [Trip], from date: Date, days: Int) -> Schedule? {
        let systems = Set(trips.flatMap { [$0.origin, $0.destination] }.map(System.init(of:)))
        var used: Set<String> = []
        // The way back is the same lines.
        var searched: Set<Trip> = []
        for trip in trips where trip.needsConnections && !searched.contains(trip.reversed) {
            searched.insert(trip)
            for hours in stride(from: 0.0, to: 24, by: 4) {
                let start = date.addingTimeInterval(hours * 3_600)
                for way in [trip, trip.reversed] {
                    used.formUnion(options(for: way, leaving: start...start.addingTimeInterval(3_600)).flatMap(\.legs).map(\.line))
                }
            }
        }
        let day = { Self.day(of: date.addingTimeInterval(Double($0 as Int) * 86_400)) }
        return trimmed(to: day(-1)...day(days), keepingPaths: false) { train in
            let system = stations[Int(patterns.station[calls(of: train).lowerBound])].system
            return system.isRailroad && systems.contains(system) || used.contains(lines[Int(trains.line[train])])
        }
    }

    /// The Watch's choice between its build's Schedule and the last the iPhone sent, which holds
    /// fewer days: the newer, as long as it reaches past tomorrow.
    public func replaced(by other: Schedule?, at now: Date) -> Schedule {
        guard let other, other.covers(now), other.asOf ?? .distantPast > asOf ?? .distantPast else { return self }
        let soon = now.addingTimeInterval(2 * 86_400)
        return other.covers(soon) || !covers(soon) ? other : self
    }

    /// The MTA adds service changes only about 7 to 10 days ahead (https://www.mta.info/developers),
    /// so an older copy is missing some.
    public func daysOld(at now: Date) -> Int? {
        guard let asOf else { return nil }
        let days = Int(bounded: now.timeIntervalSince(asOf) / 86_400)
        return days >= 7 ? days : nil
    }
}

private extension LinePath {
    var packed: Data {
        Data(integers: points.flatMap { [Int32(($0.latitude * 1e6).rounded()), Int32(($0.longitude * 1e6).rounded())] })
    }

    init(packed: Data) {
        let values = packed.integers(Int32.self)
        self.init(stride(from: 0, to: values.count - 1, by: 2).map {
            Coordinate(latitude: Double(values[$0]) / 1e6, longitude: Double(values[$0 + 1]) / 1e6)
        })
    }
}

/// Little-endian, which is every platform Swift ships this on.
private extension Data {
    init<T: FixedWidthInteger>(integers: [T]) {
        self = integers.withUnsafeBytes { Data($0) }
    }

    func integers<T: FixedWidthInteger>(_: T.Type) -> [T] {
        [T](unsafeUninitializedCapacity: count / MemoryLayout<T>.size) { buffer, written in
            written = copyBytes(to: buffer) / MemoryLayout<T>.size
        }
    }
}

private extension Array {
    subscript(at index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}
