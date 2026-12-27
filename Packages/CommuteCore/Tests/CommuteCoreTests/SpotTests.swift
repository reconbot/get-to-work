@testable import CommuteCore
import Foundation
import Testing

/// Going somewhere you picked, from where you are or from somewhere you picked.
@Suite struct SpotTests {
    private static let evening = at("2026-12-23 17:00")
    private let whitePlains = schedule.station("74")!.coordinate, grandCentral = schedule.station("1")!.coordinate

    private func home(_ id: Station.ID) -> Place {
        let station = schedule.station(id)!
        return Place(address: "1 Main St", coordinate: station.coordinate, station: station)
    }

    /// Half a mile north of a Station.
    private func address(_ id: Station.ID, _ name: String = "Library") throws -> Place {
        let there = schedule.station(id)!.coordinate
        return try #require(schedule.place(name: name, address: "2 Main St", at: Coordinate(latitude: there.latitude + 0.005, longitude: there.longitude)))
    }

    private func state(_ places: Places? = nil) -> CommuteState {
        CommuteState(schedule: schedule, places: places ?? Places(home: home("74"), work: home("1")), at: Self.evening)
    }

    private func locate(_ state: inout CommuteState, _ position: Coordinate, _ time: Date = evening) {
        state.located(at: Fix(coordinate: position, accuracy: 10, speed: 0, course: nil, time: time), isFirst: true, at: time)
    }

    // MARK: Where from

    @Test func aStationStartsWhereYouAre() {
        var state = state()
        locate(&state, grandCentral)
        state.go(to: .station("116"), at: Self.evening)
        #expect(state.trip == Trip(from: "1", to: "116") && state.destinationPick == .station("116") && state.ride == nil)
        // Away from home and work, it's the nearest.
        state.go(to: nil, at: Self.evening)
        locate(&state, schedule.station("4")!.coordinate)
        state.go(to: .station("74"), at: Self.evening)
        #expect(state.trip == Trip(from: "4", to: "74"))
    }

    @Test func withNoPositionItStartsFromTheUsualTrip() {
        var state = state()
        state.go(to: .station("116"), at: Self.evening)
        #expect(state.trip == Trip(from: "1", to: "116"))
        state.go(to: .address(state.places.home!), at: Self.evening)
        #expect(state.trip == Trip(from: "1", to: "74"))
    }

    @Test func aStartYouPickedKeepsTheDestination() {
        var state = state()
        locate(&state, grandCentral)
        state.start(from: .station("116"), at: Self.evening)
        #expect(state.trip == Trip(from: "116", to: "74"))
        // Another destination keeps the start too.
        state.go(to: .station("4"), at: Self.evening)
        #expect(state.trip == Trip(from: "116", to: "4"))
        state.start(from: nil, at: Self.evening)
        #expect(state.trip == Trip(from: "1", to: "4"))
    }

    @Test func pickingTheOtherEndTurnsTheTripRound() {
        var state = state()
        locate(&state, grandCentral)
        state.start(from: .station("116"), at: Self.evening)
        state.go(to: .station("116"), at: Self.evening)
        #expect(state.trip == Trip(from: "74", to: "116"))
        state.start(from: .station("116"), at: Self.evening)
        #expect(state.trip == Trip(from: "116", to: "74"))
        state.swap(at: Self.evening)
        #expect(state.trip == Trip(from: "74", to: "116"))
    }

    @Test func clearingItGoesBackToTheGuess() {
        var state = state()
        locate(&state, grandCentral)
        let guess = state.ends
        state.go(to: .station("116"), at: Self.evening)
        state.go(to: nil, at: Self.evening)
        #expect(state.ends == guess && !state.hasPicks)
        // Where you are decides again.
        locate(&state, whitePlains, Self.evening + 60)
        #expect(state.ends == TripEnds(from: "74", to: nil))
    }

    @Test func aPickOutlastsLookingAwayForAnHour() {
        var state = state()
        state.go(to: .station("116"), at: Self.evening)
        state.returned(at: Self.evening + 3_000)
        locate(&state, grandCentral, Self.evening + 3_000)
        #expect(state.trip == Trip(from: "1", to: "116"))
        state.returned(at: Self.evening + 3_601)
        locate(&state, grandCentral, Self.evening + 3_602)
        #expect(state.trip == Trip(from: "1", to: "74") && !state.hasPicks)
    }

    @Test func tomorrowKeepsWhatYouPicked() {
        var state = state()
        state.go(to: .address(state.places.home!), at: Self.evening)
        state.planTomorrow(at: Self.evening)
        #expect(state.trip == Trip(from: "1", to: "74") && state.isPlanningTomorrow)
    }

