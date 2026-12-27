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

    private func ways(_ state: CommuteState) -> [Departures] { state.departures.first?.ways ?? [] }
    private func trains(_ state: CommuteState) -> [[String]] { ways(state).map { $0.outlooks.map(\.option.legs[0].train) } }

    private func departures(_ station: Station.ID, _ start: Date, _ end: Date) -> [Option] {
        schedule.departures(from: [station], after: start)[0].filter { $0.departure <= end }
    }

    @Test func withNowhereToGoItListsTheTrainsEachWay() throws {
        let state = atHome(at("2026-12-23 09:00"))
        #expect(trains(state) == [["320", "698", "310"], ["355", "355"]])
        #expect(ways(state).map(\.headsigns) == [["Grand Central"], ["North White Plains"]])
        // To the end of the line, as you haven't said where you'd get off.
        let first = try #require(ways(state).first?.outlooks.first)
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
        #expect(departures("76", at("2026-12-23 08:00"), at("2026-12-23 23:00")).map(\.legs[0].train) == ["320", "370"])
        // The 310 only lets people off at Harlem.
        #expect(!departures("4", at("2026-12-23 06:00"), at("2026-12-23 09:00")).map(\.legs[0].train).contains("310"))
    }

    @Test func aTrainAfterMidnightIsListedOnItsOwnDay() {
        #expect(departures("74", at("2026-12-24 00:30"), at("2026-12-24 02:00")).map(\.departure) == [at("2026-12-24 01:14")])
    }

    @Test func trainsThatPartWaysLaterAreOneDirection() {
        let state = CommuteState(schedule: schedule, ends: TripEnds(from: "1", to: nil), at: at("2026-12-23 15:00"))
        #expect(ways(state).count == 1 && ways(state).first?.headsigns == ["Stamford", "North White Plains"])
    }

    @Test func aTimeYouPickedListsTheTrainsFromThen() {
        var state = atHome()
        state.plan(from: at("2026-12-24 09:00"), at: Self.evening)
        #expect(ways(state).first?.outlooks.first?.departure == at("2026-12-24 09:45"))
    }

    @Test func theyBringTheirOwnRealtimeFeed() throws {
        let outlook = try #require(ways(atHome()).last?.outlooks.first), leg = outlook.option.legs[0]
        var state = atHome()
        state.received(Realtime(asOf: Self.evening, calls: [.init(train: leg.train, station: "74", scheduled: leg.departure): .init(departureDelay: 240)]), at: Self.evening)
        #expect(ways(state).last?.outlooks.first?.minutesLate == 4)
        #expect(state.liveFeeds == [.metroNorth])
    }

    // MARK: Other Stations around you

    @Test func stationsAWalkAwayAreListedAfterYourOwn() throws {
        let state = atHome(at("2026-12-23 09:00"))
        // North White Plains is about 19 minutes on foot, and Mount Kisco too far.
        #expect(state.departures.map(\.station.id) == ["74", "76"])
        let other = try #require(state.departures.last)
        #expect(other.walk > state.departures[0].walk && other.walk <= Walk.longest)
        #expect(other.ways.flatMap(\.outlooks).map(\.option.legs[0].train) == ["320", "370"])
        // With a Walk of its own.
        #expect(Plan(other.ways[0].outlooks[0], places: state.places).start?.place.walk.duration == other.walk)
    }

    @Test func aStationYouPickedToStartFromIsTheOnlyOne() {
        var state = atHome()
        let home = Fix(coordinate: state.places.home!.coordinate, accuracy: 10, speed: 0, course: nil, time: Self.evening)
        state.located(at: home, isFirst: true, at: Self.evening)
        #expect(state.departures.count == 2)
        state.start(from: .station("76"), at: Self.evening)
        #expect(state.departures.map(\.station.id) == ["76"] && state.departures.first?.walk == 0)
    }

    @Test func amongManyTheNearestOfEachSystemStays() {
        let reaches = [("subway:1", 1), ("subway:2", 2), ("subway:3", 3), ("subway:4", 4), ("subway:5", 5), ("1", 6), ("lirr:1", 7)]
            .map { Schedule.Reach(station: $0.0, walk: Double($0.1) * 60) }
        #expect(StationDepartures.worthListing(reaches).map(\.station) == ["subway:1", "subway:2", "subway:3", "1", "lirr:1"])
    }

    @Test func gettingOffSoonerEndsTheTrainThere() throws {
        let train = try #require(ways(CommuteState(schedule: schedule, ends: TripEnds(from: "1", to: nil), at: at("2026-12-23 17:00"))).first?.outlooks.first?.option)
        #expect(train.gettingOff(at: 2)?.legs[0].calls.map(\.station.id) == ["1", "4", "74"])
        #expect(train.gettingOff(at: 0) == nil && train.gettingOff(at: 9) == nil)
    }
}
