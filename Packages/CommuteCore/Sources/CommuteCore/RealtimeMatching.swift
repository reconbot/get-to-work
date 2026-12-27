import Foundation

/// Only Metro-North's Realtime Feed can be read alone. A Train the LIRR cancels has no times, and
/// the subway says when each Train will call but not when it should have. So each Train is looked up in the Schedule.
extension Realtime {
    /// A subway Train or a bus that should have called this long ago isn't running: the subway's Feed keeps some for hours.
    private static let forgotten: TimeInterval = 300

    /// `system` isn't Metro-North.
    public init(feed data: Data, of system: System, in schedule: Schedule) throws {
        var entities: [Entity] = []
        let asOf = try Self.read(data) { entities.append($0) }
        let runs = Runs(of: system, on: Set(entities.map(\.day)), in: schedule)
        var calls: [Key: Call] = [:], positions: [String: Coordinate] = [:]

        for entity in entities {
            let stops = entity.stops.map { (stop: $0, station: schedule.index(of: system.stationID(ofStop: $0.station))) }
            guard let train = runs.train(for: entity, calling: Set(stops.compactMap(\.station))) else { continue }
            let number = schedule.numbers[Int(schedule.trains.number[train])], start = schedule.serviceStart(of: entity.day)
            if let position = entity.position { positions[number] = position }
            if !system.isRailroad, let next = stops.first.flatMap({ $0.stop.departure.time ?? $0.stop.arrival.time }),
               next < asOf.timeIntervalSince1970 - Self.forgotten { continue }

            var firstDelay: TimeInterval?, before: [Key] = []
            for call in schedule.calls(of: train) {
                let station = Int(schedule.patterns.station[call]), departure = start.addingTimeInterval(Double(schedule.departure(of: train, at: call)))
                let key = Key(train: number, station: schedule.stations[station].id, scheduled: departure)
                guard let stop = stops.first(where: { $0.station == station })?.stop, let time = stop.departure.time ?? stop.arrival.time else {
                    if entity.isCanceled { calls[key] = Call(isCanceled: true) } else if firstDelay == nil { before.append(key) }
                    continue
                }
                let arrival = start.addingTimeInterval(Double(schedule.arrival(of: train, at: call)))
                let delay = time - departure.timeIntervalSince1970, arrivalDelay = stop.arrival.time.map { $0 - arrival.timeIntervalSince1970 } ?? delay
                guard Self.isDelay(delay), Self.isDelay(arrivalDelay) else { continue }
                calls[key] = Call(arrivalDelay: arrivalDelay, departureDelay: delay,
                                  track: stop.track.isEmpty ? nil : stop.track, isCanceled: entity.isCanceled)
                firstDelay = firstDelay ?? delay
            }
            // The subway and the Bee-Line drop a call once the Train has made it.
            if !system.isRailroad, let firstDelay {
                for key in before { calls[key] = Call(arrivalDelay: firstDelay, departureDelay: firstDelay, hasDeparted: true) }
            }
        }
        self.init(asOf: asOf, calls: calls, positions: positions)
    }

    /// The Trains running on some days, by what the Feed calls them.
    private struct Runs {
        let schedule: Schedule, system: System
        private var trains: [String: [Int]] = [:]

        init(of system: System, on days: Set<Int>, in schedule: Schedule) {
            self.schedule = schedule
            self.system = system
            let running = days.map { schedule.services[$0] ?? [] }.reduce(into: Set<UInt16>()) { $0.formUnion($1) }
            for train in 0..<schedule.trains.count where running.contains(schedule.trains.service[train]) {
                let station = schedule.stations[Int(schedule.patterns.station[schedule.calls(of: train).lowerBound])]
                guard System(of: station.id) == system else { continue }
                trains[system.liveKey(schedule.numbers[Int(schedule.trains.number[train])]), default: []].append(train)
            }
        }

        func train(for entity: Entity, calling stations: Set<Int>) -> Int? {
            let running = schedule.services[entity.day] ?? []
            let number = system == .lirr ? entity.trip.split(separator: "_").dropFirst(2).first.map(String.init) ?? "" : entity.trip
            let candidates = (trains[system.liveKey(number)] ?? []).filter { running.contains(schedule.trains.service[$0]) }
            // The same path if there is one, then the most Stations in common.
            return candidates.map { train in
                let shared = schedule.calls(of: train).filter { stations.contains(Int(schedule.patterns.station[$0])) }.count
                return (train: train, isExact: schedule.numbers[Int(schedule.trains.number[train])] == number, shared: shared)
            }.filter { $0.shared > 0 || stations.isEmpty }.max { ($0.isExact ? 1 : 0, $0.shared, $1.train) < ($1.isExact ? 1 : 0, $1.shared, $0.train) }?.train
        }
    }
}

extension System {
    /// The Realtime Feed gives a subway platform, which is its Station and a direction: "631N".
    fileprivate func stationID(ofStop id: String) -> Station.ID {
        stationID(self == .subway && (id.hasSuffix("N") || id.hasSuffix("S")) ? String(id.dropLast()) : id)
    }

    /// A subway Train's ID ends in the path it takes, which the Feed leaves out for some and changes for
    /// others. When it sets out, its line and its direction come before: "102000_4..N06R" is "102000_4..N".
    ///
    /// A bus's ends in the timetable and the day it's for, and on a day that runs another's timetable the Feed can
    /// change those. What comes before is its line, way, path and time: "6_N_A1U_1700_Sun_Sat" is "6_N_A1U_1700".
    fileprivate func liveKey(_ number: String) -> String {
        if isBus { return number.split(separator: "_").prefix(4).joined(separator: "_") }
        guard self == .subway, let dots = number.range(of: "..") else { return number }
        return String(number[..<dots.upperBound]) + number[dots.upperBound...].prefix(1)
    }
}

extension Schedule {
    /// GTFS counts from noon minus 12 hours, which isn't midnight on the days the clocks change.
    func serviceStart(of day: Int) -> Date {
        let parts = DateComponents(year: day / 10_000, month: day / 100 % 100, day: day % 100, hour: 12)
        return Self.calendar.date(from: parts)!.addingTimeInterval(-43_200)
    }
}
