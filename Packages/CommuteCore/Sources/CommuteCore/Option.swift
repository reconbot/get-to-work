import Foundation

/// One way to make a Trip: a Train, or two with a change.
public struct Option: Sendable, Hashable, Codable, Identifiable {
    /// The Trains to take, in order. Never empty.
    public let legs: [Leg]

    public var id: String { legs.map { "\($0.train)@\(Int($0.departure.timeIntervalSince1970))" }.joined(separator: "+") }
    public var departure: Date { legs[0].departure }
    public var arrival: Date { legs[legs.count - 1].arrival }
    public var duration: TimeInterval { arrival.timeIntervalSince(departure) }

    public struct Leg: Sendable, Hashable, Codable {
        /// The Train's number, as printed in the timetable.
        public let train: String
        public let headsign: String
        public let line: String
        public let isPeak: Bool
        /// The planned track. The board at Grand Central can differ on the day.
        public let track: String?
        /// The timetable allows it to leave up to 5 minutes before the time shown.
        public let mayLeaveEarly: Bool
        /// Every Station from boarding to getting off, both included.
        public let calls: [Call]

        public var origin: Station { calls[0].station }
        public var destination: Station { calls[calls.count - 1].station }
        public var departure: Date { calls[0].departure }
        public var arrival: Date { calls[calls.count - 1].arrival }
        public var isBus: Bool { track == "BUS" }
    }

    public struct Call: Sendable, Hashable, Codable {
        public let station: Station
        public let arrival: Date
        public let departure: Date
    }
}

extension Schedule {
    /// Minutes needed to change Trains, unless the railroad holds one for the other.
    static let changeMinutes: UInt16 = 3
    /// A longer wait than this isn't a connection.
    static let longestWait: UInt16 = 90

    /// Every Option for `trip` leaving within `window`, soonest first.
    public func options(for trip: Trip, leaving window: ClosedRange<Date>) -> [Option] {
        guard let origin = index(of: trip.origin), let destination = index(of: trip.destination), origin != destination else { return [] }
        let calendar = Self.calendar
        // Trains after midnight belong to the day before.
        var noon = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: window.lowerBound.addingTimeInterval(-86_400))!
        var options: [Option] = []
        while noon.addingTimeInterval(-43_200) <= window.upperBound {
            // GTFS counts from noon minus 12 hours, which isn't midnight on the days the clocks change.
            let start = noon.addingTimeInterval(-43_200)
            options += rides(from: UInt16(origin), to: UInt16(destination), on: Self.day(of: noon), start: start, window: window)
            noon = calendar.date(byAdding: .day, value: 1, to: noon)!
        }
        return options.sorted { ($0.departure, $0.arrival) < ($1.departure, $1.arrival) }
    }

    /// One Train between two of its calls.
    private struct Ride {
        var train, board, alight: Int
    }

    private func rides(from origin: UInt16, to destination: UInt16, on day: Int, start: Date, window: ClosedRange<Date>) -> [Option] {
        guard let running = services[day] else { return [] }
        let leaves = { (call: Int) in start.addingTimeInterval(Double(calls.departure[call]) * 60) }

        var direct: [Ride] = []
        var boarding: [Ride] = []  // Trains from the origin that don't reach the destination
        var onward: [UInt16: [Ride]] = [:]  // Trains to the destination, by where they can be boarded
        for train in 0..<trains.count where running.contains(trains.service[train]) {
            let range = trains.calls(of: train)
            let board = range.first { calls.station[$0] == origin && calls.flags[$0] & Flag.noBoarding == 0 }
            let alight = range.first { calls.station[$0] == destination && calls.flags[$0] & Flag.noAlighting == 0 }
            if let board, let alight, board < alight {
                direct.append(Ride(train: train, board: board, alight: alight))
                continue
            }
            if let board {
                boarding.append(Ride(train: train, board: board, alight: range.upperBound - 1))
            }
            if let alight {
                for call in range.lowerBound..<alight where calls.flags[call] & Flag.noBoarding == 0 {
                    onward[calls.station[call], default: []].append(Ride(train: train, board: call, alight: alight))
                }
            }
        }

        var changes: [[Ride]] = []
        for first in boarding {
            var best: (first: Ride, second: Ride)?
            for change in (first.board + 1)..<(first.alight + 1) where calls.flags[change] & Flag.noAlighting == 0 {
                let arrival = calls.arrival[change]
                let isProgress = isNearer(from: origin, via: calls.station[change], to: destination)
                for second in onward[calls.station[change]] ?? [] {
                    // On one line, going the wrong way to catch an express back is never what you meant.
                    guard isProgress || trains.line[first.train] != trains.line[second.train] else { continue }
                    let departure = calls.departure[second.board]
                    let held = heldConnections.contains(Self.connection(first.train, second.train))
                    let earliest = arrival + (held ? 0 : Self.changeMinutes)
                    guard (earliest...(arrival + Self.longestWait)).contains(departure) else { continue }
                    let candidate = (first: Ride(train: first.train, board: first.board, alight: change), second: second)
                    guard let current = best else { best = candidate; continue }
                    let (new, old) = (calls.arrival[second.alight], calls.arrival[current.second.alight])
                    // The same arrival either way: change where there's longest to do it.
                    let slack = departure - arrival
                    let currentSlack = calls.departure[current.second.board] - calls.arrival[current.first.alight]
                    if new < old || new == old && slack > currentSlack { best = candidate }
                }
            }
            if let best { changes.append([best.first, best.second]) }
        }

        // A change is only worth listing when nothing leaves as late and arrives as early. Judged
        // over the whole day, so a better Train just past the window still counts.
        let all = direct.map { [$0] } + changes
        let times = all.map { (calls.departure[$0[0].board], calls.arrival[$0[$0.count - 1].alight]) }
        let worthwhile = all.indices.filter { index in
            guard all[index].count > 1 else { return true }
            let mine = times[index]
            return !times.indices.contains { other in
                let theirs = times[other]
                guard other != index, theirs.0 >= mine.0, theirs.1 <= mine.1 else { return false }
                return theirs != mine || other < index
            }
        }
        return worthwhile.filter { window.contains(leaves(all[$0][0].board)) }
            .map { index in Option(legs: all[index].map { leg($0, start: start) }) }
    }

    /// Whether `via` is nearer to `destination` than `origin` is.
    private func isNearer(from origin: UInt16, via: UInt16, to destination: UInt16) -> Bool {
        let end = stations[Int(destination)].coordinate
        return stations[Int(via)].coordinate.metres(to: end) < stations[Int(origin)].coordinate.metres(to: end)
    }

    private func leg(_ ride: Ride, start: Date) -> Option.Leg {
        let time = { (minutes: UInt16) in start.addingTimeInterval(Double(minutes) * 60) }
        let track = tracks[Int(calls.track[ride.board])]
        return Option.Leg(
            train: numbers[Int(trains.number[ride.train])],
            headsign: headsigns[Int(trains.headsign[ride.train])],
            line: lines[Int(trains.line[ride.train])],
            isPeak: trains.isPeak[ride.train] == 1,
            track: track.isEmpty ? nil : track,
            mayLeaveEarly: calls.flags[ride.board] & Flag.mayLeaveEarly != 0,
            calls: (ride.board...ride.alight).map {
                Option.Call(station: stations[Int(calls.station[$0])], arrival: time(calls.arrival[$0]), departure: time(calls.departure[$0]))
            }
        )
    }
}
