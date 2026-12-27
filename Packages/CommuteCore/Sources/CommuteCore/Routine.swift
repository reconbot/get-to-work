import Foundation

/// Somewhere you go, when to be there by and how often. It tells you when to leave.
public struct Reminder: Sendable, Hashable, Codable, Identifiable {
    public enum Repeats: String, Sendable, Codable, CaseIterable { case once, daily, weekly }

    public let id: UUID
    public internal(set) var spot: Spot
    public var isOn = true
    public var repeats = Repeats.weekly
    /// For `weekly`, as `Calendar` counts them, with Sunday as 1.
    public var days: Set<Int> = [2, 3, 4, 5, 6]
    /// The day, for `once`.
    public var date = Date.now
    /// In minutes after midnight.
    public var arriveBy: Int
    /// It comes only when you're here. Nil for wherever you are.
    public var onlyAt: Spot?
    /// The days you're not going, as `Schedule.dayNumber` has them. It comes again after.
    private var skipped: Set<Int> = []

    public init(to spot: Spot, id: UUID = UUID()) {
        self.id = id
        self.spot = spot
        arriveBy = switch spot {
        case .address(let place) where place.role == .work: 510
        case .address(let place) where place.role == .home: 1_080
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

    public mutating func setSkipped(_ isSkipped: Bool, on day: Date) {
        if isSkipped { skipped.insert(Schedule.dayNumber(day)) } else { skipped.remove(Schedule.dayNumber(day)) }
    }

    public func isSkipped(on day: Date) -> Bool { skipped.contains(Schedule.dayNumber(day)) }

    /// When it next has you there by, whether or not you skip that one. Nil when it's off, or once it's over.
    public func next(after now: Date) -> Date? {
        guard isOn else { return nil }
        let days = repeats == .once ? [date] : (0...7).map { Schedule.calendar.date(byAdding: .day, value: $0, to: now)! }
        return days.lazy.compactMap(arrival).first { $0 > now }
    }

    fileprivate mutating func forgetSkips(before now: Date) { skipped = skipped.filter { $0 >= Schedule.dayNumber(now) } }

    /// When you want to be there on that day, or nil when it isn't one of its days.
    func arrival(on day: Date) -> Date? {
        let isDue = switch repeats {
        case .once: Schedule.dayNumber(day) == Schedule.dayNumber(date)
        case .daily: true
        case .weekly: days.contains(Schedule.calendar.component(.weekday, from: day))
        }
        // By the clock, which two days a year isn't as many minutes after midnight.
        return isDue ? Schedule.calendar.date(bySettingHour: arriveBy / 60, minute: arriveBy % 60, second: 0, of: day) : nil
    }

    fileprivate func isPast(at now: Date) -> Bool { repeats == .once && arrival(on: date).map { $0 < now } ?? false }

    private enum CodingKeys: String, CodingKey { case id, spot, isOn, repeats, days, date, arriveBy, onlyAt, skipped }

    /// 0.13 saved one for each Spot, with no `id`, and always weekly.
    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        spot = try values.decode(Spot.self, forKey: .spot)
        isOn = try values.decode(Bool.self, forKey: .isOn)
        repeats = try values.decodeIfPresent(Repeats.self, forKey: .repeats) ?? .weekly
        days = try values.decode(Set<Int>.self, forKey: .days).filter((1...7).contains)
        date = try values.decodeIfPresent(Date.self, forKey: .date) ?? .now
        arriveBy = min(max(try values.decode(Int.self, forKey: .arriveBy), 0), 1_439)
        onlyAt = try values.decodeIfPresent(Spot.self, forKey: .onlyAt)
        // 0.13 had room for one day.
        skipped = (try? values.decodeIfPresent(Set<Int>.self, forKey: .skipped)) ?? []
    }
}

/// Where you go and when: your Reminders to be at work, home again, or anywhere you saved.
public struct Routine: Sendable, Hashable, Codable {
    public private(set) var reminders: [Reminder] = []

    public init() {}

    public subscript(id: Reminder.ID) -> Reminder? {
        get { reminders.first { $0.id == id } }
        set {
            let index = reminders.firstIndex { $0.id == id }
            if let newValue {
                if let index { reminders[index] = newValue } else { reminders.append(newValue) }
            } else if let index {
                reminders.remove(at: index)
            }
        }
    }

