import Foundation

extension Schedule {
    public enum GTFSError: Error { case missingColumn(String), badTime(String), badCoordinate(String), tooManyValues }

    /// Reads one System's unzipped Schedule: https://gtfs.org/documentation/schedule/reference/
    public init(gtfs folder: URL, of system: System = .metroNorth) throws { try self.init(gtfs: [folder], of: system) }

    /// The city's buses come in six parts, one for each borough and one for the MTA Bus Company.
    public init(gtfs folders: [URL], of system: System) throws {
        try self.init(system, parts: folders.map { folder in { try Data(contentsOf: folder.appendingPathComponent($0)) } })
    }

    init(_ system: System, files: @escaping (String) throws -> Data) throws { try self.init(system, parts: [files]) }

    private init(_ system: System, parts: [(String) throws -> Data]) throws {
        func table(_ name: String) throws -> Tables { try Tables(parts: parts.map { try Table($0(name + ".txt"), absent: system.absentColumns) }) }

        var stations: [Station] = []
        var stationIndex: [String: UInt16] = [:]
        var platforms: [(id: String, station: String)] = []
        try table("stops").forEach(["stop_id", "stop_name", "stop_lat", "stop_lon", "parent_station"]) { row in
            guard row[4].isEmpty else { return platforms.append((row[0], row[4])) }
            // Boroughs share the stops where their buses meet.
            guard stationIndex[row[0]] == nil else { return }
            stationIndex[row[0]] = try Self.index(stations.count)
            stations.append(Station(id: system.stationID(row[0]), name: system.isBus ? Self.unshouted(row[1].replacingOccurrences(of: " / ", with: "/")) : row[1],
                                    coordinate: Coordinate(latitude: try degrees(row[2]), longitude: try degrees(row[3]))))
        }
        for platform in platforms { stationIndex[platform.id] = stationIndex[platform.station] }

        // The railroads' give no times.
        var transfers: [(from: UInt16, to: UInt16, seconds: UInt16)] = []
        if system == .subway {
            try table("transfers").forEach(["from_stop_id", "to_stop_id", "min_transfer_time"]) { row in
                guard let from = stationIndex[row[0]], let to = stationIndex[row[1]], let seconds = UInt16(row[2]) else { return }
                transfers.append((from, to, seconds))
            }
        }
        if system.isBus { transfers = Self.walks(between: stations) }
        let joined = Self.joined(stations, by: transfers), changes = joined.changes
        let aliases = Dictionary(zip(stations, joined.index).compactMap { old, index in
            old.id == joined.stations[Int(index)].id ? nil : (old.id, joined.stations[Int(index)].id)
        }) { $1 }
        stations = joined.stations
        for (id, index) in stationIndex { stationIndex[id] = joined.index[Int(index)] }

        var lines: [String] = []
        var lineIndex: [String: UInt16] = [:]
        try table("routes").forEach(["route_id", "route_short_name", "route_long_name"]) { row in
            guard lineIndex[row[0]] == nil else { return }
            lineIndex[row[0]] = try Self.index(lines.count)
            // The subway's long names are shared: the 2 and the 3 are both "7 Avenue Express".
            let name = row[1].isEmpty ? row[2] : row[1]
            // The 6 is a subway line too. The Bee-Line has written it "0006".
            lines.append(system.isBus ? "\(name.drop { $0 == "0" }) bus" : name)
        }

        var services = Interned()
        var daysByService: [Set<Int>] = []
        func days(of service: String, _ change: (inout Set<Int>) -> Void) throws {
            let service = Int(try services.index(of: service))
            if service == daysByService.count { daysByService.append([]) }
            change(&daysByService[service])
        }
        // The railroads list every running day in calendar_dates.txt alone.
        if !system.isRailroad {
            let weekdays = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"]
            try table("calendar").forEach(["service_id", "start_date", "end_date"] + weekdays) { row in
                guard let first = Int(row[1]), let last = Int(row[2]), Self.isDay(first), Self.isDay(last) else { return }
                try days(of: row[0]) { $0 = Self.days(first...max(first, last)) { row[2 + $0] == "1" } }
            }
        }
        try table("calendar_dates").forEach(["service_id", "date", "exception_type"]) { row in
            guard let day = Int(row[1]), Self.isDay(day) else { return }
            try days(of: row[0]) { if row[2] == "1" { $0.insert(day) } else { $0.remove(day) } }
        }

        struct Call { var sequence: Int, station: UInt16, arrival, departure: UInt32, track, flags: UInt16 }
        var tracks = Interned()
        var callsByTrip: [String: [Call]] = [:]
        try table("stop_times").forEach([
            "trip_id", "stop_sequence", "stop_id", "arrival_time", "departure_time",
            "track", "pickup_type", "drop_off_type", "note_id",
        ]) { row in
            guard let station = stationIndex[row[2]] else { return }
            var flags: UInt16 = 0
            if row[6] == "1" { flags |= Flag.noBoarding }
            if row[7] == "1" { flags |= Flag.noAlighting }
            if row[8] == "H" { flags |= Flag.mayLeaveEarly }
            callsByTrip[row[0], default: []].append(Call(
                sequence: Int(row[1]) ?? 0, station: station, arrival: try seconds(row[3]), departure: try seconds(row[4]),
                track: try tracks.index(of: row[5]), flags: flags
            ))
        }

        // Only the map needs these, so a Schedule without them still loads.
        var pathOfShape: [String: UInt16] = [:]
        var paths = [LinePath([])]
        var shapes: [String: [(sequence: Int, point: Coordinate)]] = [:]
        try? table("shapes").forEach(["shape_id", "shape_pt_sequence", "shape_pt_lat", "shape_pt_lon"]) { row in
            guard let sequence = Int(row[1]), let latitude = Double(row[2]), let longitude = Double(row[3]) else { return }
            shapes[row[0], default: []].append((sequence, Coordinate(latitude: latitude, longitude: longitude)))
        }
        for (shape, points) in shapes.sorted(by: { $0.key < $1.key }) {
            pathOfShape[shape] = try Self.index(paths.count)
            paths.append(LinePath(points.sorted { $0.sequence < $1.sequence }.map(\.point)).simplified(tolerance: 5))
        }
        var pathOfTrip: [String: UInt16] = [:]
        try? table("trips").forEach(["trip_id", "shape_id"]) { row in pathOfTrip[row[0]] = pathOfShape[row[1]] }

        var headsigns = Interned(), numbers = Interned()
        var trains = Trains(), patterns = Patterns()
        var patternIndex: [[Patterns.Call]: UInt16] = [:]
        var trainIndex: [String: Int] = [:]
        try table("trips").forEach(["trip_id", "service_id", "trip_short_name", "trip_headsign", "route_id", "peak_offpeak"]) { row in
            guard let stops = callsByTrip[row[0]]?.sorted(by: { $0.sequence < $1.sequence }), let line = lineIndex[row[4]] else { return }
            let start = stops[0].arrival
            let calls = try stops.map { stop in
                guard let arrival = UInt16(exactly: Int(stop.arrival) - Int(start)), let departure = UInt16(exactly: Int(stop.departure) - Int(start))
                else { throw GTFSError.badTime(row[0]) }
                return Patterns.Call(station: stop.station, arrival: arrival, departure: departure, track: stop.track, flags: stop.flags)
            }
            if patternIndex[calls] == nil {
                patternIndex[calls] = try Self.index(patterns.count)
                patterns.append(calls)
            }
            trainIndex[row[0]] = trains.count
            trains.service.append(try services.index(of: row[1]))
            trains.number.append(try numbers.index(of: system == .cityBus ? "" : system.isBus ? row[0] : row[2].isEmpty ? Self.liveID(ofTrip: row[0]) : row[2]))
            trains.headsign.append(try headsigns.index(of: system == .cityBus ? Self.cityHeadsign(row[3]) : row[3]))
            trains.line.append(line)
            trains.isPeak.append(row[5] == "1" ? 1 : 0)
            trains.path.append(pathOfTrip[row[0]] ?? 0)
            trains.pattern.append(patternIndex[calls]!)
            trains.start.append(start)
        }

        var held: Set<UInt64> = []
        if !system.isBus {
            try table("transfers").forEach(["from_trip_id", "to_trip_id", "transfer_type"]) { row in
                guard row[2] == "1", let from = trainIndex[row[0]], let to = trainIndex[row[1]] else { return }
                held.insert(Self.connection(from, to))
            }
        }

        try self.init(stations: stations, lines: lines, headsigns: headsigns.values, numbers: numbers.values, tracks: tracks.values,
                      paths: paths, daysByService: daysByService.map { $0.sorted() }, trains: trains, patterns: patterns, heldConnections: held, changes: changes,
                      aliases: aliases)
    }

