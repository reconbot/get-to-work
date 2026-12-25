import Foundation

/// The few Trains worth knowing about at one moment: the one to aim for, an earlier one you'd catch
/// by leaving right now, and those after.
public struct NextTrains: Sendable, Hashable {
    public struct Entry: Sendable, Hashable, Identifiable {
        public let outlook: Outlook
        public let journey: Journey
        public var id: String { outlook.id }
    }

    /// An earlier Train you'd only catch by giving up minutes to spare.
    public let goNow: Entry?
    /// How many of those minutes are left, for `goNow`.
    public let minutesLeft: Int
    /// The first you'd catch with all your minutes to spare. With no Walk to count, the first to leave.
    public let next: Entry?
    /// Up to three: a widget holds hundreds of these, in little memory.
    public let later: [Entry]
    /// A canceled Train you'd otherwise be aiming for.
    public let canceled: Outlook?

    /// `outlooks` soonest first, as `Schedule.options` lists them.
    public init(_ outlooks: [Outlook], places: Places, at now: Date) {
        let entries = outlooks.filter { !$0.hasLeft(at: now) }.map { Entry(outlook: $0, journey: Journey($0, places: places)) }
        let isInTime = { (entry: Entry) in entry.journey.leaveBy.map { $0.minute >= now.minute } ?? true }
        let running = entries.filter { !$0.outlook.isCanceled }.sorted { $0.outlook.departure < $1.outlook.departure }
        let comfortable = running.filter(isInTime)
        let next = comfortable.first
        self.next = next
        later = Array(comfortable.dropFirst().prefix(3))

        let left = { (entry: Entry) in places.minutesToSpare + (entry.journey.leaveBy?.minute ?? now.minute) - now.minute }
        goNow = running.filter { entry in
            guard !isInTime(entry), left(entry) >= 0 else { return false }
            // Hurrying for a Train that gets in no sooner is bad advice.
            return next.map { entry.outlook.arrival < $0.outlook.arrival } ?? true
        }.min { $0.outlook.arrival < $1.outlook.arrival }
        minutesLeft = goNow.map(left) ?? 0

        canceled = entries.first { entry in
            entry.outlook.isCanceled && isInTime(entry) && next.map { entry.outlook.departure < $0.outlook.departure } ?? true
        }?.outlook
    }
}

/// The one number to lead with: how long until you have to leave.
public struct Countdown: Sendable, Hashable {
    public enum Goal: Sendable, Hashable {
        case leaving
        /// The Leave-by time has gone, and these are the minutes to spare you have left.
        case goingNow(minutesLeft: Int)
        /// With no Walk to count, or too late to walk it, all there is to say is when the Train leaves.
        case train
    }

    /// The Train it's for.
    public let entry: NextTrains.Entry
    public let goal: Goal
    /// When you have to leave, or the Train does.
    public let date: Date
    /// Nil an hour or more ahead, where a time of day says more.
    public let minutes: Int?
    /// The Trains after that one.
    public let later: [NextTrains.Entry]

    fileprivate init(to entry: NextTrains.Entry, goal: Goal, at now: Date, later: [NextTrains.Entry]) {
        let date = goal == .train ? entry.outlook.departure : entry.journey.leaveBy ?? entry.outlook.departure
        let minutes = max(0, date.minute - now.minute)
        (self.entry, self.goal, self.date, self.later) = (entry, goal, date, later)
        self.minutes = minutes < 60 ? minutes : nil
    }

    /// For any Train still to leave, not only the one to aim for.
    public init(to outlook: Outlook, places: Places, at now: Date) {
        let entry = NextTrains.Entry(outlook: outlook, journey: Journey(outlook, places: places))
        let untilLeaving = entry.journey.leaveBy.map { $0.minute - now.minute }
        let goal: Goal = switch untilLeaving {
        case let minutes? where minutes >= 0: .leaving
        case let minutes? where minutes + places.minutesToSpare >= 0: .goingNow(minutesLeft: minutes + places.minutesToSpare)
        default: .train
        }
        self.init(to: entry, goal: goal, at: now, later: [])
    }
}

extension Outlook {
    /// Still to leave, but gone before you could walk to it, even with no minutes to spare. Never so once
    /// you're on your way: how far you've got isn't known well enough to rule a Train out.
    public func isOutOfReach(from position: Coordinate?, places: Places, at now: Date) -> Bool {
        let journey = Journey(self, places: places)
        guard !hasLeft(at: now), let start = journey.start, let leaveBy = journey.leaveBy else { return false }
        if let position, start.isBehind(position, headingFor: option.legs[0].origin) { return false }
        return leaveBy.minute + places.minutesToSpare < now.minute
    }
}

extension NextTrains {
    public func countdown(at now: Date) -> Countdown? {
        guard let entry = goNow ?? next else { return nil }
        let goal: Countdown.Goal = if goNow != nil { .goingNow(minutesLeft: minutesLeft) } else { entry.journey.leaveBy == nil ? .train : .leaving }
        return Countdown(to: entry, goal: goal, at: now, later: goNow == nil ? later : [next].compactMap(\.self) + later)
    }
}

private extension Date {
    /// Counted as a clock shows it, so 5:28:59 is still 5:28.
    var minute: Int { Int((timeIntervalSince1970 / 60).rounded(.down)) }
    var nextMinute: Date { Date(timeIntervalSince1970: Double(minute + 1) * 60) }
}

