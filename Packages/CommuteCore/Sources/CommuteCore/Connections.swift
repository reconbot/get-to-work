import Foundation

/// Finds Options with several changes and across Systems. This is range RAPTOR, from "Round-Based
/// Public Transit Routing": https://www.microsoft.com/en-us/research/publication/round-based-public-transit-routing/
/// Each round adds a leg. Going from the last departure to the first keeps what the later ones
/// found, so an Option turns up only if it gets in sooner than every one that leaves after it.
extension Schedule {
    /// More than three changes is never the way to work.
    private static let mostLegs = 4
    /// An extra change has to save this many seconds.
    fileprivate static let worthAChange = 180
    /// A departure this long after the window may still make one inside it pointless.
    private static let beyond = 1_800

    func connections(for trip: Trip, leaving window: ClosedRange<Date>) -> [Option] {
        guard trip.origin != trip.destination else { return [] }
        let reaches = reach(of: trip, places: Places(), isStartPicked: true, isEndPicked: true)
        return connections(from: reaches.starts, to: reaches.ends, leaving: window, along: trip)
    }

    /// `station` first, then those you could change to from it. The 4 and the bus outside are as good a way out of
    /// Grand Central as Metro-North, and without them you'd be sent to 125 St and back.
    func reachOnFoot(from station: Station.ID) -> [Reach] {
        guard let index = index(of: station) else { return [Reach(station: station)] }
        return [Reach(station: station)] + changes.filter { Int($0.from) == index && $0.to != $0.from }.map { Reach(station: stations[Int($0.to)].id, walk: TimeInterval($0.seconds)) }
    }

    /// A Station you could walk to or from, and how long that takes.
    public struct Reach: Sendable, Hashable {
        public let station: Station.ID
        public let walk: TimeInterval

        public init(station: Station.ID, walk: TimeInterval = 0) {
            (self.station, self.walk) = (station, walk)
        }
    }

    /// Door to door over every pair of Stations at once: an Option is left out when another leaves the door no
    /// earlier and gets you there no later. `window` is for when you set out.
    public func connections(from starts: [Reach], to ends: [Reach], leaving window: ClosedRange<Date>, along trip: Trip? = nil) -> [Option] {
        func indexed(_ reaches: [Reach]) -> [(station: Int, walk: Int)] { reaches.compactMap { reach in index(of: reach.station).map { ($0, Int(bounded: reach.walk)) } } }
        let from = indexed(starts), to = indexed(ends)
        let own = trip ?? (starts.count == 1 && ends.count == 1 ? Trip(from: starts[0].station, to: ends[0].station) : nil)
        let ownEnds = own.flatMap { own in index(of: own.origin).flatMap { from in index(of: own.destination).map { (from, $0) } } }
        guard !from.isEmpty, !to.isEmpty else { return [] }
        var search = ConnectionSearch(self, from: from, to: to, legs: Self.mostLegs, around: window)
        let first = Int(bounded: window.lowerBound.timeIntervalSince1970.rounded(.up)), last = Int(bounded: window.upperBound.timeIntervalSince1970)
        let found = search.run(leaving: first...(last + Self.beyond))
        let worthwhile = found.indices.filter { index in
            let mine = found[index]
            guard mine.departure <= last else { return false }
            // A Train that goes all the way is always worth knowing about, when there's one pair of Stations to know about.
            if mine.legs.count == 1, let ownEnds, Int(patterns.station[mine.legs[0].ride.board]) == ownEnds.0, Int(patterns.station[mine.legs[0].ride.alight]) == ownEnds.1 { return true }
            return !found.indices.contains { other in
                let its = found[other]
                guard other != index, its.departure >= mine.departure else { return false }
                let changesSaved = mine.legs.count - its.legs.count
                // Counted alike both ways, or two answers for one departure would each rule out the other.
                let limit = mine.arrival + changesSaved * Self.worthAChange
                if changesSaved != 0 { return changesSaved > 0 ? its.arrival <= limit : its.arrival < limit }
                return its.arrival < mine.arrival || its.arrival == mine.arrival && (its.departure > mine.departure || other < index)
            }
        }
        return worthwhile.map { index in
            var legs = found[index].legs.map { leg($0.ride, start: Date(timeIntervalSince1970: Double($0.dayStart))) }
            for next in legs.indices.dropFirst() { legs[next].walk = walk(from: legs[next - 1].destination, to: legs[next].origin) }
            return Option(legs: legs)
        }.sorted { ($0.departure, $0.arrival) < ($1.departure, $1.arrival) }
    }