    /// The subway counts Times Sq-42 St four times, once for each line's platforms. Those you can change
    /// between that share a name are one Station: the first of them. Changing there takes as long as
    /// between the farthest two.
    private static func joined(_ stations: [Station], by transfers: [(from: UInt16, to: UInt16, seconds: UInt16)]) 
        -> (stations: [Station], index: [UInt16], changes: [Change]) {
        var whole = stations.indices.map { UInt16($0) }
        for transfer in transfers where stations[Int(transfer.from)].name == stations[Int(transfer.to)].name {
            let ends = (whole[Int(transfer.from)], whole[Int(transfer.to)])
            if ends.0 != ends.1 { whole = whole.map { $0 == max(ends.0, ends.1) ? min(ends.0, ends.1) : $0 } }
        }
        let kept = stations.indices.filter { whole[$0] == $0 }
        let newIndex = Dictionary(uniqueKeysWithValues: kept.enumerated().map { (UInt16($1), UInt16($0)) })
        let index = whole.map { newIndex[$0]! }

        var longest: [[UInt16]: UInt16] = [:]
        for transfer in transfers {
            let ends = [index[Int(transfer.from)], index[Int(transfer.to)]]
            longest[ends] = max(longest[ends] ?? 0, transfer.seconds)
        }
        let changes = longest.map { Change(from: $0.key[0], to: $0.key[1], seconds: $0.value) }
            .filter { $0.from != $0.to || Int($0.seconds) != changeTime }
        return (kept.map { stations[$0] }, index, changes.sorted { ($0.from, $0.to) < ($1.from, $1.to) })
    }

