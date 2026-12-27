import Foundation

/// The few Trains worth knowing about at one moment: the one to aim for, an earlier one you'd catch
/// by leaving right now, and those after.
public struct NextTrains: Sendable, Hashable {
    public struct Entry: Sendable, Hashable, Identifiable {
        public let outlook: Outlook
        public let plan: Plan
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
        let entries = outlooks.filter { !$0.hasLeft(at: now) }.map { Entry(outlook: $0, plan: Plan($0, places: places)) }
        let isInTime = { (entry: Entry) in entry.plan.leaveBy.map { $0.minute >= now.minute } ?? true }
        let running = entries.filter { !$0.outlook.isCanceled }.sorted { $0.outlook.departure < $1.outlook.departure }
        let comfortable = running.filter(isInTime)
        let next = comfortable.first
        self.next = next
        later = Array(comfortable.dropFirst().prefix(3))

        let left = { (entry: Entry) in places.minutesToSpare + (entry.plan.leaveBy?.minute ?? now.minute) - now.minute }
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
        let date = goal == .train ? entry.outlook.departure : entry.plan.leaveBy ?? entry.outlook.departure
        let minutes = max(0, date.minute - now.minute)
        (self.entry, self.goal, self.date, self.later) = (entry, goal, date, later)
        self.minutes = minutes < 60 ? minutes : nil
    }

    /// For any Train still to leave, not only the one to aim for.
    public init(to outlook: Outlook, places: Places, at now: Date) {
        let entry = NextTrains.Entry(outlook: outlook, plan: Plan(outlook, places: places))
        let untilLeaving = entry.plan.leaveBy.map { $0.minute - now.minute }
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
        let plan = Plan(self, places: places)
        guard !hasLeft(at: now), let start = plan.start, let leaveBy = plan.leaveBy else { return false }
        if let position, start.isBehind(position, headingFor: option.legs[0].origin) { return false }
        return leaveBy.minute + places.minutesToSpare < now.minute
    }
}

extension NextTrains {
    public func countdown(at now: Date) -> Countdown? {
        guard let entry = goNow ?? next else { return nil }
        let goal: Countdown.Goal = if goNow != nil { .goingNow(minutesLeft: minutesLeft) } else { entry.plan.leaveBy == nil ? .train : .leaving }
        return Countdown(to: entry, goal: goal, at: now, later: goNow == nil ? later : [next].compactMap(\.self) + later)
    }
}

extension Date {
    /// Counted as a clock shows it, so 5:28:59 is still 5:28.
    var minute: Int { Int(bounded: (timeIntervalSince1970 / 60).rounded(.down)) }
    var nextMinute: Date { Date(timeIntervalSince1970: Double(minute + 1) * 60) }
}

/// The widget's answers ahead of time. iOS decides when a widget next runs, so each run works out
/// what to show from now on, and stays right with no connection.
public struct NextTrainsTimeline: Sendable {
    public struct Moment: Sendable, Equatable {
        public let date: Date
        /// Nil when the app would ask where to.
        public let trip: Trip?
        public let trains: NextTrains
        public let freshness: Freshness
        /// False once iOS may leave this one up for longer than a minute, so nothing in it should count minutes.
        public let isByTheMinute: Bool
        /// Where you could go instead, when there's no Trip or you asked to change it. Empty otherwise.
        public let choices: [Choice]
    }

    /// Somewhere to go, with the first Train you'd catch where that's worth saying.
    public struct Choice: Sendable, Equatable, Identifiable {
        public let destination: ExpectedTrip
        public let next: NextTrains.Entry?
        public var id: String { destination.id }
    }

    public let moments: [Moment]
    /// When to ask iOS for another run. It allows a widget 40 to 70 a day, so most go to commuting hours:
    /// https://developer.apple.com/documentation/widgetkit/keeping-a-widget-up-to-date
    public let refresh: Date

    /// The Countdown changes by the minute. This far ahead, because iOS often runs a widget later than asked.
    private static let minutes = 180
    private static let length: TimeInterval = 43_200

