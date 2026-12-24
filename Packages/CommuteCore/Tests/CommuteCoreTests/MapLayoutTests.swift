@testable import CommuteCore
import Foundation
import Testing

@Suite struct MapLayoutTests {
    // Leaves Grand Central at 5:09, Harlem-125 St at 5:20, and gets to White Plains at 5:48.
    let home = Ride(options("1", "74", "2026-12-23 17:00", "2026-12-23 18:00")[0])

    @Test func looksAheadFromTheStationLastLeft() {
        let ahead = { home.stationsAhead(at: at($0)).map(\.id) }
        #expect(ahead("2026-12-23 17:00") == ["1", "4", "74"])
        #expect(ahead("2026-12-23 17:15") == ["1", "4", "74"])
        #expect(ahead("2026-12-23 17:30") == ["4", "74"])
        #expect(ahead("2026-12-23 17:50") == ["74"])
    }

    @Test func aChangeStationIsMarkedOnce() throws {
        let change = try #require(options("74", "116", "2026-12-23 06:00", "2026-12-23 09:00").first { $0.legs.count == 2 })
        let marks = Ride(change).stationMarks(at: at("2026-12-23 06:00"), metresPerPoint: 100, textSize: 12)
        #expect(Set(marks.map(\.id)).count == marks.count)
        #expect(marks.first { $0.station == change.legs[1].origin }?.isEnd == true)
    }

    @Test func namesEveryStationWithRoom() {
        let marks = home.stationMarks(at: at("2026-12-23 17:00"), metresPerPoint: 60, textSize: 12)
        #expect(marks.map(\.nameSide) == [.below, .below, .below])
        #expect(marks.map(\.isEnd) == [true, false, true])
    }

    @Test func whenCrowdedTheEndsKeepTheirNames() {
        // 5.8 km from Grand Central to Harlem is under 12 points here, and 23 km to White Plains is 46.
        let marks = home.stationMarks(at: at("2026-12-23 17:00"), metresPerPoint: 500, textSize: 12)
        #expect(marks.map { $0.nameSide != nil } == [true, false, true])
    }

    @Test func namesKeepClearOfTrackRunningNorthwest() {
        let station = { Station(id: $0, name: $0, coordinate: Coordinate(latitude: $1, longitude: $2)) }
        let calls = [station("A", 41, -73.9), station("B", 41.1, -74), station("C", 41.2, -74.1)]
            .map { Option.Call(station: $0, arrival: at("2026-12-23 17:00"), departure: at("2026-12-23 17:00")) }
        let leg = Option.Leg(train: "1", headsign: "C", line: "Hudson", isPeak: false, track: nil, mayLeaveEarly: false, calls: calls)
        let marks = Ride(Option(legs: [leg])).stationMarks(at: at("2026-12-23 16:00"), metresPerPoint: 60, textSize: 12)
        #expect(marks.map(\.nameSide) == [.above, .above, .above])
    }

    @Test func fitsTheStretchAheadAndItsNames() {
        let marks = { home.mapMarks(at: at($0), schedule: schedule, textSize: 12) }
        let waiting = marks("2026-12-23 17:00"), riding = marks("2026-12-23 17:30")
        let grandCentral = home.option.legs[0].origin.coordinate
        #expect(waiting.contains { $0.coordinate == grandCentral && $0.box.right > 80 && $0.box.bottom > $0.box.right / 10 })
        #expect(riding.allSatisfy { $0.coordinate.metres(to: grandCentral) > 3_000 })
    }
}
