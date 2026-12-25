@testable import CommuteCore
import Foundation
import Testing

@Suite struct BoardingTests {
    // Train 355: 5:09 from Grand Central, 5:20 at Harlem, 5:48 at White Plains.
    let home = options("1", "74", "2026-12-23 17:00", "2026-12-23 18:00")[0]
    let harlem = schedule.station("4")!.coordinate, whitePlains = schedule.station("74")!.coordinate
    let grandCentral = schedule.station("1")!.coordinate

    /// On the track from Harlem to White Plains. Half way is due about 5:34.
    private func along(_ fraction: Double) -> Coordinate {
        schedule.path(of: home.legs[0]).between(harlem, whitePlains).point(at: fraction)!
    }

    private func fix(_ position: Coordinate, _ time: String, speed: Double = 0, accuracy: Double = 10) -> Fix {
        Fix(coordinate: position, accuracy: accuracy, speed: speed, course: speed > 0 ? 30 : nil, time: at("2026-12-23 \(time)"))
    }

    private func feed(_ time: String, at position: Coordinate) -> Realtime {
        let call = Realtime.Key(train: "355", station: "1", scheduled: at("2026-12-23 17:09"))
        return Realtime(asOf: at("2026-12-23 \(time)"), calls: [call: .init()], positions: ["355": position])
    }

    private func presence(_ fixes: [Fix], realtime: Realtime? = nil) -> Boarding.Presence? {
        var boarding = Boarding()
        for fix in fixes { boarding.update(fix, on: Ride(home), realtime: realtime, in: schedule) }
        return boarding.presence
    }

    @Test func movingWithTheTrainIsAboard() {
        #expect(presence([fix(along(0.5), "17:34", speed: 25)]) == .aboard)
    }

    @Test func stoppingBetweenStationsIsStillAboard() {
        #expect(presence([fix(along(0.5), "17:34", speed: 25), fix(along(0.5), "17:36")]) == .aboard)
    }

    @Test func awayFromTheTrackIsElsewhere() {
        let east = Coordinate(latitude: along(0.5).latitude, longitude: along(0.5).longitude + 0.1)
        #expect(presence([fix(east, "17:34")]) == .elsewhere)
    }

    @Test func leftBehindOnThePlatformIsElsewhereOnceTheFeedSeesTheTrainFarOff() {
        #expect(presence([fix(grandCentral, "17:34")], realtime: feed("17:34", at: along(0.5))) == .elsewhere)
        // With no word of the Train, it may be there too, running late.
        #expect(presence([fix(grandCentral, "17:34")]) == nil)
    }

    @Test func beforeItLeavesThereIsNothingToSay() {
        #expect(presence([fix(whitePlains, "17:00")]) == nil)
    }

    @Test func aVagueFixSaysNothing() {
        #expect(presence([fix(whitePlains, "17:20", accuracy: 500)]) == nil)
    }

    @Test func oneStrayFixDoesNotPutYouOffTheTrain() {
        let east = Coordinate(latitude: along(0.5).latitude, longitude: along(0.5).longitude + 0.1)
        let aboard = fix(along(0.5), "17:34", speed: 25)
        #expect(presence([aboard, fix(east, "17:35")]) == .aboard)
        #expect(presence([aboard, fix(east, "17:35"), fix(east, "17:36")]) == .elsewhere)
        #expect(presence([aboard, fix(east, "17:35"), fix(along(0.6), "17:36", speed: 25), fix(east, "17:37")]) == .aboard)
    }

    /// Follows the Ride by GPS alone, a fix a minute, as the app does.
    private func arrival(standing position: Coordinate, from start: String, minutes: Int, after first: Fix? = nil) -> Date {
        var boarding = Boarding(), ride = Ride(home)
        let fixes = (0...minutes).map { Fix(coordinate: position, accuracy: 10, speed: 0, course: nil, time: at("2026-12-23 \(start)") + Double($0) * 60) }
        for fix in [first].compactMap(\.self) + fixes {
            boarding.update(fix, on: ride, realtime: nil, in: schedule)
            if boarding.measuresDelay(fix, of: ride) { ride.observe(fix.coordinate, at: fix.time) }
        }
        return ride.arrival
    }

    @Test func stayingHomeBesideTheTrackDoesNotMakeTheTrainLate() {
        #expect(arrival(standing: along(0.5), from: "17:10", minutes: 90) == home.arrival)
    }

    @Test func waitingOnThePlatformDoes() {
        #expect(abs(arrival(standing: grandCentral, from: "17:10", minutes: 10).timeIntervalSince(home.arrival) - 660) < 5)
    }

    @Test func standingStillOnTheTrainDoes() {
        let late = arrival(standing: along(0.5), from: "17:35", minutes: 10, after: fix(along(0.5), "17:34", speed: 25))
        #expect(late.timeIntervalSince(home.arrival) > 500)
    }

    @Test func gettingOffKeepsTheLastAnswer() {
        #expect(presence([fix(along(0.5), "17:34", speed: 25), fix(whitePlains, "17:55")]) == .aboard)
    }
}