    @Test func withNoHomeYouAreAskedWhereFromOnlyIfNothingSays() {
        var state = state(Places())
        state.go(to: .station("1"), at: Self.evening)
        #expect(state.ends == TripEnds(from: nil, to: "1"))
        locate(&state, whitePlains)
        #expect(state.trip == Trip(from: "74", to: "1"))
    }

    // MARK: An address

    @Test func anAddressCountsItsWalk() throws {
        let library = try address("74")
        #expect(library.station == "74")
        var state = state(Places(home: home("80"), work: home("1")))
        locate(&state, grandCentral)
        state.go(to: .address(library), at: Self.evening)
        let first = try #require(state.upcoming.first), plan = Plan(first, places: state.places)
        #expect(state.trip == Trip(from: "1", to: "74") && state.destination == .address(library))
        #expect(plan.finish?.name == "Library" && plan.finish?.isSaved == false)
        #expect(plan.arrival == plan.trainArrival + Double(library.walk.minutes) * 60)
        // Going the other way, it's where you leave from.
        state.swap(at: Self.evening)
        let back = try #require(state.upcoming.first)
        #expect(Plan(back, places: state.places).start?.name == "Library")
    }

    @Test func anAddressByHomesStationIsNotHome() throws {
        let library = try address("74")
        var state = state()
        locate(&state, grandCentral)
        state.go(to: .address(library), at: Self.evening)
        #expect(state.destination == .address(library))
        state.go(to: .address(state.places.home!), at: Self.evening)
        #expect(state.destination == .address(state.places.home!))
    }

    @Test func aRideKeepsItsAddressWhenYouLookElsewhere() throws {
        let library = try address("116")
        var state = state()
        locate(&state, grandCentral)
        state.go(to: .address(library), at: Self.evening)
        state.follow(try #require(state.upcoming.first).option, at: Self.evening)
        state.go(to: .station("74"), at: Self.evening)
        #expect(Plan(try #require(state.ride), realtime: nil, places: state.places).finish?.name == "Library")
        state.endRide(at: Self.evening)
        state.go(to: nil, at: Self.evening)
        #expect(state.places.picked.isEmpty)
    }

    @Test func aMeasuredWalkReplacesTheGuess() throws {
        let library = try address("116"), walk = Walk(duration: 1_200, path: [])
        var state = state()
        state.go(to: .address(library), at: Self.evening)
        state.measured(walk, to: library, at: Self.evening)
        #expect(state.places.picked.map(\.walk) == [walk])
        state.start(from: .station("1"), at: Self.evening)
        #expect(state.places.picked.map(\.walk) == [walk])
    }

    @Test func anAddressFarFromAnyTrainIsNotOffered() {
        #expect(schedule.place(name: "Library", address: "", at: Coordinate(latitude: 42.36, longitude: -71.06)) == nil)
    }

    // MARK: Saving and finding

    @Test func aStarSavesAndTakesOffAgain() throws {
        var places = Places(home: home("74"), work: home("1"))
        let library = try address("116")
        for spot in [Spot.station("116"), .address(library)] { places.toggleSaved(spot) }
        #expect(places.saved.suffix(2) == [.station("116"), .address(library)])
        // The same address, now with a measured Walk.
        var measured = library
        measured.walk = Walk(duration: 1_200, path: [])
        #expect(places.isSaved(.address(measured)))
        places.toggleSaved(.address(measured))
        #expect(places.saved.last == .station("116"))
    }

    @Test func onlyWhatYouSavedIsKept() throws {
        var state = state()
        state.go(to: .address(try address("116")), at: Self.evening)
        var places = state.places
        places.toggleSaved(.station("4"))
        let read = try JSONDecoder().decode(Places.self, from: JSONEncoder().encode(places))
        #expect(read == places.kept && read.saved.last == .station("4") && read.picked.isEmpty && !places.picked.isEmpty)
        // From a version with no stars.
        #expect(try JSONDecoder().decode(Places.self, from: Data(#"{"minutesToSpare":5}"#.utf8)).minutesToSpare == 5)
    }

    @Test func stationsThatStartWithTheWordsComeFirst() {
        let names = schedule.stations(named: "ha").map(\.name)
        #expect(names.first?.hasPrefix("Ha") == true && names.count > 1)
        let split = names.firstIndex { !$0.hasPrefix("Ha") } ?? names.count
        #expect(names[split...].allSatisfy { !$0.hasPrefix("Ha") })
    }
}
