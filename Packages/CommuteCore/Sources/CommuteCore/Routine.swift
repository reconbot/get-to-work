import Foundation

/// Somewhere you go on certain days, and when to be there by.
public struct Visit: Sendable, Hashable, Codable {
    public let spot: Spot
    public var isOn = false
    /// As `Calendar` counts them, with Sunday as 1.
    public var days: Set<Int> = [2, 3, 4, 5, 6]
    /// In minutes after midnight.
    public var arriveBy: Int
    /// Where you set out from, or nil to go by where the day's last Visit took you.
    public var from: Spot?
    /// The day you're not going, as `Schedule.dayNumber` has it.
    private var skipped: Int?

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

    public mutating func skip(on day: Date) { skipped = Schedule.dayNumber(day) }
    public mutating func unskip() { skipped = nil }
    public func isSkipped(on day: Date) -> Bool { skipped == Schedule.dayNumber(day) }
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
        func isGone(_ spot: Spot) -> Bool { if case .place = spot { false } else { !places.isSaved(spot) } }
        visits.removeAll { isGone($0.spot) }
        for index in visits.indices where visits[index].from.map(isGone) == true { visits[index].from = nil }
    }

    /// Those of a day, in order.
    private func visits(on weekday: Int, places: Places) -> [Visit] {
        visits.filter { $0.isOn && $0.days.contains(weekday) && places.station(for: $0.spot) != nil }.sorted { $0.arriveBy < $1.arriveBy }
    }

    /// You set out from where you were before, or from home. To go home, that's work, unless you skipped it.
    private func start(of visit: Visit, after last: Visit?, skippingWork: Bool = false) -> Spot {
        visit.from ?? last?.spot ?? (visit.spot == .place(.home) && !skippingWork ? .place(.work) : .place(.home))
    }

    /// Where you set out from to go there. Nil when that depends on the day.
    public func start(to spot: Spot, places: Places) -> Spot? {
        let visit = self[spot]
        let starts = Set(visit.days.map { day in
            let visits = visits(on: day, places: places)
            let index = visits.firstIndex { $0.spot.isSame(as: spot) }
            return start(of: visit, after: index.flatMap { $0 > 0 ? visits[$0 - 1] : nil })
        })
        return starts.count == 1 ? starts.first : starts.isEmpty ? start(of: visit, after: nil) : nil
    }

    /// Where you are can change the reminder for one of these.
    public func isDueSoon(at now: Date) -> Bool {
        let calendar = Schedule.calendar, weekday = calendar.component(.weekday, from: now)
        return visits.contains { visit in
            guard visit.isOn, visit.days.contains(weekday), !visit.isSkipped(on: now) else { return false }
            let ahead = Self.arrival(of: visit, on: now).timeIntervalSince(now)
            return ahead > 0 && ahead <= RoutineJourney.lookAhead
        }
    }

    /// By the clock, which two days a year isn't as many minutes after midnight.
    private static func arrival(of visit: Visit, on day: Date) -> Date {
        Schedule.calendar.date(bySettingHour: visit.arriveBy / 60, minute: visit.arriveBy % 60, second: 0, of: day)!
    }

    /// How long the app takes you to still be where it last saw you.
    private static let staysPut: TimeInterval = 14_400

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
    /// The next one, if it's soon, starts from where `fix` says you are. Takes seconds with the subway, so not on the main actor.
    public func journeys(in schedule: Schedule, places: Places, from now: Date, at fix: Fix? = nil, days count: Int = 7) -> [RoutineJourney] {
        guard places.home != nil else { return [] }
        let calendar = Schedule.calendar, today = calendar.startOfDay(for: now)
        return (0..<count).flatMap { offset -> [RoutineJourney] in
            let day = calendar.date(byAdding: .day, value: offset, to: today)!, weekday = calendar.component(.weekday, from: day)
            let all = visits(on: weekday, places: places), visits = all.filter { !$0.isSkipped(on: day) }
            let skippedWork = all.contains { $0.spot == .place(.work) && $0.isSkipped(on: day) }
            let next = offset == 0 ? visits.firstIndex { Self.arrival(of: $0, on: day) > now } : nil
            return visits.indices.compactMap { index in
                let visit = visits[index], arriveBy = Self.arrival(of: visit, on: day)
                guard arriveBy > now else { return nil }
                let start = start(of: visit, after: index > 0 ? visits[index - 1] : nil, skippingWork: skippedWork)
                func usual() -> RoutineJourney? { schedule.journey(from: start, to: visit.spot, by: arriveBy, places: places) }
                func isNext(_ journey: RoutineJourney?) -> RoutineJourney? { journey.flatMap { $0.leaveBy > now ? $0 : nil } }
                guard index == next, let fix, now.timeIntervalSince(fix.time) < Self.staysPut, arriveBy.timeIntervalSince(now) <= RoutineJourney.lookAhead else { return isNext(usual()) }
                // You're there.
                if schedule.isAround(visit.spot, fix.coordinate, places: places) { return nil }
                if schedule.isAround(start, fix.coordinate, places: places) { return isNext(usual()) }
                let known = ([.place(.home), .place(.work)] + places.saved).first { schedule.isAround($0, fix.coordinate, places: places) }
                let here = known.flatMap { schedule.journey(from: $0, to: visit.spot, by: arriveBy, places: places) }
                    ?? schedule.journey(startingAt: fix.coordinate, to: visit.spot, by: arriveBy, places: places)
                return isNext(here ?? usual())
            }
        }
    }
}

extension Schedule {
    private static let longestJourney: TimeInterval = 10_800

