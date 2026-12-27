import Foundation

/// Where the app expects you to be going from `from` on, for the widget to show without working it out itself.
/// It holds no position.
public struct ExpectedTrip: Sendable, Hashable, Codable {
    public let from: Date
    public let ends: TripEnds
    /// Which saved Spots those are, for their Walks. An address you didn't save isn't kept.
    public let start, destination: Spot?
    public var trip: Trip? { ends.trip }

    var withoutPaths: ExpectedTrip { ExpectedTrip(from: from, ends: ends, start: start?.withoutPath, destination: destination?.withoutPath) }
}

extension [ExpectedTrip] {
    /// Nil before the first, when there's nothing from the app to go by.
    public func current(at time: Date) -> ExpectedTrip? { last { $0.from <= time } }

    /// Each once, soonest first.
    public func trips(from now: Date) -> [Trip] {
        var trips: [Trip] = []
        for expected in [current(at: now)].compactMap(\.self) + filter({ $0.from > now }) {
            if let trip = expected.trip, !trips.contains(trip) { trips.append(trip) }
        }
        return trips
    }

    /// With what you picked on the widget in front, for as long as a pick lasts.
    public func picking(_ picked: ExpectedTrip, at time: Date) -> [ExpectedTrip] {
        let end = time.addingTimeInterval(CommuteState.pickLifetime)
        return [picked.starting(.distantPast)] + [current(at: end)].compactMap { $0?.starting(end) } + filter { $0.from > end }
    }

    /// For the Lock Screen, which has no room to ask: `other` wherever the app would.
    public func filled(with other: ExpectedTrip?) -> [ExpectedTrip] {
        map { expected in expected.trip == nil ? other?.starting(expected.from) ?? expected : expected }
    }
}

/// The saved Spots to pick from on the widget, each with the Station you'd leave from.
extension ExpectedTrip: Identifiable {
    /// The Spot's own, so a tap finds the same one after the list has changed.
    public var id: String {
        switch destination {
        case .address(let place): "\(place.station) \(place.address)"
        case .station(let id): id
        case nil: ends.destination ?? ""
        }
    }

    /// The most a widget has room for.
    static let mostDestinations = 6

    /// Without the app's answer: from home, or to home from work.
    public static func destinations(_ places: Places) -> [ExpectedTrip] {
        list(places) { _ in nil }
    }

    fileprivate static func list(_ places: Places, from start: (Station.ID) -> Station.ID?) -> [ExpectedTrip] {
        let usual = [places.usualEnds.origin, places.usualEnds.destination].compactMap(\.self)
        let destinations = places.saved.prefix(mostDestinations).compactMap { spot -> ExpectedTrip? in
            let destination = places.station(for: spot)
            guard let origin = start(destination) ?? usual.first(where: { $0 != destination }) else { return nil }
            return ExpectedTrip(from: .distantPast, ends: TripEnds(from: origin, to: destination), start: nil, destination: spot)
        }
        return Array(destinations)
    }
}

extension ExpectedTrip {
    /// How far ahead they go. The app works them out again whenever it runs, which is daily or so.
    public static let length: TimeInterval = 129_600
    /// Where you were seen says nothing after this, when the app wouldn't know that you'd moved. Long enough to
    /// outlast a short visit, short enough that a morning at home doesn't decide the evening.
    static let seenLifetime: TimeInterval = 7_200

    /// For a widget that has none from the app: by the time of day.
    public static func unseen(_ places: Places, from now: Date) -> [ExpectedTrip] {
        list(from: now, changes: []) { ExpectedTrip(from: $0, ends: places.lastGuess(from: .unknown, at: $0), start: nil, destination: nil) }
    }

    fileprivate static func list(from now: Date, changes: [Date], expected: (Date) -> ExpectedTrip) -> [ExpectedTrip] {
        let calendar = Schedule.calendar, end = now.addingTimeInterval(length)
        let hours = [Places.morning.lowerBound, Places.morning.upperBound].flatMap { hour in
            (0...2).compactMap { calendar.date(bySettingHour: hour, minute: 0, second: 0, of: calendar.date(byAdding: .day, value: $0, to: now)!) }
        }
        // The first has held for a while, so the same answer a minute later is the same value.
        var expectedTrips = [expected(now).starting(.distantPast)]
        for next in Set(changes + hours).filter({ $0 > now && $0 < end }).sorted().map(expected) where next.starting(.distantPast) != expectedTrips[expectedTrips.count - 1].starting(.distantPast) {
            expectedTrips.append(next)
        }
        return expectedTrips
    }

    fileprivate func starting(_ date: Date) -> ExpectedTrip { ExpectedTrip(from: date, ends: ends, start: start, destination: destination) }
}

extension CommuteState {
    /// What the widget can offer from `position`, leaving out where you are.
    public func destinations(from position: Coordinate?) -> [ExpectedTrip] {
        ExpectedTrip.list(places) { destination in position.flatMap { startingStation(to: destination, from: $0) } }.filter { offered in
            guard let position, let spot = offered.destination else { return true }
            return !places.isAt(spot, position, in: schedule)
        }
    }

    /// What the list would show from `time` on if you stayed at `position`: what you picked while that lasts, a
    /// Reminder's destination when it's near, or else the Last guess. `followsMoves` is whether the app would
    /// know if you left.
    public func expectedTrips(from time: Date, at fix: Fix?, followsMoves: Bool) -> [ExpectedTrip] {
        let picksEnd = hasPicks || !followsLocation ? pickedAt.addingTimeInterval(Self.pickLifetime) : .distantPast
        // To the quarter hour, or it would be news with every fix.
        let seenEnd = fix.map { Date(timeIntervalSince1970: ($0.time.addingTimeInterval(ExpectedTrip.seenLifetime).timeIntervalSince1970 / 900).rounded(.up) * 900) }
        let spare = Double(places.minutesToSpare) * 60
        let changes = routineJourneys.flatMap { [$0.leaveBy.addingTimeInterval(-RoutineJourney.guessAhead), $0.leaveBy.addingTimeInterval(spare)] }
        var starts: [Station.ID: Station.ID?] = [:]

        func saved(_ spot: Spot?) -> Spot? {
            guard case .address = spot else { return spot }
            return spot.flatMap { places.isSaved($0) ? places.current($0) : nil }
        }
        // Picked on the widget, with the app not on screen to see where you are.
        var picked = ends
        if startPick == nil, destinationPick != nil, let position = fix?.coordinate, let destination = ends.destination {
            picked.origin = startingStation(to: destination, from: position) ?? ends.origin
        }
        return ExpectedTrip.list(from: time, changes: changes + [picksEnd, seenEnd].compactMap(\.self)) { date in
            if date < picksEnd { return ExpectedTrip(from: date, ends: picked, start: saved(startPick), destination: saved(destinationPick)) }
            let position = followsMoves || seenEnd.map { date < $0 } == true ? fix?.coordinate : nil
            let journey = expectedJourney(at: date, from: position)
            let ends = guess(at: date, expecting: journey, from: position) { station in
                if let known = starts[station] { return known }
                let start = position.flatMap { startingStation(to: station, from: $0) }
                if position != nil { starts[station] = .some(start) }
                return start
            }
            return ExpectedTrip(from: date, ends: ends, start: saved(journey?.start), destination: saved(journey?.destination))
        }
    }
}