    public func reminders(to spot: Spot) -> [Reminder] { reminders.filter { $0.spot.isSame(as: spot) } }
    public mutating func removeAll(to spot: Spot) { reminders.removeAll { $0.spot.isSame(as: spot) } }

    /// Forgets those to somewhere you no longer have, and those only from there.
    public mutating func keepOnly(savedIn places: Places) {
        reminders.removeAll { !places.isSaved($0.spot) || $0.onlyAt.map { !places.isSaved($0) } ?? false }
    }

    /// The destination has another address or Station now.
    public mutating func replace(_ spot: Spot, with new: Spot) {
        for index in reminders.indices {
            if reminders[index].spot.isSame(as: spot) { reminders[index].spot = new }
            if reminders[index].onlyAt?.isSame(as: spot) == true { reminders[index].onlyAt = new }
        }
    }

    /// Up to 0.13, home and work weren't among what you saved.
    public mutating func adopt(_ places: Places) {
        for place in places.usualPlaces { replace(.old(place.role!.rawValue), with: .address(place)) }
    }

    /// Those for one day only, once it's over, and the days you skipped.
    public mutating func removePast(at now: Date) {
        reminders.removeAll { $0.isPast(at: now) }
        for index in reminders.indices { reminders[index].forgetSkips(before: now) }
    }

    /// Those still to come on `day`, soonest first.
    public func reminders(on day: Date, after now: Date) -> [Reminder] {
        reminders.compactMap { reminder in reminder.isOn ? reminder.arrival(on: day).flatMap { $0 > now ? (reminder, $0) : nil } : nil }
            .sorted { $0.1 < $1.1 }
            .map(\.0)
    }

    /// You're going nowhere that day, or are after all. The Reminders come again after.
    public mutating func setSkipped(_ isSkipped: Bool, on day: Date) {
        for index in reminders.indices where reminders[index].isOn && reminders[index].arrival(on: day) != nil { reminders[index].setSkipped(isSkipped, on: day) }
    }

    private enum CodingKeys: String, CodingKey { case reminders }
    private enum OldKeys: String, CodingKey { case visits, days, goesToWork, goesHome, atWorkBy, homeBy }

    public init(from decoder: any Decoder) throws {
        if let reminders = try decoder.container(keyedBy: CodingKeys.self).decodeIfPresent(Readable<Reminder>.self, forKey: .reminders) {
            self.reminders = reminders.items
            return
        }
        let old = try decoder.container(keyedBy: OldKeys.self)
        // 0.13's, where one that's off is one you never set.
        if let visits = try old.decodeIfPresent(Readable<Reminder>.self, forKey: .visits) {
            reminders = visits.items.filter(\.isOn)
            return
        }
        // 0.12's: one set of days, for home and work.
        let days = try old.decode(Set<Int>.self, forKey: .days).filter((1...7).contains)
        for (name, isOn, time) in [("work", OldKeys.goesToWork, OldKeys.atWorkBy), ("home", .goesHome, .homeBy)] where try old.decode(Bool.self, forKey: isOn) {
            var reminder = Reminder(to: .old(name))
            (reminder.days, reminder.arriveBy) = (days, min(max(try old.decode(Int.self, forKey: time), 0), 1_439))
            reminders.append(reminder)
        }
    }

    /// The next Journeys from where you are, each on the last Option that gets you there in time. One that has
    /// none is left out, and so is one to where you are. They hold until you move, so work them out again then.
    /// Takes seconds with the subway, so not on the main actor.
    public func journeys(in schedule: Schedule, places: Places, at position: Coordinate, from now: Date, days count: Int = 7) -> [RoutineJourney] {
        let calendar = Schedule.calendar, today = calendar.startOfDay(for: now)
        return (0..<count).flatMap { offset -> [RoutineJourney] in
            let day = calendar.date(byAdding: .day, value: offset, to: today)!
            return reminders
                .filter { $0.isOn && !$0.isSkipped(on: day) && !places.isAt($0.spot, position, in: schedule) }
                .filter { $0.onlyAt.map { places.isAt($0, position, in: schedule) } ?? true }
                .compactMap { reminder in
                    var reminder = reminder
                    reminder.spot = places.current(reminder.spot)
                    guard let arriveBy = reminder.arrival(on: day), arriveBy > now,
                          let journey = schedule.journey(startingAt: position, for: reminder, by: arriveBy, places: places), journey.leaveBy > now else { return nil }
                    return journey
                }
                .sorted { $0.by < $1.by }
        }
    }
}

extension Places {
    /// How near counts as being there, in metres. iOS says with the app closed that you've moved only after 500.
    private static let there = 500.0

