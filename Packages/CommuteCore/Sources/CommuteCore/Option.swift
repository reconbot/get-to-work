import Foundation

/// One way to make a Trip: a Train, or several with changes.
public struct Option: Sendable, Hashable, Codable, Identifiable {
    /// The Trains to take, in order. Never empty.
    public let legs: [Leg]

    public var id: String { legs.map { "\($0.train)@\(Int(bounded: $0.departure.timeIntervalSince1970))" }.joined(separator: "+") }
    public var departure: Date { legs[0].departure }
    public var arrival: Date { legs[legs.count - 1].arrival }
    /// The first leg on a railroad, or else the first of all. A missed subway or bus costs minutes, and a missed Train
    /// often half an hour.
    public var mainLeg: Int { legs.firstIndex { $0.system.isRailroad } ?? 0 }
    /// False when nothing will ever say how late any of it runs.
    public var hasRealtime: Bool { legs.contains { $0.system.hasRealtime } }
    public var duration: TimeInterval { arrival.timeIntervalSince(departure) }

    init(legs: [Leg]) { self.legs = legs }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        legs = try values.decode([Leg].self, forKey: .legs)
        guard !legs.isEmpty, legs.allSatisfy({ $0.calls.count > 1 && (0...86_400).contains($0.walk ?? 0) }) else {
            throw DecodingError.unsound(decoder.codingPath, "An Option with no Trains, or one that goes nowhere")
        }
    }

    public struct Leg: Sendable, Hashable, Codable {
        /// The Train's number, as printed in the Schedule.
        public let train: String
        public let headsign: String
        /// As riders say it: "Harlem", "4", or "6 bus", which isn't the subway's 6.
        public let line: String
        public let isPeak: Bool
        /// The planned track. The board at Grand Central can differ on the day.
        public let track: String?
        /// The Schedule allows it to leave up to 5 minutes before the time shown.
        public let mayLeaveEarly: Bool
        /// Every Station from boarding to getting off, both included.
        public let calls: [Call]
        /// How long it takes to walk here from the leg before, when that ends at another Station.
        public var walk: TimeInterval? = nil

        public var origin: Station { calls[0].station }
        public var destination: Station { calls[calls.count - 1].station }
        public var departure: Date { calls[0].departure }
        public var arrival: Date { calls[calls.count - 1].arrival }
        /// One of a bus company's, or one that runs in place of a Train.
        public var isBus: Bool { system.isBus || track == "BUS" }
        public var system: System { System(of: origin.id) }

        /// "4 train" or "6 bus", for the Trains riders know by their line. They have no numbers.
        public var lineName: String? {
            switch system {
            case .metroNorth, .lirr: nil
            case .subway: "\(line) train"
            case .beeLine, .cityBus: line
            }
        }

        /// What it is, for its tag: "Train", "4 train" or "40 bus". "Bus" is one that runs in place of a Train.
        public var kind: String { lineName ?? (isBus ? "Bus" : "Train") }

        /// "10:37 train", "4 train at 10:37" or "40 bus at 10:10".
        func mention(at time: String) -> String { lineName.map { "\($0) at \(time)" } ?? "\(time) \(noun)" }

        /// "train" or "bus", in a sentence.
        public var noun: String { isBus ? "bus" : "train" }

        /// "Train 823 to Wassaic", "4 train to Woodlawn" or "6 bus to Yonkers".
        public var name: String { "\(lineName ?? (isBus ? "Bus" : "Train \(train)")) to \(headsign)" }

        /// "5:33 to Wassaic", or "4 train at 5:33": a line's number beside a time reads as part of it.
        public func name(at time: String) -> String { lineName.map { "\($0) at \(time)" } ?? "\(time) to \(headsign)" }
    }

    public struct Call: Sendable, Hashable, Codable {
        public let station: Station
        public let arrival: Date
        public let departure: Date
    }
}

extension Schedule {
    /// Seconds needed to change Trains, unless the railroad holds one for the other.
    static let changeTime = 180
    /// The least it takes between two Systems, however near they are: those times are guesses, with stairs and crowds on the way.
    static let changeBetweenSystems: UInt16 = 300
    /// A longer wait than this isn't a connection.
    static let longestWait = 5_400

    /// Every Option for `trip` leaving within `window`, soonest first.
    public func options(for trip: Trip, leaving window: ClosedRange<Date>) -> [Option] {
        if trip.needsConnections { return connections(for: trip, leaving: window) }
        guard let origin = index(of: trip.origin), let destination = index(of: trip.destination), origin != destination else { return [] }
        let ends = ends(from: UInt16(origin), to: UInt16(destination))
        let options = serviceDays(in: window).flatMap { day, start in
            rides(from: UInt16(origin), to: UInt16(destination), ends: ends, on: day, start: start, window: window)
        }
        return options.sorted { ($0.departure, $0.arrival) < ($1.departure, $1.arrival) }
    }

