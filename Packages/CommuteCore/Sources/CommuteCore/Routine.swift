import Foundation

/// The days you go to work and home again, and when to be there by.
public struct Routine: Sendable, Hashable, Codable {
    /// As `Calendar` counts them, with Sunday as 1.
    public var days: Set<Int> = [2, 3, 4, 5, 6]
    public var goesToWork = false
    public var goesHome = false
    /// In minutes after midnight.
    public var atWorkBy = 510
    public var homeBy = 1_080

    public init() {}

    public func isOn(to kind: Places.Kind) -> Bool { kind == .work ? goesToWork : goesHome }

    /// `atWorkBy` or `homeBy`, as a time of day for a picker.
    public subscript(arrivingAt kind: Places.Kind) -> Date {
        get {
            let minutes = kind == .work ? atWorkBy : homeBy
            return Schedule.calendar.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: .now)!
        }
        set {
            let time = Schedule.calendar.dateComponents([.hour, .minute], from: newValue), minutes = time.hour! * 60 + time.minute!
            if kind == .work { atWorkBy = minutes } else { homeBy = minutes }
        }
    }

    /// The next Journeys, each on the last Option that gets you there in time. One that has none is left out.
    /// Takes seconds with the subway, so not on the main actor.
    public func journeys(in schedule: Schedule, places: Places, from now: Date, days count: Int = 7) -> [RoutineJourney] {
        guard places.home != nil, places.work != nil, let usual = places.usualTrip else { return [] }
        let calendar = Schedule.calendar, today = calendar.startOfDay(for: now)
        return (0..<count).flatMap { offset -> [RoutineJourney] in
            let day = calendar.date(byAdding: .day, value: offset, to: today)!
            guard days.contains(calendar.component(.weekday, from: day)) else { return [] }
            return [Places.Kind.work, .home].filter(isOn).compactMap { kind in
                let minutes = kind == .work ? atWorkBy : homeBy
                // By the clock, which two days a year isn't as many minutes after midnight.
                let arriveBy = calendar.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: day)!
                guard arriveBy > now else { return nil }
                let journey = schedule.options(for: kind == .work ? usual : usual.reversed, leaving: arriveBy.addingTimeInterval(-Self.longest)...arriveBy)
                    .compactMap { RoutineJourney(to: kind, option: $0, places: places) }
                    .filter { $0.arrival <= arriveBy }
                    .max { ($0.leaveBy, $1.arrival) < ($1.leaveBy, $0.arrival) }
                return journey.flatMap { $0.leaveBy > now ? $0 : nil }
            }
        }
    }

    private static let longest: TimeInterval = 10_800
}

/// One Journey of your Routine: the Option it starts with, and when to leave.
public struct RoutineJourney: Sendable, Hashable, Identifiable {
    public let destination: Places.Kind
    public let option: Option
    public let leaveBy: Date
    public let arrival: Date

    /// How long before you have to leave the Journey starts, if the app is open.
    static let headStart: TimeInterval = 2_700

    init?(to destination: Places.Kind, option: Option, places: Places) {
        let plan = Plan(Outlook(option, realtime: nil), places: places)
        guard let leaveBy = plan.leaveBy else { return nil }
        (self.destination, self.option, self.leaveBy, arrival) = (destination, option, leaveBy, plan.arrival)
    }

    public static let idPrefix = "routine-"

    /// The same for one day's Journey whichever Train it's on, so a new one replaces it.
    public var id: String {
        let day = Schedule.calendar.dateComponents([.year, .month, .day], from: leaveBy)
        return "\(Self.idPrefix)\(destination.rawValue)-\(day.year! * 10_000 + day.month! * 100 + day.day!)"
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
    /// Around the Place a Journey of your Routine starts from, in metres. Further off, it isn't a usual day.
    private static let aroundStart = 2_000.0
    /// How long a first fix gets to say that.
    private static let fixTime: TimeInterval = 20

    /// The Journey of your Routine that it's time to start, if you're where it starts.
    func dueJourney(at time: Date) -> RoutineJourney? {
        guard ride == nil, nearby == nil, plannedStart == nil, going == nil, !isMoving else { return nil }
        return routineJourneys.first { journey in
            guard (-RoutineJourney.headStart..<Double(places.minutesToSpare) * 60).contains(time.timeIntervalSince(journey.leaveBy)),
                  !journey.isCovered(by: choice) else { return false }
            guard let position = position(at: time) else { return time.timeIntervalSince(openedAt) >= Self.fixTime }
            return places[journey.destination == .work ? .home : .work].map { position.metres(to: $0.coordinate) < Self.aroundStart } ?? false
        }
    }

    /// The Trip from where you are: the Usual Trip unless you're well away from its start.
    func trip(to kind: Places.Kind, at time: Date) -> Trip? {
        guard let work = places.usualTrip else { return nil }
        let usual = kind == .work ? work : work.reversed
        guard let position = position(at: time), let start = schedule.station(usual.origin), position.metres(to: start.coordinate) > Self.aroundStart,
              let nearest = schedule.stations.min(by: { $0.coordinate.metres(to: position) < $1.coordinate.metres(to: position) }) else { return usual }
        // Some Stations see no Trains for days, and asking about others takes a long search.
        let isQuick = !Trip(from: nearest.id, to: usual.destination).needsConnections
        let origin = isQuick ? schedule.startingStation(near: position, to: usual.destination, at: now)?.id ?? nearest.id : nearest.id
        return origin == usual.destination ? usual : Trip(from: origin, to: usual.destination)
    }

    /// The Option that gets in first, of those you can catch with your Minutes to spare, or else at all.
    func bestOption(at time: Date) -> Option? {
        let position = position(at: time)
        let running = upcoming.filter { !$0.isCanceled && !$0.mayMissChange }
        let inTime = running.filter { outlook in
            let plan = Plan(outlook, places: places)
            guard let start = plan.start, let leaveBy = plan.leaveBy else { return true }
            return leaveBy.minute >= now.minute || position.map { start.isBehind($0, headingFor: outlook.option.legs[0].origin) } ?? false
        }
        return (inTime.isEmpty ? running : inTime).min { ($0.arrival, $1.departure) < ($1.arrival, $0.departure) }?.option
    }
}