    private func walk(from: Station, to: Station) -> TimeInterval? {
        guard from.id != to.id, let from = index(of: from.id), let to = index(of: to.id) else { return nil }
        return changes.first { $0.from == from && $0.to == to }.map { TimeInterval($0.seconds) }
    }
}

/// Times are seconds since 1970, so that a Train from the day before can meet one of today's.
private struct ConnectionSearch {
    struct Leg { var ride: Schedule.Ride, dayStart: Int }
    struct Found { var departure, arrival: Int, legs: [Leg] }

    /// A Train on one service day.
    private struct Run { var start, train, dayStart: Int }
    /// How a Station was reached by Train, and in which round.
    private struct Arrival { var time = Int.max, run = Run(start: 0, train: -1, dayStart: 0), board = 0, alight = 0, round = 0 }
    /// From when a Train can be boarded at a Station, having arrived at `via`.
    private struct Ready { var time = Int.max, via = 0 }

    private let schedule: Schedule
    /// With the Walk to or from each, in seconds.
    private let origins, destinations: [(station: Int, walk: Int)]
    private let legs: Int
    /// The Walk from each Station to where you're going, or `.max` where there's none.
    private var lastWalk: [Int]
    /// By round, when you'd be there and the Station you'd walk from.
    private var there: [(time: Int, station: Int)]
    /// The Runs of each Pattern, soonest first. They all take as long, so none overtakes another.
    private var runs: [[Run]]
    /// Every call at each Station, but for Patterns that aren't running.
    private var callsAt: [[(pattern: Int, call: Int)]]
    private var changesFrom: [[Schedule.Change]]
    private var changeTime: [Int]
    /// The least it can take from each Station to the destination, however the Trains run. It rules out
    /// most of the city early on.
    private var least: [Int]
    /// By Pattern, the first call that has got sooner in this round, and which have one.
    private var firstCall: [Int]
    private var waiting: [Int] = []
    private var isMarked: [Bool]

    /// By round, the least it takes to get there with that many legs or fewer.
    private var arrivals: [[Arrival]]
    private var ready: [[Ready]]

    init(_ schedule: Schedule, from origins: [(station: Int, walk: Int)], to destinations: [(station: Int, walk: Int)], legs: Int, around window: ClosedRange<Date>) {
        self.schedule = schedule
        self.origins = origins
        self.destinations = destinations
        self.legs = legs
        let calendar = Schedule.calendar, stations = schedule.stations.count

        var runs = [[Run]](repeating: [], count: schedule.patterns.count)
        // Most of a day's buses are over before you set out, or leave long after the last wait and ride could end.
        let soonest = Int(bounded: window.lowerBound.timeIntervalSince1970), latest = Int(bounded: window.upperBound.timeIntervalSince1970) + 12 * 3_600
        let lengths = (0..<schedule.patterns.count).map { Int(schedule.patterns.arrival[schedule.patterns.calls(of: $0).upperBound - 1]) }
        // Trains after midnight belong to the day before.
        var noon = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: window.lowerBound.addingTimeInterval(-86_400))!
        while noon.addingTimeInterval(-43_200) <= window.upperBound {
            // GTFS counts from noon minus 12 hours, which isn't midnight on the days the clocks change.
            let dayStart = Int(noon.timeIntervalSince1970) - 43_200
            if let running = schedule.services[Schedule.day(of: noon)] {
                for train in 0..<schedule.trains.count where running.contains(schedule.trains.service[train]) {
                    let pattern = Int(schedule.trains.pattern[train]), start = dayStart + Int(schedule.trains.start[train])
                    if start <= latest, start + lengths[pattern] >= soonest { runs[pattern].append(Run(start: start, train: train, dayStart: dayStart)) }
                }
            }
            noon = calendar.date(byAdding: .day, value: 1, to: noon)!
        }
        for pattern in runs.indices { runs[pattern].sort { $0.start < $1.start } }
        self.runs = runs

        callsAt = [[(pattern: Int, call: Int)]](repeating: [], count: stations)
        for pattern in runs.indices where !runs[pattern].isEmpty {
            for call in schedule.patterns.calls(of: pattern) { callsAt[Int(schedule.patterns.station[call])].append((pattern, call)) }
        }

