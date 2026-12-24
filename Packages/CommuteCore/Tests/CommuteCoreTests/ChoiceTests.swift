import Foundation
import Testing
@testable import CommuteCore

struct ChoiceTests {
    let noon = Date(timeIntervalSince1970: 1_798_131_600)

    private var ride: Ride {
        let station = { Station(id: $0, name: $0, coordinate: Coordinate(latitude: 41, longitude: -73.8)) }
        let calls = [Option.Call(station: station("1"), arrival: noon, departure: noon),
                     Option.Call(station: station("74"), arrival: noon + 2_280, departure: noon + 2_280)]
        return Ride(Option(legs: [Option.Leg(train: "355", headsign: "White Plains", line: "Harlem", isPeak: false, track: nil,
                                             mayLeaveEarly: false, calls: calls)]))
    }

    @Test func theLaterChoiceStands() {
        let boarded = Choice(ride, at: noon), ended = Choice(nil, at: noon + 60)
        #expect(boarded.replaces(nil))
        #expect(ended.replaces(boarded))
        #expect(!boarded.replaces(ended))
    }

    @Test func theSameChoiceAgainChangesNothing() throws {
        // A fraction of a second, as a real clock gives.
        let choice = Choice(ride, at: noon + 0.123_456_789)
        let received = try JSONDecoder().decode(Choice.self, from: JSONEncoder().encode(choice))
        #expect(received == choice)
        #expect(!received.replaces(choice))
    }

    @Test func endingARideSurvivesTheTrip() throws {
        let received = try JSONDecoder().decode(Choice.self, from: JSONEncoder().encode(Choice(nil, at: noon)))
        #expect(received.ride == nil && received.madeAt == noon)
    }
}