    /// Those with Trains in `window`, and when each starts.
    func serviceDays(in window: ClosedRange<Date>) -> [(day: Int, start: Date)] {
        let calendar = Self.calendar
        // Trains after midnight belong to the day before.
        var noon = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: window.lowerBound.addingTimeInterval(-86_400))!
        var days: [(day: Int, start: Date)] = []
        // GTFS counts from noon minus 12 hours, which isn't midnight on the days the clocks change.
        while noon.addingTimeInterval(-43_200) <= window.upperBound {
            days.append((Self.day(of: noon), noon.addingTimeInterval(-43_200)))
            noon = calendar.date(byAdding: .day, value: 1, to: noon)!
        }
        return days
    }

    /// One Train between two of its calls. Times are seconds from the start of the service day.
    struct Ride {
        var train, board, alight, departure, arrival: Int
    }

    func ride(_ train: Int, from board: Int, to alight: Int) -> Ride {
        Ride(train: train, board: board, alight: alight, departure: departure(of: train, at: board), arrival: arrival(of: train, at: alight))
    }

    /// Where a Pattern can be boarded at one Station, and left at another.
    private func ends(from origin: UInt16, to destination: UInt16) -> [(board: Int?, alight: Int?)] {
        (0..<patterns.count).map { pattern in
            let range = patterns.calls(of: pattern)
            return (range.first { patterns.station[$0] == origin && patterns.flags[$0] & Flag.noBoarding == 0 },
                    range.first { patterns.station[$0] == destination && patterns.flags[$0] & Flag.noAlighting == 0 })
        }
    }

    private func rides(from origin: UInt16, to destination: UInt16, ends: [(board: Int?, alight: Int?)], on day: Int,
                       start: Date, window: ClosedRange<Date>) -> [Option] {
        guard let running = services[day] else { return [] }

        var direct: [Ride] = []
        var boarding: [Ride] = []  // Trains from the origin that don't reach the destination
        var onward: [UInt16: [Ride]] = [:]  // Trains to the destination, by where they can be boarded
        for train in 0..<trains.count where running.contains(trains.service[train]) {
            let range = calls(of: train), (board, alight) = ends[Int(trains.pattern[train])]
            if let board, let alight, board < alight {
                direct.append(ride(train, from: board, to: alight))
                continue
            }
            if let board {
                boarding.append(ride(train, from: board, to: range.upperBound - 1))
            }
            if let alight {
                for call in range.lowerBound..<alight where patterns.flags[call] & Flag.noBoarding == 0 {
                    onward[patterns.station[call], default: []].append(ride(train, from: call, to: alight))
                }
            }
        }

        var changes: [[Ride]] = []
        for first in boarding {
            var best: (first: Ride, second: Ride)?
            for change in (first.board + 1)..<(first.alight + 1) where patterns.flags[change] & Flag.noAlighting == 0 {
                let first = ride(first.train, from: first.board, to: change)
                let isProgress = isNearer(from: origin, via: patterns.station[change], to: destination)
                for second in onward[patterns.station[change]] ?? [] {
                    // On one line, going the wrong way to catch an express back is never what you meant.
                    guard isProgress || trains.line[first.train] != trains.line[second.train] else { continue }
                    let held = heldConnections.contains(Self.connection(first.train, second.train))
                    let wait = second.departure - first.arrival
                    guard ((held ? 0 : Self.changeTime)...Self.longestWait).contains(wait) else { continue }
                    let candidate = (first: first, second: second)
                    guard let current = best else { best = candidate; continue }
                    let (new, old) = (second.arrival, current.second.arrival)
                    // The same arrival either way: change where there's longest to do it.
                    if new < old || new == old && wait > current.second.departure - current.first.arrival { best = candidate }
                }
            }
            if let best { changes.append([best.first, best.second]) }
        }

        // A change is only worth listing when nothing leaves as late and arrives as early. Judged
        // over the whole day, so a better Train just past the window still counts.
        let all = direct.map { [$0] } + changes
        let times = all.map { ($0[0].departure, $0[$0.count - 1].arrival) }
        let worthwhile = all.indices.filter { index in
            guard all[index].count > 1 else { return true }
            let mine = times[index]
            return !times.indices.contains { other in
                let theirs = times[other]
                guard other != index, theirs.0 >= mine.0, theirs.1 <= mine.1 else { return false }
                return theirs != mine || other < index
            }
        }
        return worthwhile.filter { window.contains(start.addingTimeInterval(Double(all[$0][0].departure))) }
            .map { index in Option(legs: all[index].map { leg($0, start: start) }) }
    }

    /// Whether `via` is nearer to `destination` than `origin` is.
    func isNearer(from origin: UInt16, via: UInt16, to destination: UInt16) -> Bool {
        let end = stations[Int(destination)].coordinate
        return stations[Int(via)].coordinate.metres(to: end) < stations[Int(origin)].coordinate.metres(to: end)
    }

    func leg(_ ride: Ride, start: Date) -> Option.Leg {
        let time = { (seconds: Int) in start.addingTimeInterval(Double(seconds)) }
        let track = tracks[Int(patterns.track[ride.board])]
        return Option.Leg(
            train: number(of: ride.train),
            headsign: headsigns[Int(trains.headsign[ride.train])],
            line: lines[Int(trains.line[ride.train])],
            isPeak: trains.isPeak[ride.train] == 1,
            track: track.isEmpty ? nil : track,
            mayLeaveEarly: patterns.flags[ride.board] & Flag.mayLeaveEarly != 0,
            calls: (ride.board...ride.alight).map {
                Option.Call(station: stations[Int(patterns.station[$0])], arrival: time(arrival(of: ride.train, at: $0)),
                            departure: time(departure(of: ride.train, at: $0)))
            }
        )
    }
}