        changesFrom = [[Schedule.Change]](repeating: [], count: stations)
        changeTime = [Int](repeating: Schedule.changeTime, count: stations)
        for change in schedule.changes {
            if change.from == change.to { changeTime[Int(change.from)] = Int(change.seconds) } else { changesFrom[Int(change.from)].append(change) }
        }
        lastWalk = [Int](repeating: .max, count: stations)
        for end in destinations { lastWalk[end.station] = min(lastWalk[end.station], end.walk) }
        there = [(time: Int, station: Int)](repeating: (.max, 0), count: legs + 1)
        least = Self.leastTimes(to: destinations, schedule: schedule, isRunning: runs.map { !$0.isEmpty })
        firstCall = [Int](repeating: .max, count: runs.count)
        isMarked = [Bool](repeating: false, count: stations)
        arrivals = [[Arrival]](repeating: [Arrival](repeating: Arrival(), count: stations), count: legs + 1)
        ready = [[Ready]](repeating: [Ready](repeating: Ready(), count: stations), count: legs + 1)
    }

    private static func leastTimes(to destinations: [(station: Int, walk: Int)], schedule: Schedule, isRunning: [Bool]) -> [Int] {
        var into = [[Int: Int]](repeating: [:], count: schedule.stations.count)
        for pattern in isRunning.indices where isRunning[pattern] {
            for call in schedule.patterns.calls(of: pattern).dropFirst() {
                let from = Int(schedule.patterns.station[call - 1]), to = Int(schedule.patterns.station[call])
                // A Train that arrives before it left could go round for ever, sooner each time.
                let time = max(0, Int(schedule.patterns.arrival[call]) - Int(schedule.patterns.departure[call - 1]))
                if time < into[to][from] ?? .max { into[to][from] = time }
            }
        }
        for change in schedule.changes where change.from != change.to {
            into[Int(change.to)][Int(change.from)] = min(into[Int(change.to)][Int(change.from)] ?? .max, Int(change.seconds))
        }
        var least = [Int](repeating: .max, count: into.count), open = destinations.map(\.station)
        for end in destinations { least[end.station] = min(least[end.station], end.walk) }
        while !open.isEmpty {
            var next: Set<Int> = []
            for station in open {
                for (from, time) in into[station] where least[station] + time < least[from] {
                    least[from] = least[station] + time
                    next.insert(from)
                }
            }
            open = Array(next)
        }
        return least
    }

    /// Whether being at `station` by `time` can still beat what's known.
    private func isUseful(_ station: Int, at time: Int, round: Int) -> Bool {
        guard least[station] < .max else { return false }
        let best = there[legs].time, arrival = time + least[station]
        // With fewer changes it may get there later, but no later than `connections` would keep. One Train all the way always counts.
        return arrival < there[round].time && (round == 1 || best == .max || arrival <= best + (legs - round) * Schedule.worthAChange)
    }

    mutating func run(leaving window: ClosedRange<Int>) -> [Found] {
        // One for each minute with a departure in it: the buses outside Grand Central leave at almost every second.
        var departures: Set<Int> = []
        for origin in origins {
            for (pattern, call) in callsAt[origin.station] where schedule.patterns.flags[call] & Schedule.Flag.noBoarding == 0 {
                let offset = Int(schedule.patterns.departure[call]) - origin.walk
                for run in runs[pattern] where window.contains(run.start + offset) { departures.insert(max(window.lowerBound, (run.start + offset) / 60 * 60)) }
            }
        }
        var found: [Found] = []
        for departure in departures.sorted(by: >) {
            let before = there.map(\.time)
            search(from: departure)
            for round in 1...legs where there[round].time < before[round] && arrivals[round][there[round].station].round == round {
                if let (legs, walk) = path(round), let first = legs.first {
                    found.append(Found(departure: first.dayStart + first.ride.departure - walk, arrival: there[round].time, legs: legs))
                }
            }
        }
        return found
    }

    private mutating func search(from departure: Int) {
        for origin in origins { ready[0][origin.station] = Ready(time: departure + origin.walk, via: origin.station) }
        var marked = origins.map(\.station)
        for round in 1...legs {
            // Each Pattern once, from the first call that has got sooner.
            for station in marked where isUseful(station, at: ready[round - 1][station].time, round: round) {
                for (pattern, call) in callsAt[station] {
                    if firstCall[pattern] == .max { waiting.append(pattern) }
                    if call < firstCall[pattern] { firstCall[pattern] = call }
                }
            }
            var reached: [Int] = []
            for pattern in waiting {
                ride(pattern, from: firstCall[pattern], round: round, reached: &reached)
                firstCall[pattern] = .max
            }
            waiting.removeAll(keepingCapacity: true)
            for station in reached { isMarked[station] = false }

            marked = []
            if round < legs {
                for station in reached {
                    let time = arrivals[round][station].time
                    getReady(at: station, from: time + changeTime[station], via: station, round: round, marked: &marked)
                    for change in changesFrom[station] {
                        getReady(at: Int(change.to), from: time + Int(change.seconds), via: station, round: round, marked: &marked)
                    }
                }
            }
            for station in marked { isMarked[station] = false }
            if marked.isEmpty { return }
        }
    }

    private mutating func getReady(at station: Int, from time: Int, via: Int, round: Int, marked: inout [Int]) {
        guard time < ready[round][station].time else { return }
        for later in round...legs where time < ready[later][station].time { ready[later][station] = Ready(time: time, via: via) }
        mark(station, in: &marked)
    }

    private mutating func mark(_ station: Int, in list: inout [Int]) {
        if !isMarked[station] { list.append(station) }
        isMarked[station] = true
    }

    private mutating func ride(_ pattern: Int, from first: Int, round: Int, reached: inout [Int]) {
        var current: Int?, board = 0
        for call in first..<schedule.patterns.calls(of: pattern).upperBound {
            let station = Int(schedule.patterns.station[call]), flags = schedule.patterns.flags[call]
            if let current, flags & Schedule.Flag.noAlighting == 0 {
                let run = runs[pattern][current], time = run.start + Int(schedule.patterns.arrival[call])
                if time < arrivals[round][station].time, isUseful(station, at: time, round: round) {
                    let arrival = Arrival(time: time, run: run, board: board, alight: call, round: round)
                    for later in round...legs where time < arrivals[later][station].time { arrivals[later][station] = arrival }
                    mark(station, in: &reached)
                    if lastWalk[station] < .max {
                        for later in round...legs where time + lastWalk[station] < there[later].time { there[later] = (time + lastWalk[station], station) }
                    }
                }
            }
            let ready = ready[round - 1][station].time
            guard ready < .max, flags & Schedule.Flag.noBoarding == 0, isUseful(station, at: ready, round: round) else { continue }
            if let run = firstRun(of: pattern, at: call, station: station, round: round), current.map({ run < $0 }) ?? true {
                (current, board) = (run, call)
            }
        }
    }

    /// The first Run you can board at `call`.
    private func firstRun(of pattern: Int, at call: Int, station: Int, round: Int) -> Int? {
        let runs = runs[pattern], offset = Int(schedule.patterns.departure[call]), ready = ready[round - 1][station]
        func index(from time: Int) -> Int {
            var low = 0, high = runs.count
            while low < high {
                let middle = (low + high) / 2
                if runs[middle].start + offset < time { low = middle + 1 } else { high = middle }
            }
            return low
        }
        var run = index(from: ready.time)
        if round > 1 {
            let last = arrivals[round - 1][ready.via], line = schedule.trains.line[last.run.train]
            // The railroad holds some Trains for others.
            if ready.via == station, let held = (index(from: last.time)..<max(run, index(from: last.time))).first(where: {
                schedule.heldConnections.contains(Schedule.connection(last.run.train, runs[$0].train))
            }) { run = held }
            guard run < runs.count, runs[run].start + offset - last.time <= Schedule.longestWait else { return nil }
            // On one line, going the wrong way to catch an express back is never what you meant.
            if schedule.trains.line[runs[run].train] == line {
                let from = schedule.patterns.station[last.board]
                guard schedule.isNearer(from: from, via: UInt16(station), to: UInt16(destinations[0].station)) else { return nil }
            }
        }
        return run < runs.count ? run : nil
    }

    /// With the Walk to its first Station.
    private func path(_ round: Int) -> (legs: [Leg], walk: Int)? {
        var legs: [Leg] = [], round = round, station = there[round].station
        while round > 0 {
            let arrival = arrivals[round][station]
            guard arrival.time < .max else { return nil }
            legs.insert(Leg(ride: schedule.ride(arrival.run.train, from: arrival.board, to: arrival.alight), dayStart: arrival.run.dayStart), at: 0)
            round = arrival.round - 1
            station = ready[round][Int(schedule.patterns.station[arrival.board])].via
        }
        return origins.first { $0.station == station }.map { (legs, $0.walk) }
    }
}
