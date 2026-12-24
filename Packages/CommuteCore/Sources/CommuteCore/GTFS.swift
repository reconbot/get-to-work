import Foundation

extension Schedule {
    public enum GTFSError: Error { case missingColumn(String), badTime(String) }

    /// Reads an unzipped Metro-North Schedule: https://gtfs.org/documentation/schedule/reference/
    public init(gtfs folder: URL) throws {
        try self.init { try Data(contentsOf: folder.appendingPathComponent($0)) }
    }

    #if canImport(Darwin)
    /// Reads it still zipped, as the Feed serves it.
    public init(gtfsZip data: Data) throws {
        // Apple's "zlib" is raw DEFLATE, which is what a zip holds.
        try self.init(gtfsZip: data) { try ($0 as NSData).decompressed(using: .zlib) as Data }
    }
    #endif

    /// `inflate` decompresses raw DEFLATE.
    init(gtfsZip data: Data, inflate: @escaping (Data) throws -> Data) throws {
        let zip = try Zip(data, inflate: inflate)
        try self.init { try zip.file($0) }
    }

    private init(files: (String) throws -> Data) throws {
        func table(_ name: String) throws -> Table { try Table(files(name + ".txt")) }

        var stations: [Station] = []
        var stationIndex: [String: UInt16] = [:]
        try table("stops").forEach(["stop_id", "stop_name", "stop_lat", "stop_lon"]) { row in
            stationIndex[row[0]] = UInt16(stations.count)
            stations.append(Station(id: row[0], name: row[1],
                                    coordinate: Coordinate(latitude: Double(row[2]) ?? 0, longitude: Double(row[3]) ?? 0)))
        }

        var lines: [String] = []
        var lineIndex: [String: UInt16] = [:]
        try table("routes").forEach(["route_id", "route_long_name"]) { row in
            lineIndex[row[0]] = UInt16(lines.count)
            lines.append(row[1])
        }

        // Metro-North lists every running day here and has no calendar.txt.
        var services = Interned()
        var daysByService: [[Int]] = []
        try table("calendar_dates").forEach(["service_id", "date", "exception_type"]) { row in
            guard row[2] == "1", let day = Int(row[1]) else { return }
            let service = Int(services[row[0]])
            if service == daysByService.count { daysByService.append([]) }
            daysByService[service].append(day)
        }

        struct Call { var sequence: Int, station, arrival, departure, track, flags: UInt16 }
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
                sequence: Int(row[1]) ?? 0, station: station, arrival: try minutes(row[3]), departure: try minutes(row[4]),
                track: tracks[row[5]], flags: flags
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
            pathOfShape[shape] = UInt16(paths.count)
            paths.append(LinePath(points.sorted { $0.sequence < $1.sequence }.map(\.point)).simplified(tolerance: 5))
        }
        var pathOfTrip: [String: UInt16] = [:]
        try? table("trips").forEach(["trip_id", "shape_id"]) { row in pathOfTrip[row[0]] = pathOfShape[row[1]] }

        var headsigns = Interned(), numbers = Interned()
        var trains = Trains(), calls = Calls()
        var trainIndex: [String: Int] = [:]
        try table("trips").forEach(["trip_id", "service_id", "trip_short_name", "trip_headsign", "route_id", "peak_offpeak"]) { row in
            guard let stops = callsByTrip[row[0]], let line = lineIndex[row[4]] else { return }
            trainIndex[row[0]] = trains.count
            trains.service.append(services[row[1]])
            trains.number.append(numbers[row[2]])
            trains.headsign.append(headsigns[row[3]])
            trains.line.append(line)
            trains.isPeak.append(row[5] == "1" ? 1 : 0)
            trains.path.append(pathOfTrip[row[0]] ?? 0)
            for call in stops.sorted(by: { $0.sequence < $1.sequence }) {
                calls.station.append(call.station)
                calls.arrival.append(call.arrival)
                calls.departure.append(call.departure)
                calls.track.append(call.track)
                calls.flags.append(call.flags)
            }
            trains.firstCall.append(UInt32(calls.station.count))
        }

        var held: Set<UInt32> = []
        try table("transfers").forEach(["from_trip_id", "to_trip_id", "transfer_type"]) { row in
            guard row[2] == "1", let from = trainIndex[row[0]], let to = trainIndex[row[1]] else { return }
            held.insert(Self.connection(from, to))
        }

        try self.init(stations: stations, lines: lines, headsigns: headsigns.values, numbers: numbers.values,
                      tracks: tracks.values, paths: paths, daysByService: daysByService, trains: trains, calls: calls, heldConnections: held)
    }

    static func connection(_ from: Int, _ to: Int) -> UInt32 { UInt32(from) << 16 | UInt32(to) }
}

/// "25:14:00" is 1:14 the next morning.
private func minutes(_ time: String) throws -> UInt16 {
    let parts = time.split(separator: ":").compactMap { UInt16($0) }
    guard parts.count == 3 else { throw Schedule.GTFSError.badTime(time) }
    return parts[0] * 60 + parts[1]
}

private struct Interned {
    private(set) var values: [String] = []
    private var indices: [String: UInt16] = [:]

    subscript(value: String) -> UInt16 {
        mutating get {
            if let index = indices[value] { return index }
            let index = UInt16(values.count)
            indices[value] = index
            values.append(value)
            return index
        }
    }
}

/// A CSV file, split by bytes: `Character` splitting took most of a minute on stop_times.txt.
private struct Table {
    private let text: [UInt8]
    private let columns: [String]
    private let body: Int

    init(_ data: Data) throws {
        var bytes = [UInt8](data)
        if bytes.starts(with: [0xEF, 0xBB, 0xBF]) { bytes.removeFirst(3) }
        text = bytes
        var position = 0
        columns = Table.row(bytes, &position)
        body = position
    }

    func forEach(_ names: [String], _ visit: ([String]) throws -> Void) throws {
        let wanted = try names.map { name in
            guard let index = columns.firstIndex(of: name) else { throw Schedule.GTFSError.missingColumn(name) }
            return index
        }
        var position = body
        while position < text.count {
            let row = Table.row(text, &position)
            guard row.count == columns.count else { continue }
            try visit(wanted.map { row[$0] })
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