    public func isAt(_ spot: Spot, _ position: Coordinate, in schedule: Schedule) -> Bool { schedule.metres(from: position, to: spot, places: self).map { $0 < Self.there } ?? false }
}

extension Schedule {
    private static let longestJourney: TimeInterval = 10_800

    static func dayNumber(_ date: Date) -> Int {
        let day = calendar.dateComponents([.year, .month, .day], from: date)
        return day.year! * 10_000 + day.month! * 100 + day.day!
    }

    fileprivate func metres(from position: Coordinate, to spot: Spot, places: Places) -> Double? {
        let there: Coordinate? = switch spot {
        case .station(let id): station(id)?.coordinate
        case .address(let place): place.coordinate
        }
        return there.map(position.metres)
    }

    /// From somewhere you saved it counts the Walk from there. From anywhere else it starts at a
    /// Station you can walk to, and there's none when that's too far.
    fileprivate func journey(startingAt position: Coordinate, for reminder: Reminder, by arriveBy: Date, places: Places) -> RoutineJourney? {
        if let start = places.saved.first(where: { places.isAt($0, position, in: self) }) {
            return journey(from: start, for: reminder, by: arriveBy, places: places)
        }
        guard let nearest = nearestStation(to: position), Walk.estimated(from: position, to: nearest.coordinate).duration <= Walk.longest else { return nil }
        var places = places
        // You're not at any that uses this Station, so its Walk isn't yours.
        places.saved = places.saved.filter { places.station(for: $0) != nearest.id }
        return journey(from: .station(nearest.id), for: reminder, by: arriveBy, places: places, position: position)
    }

    fileprivate func journey(from start: Spot, for reminder: Reminder, by arriveBy: Date, places: Places, position: Coordinate? = nil) -> RoutineJourney? {
        let destination = reminder.spot, origin = places.station(for: start), end = places.station(for: destination)
        guard origin != end else { return nil }
        let trip = Trip(from: origin, to: end), places = places.picking([destination, start]), window = arriveBy.addingTimeInterval(-Self.longestJourney)...arriveBy
        let reach = reach(of: trip, places: places, position: position, isStartPicked: start.isStation && position == nil, isEndPicked: destination.isStation)
        let options = trip.needsConnections && reach.hasChoice ? connections(from: reach.starts, to: reach.ends, leaving: window) : options(for: trip, leaving: window)
        return options
            .map { option in
                let walk = position.flatMap { _ in reach.starts.first { $0.station == option.legs[0].origin.id }?.walk }
                // The Station you walk to, which the Trains decide.
                return RoutineJourney(from: position == nil ? start : .station(option.legs[0].origin.id), for: reminder, by: arriveBy, option: option, places: places, walk: walk)
            }
            .filter { $0.arrival <= arriveBy }
            .max { ($0.leaveBy, $1.arrival) < ($1.leaveBy, $0.arrival) }
    }
}

/// One Journey of your Routine: the Option it starts with, and when to leave.
public struct RoutineJourney: Sendable, Hashable, Identifiable, Codable {
    /// The Reminder it's for.
    public let reminderID: Reminder.ID
    public private(set) var start: Spot
    public private(set) var destination: Spot
    /// When you want to be there.
    public let by: Date
    public let option: Option
    public let leaveBy: Date
    /// Optional because copies saved before it lack it.
    public let lastCall: Date?
    public let arrival: Date

    /// How long before you have to leave the app starts the Journey, if you're where it starts.
    static let headStart: TimeInterval = 2_700
    /// How long before you have to leave the app takes it to be where you're going.
    static let guessAhead: TimeInterval = 7_200
    /// How long before you want to be there the app mentions it.
    static let lookAhead: TimeInterval = 18_000