    static func dayNumber(_ date: Date) -> Int {
        let day = calendar.dateComponents([.year, .month, .day], from: date)
        return day.year! * 10_000 + day.month! * 100 + day.day!
    }

    fileprivate func isAround(_ spot: Spot, _ position: Coordinate, places: Places) -> Bool {
        let there: Coordinate? = switch spot {
        case .place(let kind): places[kind]?.coordinate
        case .station(let id): station(id)?.coordinate
        case .address(let place): place.coordinate
        }
        return there.map { position.metres(to: $0) < CommuteState.aroundStation } ?? false
    }

    /// From somewhere that's none of your Places, it starts at a Station you can walk to. Nil when there's none.
    fileprivate func journey(startingAt position: Coordinate, to destination: Spot, by arriveBy: Date, places: Places) -> RoutineJourney? {
        guard let nearest = nearestStation(to: position), Walk.estimated(from: position, to: nearest.coordinate).duration <= Walk.longest else { return nil }
        var places = places
        // You're not at the one that uses this Station, so its Walk isn't yours.
        for kind in Places.Kind.allCases where places[kind]?.station == nearest.id { places[kind] = nil }
        return journey(from: .station(nearest.id), to: destination, by: arriveBy, places: places, position: position)
    }

    fileprivate func journey(from start: Spot, to destination: Spot, by arriveBy: Date, places: Places, position: Coordinate? = nil) -> RoutineJourney? {
        guard let origin = places.station(for: start), let end = places.station(for: destination), origin != end else { return nil }
        let trip = Trip(from: origin, to: end), places = places.picking([destination, start]), window = arriveBy.addingTimeInterval(-Self.longestJourney)...arriveBy
        let reach = reach(of: trip, places: places, position: position, isStartPicked: start.isStation && position == nil, isEndPicked: destination.isStation)
        let options = trip.needsConnections && reach.hasChoice ? connections(from: reach.starts, to: reach.ends, leaving: window) : options(for: trip, leaving: window)
        return options
            .map { option in
                let walk = position.flatMap { _ in reach.starts.first { $0.station == option.legs[0].origin.id }?.walk }
                // The Station you walk to, which the Trains decide.
                return RoutineJourney(from: position == nil ? start : .station(option.legs[0].origin.id), to: destination, by: arriveBy, option: option, places: places, walk: walk)
            }
            .filter { $0.arrival <= arriveBy }
            .max { ($0.leaveBy, $1.arrival) < ($1.leaveBy, $0.arrival) }
    }
}

/// One Journey of your Routine: the Option it starts with, and when to leave.
public struct RoutineJourney: Sendable, Hashable, Identifiable {
    public let start: Spot
    public let destination: Spot
    /// When you want to be there.
    public let by: Date
    public let option: Option
    public let leaveBy: Date
    public let arrival: Date

    /// How long before you have to leave the app takes it to be where you're going, and starts the Journey if you're where it starts.
    static let headStart: TimeInterval = 2_700
    /// How long before you want to be there the app mentions it, and goes by where you are.
    static let lookAhead: TimeInterval = 18_000

    /// `walk` is from somewhere that's none of your Places. Without it, from a Station there's none to count.
    init(from start: Spot, to destination: Spot, by: Date, option: Option, places: Places, walk: TimeInterval? = nil) {
        let plan = Plan(Outlook(option, realtime: nil), places: places)
        (self.start, self.destination, self.by, self.option, arrival) = (start, destination, by, option, plan.arrival)
        // It can go 5 minutes early, as `Plan` allows for too.
        let onFoot = plan.departure.addingTimeInterval(-(walk ?? 0) - Double(places.minutesToSpare) * 60 - (option.legs[0].mayLeaveEarly ? 300 : 0))
        // The Plan would count the Walk from home or work if one is near the Station.
        leaveBy = walk == nil ? plan.leaveBy ?? onFoot : onFoot
    }

    public static let idPrefix = "routine-"

    /// The same for one day's Journey whichever Train it's on, so a new one replaces it.
    public var id: String { "\(Self.idPrefix)\(destination.key)-\(Schedule.dayNumber(leaveBy))" }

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
            guard isSoon(journey, at: time) else { return false }
            guard let position = position(at: time) else { return time.timeIntervalSince(openedAt) >= Self.fixTime }
            return schedule.isAround(journey.start, position, places: places)
        }
    }

    /// The Journey the app guesses you're about to make, wherever you are, unless you're there already.
    func expectedJourney(at time: Date) -> RoutineJourney? {
        guard ride == nil else { return nil }
        return routineJourneys.first { isSoon($0, at: time) && !isThere($0, at: time) }
    }

    /// The next Journey of your Routine, for the list to mention before it's time.
    public var due: RoutineJourney? {
        guard ride == nil, nearby == nil, plannedStart == nil else { return nil }
        return routineJourneys.first { $0.by.timeIntervalSince(now) <= RoutineJourney.lookAhead && isAhead($0, at: now) && !isThere($0, at: now) }
    }

    private func isSoon(_ journey: RoutineJourney, at time: Date) -> Bool {
        journey.leaveBy.timeIntervalSince(time) <= RoutineJourney.headStart && isAhead(journey, at: time)
    }

    private func isAhead(_ journey: RoutineJourney, at time: Date) -> Bool {
        time.timeIntervalSince(journey.leaveBy) < Double(places.minutesToSpare) * 60 && !journey.isCovered(by: choice)
    }

    private func isThere(_ journey: RoutineJourney, at time: Date) -> Bool {
        position(at: time).map { schedule.isAround(journey.destination, $0, places: places) } ?? false
    }
}