    /// Bus stops say nothing about each other. Those a few steps apart that share a name are the two sides of a street,
    /// and one Station. Others that near are a change, with a guess at the Walk.
    private static func walks(between stops: [Station]) -> [(from: UInt16, to: UInt16, seconds: UInt16)] {
        let farthest = 150.0
        let order = stops.indices.sorted { stops[$0].coordinate.latitude < stops[$1].coordinate.latitude }
        var found: [(from: UInt16, to: UInt16, seconds: UInt16)] = []
        for (place, index) in order.enumerated() {
            for other in order[(place + 1)...] {
                let (from, to) = (stops[index], stops[other])
                if (to.coordinate.latitude - from.coordinate.latitude) * 111_320 > farthest { break }
                let metres = from.coordinate.metres(to: to.coordinate)
                guard metres < farthest else { continue }
                let seconds = from.name == to.name ? changeTime : max(changeTime, Int(60 + metres * 1.1))
                found += [(UInt16(index), UInt16(other), UInt16(seconds)), (UInt16(other), UInt16(index), UInt16(seconds))]
            }
        }
        return found
    }

    /// "SELECT BUS CO-OP CITY via PELHAM PKWY" as "Co-Op City via Pelham Pkwy". The line's name has the SBS already.
    static func cityHeadsign(_ sign: String) -> String {
        let place = sign.hasPrefix("SELECT BUS ") ? String(sign.dropFirst("SELECT BUS ".count)) : sign
        return place.components(separatedBy: " via ").map(unshouted).joined(separator: " via ")
    }

    /// "MARTINE AVE @ COURT ST" as "Martine Ave at Court St".
    static func unshouted(_ name: String) -> String {
        guard !name.contains(where: \.isLowercase) else { return name.replacingOccurrences(of: " @ ", with: " at ") }
        let initials: Set<Substring> = ["RR", "NY", "NYS", "US", "WCC", "FDR", "JFK", "IBM", "VA", "VFW", "NB", "SB"]
        return name.split(separator: " ").map { word in
            if word == "@" { return "at" }
            if initials.contains(word) { return String(word) }
            // A letter after a digit isn't the start of a word, as in "242ND", nor after an apostrophe.
            var isStart = true
            return String(word.map { character in
                defer { isStart = !character.isLetter && !character.isNumber && character != "'" }
                return isStart ? character : Character(character.lowercased())
            })
        }.joined(separator: " ")
    }

    static func connection(_ from: Int, _ to: Int) -> UInt64 { UInt64(from) << 32 | UInt64(to) }

    static func index(_ value: Int) throws -> UInt16 {
        guard let index = UInt16(exactly: value) else { throw GTFSError.tooManyValues }
        return index
    }