    /// `walk` is from somewhere that's none of your Places. Without it, from a Station there's none to count.
    init(from start: Spot, for reminder: Reminder, by: Date, option: Option, places: Places, walk: TimeInterval? = nil) {
        let plan = Plan(Outlook(option, realtime: nil), places: places)
        (self.start, reminderID, destination, self.by, self.option, arrival) = (start, reminder.id, reminder.spot, by, option, plan.arrival)
        // It can go 5 minutes early, as `Plan` allows for too.
        let onFoot = plan.departure.minuteStart.addingTimeInterval(-Double(Walk.minutes(walk ?? 0) + places.minutesToSpare) * 60 - (option.legs[0].mayLeaveEarly ? 300 : 0))
        // The Plan would count the Walk from home or work if one is near the Station.
        leaveBy = walk == nil ? plan.leaveBy ?? onFoot : onFoot
        lastCall = leaveBy.addingTimeInterval(Double(places.minutesToSpare) * 60)
    }

    var withoutPaths: RoutineJourney {
        var journey = self
        (journey.start, journey.destination) = (start.withoutPath, destination.withoutPath)
        return journey
    }

    public static let idPrefix = "routine-"

    /// The same for one day's Journey whichever Train it's on, so a new one replaces it.
    public var id: String { "\(Self.idPrefix)\(reminderID)-\(Schedule.dayNumber(leaveBy))" }

    /// You've already gone, are on a Journey now, or ended this one.
    public func isCovered(by choice: Choice?) -> Bool {
        guard let choice, Schedule.calendar.isDate(choice.madeAt, inSameDayAs: leaveBy) else { return false }
        if choice.madeAt >= leaveBy.addingTimeInterval(-Self.headStart) { return true }
        guard let ride = choice.ride, let last = ride.option.legs.last else { return false }
        return last.destination.id == option.legs[option.legs.count - 1].destination.id || ride.arrival > leaveBy
    }
}

/// How your Reminders notify you.
public struct ReminderSettings: Sendable, Hashable, Codable {
    public var minutesBefore = 0
    /// Again when it's time, after a Notice that came before.
    public var repeats = true
    public var hasSound = true
    /// They come through a Focus and the scheduled summary, as long as iOS's own switch for that is on.
    public var isTimeSensitive = true
    /// How long before the Last call to say so, if you haven't left. 0 for never.
    public var lastCallMinutes = 2

    public init() {}

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        minutesBefore = min(max(try values.decode(Int.self, forKey: .minutesBefore), 0), 1_440)
        repeats = try values.decode(Bool.self, forKey: .repeats)
        hasSound = try values.decode(Bool.self, forKey: .hasSound)
        isTimeSensitive = try values.decode(Bool.self, forKey: .isTimeSensitive)
        // Settings saved up to 0.16 lack it.
        lastCallMinutes = min(max(try values.decodeIfPresent(Int.self, forKey: .lastCallMinutes) ?? 2, 0), 60)
    }

    public static let choices = [0, 5, 10, 15, 30]
    public static let lastCallChoices = [0, 1, 2, 3, 5, 10]

    /// iOS keeps an app's soonest 64, and a Ride needs some.
    private static let most = 40

    public func notices(of journeys: [RoutineJourney], at now: Date) -> [Notice] {
        Array(journeys.flatMap { journey -> [Notice] in
            let ahead = Notice(journey: journey, minutesBefore: minutesBefore), last = Notice(journey: journey, minutesBefore: 0)
            // Only from one of your addresses: anywhere else you may be on your way already.
            let lastCall = lastCallMinutes > 0 && !journey.start.isStation ? [Notice(lastCall: journey, minutesBefore: lastCallMinutes)].compactMap(\.self).filter { $0.at > now } : []
            // Too late for that one, so the last has to do.
            guard minutesBefore > 0, ahead.at > now else { return (last.at > now ? [last] : []) + lastCall }
            return (repeats ? [ahead, last] : [ahead]) + lastCall
        }.sorted { $0.at < $1.at }.prefix(Self.most))
    }
}

/// What your settings come to for one Train, to show how they fit together.
public struct LeaveExample: Sendable, Hashable {
    /// The 5:40, a 10 minute walk away.
    public let train: Date
    public static let walk = 10
    public let lastCall, leaveBy: Date
    /// When a Reminder's Notice comes, if that's before it's time to leave.
    public let notice: Date?
    /// Nil when it's off, or would come with the one to leave or before.
    public let warning: Date?