/// Which end of the Usual Trip you were last seen nearer to. Kept for the widget, which iOS seldom
/// gives a position. It holds no coordinates.
public struct Sighting: Sendable, Hashable, Codable {
    public let end: Places.Kind
    public let seenAt: Date
    /// Long enough to outlast a short visit, short enough that a morning at home doesn't decide the evening.
    static let lifetime: TimeInterval = 7_200

    public init(end: Places.Kind, seenAt: Date) {
        self.end = end
        self.seenAt = seenAt
    }

    func isCurrent(at now: Date) -> Bool { abs(now.timeIntervalSince(seenAt)) < Self.lifetime }
}

extension Places {
    /// Nil until there's a Usual Trip to have ends.
    public func sighting(near location: Coordinate, at time: Date, in schedule: Schedule) -> Sighting? {
        usualTrip.map { Sighting(end: $0.starting(near: location, in: schedule) == $0 ? .home : .work, seenAt: time) }
    }

    /// Away from where you were last seen. When that's too long ago, to work from 4 AM to noon and
    /// home the rest of the day. Nil until there's a Usual Trip.
    public func likelyTrip(at now: Date, sighting: Sighting? = nil) -> Trip? {
        let isAtHome = if let sighting, sighting.isCurrent(at: now) { sighting.end == .home } else {
            (4..<12).contains(Schedule.calendar.component(.hour, from: now))
        }
        return isAtHome ? usualTrip : usualTrip?.reversed
    }
}

/// The widget's answers ahead of time. iOS decides when a widget next runs, so each run works out
/// what to show from now on, and stays right with no connection.
public struct NextTrainsTimeline: Sendable {
    public struct Moment: Sendable, Equatable {
        public let date: Date
        /// Nil until there's a Usual Trip to show.
        public let trip: Trip?
        public let trains: NextTrains
        public let freshness: Freshness
        /// False once iOS may leave this one up for longer than a minute, so nothing in it should count minutes.
        public let isByTheMinute: Bool
    }

    public let moments: [Moment]
    /// When to ask iOS for another run. It allows a widget 40 to 70 a day, so most go to commuting hours:
    /// https://developer.apple.com/documentation/widgetkit/keeping-a-widget-up-to-date
    public let refresh: Date

    /// The Countdown changes by the minute. This far ahead, because iOS often runs a widget later than asked.
    private static let minutes = 180
    private static let length: TimeInterval = 43_200
    private static let realtimeLifetime: TimeInterval = 3_600

    public init(from now: Date, schedule: Schedule, realtime: Realtime?, places: Places, sighting: Sighting? = nil) {
        let listing = Schedule.listing(from: now)
        // Two hours back, so a Train running that late is still coming.
        let window = now.addingTimeInterval(-7_200)...listing.upperBound
        let trips = places.usualTrip.map { [$0, $0.reversed] } ?? []
        let options = Dictionary(uniqueKeysWithValues: trips.map { ($0, schedule.options(for: $0, leaving: window)) })
        let live = options.mapValues { $0.map { Outlook($0, realtime: realtime) } }
        let planned = options.mapValues { $0.map { Outlook($0, realtime: nil) } }

        let end = now.addingTimeInterval(Self.length)
        var dates = Set((0...Self.minutes).map { now.nextMinute.addingTimeInterval(Double($0) * 60) })
        /// The last of those stays up until the answer changes.
        let detailed = dates.max() ?? now

        func moment(at date: Date) -> Moment {
            let trip = places.likelyTrip(at: date, sighting: sighting)
            let isLive = realtime.map { date.timeIntervalSince($0.asOf) <= Self.realtimeLifetime } ?? false
            return Moment(date: date, trip: trip,
                          trains: NextTrains(trip.flatMap { (isLive ? live : planned)[$0] } ?? [], places: places, at: date),
                          freshness: Freshness(asOf: isLive ? realtime?.asOf : nil, now: date), isByTheMinute: date < detailed)
        }

        // Past that, only when the answer changes.
        for outlook in [live, planned].flatMap(\.values).joined() {
            let leaveBy = Journey(outlook, places: places).leaveBy
            let lastCall = leaveBy?.addingTimeInterval(Double(places.minutesToSpare) * 60)
            dates.formUnion([leaveBy, lastCall, outlook.departure].compactMap { $0?.nextMinute })
        }
        if let realtime { dates.insert(realtime.asOf.addingTimeInterval(Self.realtimeLifetime).nextMinute) }
        if let sighting { dates.insert(sighting.seenAt.addingTimeInterval(Sighting.lifetime).nextMinute) }
        for hour in [4, 12] {
            Schedule.calendar.nextDate(after: now, matching: DateComponents(hour: hour), matchingPolicy: .nextTime).map { _ = dates.insert($0) }
        }

        var moments = [moment(at: now)]
        for date in dates.sorted() where date > now && date <= end {
            let next = moment(at: date), last = moments[moments.count - 1]
            if date <= detailed || next.trip != last.trip || next.trains != last.trains || next.freshness != last.freshness { moments.append(next) }
        }
        self.moments = moments

        let parts = Schedule.calendar.dateComponents([.weekday, .hour], from: now)
        let isCommuting = (2...6).contains(parts.weekday!) && ((6..<10).contains(parts.hour!) || (16..<20).contains(parts.hour!))
        refresh = now.addingTimeInterval(isCommuting ? 900 : 3_600)
    }
}