    /// The days of `range` that `runs` accepts, given 1 for Sunday to 7 for Saturday.
    private static func days(_ range: ClosedRange<Int>, where runs: (Int) -> Bool) -> Set<Int> {
        let parts = DateComponents(year: range.lowerBound / 10_000, month: range.lowerBound / 100 % 100, day: range.lowerBound % 100, hour: 12)
        var date = calendar.date(from: parts)!
        var days: Set<Int> = []
        while range.contains(day(of: date)) {
            if runs(calendar.component(.weekday, from: date)) { days.insert(day(of: date)) }
            date = calendar.date(byAdding: .day, value: 1, to: date)!
        }
        return days
    }

    /// A subway Train has no number. The Realtime Feed names it by the end of its trip ID, from when it
    /// sets out: "AFA26GEN-1038-Sunday-00_000600_1..S03R" is "000600_1..S03R".
    private static func liveID(ofTrip id: String) -> String { id.split(separator: "_").suffix(2).joined(separator: "_") }
}

/// "25:14:00" is 1:14 the next morning.
private func seconds(_ time: String) throws -> UInt32 {
    // The Bee-Line writes " 8:25:00".
    let parts = time.drop { $0 == " " }.split(separator: ":").compactMap { UInt16($0) }
    guard parts.count == 3 else { throw Schedule.GTFSError.badTime(time) }
    return UInt32(parts[0]) * 3_600 + UInt32(parts[1]) * 60 + UInt32(parts[2])
}

private func degrees(_ value: String) throws -> Double {
    // The city's buses have "  40.578350".
    guard let degrees = Double(value.drop { $0 == " " }) else { throw Schedule.GTFSError.badCoordinate(value) }
    return degrees
}

private struct Interned {
    private(set) var values: [String] = []
    private var indices: [String: UInt16] = [:]

    mutating func index(of value: String) throws -> UInt16 {
        if let index = indices[value] { return index }
        let index = try Schedule.index(values.count)
        indices[value] = index
        values.append(value)
        return index
    }
}

/// The same file from each part of a System, read as one.
private struct Tables {
    let parts: [Table]

    func forEach(_ names: [String], _ visit: ([String]) throws -> Void) throws {
        for part in parts { try part.forEach(names, visit) }
    }
}

/// A CSV file, split by bytes: `Character` splitting took most of a minute on stop_times.txt.
private struct Table {
    private let text: [UInt8]
    private let columns: [String]
    private let body: Int
    /// Read as empty when missing. Any other missing column is an error, so a changed Feed is noticed.
    private let absent: Set<String>

    init(_ data: Data, absent: Set<String>) throws {
        self.absent = absent
        var bytes = [UInt8](data)
        if bytes.starts(with: [0xEF, 0xBB, 0xBF]) { bytes.removeFirst(3) }
        text = bytes
        var position = 0
        columns = Table.row(bytes, &position)
        body = position
    }

    func forEach(_ names: [String], _ visit: ([String]) throws -> Void) throws {
        let wanted = try names.map { name -> Int? in
            let index = columns.firstIndex(of: name)
            guard index != nil || absent.contains(name) else { throw Schedule.GTFSError.missingColumn(name) }
            return index
        }
        var position = body
        while position < text.count {
            let row = Table.row(text, &position)
            guard row.count == columns.count else { continue }
            try visit(wanted.map { $0.map { row[$0] } ?? "" })
        }
    }

    private static func row(_ text: [UInt8], _ position: inout Int) -> [String] {
        let quote = UInt8(ascii: "\""), comma = UInt8(ascii: ","), newline = UInt8(ascii: "\n"), carriageReturn = UInt8(ascii: "\r")
        var fields: [String] = []
        var field: [UInt8] = []
        var quoted = false
        while position < text.count {
            let byte = text[position]
            position += 1
            if quoted {
                if byte != quote { field.append(byte); continue }
                // A doubled quote is a literal one.
                if position < text.count, text[position] == quote { field.append(quote); position += 1 } else { quoted = false }
            } else if byte == quote {
                quoted = true
            } else if byte == comma {
                fields.append(String(decoding: field, as: UTF8.self))
                field.removeAll(keepingCapacity: true)
            } else if byte == newline {
                break
            } else if byte != carriageReturn {
                field.append(byte)
            }
        }
        fields.append(String(decoding: field, as: UTF8.self))
        return fields
    }
}
