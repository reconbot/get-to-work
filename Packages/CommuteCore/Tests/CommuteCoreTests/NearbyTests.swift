@testable import CommuteCore
import Foundation
import Testing

@Suite struct NearbyTests {
    // Train 355: 5:09 from Grand Central, 5:20 at Harlem, 5:48 at White Plains.
    let home = options("1", "74", "2026-12-23 17:00", "2026-12-23 18:00")[0]
    let harlem = schedule.station("4")!.coordinate, grandCentral = schedule.station("1")!.coordinate
    /// On the track half way from Harlem to White Plains, where 355 is due about 5:34.
    var halfway: Coordinate {
        schedule.path(of: home.legs[0]).between(harlem, schedule.station("74")!.coordinate).point(at: 0.5)!
    }

    private func fix(_ position: Coordinate, _ time: String, speed: Double? = 25, course: Double? = 30) -> Fix {
        Fix(coordinate: position, accuracy: 10, speed: speed, course: course, time: at("2026-12-23 \(time)"))
    }

    private func nearby(_ fix: Fix, among options: [Option]? = nil, realtime: Realtime? = nil) -> Option? {
        (options ?? [home]).map { Outlook($0, realtime: realtime) }.nearby(to: fix, realtime: realtime, in: schedule)
    }

    private func moved(_ option: Option, minutes: Double) -> Option {
        Option(legs: option.legs.map { leg in
            let calls = leg.calls.map {
                Option.Call(station: $0.station, arrival: $0.arrival.addingTimeInterval(minutes * 60), departure: $0.departure.addingTimeInterval(minutes * 60))
            }
            return Option.Leg(train: leg.train, headsign: leg.headsign, line: leg.line, isPeak: leg.isPeak,
                              track: leg.track, mayLeaveEarly: leg.mayLeaveEarly, calls: calls)
        })
    }

    @Test func findsTheTrainYouAreMovingWith() {
        #expect(nearby(fix(halfway, "17:34")) == home)
        #expect(nearby(fix(halfway, "17:34", course: nil)) == home)
    }

    @Test func ignoresATrainGoingTheOtherWay() {
        #expect(nearby(fix(halfway, "17:34", course: 210)) == nil)
    }

    @Test func standingByTheTrackIsNotRiding() {
        #expect(nearby(fix(halfway, "17:34", speed: 0, course: nil)) == nil)
        #expect(nearby(fix(halfway, "17:34", speed: nil, course: nil)) == nil)
    }

    @Test func aStopOnTheWayStillCounts() {
        #expect(nearby(fix(harlem, "17:20", speed: 0, course: nil)) == home)
    }

    @Test func theTrainYouJustMissedIsNotYours() {
        #expect(nearby(fix(grandCentral, "17:10", speed: 0, course: nil)) == nil)
        #expect(nearby(fix(grandCentral, "17:10")) == nil)
    }

    @Test func awayFromTheTrackIsNotRiding() {
        let road = Coordinate(latitude: halfway.latitude, longitude: halfway.longitude + 0.006)  // 500 m east
        #expect(nearby(fix(road, "17:34")) == nil)
        let vague = Fix(coordinate: halfway, accuracy: 400, speed: 25, course: 30, time: at("2026-12-23 17:34"))
        #expect(nearby(vague) == nil)
    }

    @Test func aLateTrainIsFoundOfflineUnlessTheFeedSaysItWasOnTime() {
        #expect(nearby(fix(halfway, "17:46")) == home)
        let keys = [("1", "17:09"), ("74", "17:48")].map { Realtime.Key(train: "355", station: $0, scheduled: at("2026-12-23 \($1)")) }
        let feed = { (late: TimeInterval) in
            Realtime(asOf: at("2026-12-23 17:45"), calls: Dictionary(uniqueKeysWithValues: keys.map { ($0, .init(arrivalDelay: late, departureDelay: late)) }))
        }
        #expect(nearby(fix(halfway, "17:46"), realtime: feed(0)) == nil)
        #expect(nearby(fix(halfway, "17:46"), realtime: feed(720)) == home)
    }

    @Test func picksTheTrainDueHereNow() {
        let later = moved(home, minutes: 15)
        #expect(nearby(fix(halfway, "17:35"), among: [home, later]) == home)
        #expect(nearby(fix(halfway, "17:48"), among: [home, later]) == later)
    }

    @Test func theFeedsPositionSettlesWhichTrain() {
        let feed = { (position: Coordinate) in
            let call = Realtime.Key(train: "355", station: "1", scheduled: at("2026-12-23 17:09"))
            return Realtime(asOf: at("2026-12-23 17:46"), calls: [call: .init()], positions: ["355": position])
        }
        // Due here at 5:34, and the Feed has no delay for it yet, but sees it here.
        #expect(nearby(fix(halfway, "17:46"), realtime: feed(halfway)) == home)
        // Due here now, but the Feed sees it miles back.
        #expect(nearby(fix(halfway, "17:34"), realtime: nil) == home)
        let early = Realtime(asOf: at("2026-12-23 17:34"), calls: [.init(train: "355", station: "1", scheduled: at("2026-12-23 17:09")): .init()],
                             positions: ["355": grandCentral])
        #expect(nearby(fix(halfway, "17:34"), realtime: early) == nil)
    }

    @Test func findsTheTrainAfterAChange() throws {
        let trip = options("74", "116", "2026-12-23 06:00", "2026-12-23 09:00")[0]
        let onward = try #require(schedule.path(of: trip.legs[1]).point(at: 0.5))
        #expect(nearby(fix(onward, "07:40", course: 50), among: [trip]) == trip)
    }

    @Test func aCanceledTrainIsNotYours() {
        let key = Realtime.Key(train: "355", station: "1", scheduled: at("2026-12-23 17:09"))
        #expect(nearby(fix(halfway, "17:34"), realtime: Realtime(asOf: at("2026-12-23 17:30"), calls: [key: .init(isCanceled: true)])) == nil)
    }

    @Test func atAStationWithNoHeadingItWontGuessBetweenDirections() throws {
        // A southbound Train at Harlem with 355.
        let calls = zip(["74", "4", "1"], ["16:52", "17:20", "17:31"]).map { id, time in
            Option.Call(station: schedule.station(id)!, arrival: at("2026-12-23 \(time)"), departure: at("2026-12-23 \(time)"))
        }
        let south = Option(legs: [Option.Leg(train: "388", headsign: "Grand Central", line: "Harlem", isPeak: false, track: nil, mayLeaveEarly: false, calls: calls)])
        #expect(nearby(fix(harlem, "17:20", speed: 0, course: nil), among: [home, south]) == nil)
        #expect(nearby(fix(harlem, "17:20", speed: 8, course: 30), among: [home, south]) == home)
    }
}
