import Foundation

/// A Ride's next step in words, for every screen that shows a Ride: the iPhone, the Watch and the widget.
public struct NextStepWords: Sendable, Hashable {
    /// What the number is: "To Grand Central", "Must leave home in".
    public let title: String
    /// Minutes, a time of day when a count would be long, or a cross when there's nothing to wait for.
    public let big: String
    public let unit: String
    /// "Arrives 2:09, work 2:19".
    public let detail: String
    /// The step and the end of the Journey, for a screen with room for both. Empty when you need another Train.
    public let times: [Time]
    /// All of it in one line: "8 stops left, next is Harlem-125 St".
    public let sentence: String
    /// How far to trust the arrival, and what it's based on: "About 4 min late, by GPS at 5:34 PM".
    public let delay: String
    /// The Train you're waiting for, or one after it, isn't running.
    public let needsAnotherTrain: Bool
    /// The Train is canceled, or late enough to miss the next one. `delay` says which.
    public let isTrainInTrouble: Bool
    /// For the ways it can go wrong: trouble with the Train, or one you follow but aren't on.
    public let warning: String?

    public struct Time: Sendable, Hashable {
        public let name: String
        public let date: Date
        public let detail: String
    }

    /// `hasSetOff` once you're out of the door, so there's no more to say about leaving.
    public init(_ ride: Ride, realtime: Realtime?, places: Places, presence: Boarding.Presence?, hasSetOff: Bool = false, at now: Date) {
        let plan = Plan(ride, realtime: realtime, places: places)
        let step = NextStep(ride, plan: plan, hasSetOff: hasSetOff, at: now), outlook = Outlook(ride.option, realtime: realtime)
        let legs = ride.option.legs, isElsewhere = presence == .elsewhere
        let minutes = step.date.minutes(from: now), countdown = step.date.countdown(from: now)
        let count: Int? = (1..<100).contains(minutes) ? minutes : nil
        /// "Train leaves in 5 min", "Train leaves at 7:51", or "Train leaves" and "Now".
        func lead(_ words: String) -> String { minutes < 1 ? words : "\(words) \(count == nil ? "at" : "in")" }
        var number = count.map { ("\($0)", "min") } ?? (minutes < 1 ? "Now" : step.date.time, "")
        let last = legs[legs.count - 1].destination.name
        // The last Station's own time, when the end of the Journey is further on.
        let end = plan.finish.map { "\($0.nameInSentence)\u{a0}\(plan.arrival.time)" }
        let endTime = if let finish = plan.finish {
            Time(name: finish.name, date: plan.arrival, detail: "\(last) \(plan.trainArrival.time)")
        } else {
            Time(name: last, date: plan.trainArrival, detail: plan.trainArrival.countdown(from: now))
        }
        let missing = (outlook.legs.firstIndex(where: \.isCanceled)).map { legs[$0].noun } ?? "train"
        let trouble = outlook.isCanceled ? "This \(missing) is canceled" : ride.mayMissChange ? "You may miss your change" : nil
        isTrainInTrouble = trouble != nil
        delay = outlook.isCanceled ? "This \(missing) is canceled" : ride.mayMissChange ? "Running late: you may miss your change" : ride.delayWords(at: now)
        var warning = trouble
        let waitingFor: Int? = switch step.kind {
        case .leave: 0
        case .board(let leg): leg
        case .getOff, .walk, .arrived: nil
        }
        let canceled = waitingFor.flatMap { outlook.legs[$0...].firstIndex(where: \.isCanceled) }.map { legs[$0] }
        needsAnotherTrain = canceled != nil

        switch step.kind {
        case _ where canceled != nil:
            title = "Pick another train"
            number = ("✕", "")
            detail = canceled.map { "The \($0.name(at: $0.departure.time))" } ?? ""
            times = []
            sentence = detail
        case .leave(let start):
            // The count is to the Last call, and the words say when to leave with your Minutes to spare.
            let leaveBy = plan.leaveBy ?? step.date, isTime = leaveBy.minute <= now.minute
            let rest = "for the \(legs[0].mention(at: outlook.departure.time)), \(end ?? "\(last) \(plan.trainArrival.time)")"
            if minutes < 1 {
                title = "\(start.leaving) now"
                detail = "Last call \(rest)"
            } else if count != nil {
                title = "Must \(start.leaving.lowercasedFirst) in"
                detail = "\(isTime ? "Leave now" : "Leave at \(leaveBy.time)") \(rest)"
            } else {
                title = "\(start.leaving) at"
                number = (leaveBy.time, "")
                detail = "Last call \(step.date.time) \(rest)"
            }
            times = [Time(name: start.leaving, date: leaveBy, detail: minutes < 1 ? "Last call" : "Must leave \(countdown)"), endTime]
            sentence = "\(start.leaving) \(isTime ? "now" : "at \(leaveBy.clock)"), by \(step.date.clock) at the latest"
        case .board(let leg):
            let origin = legs[leg].origin.name, track = outlook.trackWords(leg: leg)
            let leaves = legs[leg].leaves(isNext: leg > 0)
            title = lead(leaves)
            detail = (["The \(step.date.time) from \(origin)", track].compactMap(\.self)).joined(separator: ", ")
            times = [Time(name: leaves, date: step.date, detail: countdown), endTime]
            if leg > 0 {
                let next = legs[leg].name(at: legs[leg].departure.clock)
                sentence = legs[leg].walk == nil ? "Change at \(origin) to the \(next)" : "Walk to \(origin) for the \(next)"
            } else {
                var words = "Leaves \(origin) \(countdown)"
                if case .posted(let name) = outlook.legs[0].track { words += ", track \(name)" }
                // Past the Leave-by time, if you've a Walk at all.
                sentence = plan.start != nil && now < plan.departure ? "Walk to \(origin). \(words)" : words
            }
        case .getOff(let leg, let isNext):
            let station = legs[leg].destination.name, isLast = leg == legs.count - 1
            let ahead = ride.stops(at: now).filter { $0.leg == leg && !$0.isPassed }, next = ahead.first
            let nextName = next?.station.name ?? station
            let first = Time(name: isNext && !isElsewhere ? (isLast ? "Get off next" : "Change next") : station,
                             date: step.date, detail: isNext ? countdown : "\(countdown), \(ahead.count) stations")
            if isElsewhere {
                title = lead("Gets to \(station)")
                detail = "Arrives \(step.date.time)"
                warning = warning ?? "You're not on this \(legs[leg].noun)"
                // Someone else's Train doesn't end with your Walk.
                times = isNext ? [first] : [first, Time(name: "Next station", date: next?.time ?? step.date, detail: nextName)]
                sentence = "You're not on this \(legs[leg].noun). Its next stop is \(nextName)"
            } else {
                title = isNext ? (isLast ? "Get off next" : "Change next") : "To \(station)"
                detail = (["\(isNext ? station : "Arrives") \(step.date.time)", isLast ? end : nil].compactMap(\.self)).joined(separator: ", ")
                if isLast {
                    times = [first] + (plan.finish.map { [Time(name: $0.name, date: plan.arrival, detail: $0.place.walk.line)] } ?? [])
                } else {
                    times = [first, endTime]
                }
                sentence = isNext ? "Get off at the next stop, \(nextName)" : "\(ahead.count) stops left, next is \(nextName)"
            }
        case .walk(let finish) where !isElsewhere:
            title = "Walk to \(finish.nameInSentence)"
            detail = "\(finish.name) at \(step.date.time)"
            times = [endTime]
            sentence = plan.finish.map { "\($0.place.walk.line) to \(finish.nameInSentence)" } ?? "Arrived"
        case .arrived where !isElsewhere:
            title = "Arrived at \(plan.finish?.nameInSentence ?? last)"
            number = (plan.arrival.time, "")
            detail = "You're there"
            times = [endTime]
            sentence = "Arrived"
        case .walk, .arrived:
            title = "Arrived at \(last)"
            number = (plan.trainArrival.time, "")
            detail = "The \(legs[0].departure.time) is in"
            times = [Time(name: last, date: plan.trainArrival, detail: "Arrived")]
            sentence = "Arrived"
        }
        (big, unit) = number
        self.warning = warning
    }
}