    public init(from now: Date, schedule: Schedule, realtime: Realtime?, places: Places, expectedTrips: [ExpectedTrip] = [],
                destinations: [ExpectedTrip] = [], choosingUntil: Date = .distantPast) {
        // The app hasn't run since it last worked them out.
        let expectedTrips = expectedTrips.isEmpty ? ExpectedTrip.unseen(places, from: now) : expectedTrips
        // Those soon enough to show before iOS runs it again.
        let soon = expectedTrips.filter { $0.from < now.addingTimeInterval(Self.length) }
        let asks = soon.current(at: now)?.trip == nil || soon.contains { $0.from > now && $0.trip == nil }
        let offered = asks || choosingUntil > now ? destinations : []
        let shown = soon.trips(from: now)
        // The subway's next Train is never far off, and one that needs connections takes a search.
        let timed = offered.filter { offer in offer.trip.map { !$0.needsConnections && System(of: $0.origin) != .subway } ?? false }
        let trips = shown + Set(timed.compactMap(\.trip)).subtracting(shown)
        let options = Dictionary(uniqueKeysWithValues: trips.map { ($0, schedule.options(for: $0, leaving: Schedule.listingWithLate(from: now, for: $0))) })
        let live = options.mapValues { $0.map { Outlook($0, realtime: realtime) } }
        let planned = options.mapValues { $0.map { Outlook($0, realtime: nil) } }

        // The last hour of what's listed has too few after it.
        let listed = shown.map { Schedule.listing(from: now, for: $0).upperBound.addingTimeInterval(-3_600) }.min()
        let end = min(now.addingTimeInterval(Self.length), listed ?? .distantFuture)
        var dates = Set((0...Self.minutes).map { now.nextMinute.addingTimeInterval(Double($0) * 60) })
        /// The last of those stays up until the answer changes.
        let detailed = dates.max() ?? now
        // Asking where to counts no minutes.
        dates = dates.filter { expectedTrips.current(at: $0)?.trip != nil }
        if choosingUntil > now { dates.insert(choosingUntil) }

        func moment(at date: Date) -> Moment {
            let expected = expectedTrips.current(at: date), trip = expected?.trip
            let places = places.picking([expected?.destination, expected?.start].compactMap(\.self))
            let isLive = realtime.map { date.timeIntervalSince($0.asOf) <= Realtime.lifetime } ?? false
            let choices = trip != nil && date >= choosingUntil ? [] : offered.map { offer in
                Choice(destination: offer, next: !timed.contains(offer) ? nil : NextTrains(offer.trip.flatMap { (isLive ? live : planned)[$0] } ?? [],
                                                           places: places.picking([offer.destination].compactMap(\.self)), at: date).next)
            }
            return Moment(date: date, trip: trip,
                          trains: NextTrains(trip.flatMap { (isLive ? live : planned)[$0] } ?? [], places: places, at: date),
                          freshness: Freshness(asOf: isLive ? realtime?.asOf : nil, now: date), isByTheMinute: date < detailed, choices: choices)
        }

        // Past that, only when the answer changes.
        for (expected, outlook) in (soon + timed).flatMap({ expected in expected.trip.map { trip in [live, planned].flatMap { ($0[trip] ?? []).map { (expected, $0) } } } ?? [] }) {
            let leaveBy = Plan(outlook, places: places.picking([expected.destination, expected.start].compactMap(\.self))).leaveBy
            let lastCall = leaveBy?.addingTimeInterval(Double(places.minutesToSpare) * 60)
            dates.formUnion([leaveBy, lastCall, outlook.departure].compactMap { $0?.nextMinute })
        }
        if let realtime { dates.insert(realtime.asOf.addingTimeInterval(Realtime.lifetime).nextMinute) }
        dates.formUnion(expectedTrips.map { $0.from.addingTimeInterval(-1).nextMinute })

        var moments = [moment(at: now)]
        for date in dates.sorted() where date > now && date <= end {
            let next = moment(at: date), last = moments[moments.count - 1]
            if date <= detailed && next.choices.isEmpty || next.trip != last.trip || next.choices != last.choices || next.trains != last.trains || next.freshness != last.freshness { moments.append(next) }
        }
        self.moments = moments

        let parts = Schedule.calendar.dateComponents([.weekday, .hour], from: now)
        let isCommuting = (2...6).contains(parts.weekday!) && ((6..<10).contains(parts.hour!) || (16..<20).contains(parts.hour!))
        refresh = now.addingTimeInterval(isCommuting ? 900 : 3_600)
    }
}
