import CommuteCore
import Foundation

/// A Ride's next step as one number to read at a glance. The Watch and the widget share it.
struct NextStepWords {
    /// What the number is: "To Grand Central", "Leave home in".
    let title: String
    /// Minutes, or a time of day when a count would be long.
    let big: String
    let unit: String
    /// "Arrives 2:09, work 2:19".
    let detail: String
    /// For the ways it can go wrong: a canceled Train, or one you follow but aren't on.
    let warning: String?

    init(_ ride: Ride, journey: Journey, realtime: Realtime?, presence: Boarding.Presence?, at now: Date) {
        let step = NextStep(ride, journey: journey, at: now), outlook = Outlook(ride.option, realtime: realtime)
        let legs = ride.option.legs
        let minutes = Int((step.date.timeIntervalSince1970 / 60).rounded(.down)) - Int((now.timeIntervalSince1970 / 60).rounded(.down))
        let count: Int? = (1..<100).contains(minutes) ? minutes : nil
        /// "Leave home in 5 min", "Leave home at 7:51", or "Leave home" and "Now".
        func lead(_ words: String) -> String { minutes < 1 ? words : "\(words) \(count == nil ? "at" : "in")" }
        var number = count.map { ("\($0)", "min") } ?? (minutes < 1 ? "Now" : step.date.time, "")
        let last = legs[legs.count - 1].destination.name
        // The last Station's own time, when the end of the Journey is further on.
        let end = journey.finish.map { "\($0.kind.rawValue)\u{a0}\(journey.arrival.time)" }
        var warning = outlook.isCanceled ? "This train is canceled" : ride.mayMissChange ? "You may miss your change" : nil

        switch step.kind {
        case .leave(let start):
            title = lead("Leave \(start.rawValue)")
            detail = "By \(step.date.time) for the \(outlook.departure.time), \(end ?? "\(last) \(journey.trainArrival.time)")"
        case .board(let leg):
            title = lead(leg > 0 ? "Next train" : legs[leg].isBus ? "Bus leaves" : "Train leaves")
            let track: String? = switch outlook.legs[leg].track {
            case _ where legs[leg].isBus: nil
            case .posted(let name): "track \(name)"
            case .planned(let name): "planned track \(name)"
            case nil: nil
            }
            detail = (["The \(step.date.time) from \(legs[leg].origin.name)", track].compactMap(\.self)).joined(separator: ", ")
        case .getOff(let leg, let isNext):
            let station = legs[leg].destination.name, isLast = leg == legs.count - 1
            if presence == .elsewhere {
                title = lead("Gets to \(station)")
                detail = "Arrives \(step.date.time)"
                warning = warning ?? "You're not on this train"
            } else {
                title = isNext ? (isLast ? "Get off next" : "Change next") : "To \(station)"
                let name = isNext ? station : "Arrives"
                detail = (["\(name) \(step.date.time)", isLast ? end : nil].compactMap(\.self)).joined(separator: ", ")
            }
        case .walk(let finish) where presence != .elsewhere:
            title = "Walk to \(finish.rawValue)"
            detail = "\(finish == .home ? "Home" : "Work") at \(step.date.time)"
        case .arrived where presence != .elsewhere:
            title = "Arrived at \(journey.finish?.kind.rawValue ?? last)"
            number = (journey.arrival.time, "")
            detail = "You're there"
        case .walk, .arrived:
            title = "Arrived at \(last)"
            number = (journey.trainArrival.time, "")
            detail = "The \(legs[0].departure.time) is in"
        }
        (big, unit) = number
        self.warning = warning
    }
}
