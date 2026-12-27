@testable import CommuteCore
import Foundation
import Testing

@Suite struct DeparturesTests {
    private static let evening = at("2026-12-23 17:00")

    /// At home for the evening, 8 minutes or so from White Plains.
    private func atHome(_ now: Date = evening, metresNorth: Double = 500) -> CommuteState {
        let station = schedule.station("74")!, there = station.coordinate
        let home = Place(address: "1 Main St", coordinate: Coordinate(latitude: there.latitude + metresNorth / 111_320, longitude: there.longitude), station: station)
        return CommuteState(schedule: schedule, places: Places(home: home), ends: TripEnds(from: "74", to: nil), at: now)
    }

    private func trains(_ state: CommuteState) -> [[String]] { state.departures.map { $0.outlooks.map(\.option.legs[0].train) } }

    @Test func withNowhereToGoItListsTheTrainsEachWay() throws {
        let state = atHome(at("2026-12-23 09:00"))
        #expect(trains(state) == [["320", "698", "310"], ["355", "355"]])
        #expect(state.departures.map(\.headsigns) == [["Grand Central"], ["North White Plains"]])
        // To the end of the line, as you haven't said where you'd get off.
        let first = try #require(state.departures.first?.outlooks.first)
        #expect(first.departure == at("2026-12-23 09:45") && first.option.legs[0].calls.map(\.station.id) == ["74", "1"])
    }

    @Test func somewhereToGoPutsTheListForThatInTheirPlace() {
        var state = atHome()
        #expect(!state.departures.isEmpty)
        state.go(to: .station("1"), at: Self.evening)
        #expect(state.departures.isEmpty && state.trip == usualTrip)
    }

    @Test func aTrainYouCannotWalkToInTimeIsLeftOut() {
        // The 5:48, with 2 minutes to go.
        #expect(trains(atHome(at("2026-12-23 17:46"))).last == ["355"])
        #expect(trains(atHome(at("2026-12-23 17:46"), metresNorth: 0)).last == ["355", "355"])
    }

    @Test func aTrainThatEndsThereOrTakesNobodyOnIsNoDeparture() {
        #expect(schedule.departures(from: "76", leaving: at("2026-12-23 08:00")...at("2026-12-23 23:00")).map(\.legs[0].train) == ["320", "370"])
        // The 310 only lets people off at Harlem.
        #expect(!schedule.departures(from: "4", leaving: at("2026-12-23 06:00")...at("2026-12-23 09:00")).map(\.legs[0].train).contains("310"))
    }

    @Test func aTrainAfterMidnightIsListedOnItsOwnDay() {
        #expect(schedule.departures(from: "74", leaving: at("2026-12-24 00:30")...at("2026-12-24 02:00")).map(\.departure) == [at("2026-12-24 01:14")])
    }

    @Test func trainsThatPartWaysLaterAreOneDirection() {
        let state = CommuteState(schedule: schedule, ends: TripEnds(from: "1", to: nil), at: at("2026-12-23 15:00"))
        #expect(state.departures.count == 1 && state.departures.first?.headsigns == ["Stamford", "North White Plains"])
    }

    @Test func aTimeYouPickedListsTheTrainsFromThen() {
        var state = atHome()
        state.plan(from: at("2026-12-24 09:00"), at: Self.evening)
        #expect(state.departures.first?.outlooks.first?.departure == at("2026-12-24 09:45"))
    }

    @Test func theyBringTheirOwnRealtimeFeed() throws {
        let outlook = try #require(atHome().departures.last?.outlooks.first), leg = outlook.option.legs[0]
        var state = atHome()
        state.received(Realtime(asOf: Self.evening, calls: [.init(train: leg.train, station: "74", scheduled: leg.departure): .init(departureDelay: 240)]), at: Self.evening)
        #expect(state.departures.last?.outlooks.first?.minutesLate == 4)
        #expect(state.liveFeeds == [.metroNorth])
    }
}
