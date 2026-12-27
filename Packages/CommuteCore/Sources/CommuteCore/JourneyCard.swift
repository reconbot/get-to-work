import Foundation

/// A Journey's Live Activity: the next step and the one after, in words and times that stay true with the app
/// closed. iOS draws it again by itself only once, when `step.date` has passed, so it holds both.
///
/// iOS refuses one over 4 KB, which a Ride with its stops can be:
/// https://developer.apple.com/documentation/activitykit/displaying-live-data-with-live-activities
public struct JourneyCard: Sendable, Hashable, Codable {
    public enum Symbol: String, Sendable, Codable { case walk, train, bus, arrived, trouble }

    public struct Step: Sendable, Hashable, Codable {
        /// What `date` is: "Must leave home", "Train leaves", "To Grand Central".
        public let name: String
        public let date: Date
        /// "Leave at 7:51 for the 8:04".
        public let detail: String
        public let symbol: Symbol
    }

    /// A time along the way that's worth a glance: "Leave", "Train", "Work".
    public struct Stop: Sendable, Hashable, Codable {
        public let name: String
        public let date: Date
    }

    public let step: Step
    public let next: Step?
    public let stops: [Stop]
    public let line: String
    /// How far to trust the times: "On time, as of 5:34 PM". Or what's wrong.
    public let news: String
    public let isWarning: Bool
    private let measuredAt: Date?

    public init(_ ride: Ride, realtime: Realtime?, places: Places, presence: Boarding.Presence?, hasSetOff: Bool, at now: Date) {
        let plan = Plan(ride, realtime: realtime, places: places), legs = ride.option.legs, last = legs[legs.count - 1].destination.name
        let words = NextStepWords(ride, realtime: realtime, places: places, presence: presence, hasSetOff: hasSetOff, at: now)

        func step(at time: Date) -> Step {
            let step = NextStep(ride, plan: plan, hasSetOff: hasSetOff, at: time)
            // Not when leaving: those change at the Leave-by time, when nothing may be there to update them.
            let detail = { NextStepWords(ride, realtime: realtime, places: places, presence: presence, hasSetOff: hasSetOff, at: time).detail }
            switch step.kind {
            case .leave(let start):
                return Step(name: "Must \(start.leaving.lowercasedFirst)", date: step.date,
                            detail: "Leave at \((plan.leaveBy ?? step.date).time) for the \(plan.departure.time)", symbol: .walk)
            case .board(let leg):
                let train = legs[leg].isBus ? "Bus leaves" : leg > 0 ? "Next train leaves" : "Train leaves"
                return Step(name: train, date: step.date, detail: detail(), symbol: legs[leg].isBus ? .bus : .train)
            case .getOff(let leg, let isNext):
                let name = !isNext || presence == .elsewhere ? "To \(legs[leg].destination.name)" : leg == legs.count - 1 ? "Get off next" : "Change next"
                return Step(name: name, date: step.date, detail: detail(), symbol: legs[leg].isBus ? .bus : .train)
            case .walk(let finish): return Step(name: "Walk to \(finish.nameInSentence)", date: step.date, detail: detail(), symbol: .walk)
            case .arrived: return Step(name: "Arrived", date: step.date, detail: "At \(plan.finish?.nameInSentence ?? last)", symbol: .arrived)
            }
        }

        if words.needsAnotherTrain {
            (self.step, next) = (Step(name: words.title, date: plan.departure, detail: words.detail, symbol: .trouble), nil)
        } else {
            let first = step(at: now)
            self.step = first
            next = first.symbol == .arrived ? nil : step(at: first.date.nextMinute)
        }
        stops = [plan.leaveBy.map { Stop(name: "Leave", date: $0) }, Stop(name: legs[0].isBus ? "Bus" : "Train", date: plan.departure),
                 Stop(name: plan.finish?.name ?? last, date: plan.arrival)].compactMap(\.self)
        line = legs[ride.currentLeg(at: now) ?? 0].line
        news = words.warning ?? words.delay
        isWarning = words.warning != nil
        measuredAt = ride.delay(at: now)?.measuredAt
    }

    /// When `step` has passed and `next` takes its place. The Last call lasts through its minute.
    public var changesAt: Date { step.date.nextMinute }

    /// iOS limits how often the Watch gets a new one, so a check that finds the same delay counts only every five minutes.
    public func isNews(after old: JourneyCard) -> Bool {
        guard (step, next, stops, line, isWarning) == (old.step, old.next, old.stops, old.line, old.isWarning) else { return true }
        guard let measuredAt, let last = old.measuredAt else { return news != old.news }
        return news != old.news && measuredAt.timeIntervalSince(last) >= 300
    }
}

/// A Journey that should have a Live Activity, and from when.
public struct LiveJourney: Sendable, Hashable, Identifiable {
    /// The Option's for one you follow, or the `RoutineJourney`'s.
    public let id: String
    public let start: Date
    public let card: JourneyCard
    /// The Reminder's Journey, when it isn't one you follow.
    public let journey: RoutineJourney?
    /// The last Train is in: it can go once you've had time to walk.
    public let isOver: Bool
    /// When you'd be there.
    public let end: Date
}

extension CommuteState {
    /// iOS counts the ones that haven't started towards how many an app may have, and doesn't say how many that is.
    private static let mostAhead = 2

    /// The Live Activities there should be, the first to start first. At most one has started.
    ///
    /// `started` is the Reminder's Journey whose own has. It stays until you'd be there: leaving moves you, and from
    /// there the Routine has another Journey or none. `position` is where you are, if that's known.
    public func liveJourneys(started: RoutineJourney? = nil, position: Coordinate? = nil, at now: Date) -> [LiveJourney] {
        func live(_ journey: RoutineJourney) -> LiveJourney {
            liveJourney(Ride(journey.option), id: journey.id, from: journey.leaveBy.addingTimeInterval(-RoutineJourney.headStart), journey: journey, at: now)
        }
        var found: [LiveJourney] = []
        if let ride {
            // You asked for this one, so it needn't wait until you're about to leave.
            let isNear = ride.option.departure.timeIntervalSince(now) <= Ride.followedAhead
            let leave = Plan(ride, realtime: realtime, places: places).leaveBy ?? ride.option.departure
            found = [liveJourney(ride, id: ride.option.id, from: isNear ? now : leave.addingTimeInterval(-RoutineJourney.headStart), journey: nil, at: now)]
        } else if let started, !started.isCovered(by: choice) {
            let latest = live(routineJourneys.first { $0.id == started.id } ?? started), option = started.option
            // You're there, or its Train went without you.
            let isMoot = position.map { places.isAt(started.destination, $0, in: schedule) || now > option.departure && places.isAt(started.start, $0, in: schedule) } ?? false
            if now < latest.end, !isMoot { found = [latest] }
        }
        let busyUntil = found.first?.end ?? now
        let ahead = routineJourneys.filter { $0.id != found.first?.id && !$0.isCovered(by: choice) && $0.leaveBy > busyUntil }.prefix(Self.mostAhead)
        return found + ahead.map(live)
    }

    private func liveJourney(_ ride: Ride, id: String, from start: Date, journey: RoutineJourney?, at now: Date) -> LiveJourney {
        let plan = Plan(ride, realtime: realtime, places: places), start = max(start, now)
        let isOver = ride.progress(at: now) == .arrived
        // One that starts later opens on what's next then.
        let card = JourneyCard(ride, realtime: realtime, places: places, presence: presence, hasSetOff: journey == nil && hasSetOff(at: now), at: start)
        return LiveJourney(id: id, start: start, card: card, journey: journey, isOver: isOver, end: plan.arrival)
    }
}
