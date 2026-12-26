import Foundation

/// Somewhere you go on certain days, and when to be there by.
public struct Visit: Sendable, Hashable, Codable {
    public let spot: Spot
    public var isOn = false
    /// As `Calendar` counts them, with Sunday as 1.
    public var days: Set<Int> = [2, 3, 4, 5, 6]
    /// In minutes after midnight.
    public var arriveBy: Int

    public init(to spot: Spot) {
        self.spot = spot
        arriveBy = switch spot {
        case .place(.work): 510
        case .place(.home): 1_080
        default: 720
        }
    }

    /// `arriveBy` as a time of day, for a picker.
    public var time: Date {
        get { Schedule.calendar.date(bySettingHour: arriveBy / 60, minute: arriveBy % 60, second: 0, of: .now)! }
        set {
            let time = Schedule.calendar.dateComponents([.hour, .minute], from: newValue)
            arriveBy = time.hour! * 60 + time.minute!
        }
    }
}

/// Where you go each week: to work, home again, and to anywhere you saved.
public struct Routine: Sendable, Hashable, Codable {
    public private(set) var visits: [Visit] = []

    public init() {}

    /// One you haven't set yet is off.
    public subscript(spot: Spot) -> Visit {
        get { visits.first { $0.spot.isSame(as: spot) } ?? Visit(to: spot) }
        set {
            if let index = visits.firstIndex(where: { $0.spot.isSame(as: spot) }) { visits[index] = newValue } else { visits.append(newValue) }
        }
    }

    /// Forgets those to somewhere you no longer save.
    public mutating func keepOnly(savedIn places: Places) {
        visits.removeAll { if case .place = $0.spot { false } else { !places.isSaved($0.spot) } }
    }

    private enum CodingKeys: String, CodingKey { case visits }
    /// What 0.12 saved: one set of days, for home and work.
    private enum OldKeys: String, CodingKey { case days, goesToWork, goesHome, atWorkBy, homeBy }

    public init(from decoder: any Decoder) throws {
        if let visits = try decoder.container(keyedBy: CodingKeys.self).decodeIfPresent([Visit].self, forKey: .visits) {
            self.visits = visits
            return
        }
        let old = try decoder.container(keyedBy: OldKeys.self), days = try old.decode(Set<Int>.self, forKey: .days)
        for (kind, isOn, time) in [(Places.Kind.work, OldKeys.goesToWork, OldKeys.atWorkBy), (.home, .goesHome, .homeBy)] {
            var visit = Visit(to: .place(kind))
            (visit.isOn, visit.days, visit.arriveBy) = (try old.decode(Bool.self, forKey: isOn), days, try old.decode(Int.self, forKey: time))
            visits.append(visit)
        }
    }

    /// The next Journeys, each on the last Option that gets you there in time. One that has none is left out.
    /// Takes seconds with the subway, so not on the main actor.
    public func journeys(in schedule: Schedule, places: Places, from now: Date, days count: Int = 7) -> [RoutineJourney] {
        guard places.home != nil else { return [] }
        let calendar = Schedule.calendar, today = calendar.startOfDay(for: now)
        return (0..<count).flatMap { offset -> [RoutineJourney] in
            let day = calendar.date(byAdding: .day, value: offset, to: today)!, weekday = calendar.component(.weekday, from: day)
            let visits = visits.filter { $0.isOn && $0.days.contains(weekday) && places.station(for: $0.spot) != nil }.sorted { $0.arriveBy < $1.arriveBy }
            return visits.indices.compactMap { index in
                let visit = visits[index]
                // By the clock, which two days a year isn't as many minutes after midnight.
                let arriveBy = calendar.date(bySettingHour: visit.arriveBy / 60, minute: visit.arriveBy % 60, second: 0, of: day)!
                // You set out from where you were before, or from home. To go home, that's work.
                let start = index > 0 ? visits[index - 1].spot : visit.spot == .place(.home) ? .place(.work) : .place(.home)
                guard arriveBy > now, let journey = schedule.journey(from: start, to: visit.spot, by: arriveBy, places: places), journey.leaveBy > now else { return nil }
                return journey
            }
        }
    }
}

extension Schedule {
    private static let longestJourney: TimeInterval = 10_800

