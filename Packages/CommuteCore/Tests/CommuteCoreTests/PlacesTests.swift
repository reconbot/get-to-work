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
            ends = places.usualEnds(startingNear: location, in: schedule)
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
        #expect(opened(at: whitePlains, places: Places(home: place("80"))) == TripEnds(from: "80", to: "1"))
        #expect(Places(home: place("80")).usualTrip == Trip(from: "80", to: "1"))
        #expect(opened(at: whitePlains, places: Places(work: place("116"))) == TripEnds(from: "74", to: "116"))
        #expect(Places(home: place("1")).usualTrip == nil)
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

    @Test func pickingTheOtherEndSwapsThem() {
        let ends = TripEnds(usualTrip)
        #expect(ends.picking(origin: "80") == TripEnds(from: "80", to: "1"))
        #expect(ends.picking(origin: "1") == ends.reversed && ends.picking(destination: "74") == ends.reversed)
        #expect(TripEnds(from: nil, to: "1").picking(origin: "80").trip == Trip(from: "80", to: "1"))
        #expect(TripEnds(from: nil, to: "1").picking(origin: "1") == TripEnds(from: "1", to: nil))
    }
}
