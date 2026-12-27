@testable import CommuteCore
import Foundation
import Testing

@Suite struct UsualTripTests {
    private let now = at("2026-12-23 06:00")
    private let whitePlains = Coordinate(latitude: 41.0301, longitude: -73.7701)
    private let midtown = Coordinate(latitude: 40.7549, longitude: -73.9840)

    private func place(_ station: Station.ID) -> Place {
        let station = schedule.station(station)!
        return Place(address: "1 Main St", coordinate: station.coordinate, station: station)
    }

    /// Where the app points after being opened at each of `locations` in turn.
    private func opened(at locations: Coordinate..., places: Places = Places()) -> TripEnds {
        var places = places, ends = places.usualEnds
        for location in locations {
            places.standIn(near: location, in: schedule, at: now)
            ends = places.lastGuess(from: places.whereabouts(at: location, in: schedule), at: now)
        }
        return ends
    }

    @Test func withNothingSetItGoesToGrandCentralFromSomewhereUnknown() {
        #expect(Places().usualEnds == TripEnds(from: nil, to: "1"))
        #expect(Places().usualTrip == nil)
    }

    @Test func theStationNearestYouStandsInForHome() {
        #expect(opened(at: whitePlains) == TripEnds(from: "74", to: "1"))
        #expect(opened(at: whitePlains, schedule.station("80")!.coordinate) == TripEnds(from: "80", to: "1"))
    }

    @Test func atGrandCentralTheLastOneIsTheWayBack() {
        #expect(opened(at: whitePlains, midtown) == TripEnds(from: "1", to: "74"))
        #expect(opened(at: midtown) == TripEnds(from: "1", to: nil))
    }

    @Test func homeAndWorkWinOverWhereYouAre() {
        let places = Places(home: place("80"), work: place("116"))
        #expect(places.usualTrip == Trip(from: "80", to: "116"))
        #expect(Places(home: place("80")).usualTrip == Trip(from: "80", to: "1"))
        #expect(opened(at: whitePlains, places: Places(work: place("116"))) == TripEnds(from: "74", to: "116"))
        #expect(Places(home: place("1")).usualTrip == nil)
    }

    @Test(arguments: [("05:00", Whereabouts.home, "1"), ("11:00", .home, nil), ("20:00", .home, nil), ("05:00", .work, "74"), ("17:00", .work, "74"),
                      ("08:00", .elsewhere, "74"), ("08:00", .unknown, "1"), ("20:00", .unknown, "74")] as [(String, Whereabouts, Station.ID?)])
    func theLastGuessIsHomeUnlessItsMorningThere(time: String, whereabouts: Whereabouts, destination: Station.ID?) {
        let places = Places(home: place("74"), work: place("1"))
        #expect(places.lastGuess(from: whereabouts, at: at("2026-12-23 " + time)).destination == destination)
    }

    @Test func youreAtHomeOrWorkOnlyNearThem() {
        let places = Places(home: place("74"), work: place("1"))
        #expect(places.whereabouts(at: whitePlains, in: schedule) == .home && places.whereabouts(at: midtown, in: schedule) == .work)
        #expect(places.whereabouts(at: schedule.station("80")!.coordinate, in: schedule) == .elsewhere && places.whereabouts(at: nil, in: schedule) == .unknown)
    }

    @Test func anotherNameLeavesItHome() throws {
        var places = Places(home: place("74"), work: place("1"))
        places.toggleSaved(.station("80"))
        for spot in places.saved { places.rename(spot, to: " The nest ") }
        #expect(places.home?.name == "The nest" && places.home?.shortName == nil)
        #expect(places.usualTrip == usualTrip && places.ownName(of: "80") == "The nest")
        #expect(try JSONDecoder().decode(Places.self, from: JSONEncoder().encode(places)) == places)
        places.rename(.address(places.home!), to: "")
        #expect(places.home?.name == "Home" && places.home?.shortName == "home")
        places.toggleSaved(.station("80"))
        #expect(places.ownName(of: "80") == nil)
    }

    @Test func readsHomeAndWorkFromOlderVersions() throws {
        let place = String(decoding: try JSONEncoder().encode(place("74")), as: UTF8.self)
        let places = try JSONDecoder().decode(Places.self, from: Data(#"{"home":\#(place),"minutesToSpare":4,"saved":[{"station":{"_0":"80"}}]}"#.utf8))
        #expect(places.home?.name == "Home" && places.work == nil && places.saved.count == 2 && places.saved[1] == .station("80") && places.minutesToSpare == 4)
    }

    @Test func aStationYouPickStandsInWithNoLocation() {
        var places = Places()
        places.standIn(from: Trip(from: "80", to: "1"))
        #expect(places.usualTrip == Trip(from: "80", to: "1"))
        places.standIn(from: Trip(from: "1", to: "74"))
        #expect(places.usualTrip == usualTrip)
        // Neither end is work's, so it says nothing about home.
        places.standIn(from: Trip(from: "80", to: "116"))
        #expect(places.usualTrip == usualTrip)
    }

    @Test func passesOverAStationWithNoTrains() {
        // The holiday Train starts at White Plains, one Station down the line.
        let upTheLine = schedule.station("76")!.coordinate
        #expect(schedule.startingStation(near: upTheLine, to: "1", at: at("2026-12-23 06:00"))?.id == "76")
        #expect(schedule.startingStation(near: upTheLine, to: "1", at: at("2026-12-25 06:00"))?.id == "74")
        // With no Trains anywhere it's still the nearest.
        #expect(schedule.startingStation(near: upTheLine, to: "1", at: at("2027-05-01 06:00"))?.id == "76")
    }

    @Test func placesSavedBeforeTheStandInStillOpen() throws {
        let saved = try JSONEncoder().encode(Places(home: place("80"), work: place("1")))
        #expect(!String(decoding: saved, as: UTF8.self).contains("standIn"))
        #expect(try JSONDecoder().decode(Places.self, from: saved).usualTrip == Trip(from: "80", to: "1"))
    }
}
