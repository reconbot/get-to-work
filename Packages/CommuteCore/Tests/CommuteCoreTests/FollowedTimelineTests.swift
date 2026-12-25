@testable import CommuteCore
import Foundation
import Testing

@Suite struct FollowedTimelineTests {
    // 5:09 from Grand Central, 5:48 at White Plains.
    let home = options("1", "74", "2026-12-23 17:00", "2026-12-23 18:00")[0]

    private func timeline(_ time: String, following: Following? = nil, realtime: Realtime? = nil) -> FollowedTimeline? {
        FollowedTimeline(from: at("2026-12-23 \(time)"), following: following ?? Following(ride: Ride(home), presence: .aboard), realtime: realtime, places: Places())
    }

    @Test func countsEveryMinuteUntilYouArrive() throws {
        let timeline = try #require(timeline("17:40"))
        #expect(timeline.dates.first == at("2026-12-23 17:40") && timeline.dates.last == at("2026-12-23 17:47"))
        #expect(timeline.dates.count == 8 && timeline.end == at("2026-12-23 17:48"))
    }

    @Test func leavesTheNextTrainsUpUntilItIsNear() {
        #expect(timeline("14:00") == nil)
        #expect(timeline("14:09") != nil)
        #expect(timeline("17:48") == nil)
    }

    @Test func aFetchMovesTheRideButAnOldCopyDoesNot() throws {
        let late = Realtime.Call(arrivalDelay: 300, departureDelay: 300)
        let leg = home.legs[0]
        let calls = [Realtime.Key(train: leg.train, station: "1", scheduled: home.departure): late, Realtime.Key(train: leg.train, station: "74", scheduled: home.arrival): late]
        func feed(_ time: String) -> Realtime { Realtime(asOf: at("2026-12-23 \(time)"), calls: calls) }
        var ride = Ride(home)
        let stop = leg.calls[1]
        ride.observe(stop.station.coordinate, at: stop.departure.addingTimeInterval(60))  // 5:21
        let following = Following(ride: ride, presence: .aboard)
        #expect(try #require(timeline("17:30", following: following, realtime: feed("17:29"))).end == at("2026-12-23 17:53"))
        #expect(try #require(timeline("17:30", following: following, realtime: feed("17:10"))).end == at("2026-12-23 17:49"))
    }
}

@Suite struct RideFractionTests {
    let home = options("1", "74", "2026-12-23 17:00", "2026-12-23 18:00")[0]

    @Test func goesFromEndToEnd() throws {
        let ride = Ride(home), calls = home.legs[0].calls
        #expect(ride.fraction(at: at("2026-12-23 17:08")) == nil)
        #expect(ride.fraction(at: home.departure) == 0)
        #expect(ride.fraction(at: home.arrival) == 1)
        // Every Station is as far from the next, however long the Train takes.
        #expect(try #require(ride.fraction(at: calls[1].arrival)) == 1 / Double(calls.count - 1))
    }
}