    public init(_ settings: ReminderSettings, minutesToSpare: Int) {
        train = Schedule.calendar.date(from: DateComponents(timeZone: Schedule.timeZone, year: 2026, month: 1, day: 7, hour: 17, minute: 40))!
        lastCall = train.addingTimeInterval(-Double(Self.walk) * 60)
        leaveBy = lastCall.addingTimeInterval(-Double(minutesToSpare) * 60)
        notice = settings.minutesBefore > 0 ? leaveBy.addingTimeInterval(-Double(settings.minutesBefore) * 60) : nil
        let time = lastCall.addingTimeInterval(-Double(settings.lastCallMinutes) * 60)
        warning = settings.lastCallMinutes > 0 && time > leaveBy ? time : nil
    }
}

/// Tells you to leave for a Journey of your Routine.
public struct Notice: Sendable, Hashable, Identifiable {
    public let journey: RoutineJourney
    public let minutesBefore: Int
    /// It counts down to the Last call, and not to the Leave-by time.
    public let isLastCall: Bool
    public let at: Date

    init(journey: RoutineJourney, minutesBefore: Int) {
        (self.journey, self.minutesBefore, isLastCall) = (journey, minutesBefore, false)
        at = journey.leaveBy.addingTimeInterval(-Double(minutesBefore) * 60)
    }

    /// Nil when it would come with the one to leave, or before.
    init?(lastCall journey: RoutineJourney, minutesBefore: Int) {
        guard let lastCall = journey.lastCall else { return nil }
        (self.journey, self.minutesBefore, isLastCall) = (journey, minutesBefore, true)
        at = lastCall.addingTimeInterval(-Double(minutesBefore) * 60)
        guard at > journey.leaveBy else { return nil }
    }

    public var id: String { isLastCall ? journey.id + "-last" : minutesBefore == 0 ? journey.id : journey.id + "-ahead" }
    /// For the system's calendar, which holds when the phone changes time zone.
    public var components: DateComponents { Schedule.calendar.dateComponents([.timeZone, .year, .month, .day, .hour, .minute, .second], from: at) }
}

extension CommuteState {
    /// The Journey of your Routine that it's time to start, if you're where it starts.
    func dueJourney(at time: Date) -> RoutineJourney? {
        guard ride == nil, nearby == nil, plannedStart == nil, !hasPicks, !isMoving else { return nil }
        return routineJourneys.first { journey in
            guard isWithin(RoutineJourney.headStart, journey, at: time), let position = position(at: time) else { return false }
            return schedule.metres(from: position, to: journey.start, places: places).map { $0 < Self.aroundStation } ?? false
        }
    }

    /// The Journey the app guesses you're about to make, wherever you are, unless you're there already.
    func expectedJourney(at time: Date) -> RoutineJourney? { ride == nil ? expectedJourney(at: time, from: position(at: time)) : nil }

    func expectedJourney(at time: Date, from position: Coordinate?) -> RoutineJourney? {
        routineJourneys.first { isWithin(RoutineJourney.guessAhead, $0, at: time) && !isThere($0, at: position) }
    }

    /// The next Journey of your Routine, for the list to mention before it's time.
    public var due: RoutineJourney? {
        guard ride == nil, nearby == nil, plannedStart == nil else { return nil }
        return routineJourneys.first { $0.by.timeIntervalSince(now) <= RoutineJourney.lookAhead && isAhead($0, at: now) && !isThere($0, at: position(at: now)) }
    }

    private func isWithin(_ interval: TimeInterval, _ journey: RoutineJourney, at time: Date) -> Bool {
        journey.leaveBy.timeIntervalSince(time) <= interval && isAhead(journey, at: time)
    }

    private func isAhead(_ journey: RoutineJourney, at time: Date) -> Bool {
        time.timeIntervalSince(journey.leaveBy) < Double(places.minutesToSpare) * 60 && !journey.isCovered(by: choice)
    }

    private func isThere(_ journey: RoutineJourney, at position: Coordinate?) -> Bool {
        position.map { places.isAt(journey.destination, $0, in: schedule) } ?? false
    }
}
