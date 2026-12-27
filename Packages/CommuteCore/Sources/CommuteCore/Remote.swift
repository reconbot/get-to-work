import Foundation

/// What the iPhone and the Watch tell each other, besides the `Choice` of a Ride. The iPhone works out your
/// Routine; the Watch shows its copy, and what you tap there is sent back. For all of it, the newest wins.

/// Where you asked to go and to start from.
public struct Picks: Sendable, Hashable, Codable {
    public let destination, start: Spot?
    /// Set when you turned round a Trip you hadn't picked.
    public let ends: TripEnds?
    public let madeAt: Date

    /// How long the app goes by them.
    public static let lifetime = CommuteState.pickLifetime

    /// Made on the widget, which leaves where you start from to the app.
    public static func widget(_ destination: Spot, at now: Date) -> Picks { Picks(destination: destination, start: nil, ends: nil, madeAt: now) }

    /// For the other device, which has only your saved addresses: another goes as its Station.
    public func shared(_ places: Places) -> Picks {
        func shared(_ spot: Spot?) -> Spot? { spot.map { places.isSaved($0) ? $0.withoutPath : .station(places.station(for: $0)) } }
        return Picks(destination: shared(destination), start: shared(start), ends: ends, madeAt: madeAt)
    }
}

/// You're not going this time, as you said on the Watch.
public struct Skip: Sendable, Hashable, Codable {
    public let journeyID: RoutineJourney.ID
    public let reminderID: Reminder.ID
    public let day, madeAt: Date

    public init(_ journey: RoutineJourney, at time: Date) {
        (journeyID, reminderID, day, madeAt) = (journey.id, journey.reminderID, journey.by, time)
    }
}

extension [Skip] {
    /// Those the iPhone may not have heard of yet, with this one.
    public func adding(_ skip: Skip) -> [Skip] {
        filter { $0.journeyID != skip.journeyID && skip.madeAt.timeIntervalSince($0.madeAt) < Expectations.lookAhead } + [skip]
    }
}

/// What the iPhone expects of you, for the Watch to show.
public struct Expectations: Sendable, Hashable, Codable {
    static let lookAhead: TimeInterval = 172_800
    public let journeys: [RoutineJourney]
    public let trips: [ExpectedTrip]
    public let madeAt: Date

    public init(_ journeys: [RoutineJourney], _ trips: [ExpectedTrip], at now: Date) {
        self.journeys = journeys.filter { $0.leaveBy.timeIntervalSince(now) < Self.lookAhead }.map(\.withoutPaths)
        self.trips = trips.map(\.withoutPaths)
        madeAt = now
    }

    /// The iPhone said this before it heard of the later ones of `skips`.
    func journeys(without skips: [Skip]) -> [RoutineJourney] {
        journeys.filter { journey in !skips.contains { $0.journeyID == journey.id && $0.madeAt > madeAt } }
    }
}

extension Spot {
    /// The Watch draws no map, and what it's sent has a size limit.
    public var withoutPath: Spot {
        guard case .address(var place) = self else { return self }
        place.walk = Walk(duration: place.walk.duration, path: [], isMeasured: place.walk.isMeasured)
        return .address(place)
    }
}

extension CommuteState {
    /// You picked something on the other device. Older than the last pick, it changes nothing.
    public mutating func received(_ latest: Picks, at time: Date) {
        guard latest.madeAt > picks?.madeAt ?? .distantPast else { return }
        // It would be over here by now too.
        if time.timeIntervalSince(latest.madeAt) < Self.pickLifetime {
            if let ends = latest.ends { choose(ends, at: time) } else { pick(latest.destination, from: latest.start, at: time) }
        }
        picks = latest
    }

    /// The Watch's copy of what the iPhone works out.
    public mutating func received(_ latest: Expectations, without skips: [Skip], at time: Date) {
        told = latest.trips
        expect(latest.journeys(without: skips), at: time)
    }
}
