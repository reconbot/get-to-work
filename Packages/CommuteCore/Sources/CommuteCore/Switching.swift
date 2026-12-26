import Foundation

/// A Ride the app put in place of one you couldn't make (docs/adr/0009-a-journey-outlives-its-trains.md).
public struct Switch: Sendable, Hashable, Codable {
    public enum Reason: String, Sendable, Codable {
        case canceled
        /// It's Out of reach, or left without you.
        case missed
        /// The Train you're on gets in too late for the next.
        case missedChange
    }

    public let reason: Reason
    /// The Train you couldn't make.
    public let departure: Date
    public let headsign: String
    /// The first leg that's new. The ones before it stay as they were.
    public let leg: Int
    /// The next subway Train on the same line, a few minutes later, isn't worth a tap on the wrist.
    /// Optional because Rides saved before it lack it.
    var isRoutine: Bool? = nil
}

extension CommuteState {
    /// How long after the Train you can't make another still counts as the next.
    private static let longestGap: TimeInterval = 21_600
    /// Getting in this much later is news, however frequent the Trains are.
    private static let newsworthy: TimeInterval = 600
    /// Around the start of a leg, in metres. Further off you may be on another Train, or meeting someone.
    private static let nearby = 1_000.0

    /// Only for what's known: with no position or Realtime Feed to go by, the Ride stays.
    func switched(_ ride: Ride, chosenAt: Date, at time: Date) -> (ride: Ride, switch: Switch)? {
        guard let trouble = trouble(with: ride, chosenAt: chosenAt, at: time) else { return nil }
        let legs = ride.option.legs, kept = legs[..<trouble.leg], old = legs[trouble.leg]
        guard let option = next(after: old, following: kept.last.map { ride.expected($0.calls[$0.calls.count - 1], leg: trouble.leg - 1).arrival },
                                to: legs[legs.count - 1].destination.id, instead: legs[trouble.leg...], at: time) else { return nil }
        // The way there is still the same.
        var rest = option.legs
        rest[0].walk = old.walk
        var new = Ride(Option(legs: kept + rest), keeping: trouble.leg, of: ride)
        if let realtime { new.update(from: realtime) }
        let isRoutine = old.system == .subway && option.legs[0].line == old.line && new.arrival.timeIntervalSince(ride.arrival) < Self.newsworthy
        return (new, Switch(reason: trouble.reason, departure: old.departure, headsign: old.headsign, leg: trouble.leg, isRoutine: isRoutine ? true : nil))
    }

    private func trouble(with ride: Ride, chosenAt: Date, at time: Date) -> (reason: Switch.Reason, leg: Int)? {
        let outlook = Outlook(ride.option, realtime: realtime), legs = ride.option.legs
        switch ride.progress(at: now) {
        case .waiting:
            // All of it, as another first Train may do better.
            if outlook.isCanceled { return (.canceled, 0) }
            let plan = Plan(ride, realtime: realtime, places: places)
            // One you chose too late to walk to is one you know better about.
            guard isStill(near: legs[0].origin, orAt: plan.start?.place, at: time), let leaveBy = plan.leaveBy,
                  leaveBy.addingTimeInterval(Double(places.minutesToSpare) * 60) >= chosenAt,
                  outlook.isOutOfReach(from: position(at: time), places: places, at: now) else { return nil }
            return (.missed, 0)
        case .changing(_, let leg):
            return outlook.legs[leg].isCanceled ? (.canceled, leg) : nil
        case .riding(let leg, _, _):
            if presence == .elsewhere, isStill(near: legs[leg].origin, orAt: leg == 0 ? places.place(at: legs[0].origin.id) : nil, at: time) { return (.missed, leg) }
            guard presence != .elsewhere, leg + 1 < legs.count else { return nil }
            if outlook.legs[leg + 1].isCanceled { return (.canceled, leg + 1) }
            // Until the Feed has the second Train, it may be waiting for yours.
            return outlook.legs[leg + 1].isLive && ride.mayMissChange ? (.missedChange, leg + 1) : nil
        case .arrived: return nil
        }
    }

    private func isStill(near station: Station, orAt place: Place?, at time: Date) -> Bool {
        guard let position = position(at: time), !isMoving else { return false }
        return position.metres(to: station.coordinate) < Self.nearby || place.map { position.metres(to: $0.coordinate) < Self.nearby } ?? false
    }

    /// The Option that gets in first, of those that leave after `old` and you can still make.
    private func next(after old: Option.Leg, following arrival: Date?, to destination: Station.ID, instead: ArraySlice<Option.Leg>, at time: Date) -> Option? {
        let earliest = max(now, arrival?.addingTimeInterval(old.walk ?? TimeInterval(Schedule.changeTime)) ?? old.departure, arrival == nil ? old.departure : .distantPast)
        let position = position(at: time)
        let trip = Trip(from: old.origin.id, to: destination)
        // From further back, as one due before then may be running late.
        let (late, gap) = trip.needsConnections ? (1_800, 5_400) : (Outlook.mostLate, Self.longestGap)
        return schedule.options(for: trip, leaving: earliest.addingTimeInterval(-late)...earliest.addingTimeInterval(gap))
            .map { Outlook($0, realtime: realtime) }
            .filter { outlook in
                guard outlook.departure >= earliest, !outlook.hasLeft(at: now), !outlook.isCanceled, !outlook.mayMissChange,
                      outlook.id != Option(legs: Array(instead)).id else { return false }
                return arrival != nil || isInTime(outlook, from: position, late: old)
            }
            .min { ($0.arrival, $1.departure) < ($1.arrival, $0.departure) }?.option
    }

    /// Whether you can walk to it with all your Minutes to spare, or have set off already.
    private func isInTime(_ outlook: Outlook, from position: Coordinate?, late old: Option.Leg) -> Bool {
        let plan = Plan(outlook, places: places)
        guard let start = plan.start, let leaveBy = plan.leaveBy else { return true }
        let station = outlook.option.legs[0].origin
        if let position, start.isBehind(position, headingFor: station) { return true }
        // With no position, you've most likely left once it was time to.
        if position == nil, let was = Plan(Outlook(Option(legs: [old]), realtime: realtime), places: places).leaveBy, now > was { return true }
        return leaveBy >= now
    }
}