    fileprivate func journey(from start: Spot, to destination: Spot, by arriveBy: Date, places: Places) -> RoutineJourney? {
        guard let origin = places.station(for: start), let end = places.station(for: destination), origin != end else { return nil }
        let trip = Trip(from: origin, to: end), places = places.picking([destination, start]), window = arriveBy.addingTimeInterval(-Self.longestJourney)...arriveBy
        let reach = reach(of: trip, places: places, isStartPicked: start.isStation, isEndPicked: destination.isStation)
        let options = trip.needsConnections && reach.hasChoice ? connections(from: reach.starts, to: reach.ends, leaving: window) : options(for: trip, leaving: window)
        return options
            .map { RoutineJourney(from: start, to: destination, option: $0, places: places) }
            .filter { $0.arrival <= arriveBy }
            .max { ($0.leaveBy, $1.arrival) < ($1.leaveBy, $0.arrival) }
    }
}

/// One Journey of your Routine: the Option it starts with, and when to leave.
public struct RoutineJourney: Sendable, Hashable, Identifiable {
    public let start: Spot
    public let destination: Spot
    public let option: Option
    public let leaveBy: Date
    public let arrival: Date

    /// How long before you have to leave the Journey starts, if the app is open.
    static let headStart: TimeInterval = 2_700
    /// How long before that the app guesses it's where you're going.
    static let guessedAhead: TimeInterval = 7_200

    /// From a Station there's no Walk to count.
    init(from start: Spot, to destination: Spot, option: Option, places: Places) {
        let plan = Plan(Outlook(option, realtime: nil), places: places)
        (self.start, self.destination, self.option, arrival) = (start, destination, option, plan.arrival)
        leaveBy = plan.leaveBy ?? plan.departure.addingTimeInterval(-Double(places.minutesToSpare) * 60)
    }

    public static let idPrefix = "routine-"

    /// The same for one day's Journey whichever Train it's on, so a new one replaces it.
    public var id: String {
        let day = Schedule.calendar.dateComponents([.year, .month, .day], from: leaveBy)
        return "\(Self.idPrefix)\(destination.key)-\(day.year! * 10_000 + day.month! * 100 + day.day!)"
    }

    /// `leaveBy` for the system's calendar, which holds when the phone changes time zone.
    public var leaveByComponents: DateComponents {
        Schedule.calendar.dateComponents([.timeZone, .year, .month, .day, .hour, .minute, .second], from: leaveBy)
    }

    /// You've already gone, are on a Journey now, or ended this one.
    public func isCovered(by choice: Choice?) -> Bool {
        guard let choice, Schedule.calendar.isDate(choice.madeAt, inSameDayAs: leaveBy) else { return false }
        if choice.madeAt >= leaveBy.addingTimeInterval(-Self.headStart) { return true }
        guard let ride = choice.ride, let last = ride.option.legs.last else { return false }
        return last.destination.id == option.legs[option.legs.count - 1].destination.id || ride.arrival > leaveBy
    }
}

extension CommuteState {
    /// How long a first fix gets to say that.
    private static let fixTime: TimeInterval = 20

    /// The Journey of your Routine that it's time to start, if you're where it starts.
    func dueJourney(at time: Date) -> RoutineJourney? {
        guard ride == nil, nearby == nil, plannedStart == nil, !hasPicks, !isMoving else { return nil }
        return routineJourneys.first { journey in
            guard isSoon(journey, within: RoutineJourney.headStart, at: time) else { return false }
            guard let position = position(at: time) else { return time.timeIntervalSince(openedAt) >= Self.fixTime }
            return isAround(journey.start, position)
        }
    }

    /// The Journey the app guesses you're about to make, wherever you are, unless you're there already.
    func expectedJourney(at time: Date) -> RoutineJourney? {
        guard ride == nil else { return nil }
        let position = position(at: time)
        return routineJourneys.first { journey in
            isSoon(journey, within: RoutineJourney.guessedAhead, at: time) && !(position.map { isAround(journey.destination, $0) } ?? false)
        }
    }

    private func isSoon(_ journey: RoutineJourney, within ahead: TimeInterval, at time: Date) -> Bool {
        (-ahead..<Double(places.minutesToSpare) * 60).contains(time.timeIntervalSince(journey.leaveBy)) && !journey.isCovered(by: choice)
    }

    private func isAround(_ spot: Spot, _ position: Coordinate) -> Bool {
        let there: Coordinate? = switch spot {
        case .place(let kind): places[kind]?.coordinate
        case .station(let id): schedule.station(id)?.coordinate
        case .address(let place): place.coordinate
        }
        return there.map { position.metres(to: $0) < Self.aroundStation } ?? false
    }
}