extension String {
    var lowercasedFirst: String { prefix(1).lowercased() + dropFirst() }
}

extension Option.Leg {
    /// "Train leaves", "40 bus leaves", or "Next train leaves" after a change.
    func leaves(isNext: Bool) -> String { "\(lineName ?? (isNext ? "Next \(noun)" : kind)) leaves" }
}

private extension Ride {
    func delayWords(at now: Date) -> String {
        guard let delay = delay(at: now) else { return "Scheduled time" }
        let minutes = Int(bounded: (delay.seconds / 60).rounded())
        let when = "\(delay.source == .position ? "by GPS at" : "as of") \(delay.measuredAt.clock)"
        return switch minutes {
        case ..<(-1): "About \(-minutes) min early, \(when)"
        case 2...: "About \(minutes) min late, \(when)"
        default: "On time, \(when)"
        }
    }
}

extension Outlook {
    /// One Train of it in a list, beside a tag with its `kind`: "5:20 from Fulton St" or "5:35 to Wassaic, 4 min late, track 16".
    /// It says where from after a change, or when `namesStart`, and otherwise where the Train is going if `namesEnd`.
    public func trainWords(leg index: Int, namesStart: Bool = false, namesEnd: Bool = false) -> String {
        let leg = option.legs[index], time = legs[index].departure.time
        let place = index > 0 || namesStart ? " from \(leg.origin.name)" : namesEnd ? " to \(leg.headsign)" : ""
        return (["\(time)\(place)"] + statusWords(leg: index)).joined(separator: ", ")
    }

    /// "4 min late" and "track 16", or "canceled". A bus without live times says so, as the Train beside it may have them.
    public func statusWords(leg index: Int) -> [String] {
        guard option.legs[index].system.hasRealtime else { return ["scheduled"] }
        if legs[index].isCanceled { return ["canceled"] }
        let late = minutesLate(leg: index)
        return [late == 0 ? nil : late > 0 ? "\(late) min late" : "\(-late) min early", trackWords(leg: index)].compactMap(\.self)
    }

    /// "track 16" once it's posted, and "planned track 16" until then.
    public func trackWords(leg: Int) -> String? {
        if option.legs[leg].isBus { return nil }
        return switch legs[leg].track {
        case .posted(let track): "track \(track)"
        case .planned(let track): "planned track \(track)"
        case nil: nil
        }
    }
}

extension Walk {
    /// "8 min walk", or "About 9 min walk" when it's only a guess.
    public var line: String { "\(isMeasured ? "" : "About ")\(minutes) min walk" }
}
