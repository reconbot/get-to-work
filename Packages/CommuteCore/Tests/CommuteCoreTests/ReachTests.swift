@testable import CommuteCore
import Foundation
import Testing

/// Choosing among the Stations around each end.
@Suite struct ReachTests {
    private static let morning = at("2026-12-23 06:00")
    private let merged = try! Schedule(merging: [schedule, SystemTests().subway])

    private func place(_ name: String, by id: Station.ID, metresNorth: Double = 200, using own: Station.ID? = nil) -> Place {
        let there = merged.station(id)!.coordinate
        return Place(name: name, address: "1 Main St", coordinate: Coordinate(latitude: there.latitude + metresNorth / 111_320, longitude: there.longitude),
                     station: merged.station(own ?? id)!)
    }

    private func state(work: Place? = nil) -> CommuteState {
        CommuteState(schedule: merged, places: Places(home: place("Home", by: "74"), work: work ?? place("Work", by: "1")), at: Self.morning)
    }

    private func answer(_ state: inout CommuteState) throws {
        let search = try #require(state.search)
        state.found(search.options(in: merged), for: search, at: state.now)
    }

    @Test func aPlaceReachesItsOwnStationAndOthersNearby() throws {
        let trip = try #require(state().trip)
        let reach = state().reach(of: trip, at: Self.morning)
        #expect(reach.ends.first?.station == "1" && reach.ends.contains { $0.station == "subway:631" })
        #expect(reach.ends.allSatisfy { $0.walk <= Walk.longest })
        #expect(Set(reach.ends.map(\.station)).count == reach.ends.count)
    }

    @Test func aStationYouPickedIsTheOnlyOne() throws {
        var state = state()
        state.go(to: .station("subway:418"), at: Self.morning)
        let trip = try #require(state.trip)
        #expect(state.reach(of: trip, at: Self.morning).ends == [Schedule.Reach(station: "subway:418")])
    }

    @Test func aTrainCanTakeYouToAnotherStationThanTheNearest() throws {
        var state = state()
        // Its own Station has no Train in this Schedule that gets there from home.
        let library = place("Library", by: "subway:418", using: "subway:418")
        state.go(to: .address(library), at: Self.morning)
        try answer(&state)
        let outlook = try #require(state.upcoming.first)
        let plan = Plan(outlook, places: state.places)
        #expect(plan.finish?.place.name == "Library" && plan.start?.place.role == .home)
        #expect(plan.arrival > outlook.arrival)
    }

    @Test func theUsualTrainsAreThereBeforeTheSearchIsDoneAndAfter() throws {
        var state = state()
        let before = state.upcoming
        #expect(!before.isEmpty && state.search != nil)
        try answer(&state)
        #expect(state.search == nil && Set(before.map(\.id)).isSubset(of: state.upcoming.map(\.id)))
        // It stays right for an hour.
        state.tick(to: Self.morning + 59 * 60)
        #expect(state.search == nil)
        state.tick(to: Self.morning + 62 * 60)
        #expect(state.search != nil)
    }

    @Test func anotherStationHasToSaveTenMinutes() throws {
        let option = try #require(schedule.options(for: usualTrip, leaving: Self.morning...Self.morning + 7_200).first)
        let elsewhere = Station(id: "x", name: "Elsewhere", coordinate: option.legs[0].origin.coordinate)
        func other(sooner minutes: Double) -> Option {
            let leg = option.legs[0]
            var calls = leg.calls
            calls[0] = Option.Call(station: elsewhere, arrival: calls[0].arrival, departure: calls[0].departure)
            let last = calls[calls.count - 1]
            calls[calls.count - 1] = Option.Call(station: last.station, arrival: last.arrival - minutes * 60, departure: last.departure - minutes * 60)
            return Option(legs: [Option.Leg(train: "other", headsign: leg.headsign, line: leg.line, isPeak: leg.isPeak, track: leg.track, mayLeaveEarly: false, calls: calls)])
        }
        let reach = Reaches(starts: [.init(station: usualTrip.origin), .init(station: "x")], ends: [.init(station: usualTrip.destination)], from: nil)
        #expect(reach.betterThan([option], among: [other(sooner: 9)], realtime: nil).isEmpty)
        #expect(reach.betterThan([option], among: [other(sooner: 10)], realtime: nil).count == 1)
        // A longer walk uses up what the Train saves.
        let further = Reaches(starts: [.init(station: usualTrip.origin), .init(station: "x", walk: 300)], ends: reach.ends, from: nil)
        #expect(further.betterThan([option], among: [other(sooner: 12)], realtime: nil).count == 1)
        #expect(further.betterThan([option], among: [option], realtime: nil).isEmpty)
    }

    @Test func aFewStepsDontStartTheSearchAgain() {
        func reach(_ metres: Double) -> Reaches {
            Reaches(starts: [], ends: [], from: Coordinate(latitude: 41 + metres / 111_320, longitude: -73.8))
        }
        #expect(reach(0).isLike(reach(300)) && !reach(0).isLike(reach(500)))
    }

    @Test func aStationYouPickedNearHomeIsNotAWalkHome() {
        var state = state()
        let nearby = Station(id: "next", name: "Next", coordinate: place("", by: "74", metresNorth: 900).coordinate)
        #expect(state.places.end(at: nearby)?.place.role == .home)
        state.go(to: .station("next"), at: Self.morning)
        #expect(state.places.end(at: nearby) == nil)
        // Too far to walk.
        #expect(state.places.end(at: merged.station("116")!) == nil)
    }

    @Test func aRideToAnotherStationNearbyKeepsTheAddress() throws {
        var state = state()
        state.go(to: .address(place("Library", by: "subway:418")), at: Self.morning)
        try answer(&state)
        let option = try #require(state.upcoming.first?.option)
        state.received(Choice(Ride(option), at: Self.morning), at: Self.morning)
        #expect(state.destinationPick != nil && state.ride?.option == option)
    }
}
