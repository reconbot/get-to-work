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
        /// The orders in which Patterns call at Stations, which most share: a first call for each, as in `Patterns`, then
        /// a Station, a Track and flags for each call.
        var firstStop: Data
        var stopColumns: [Data]
        /// Each Pattern's order, then its times one after another (`PackedTimes`).
        var orders, times: Data
        var heldConnections: Data
        /// Three to a Change.
        var changes: Data
        var aliases: [String: String]
        var asOf: Date?
    }

    enum PackError: Error { case malformed }

    public init(packed data: Data) throws {
        let packed = try PropertyListDecoder().decode(Packed.self, from: data)
        guard packed.trainColumns.count == 7, packed.stopColumns.count == 3 else { throw PackError.malformed }
        let train = packed.trainColumns.map { $0.integers(UInt16.self) }
        let stop = packed.stopColumns.map { $0.integers(UInt16.self) }
        let patterns = try Patterns(firstStop: packed.firstStop.integers(UInt32.self), stations: stop[0], tracks: stop[1], flags: stop[2],
                                    orders: packed.orders.integers(UInt16.self), times: packed.times)
        try self.init(
            stations: packed.stations, lines: packed.lines, headsigns: packed.headsigns, numbers: packed.numbers,
            tracks: packed.tracks, paths: packed.paths.map(LinePath.init(packed:)), daysByService: packed.services,
            trains: Trains(service: train[0], number: train[1], headsign: train[2], line: train[3], isPeak: train[4], path: train[5],
                           pattern: train[6], start: packed.starts.integers(UInt32.self)),
            patterns: patterns,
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
        let calls = patterns.packed()
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        return try encoder.encode(Packed(
            stations: stations, lines: lines, headsigns: headsigns, numbers: numbers, tracks: tracks,
            paths: paths.map(\.packed), services: daysByService,
            trainColumns: [trains.service, trains.number, trains.headsign, trains.line, trains.isPeak, trains.path, trains.pattern]
                .map(Data.init(integers:)),
            starts: Data(integers: trains.start), firstStop: Data(integers: calls.firstStop),
            stopColumns: calls.columns.map(Data.init(integers:)), orders: Data(integers: calls.orders), times: calls.times,
            heldConnections: Data(integers: heldConnections.sorted()),
            changes: Data(integers: changes.flatMap { [$0.from, $0.to, $0.seconds] }), aliases: aliases,
            asOf: asOf
        ))
    }

    /// As versions up to 0.18 read it, with every call in full. They still download it, from `/packed/1/schedule`.
    struct FirstPacked: Codable {
        var stations: [Station]
        var lines, headsigns, numbers, tracks: [String]
        var paths: [Data]
        var services: [[Int]]
        var trainColumns: [Data]
        var starts, firstCall: Data
        var callColumns: [Data]
        var heldConnections, changes: Data
        var aliases: [String: String]
        var asOf: Date?
    }

    public func packedForFirstVersions() throws -> Data {
        let new = try PropertyListDecoder().decode(Packed.self, from: packed())
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        return try encoder.encode(FirstPacked(
            stations: new.stations, lines: new.lines, headsigns: new.headsigns, numbers: new.numbers, tracks: new.tracks, paths: new.paths,
            services: new.services, trainColumns: new.trainColumns, starts: new.starts, firstCall: Data(integers: patterns.firstCall),
            callColumns: [patterns.station, patterns.arrival, patterns.departure, patterns.track, patterns.flags].map(Data.init(integers:)),
            heldConnections: new.heldConnections, changes: new.changes, aliases: new.aliases, asOf: new.asOf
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

    /// Only the Trains of `days`, between every Station, and without the paths a map needs. Nil when nothing runs on them.
    public func trimmed(to days: ClosedRange<Int>) -> Schedule? { trimmed(to: days, keepingPaths: false) { _ in true } }

    /// A Station that no Train kept calls at goes too, unless it's one of `stops`.
    func trimmed(to days: ClosedRange<Int>, keepingPaths: Bool, stops isKeptAnyway: (Station) -> Bool = { _ in true }, where isKept: (Int) -> Bool) -> Schedule? {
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
        var stations = stations, changes = changes, aliases = aliases
        let called = Set(patterns.station), keptStations = stations.indices.filter { called.contains(UInt16($0)) || isKeptAnyway(stations[$0]) }
        if keptStations.count < stations.count {
            let new = Dictionary(uniqueKeysWithValues: keptStations.enumerated().map { (UInt16($1), UInt16($0)) })
            stations = keptStations.map { stations[$0] }
            patterns.station = patterns.station.map { new[$0]! }
            changes = changes.compactMap { change in
                new[change.from].flatMap { from in new[change.to].map { Change(from: from, to: $0, seconds: change.seconds) } }
            }
            let ids = Set(stations.map(\.id))
            aliases = aliases.filter { ids.contains($0.value) }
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

    /// The Watch's: from the day before `date`, whose last Trains run past midnight, and without the city's buses.
    public func trimmed(from date: Date, days: Int) -> Schedule? {
        let day = { Self.day(of: date.addingTimeInterval(Double($0 as Int) * 86_400)) }
        return withoutCityBuses(on: day(-1)...day(days), keepingPaths: false)
    }

    /// They take as much memory as everything else, which is more than a widget or a Watch may have.
    public func withoutCityBuses() -> Schedule? { withoutCityBuses(on: days, keepingPaths: true) }

    private func withoutCityBuses(on days: ClosedRange<Int>, keepingPaths: Bool) -> Schedule? {
        trimmed(to: days, keepingPaths: keepingPaths, stops: { $0.system != .cityBus }) { system(of: $0) != .cityBus }
    }

    func system(of train: Int) -> System { stations[Int(patterns.station[calls(of: train).lowerBound])].system }

    /// What tells a Train from the others on its line, and what its Realtime Feed calls it. The city's buses have only
    /// trip IDs, 230,000 of them and longer than all the rest of the Schedule, so theirs is when they set out.
    func number(of train: Int) -> String {
        let number = numbers[Int(trains.number[train])]
        return number.isEmpty && system(of: train) == .cityBus ? "\(lines[Int(trains.line[train])]) \(trains.start[train])" : number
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
        // Some buses run only at rush hour, which those hours can miss.
        for stop in trips.flatMap({ [$0.origin, $0.destination] }).compactMap(index(of:)) {
            used.formUnion((busLines[stop] ?? []).map { lines[Int($0)] })
        }
        let day = { Self.day(of: date.addingTimeInterval(Double($0 as Int) * 86_400)) }
        let ends = Set(trips.flatMap { [$0.origin, $0.destination] }.compactMap { station($0)?.id })
        return trimmed(to: day(-1)...day(days), keepingPaths: false, stops: { !$0.system.isBus || ends.contains($0.id) }) { train in
            let system = system(of: train)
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

private extension Schedule.Patterns {
    /// 1,431 orders cover the city's 37,000 Patterns, so this takes a sixth of the room that every call in full would.
    func packed() -> (firstStop: [UInt32], columns: [[UInt16]], orders: [UInt16], times: Data) {
        var firstStop: [UInt32] = [0], columns = [[UInt16]](repeating: [], count: 3), orders: [UInt16] = [], times = PackedTimes()
        var known: [[UInt16]: UInt16] = [:]
        for pattern in 0..<count {
            let calls = calls(of: pattern), order = [station, track, flags].map { Array($0[calls]) }, key = Array(order.joined())
            if known[key] == nil {
                known[key] = UInt16(known.count)
                for column in columns.indices { columns[column] += order[column] }
                firstStop.append(UInt32(columns[0].count))
            }
            orders.append(known[key]!)
            var last: UInt16 = 0
            for call in calls {
                times.append(step: arrival[call] &- last, stay: departure[call] &- arrival[call])
                last = departure[call]
            }
        }
        return (firstStop, columns, orders, times.data)
    }

    init(firstStop: [UInt32], stations: [UInt16], tracks: [UInt16], flags: [UInt16], orders: [UInt16], times: Data) throws {
        guard firstStop.first == 0, firstStop.last.map(Int.init) == stations.count, zip(firstStop, firstStop.dropFirst()).allSatisfy({ $0 < $1 }),
              tracks.count == stations.count, flags.count == stations.count, orders.allSatisfy({ $0 < firstStop.count - 1 })
        else { throw Schedule.PackError.malformed }
        var times = PackedTimes(data: times)
        for order in orders {
            let stops = Int(firstStop[Int(order)])..<Int(firstStop[Int(order) + 1])
            station += stations[stops]
            track += tracks[stops]
            self.flags += flags[stops]
            var last: UInt16 = 0
            for _ in stops {
                guard let (step, stay) = times.next() else { throw Schedule.PackError.malformed }
                arrival.append(last &+ step)
                last = last &+ step &+ stay
                departure.append(last)
            }
            firstCall.append(UInt32(station.count))
        }
    }
}

/// For each call, how long from the one before and how long it stays. The first is doubled, and odd when a stay follows,
/// since most have none. Seven bits to a byte, the lowest first, with the top one set on all but the last.
private struct PackedTimes {
    private(set) var data = Data()
    private var bytes: [UInt8] = [], position = 0

    init() {}
    init(data: Data) { bytes = [UInt8](data) }

    mutating func append(step: UInt16, stay: UInt16) {
        append(UInt32(step) << 1 | (stay == 0 ? 0 : 1))
        if stay != 0 { append(UInt32(stay)) }
    }

    private mutating func append(_ value: UInt32) {
        var rest = value
        while rest > 0x7F {
            data.append(UInt8(rest & 0x7F) | 0x80)
            rest >>= 7
        }
        data.append(UInt8(rest))
    }

    /// Nil past the end, or for more than any call has.
    mutating func next() -> (step: UInt16, stay: UInt16)? {
        guard let first = value(), let step = UInt16(exactly: first >> 1) else { return nil }
        guard first & 1 == 1 else { return (step, 0) }
        return value().flatMap(UInt16.init(exactly:)).map { (step, $0) }
    }

    private mutating func value() -> UInt32? {
        var value: UInt32 = 0
        for shift in stride(from: UInt32(0), to: 21, by: 7) {
            guard position < bytes.count else { return nil }
            let byte = bytes[position]
            position += 1
            value |= UInt32(byte & 0x7F) << shift
            if byte < 0x80 { return value }
        }
        return nil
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
