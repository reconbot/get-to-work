import Foundation

/// A railroad, the subway or a bus company, with its own Schedule and Realtime Feed.
public enum System: String, Sendable, CaseIterable {
    case metroNorth = "metro-north", lirr, subway, beeLine = "bee-line", cityBus = "city-bus"

    public var isBus: Bool { self == .beeLine || self == .cityBus }

    /// The city's buses have a Realtime Feed, but the MTA wants a key for it: https://bustime.mta.info/wiki/Developers/Index
    public var hasRealtime: Bool { self != .cityBus }

    /// Its Trains have times worth knowing days ahead, and one change is enough on it.
    public var isRailroad: Bool { self == .metroNorth || self == .lirr }

    /// The MTA numbers each System's Stations on its own: "1" is Grand Central to Metro-North and
    /// Albertson to the LIRR. Metro-North's stay bare, because phones have saved them that way.
    func stationID(_ id: String) -> Station.ID { self == .metroNorth ? id : "\(rawValue):\(id)" }

    public init(of station: Station.ID) {
        self = station.firstIndex(of: ":").flatMap { System(rawValue: String(station[..<$0])) } ?? .metroNorth
    }

    /// The GTFS columns its Schedule does without.
    var absentColumns: Set<String> {
        switch self {
        case .metroNorth: ["parent_station", "route_short_name"]
        case .lirr: ["parent_station", "route_short_name", "track", "note_id"]
        case .subway: ["track", "pickup_type", "drop_off_type", "note_id", "trip_short_name", "peak_offpeak", "from_trip_id", "to_trip_id"]
        case .beeLine: ["track", "note_id", "trip_short_name", "peak_offpeak"]
        case .cityBus: ["parent_station", "track", "note_id", "trip_short_name", "peak_offpeak"]
        }
    }
}

extension System {
    /// As riders say it.
    public var name: String {
        switch self {
        case .metroNorth: "Metro-North"
        case .lirr: "LIRR"
        case .subway: "Subway"
        case .beeLine: "Bee-Line"
        case .cityBus: "MTA bus"
        }
    }
}

extension Schedule {
    /// The lines that call at each Station, by the names on their signs. Several subway Stations share a name.
    public func linesByStation() -> [Station.ID: [String]] {
        var found: [Station.ID: Set<String>] = [:], seen: Set<UInt32> = []
        for train in 0..<trains.count where seen.insert(UInt32(trains.pattern[train]) << 16 | UInt32(trains.line[train])).inserted {
            for call in calls(of: train) { found[stations[Int(patterns.station[call])].id, default: []].insert(lines[Int(trains.line[train])]) }
        }
        return found.mapValues { $0.sorted() }
    }

    /// One Schedule over several Systems, for the days all the railroads and the subway cover. Buses don't shorten it:
    /// theirs can end weeks sooner, and `lastDay` says when.
    public init(merging schedules: [Schedule]) throws {
        let rail = schedules.filter { !$0.isBus }, limiting = rail.isEmpty ? schedules : rail
        guard let first = limiting.map(\.days.lowerBound).max(), let last = limiting.map(\.days.upperBound).min(), first <= last
        else { throw PackError.malformed }
        var stations: [Station] = [], lines: [String] = [], headsigns: [String] = [], numbers: [String] = [], tracks: [String] = []
        var paths = [LinePath([])], daysByService: [[Int]] = [], trains = Trains(), patterns = Patterns()
        var held: Set<UInt64> = [], changes: [Change] = [], aliases: [Station.ID: Station.ID] = [:]

        for schedule in schedules {
            guard let whole = schedule.trimmed(to: first...last, keepingPaths: true, where: { _ in true }) else {
                if schedule.isBus { continue }
                throw PackError.malformed
            }
            func moved(_ column: [UInt16], by offset: Int) throws -> [UInt16] { try column.map { try Self.index(Int($0) + offset) } }
            let train = trains.count, call = UInt32(patterns.station.count)

            held.formUnion(whole.heldConnections.map { Self.connection(Int($0 >> 32) + train, Int($0 & 0xFFFF_FFFF) + train) })
            trains.service += try moved(whole.trains.service, by: daysByService.count)
            trains.number += try moved(whole.trains.number, by: numbers.count)
            trains.headsign += try moved(whole.trains.headsign, by: headsigns.count)
            trains.line += try moved(whole.trains.line, by: lines.count)
            trains.isPeak += whole.trains.isPeak
            trains.path += try whole.trains.path.map { $0 == 0 ? 0 : try Self.index(Int($0) + paths.count - 1) }
            trains.pattern += try moved(whole.trains.pattern, by: patterns.count)
            trains.start += whole.trains.start

            patterns.station += try moved(whole.patterns.station, by: stations.count)
            patterns.arrival += whole.patterns.arrival
            patterns.departure += whole.patterns.departure
            patterns.track += try moved(whole.patterns.track, by: tracks.count)
            patterns.flags += whole.patterns.flags
            patterns.firstCall += whole.patterns.firstCall.dropFirst().map { $0 + call }

            for (index, station) in whole.stations.enumerated() {
                for (other, old) in stations.enumerated() {
                    guard let seconds = Self.walk(between: station, and: old) else { continue }
                    let (new, old) = (try Self.index(stations.count + index), try Self.index(other))
                    changes += [Change(from: new, to: old, seconds: seconds), Change(from: old, to: new, seconds: seconds)]
                }
            }
            changes += try whole.changes.map {
                Change(from: try Self.index(Int($0.from) + stations.count), to: try Self.index(Int($0.to) + stations.count), seconds: $0.seconds)
            }
            stations += whole.stations
            aliases.merge(whole.aliases) { $1 }
            lines += whole.lines
            headsigns += whole.headsigns
            numbers += whole.numbers
            tracks += whole.tracks
            paths += whole.paths.dropFirst()
            daysByService += whole.daysByService
        }
        try self.init(stations: stations, lines: lines, headsigns: headsigns, numbers: numbers, tracks: tracks, paths: paths,
                      daysByService: daysByService, trains: trains, patterns: patterns, heldConnections: held, changes: changes,
                      aliases: aliases)
        asOf = schedules.compactMap(\.asOf).min()
    }

    private var isBus: Bool { stations.first?.system.isBus == true }

    /// Between two Systems' Stations, for which the MTA gives no times. It's a guess: some way up or down,
    /// then round corners. The 4 at Grand Central comes to under 5 minutes from Metro-North, which counts as 5, and the LIRR to over 8.
    static func walk(between a: Station, and b: Station) -> UInt16? {
        let metres = a.coordinate.metres(to: b.coordinate)
        return metres < 450 && !Water.isBetween(a.coordinate, b.coordinate) ? UInt16(120 + metres * 1.1) : nil
    }
}
