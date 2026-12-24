@testable import CommuteCore
import Foundation
import Testing

/// Three Trains cut from the MTA's Realtime Feed of 2026-12-23, bytes unchanged.
private let feed = try! Data(contentsOf: Bundle.module.url(forResource: "Fixtures/realtime", withExtension: "pb")!)
private let realtime = try! Realtime(feed: feed)

private func call(_ train: String, _ station: String, _ time: String) -> Realtime.Key {
    Realtime.Key(train: train, station: station, scheduled: at(time))
}

@Suite struct RealtimeTests {
    // 1244 left Grand Central 3 minutes late, from track 11.
    let late = options("1", "116", "2026-12-23 16:00", "2026-12-23 16:30")[0]
    // 355 leaves at 5:09, and has no track posted yet.
    let home = options("1", "74", "2026-12-23 17:00", "2026-12-23 18:00")[0]
    let changing = options("74", "116", "2026-12-23 06:00", "2026-12-23 09:00")[0]

    @Test func readsTheFeedsTimestamp() {
        #expect(realtime.asOf == Date(timeIntervalSince1970: 1_798_062_099))
    }

    @Test func aLateTrain() {
        let outlook = Outlook(late, realtime: realtime)
        #expect(outlook.isLive && outlook.minutesLate == 3 && !outlook.isCanceled)
        #expect(outlook.departure == at("2026-12-23 16:07"))
        #expect(outlook.legs[0].track == .posted("11"))
        #expect(outlook.hasLeft(at: at("2026-12-23 16:05")))  // the Feed says so
        // This Feed doesn't list Stamford, so it stays as late as the last call it does.
        #expect(outlook.arrival == at("2026-12-23 16:58"))
    }

    @Test func aTrackNotYetPostedIsOnlyPlanned() {
        let outlook = Outlook(home, realtime: realtime)
        #expect(outlook.isLive && outlook.minutesLate == 0)
        #expect(outlook.legs[0].track == .planned("111"))
        #expect(outlook.arrival == at("2026-12-23 17:48"))
    }

    @Test func aLateTrainHasNotLeftAtItsScheduledTime() {
        let running = Realtime(asOf: at("2026-12-23 17:05"), calls: [call("355", "1", "2026-12-23 17:09"): .init(departureDelay: 600)])
        #expect(!Outlook(home, realtime: running).hasLeft(at: at("2026-12-23 17:15")))
        #expect(Outlook(home, realtime: running).hasLeft(at: at("2026-12-23 17:20")))
        #expect(Outlook(home, realtime: nil).hasLeft(at: at("2026-12-23 17:10")))
    }

    @Test func withNoRealtimeItIsTheSchedule() {
        let outlook = Outlook(home, realtime: nil)
        #expect(!outlook.isLive && outlook.departure == home.departure && outlook.arrival == home.arrival)
        #expect(outlook.legs[0].track == .planned("111"))
    }

    @Test func skippingYourStopCancelsTheTrainForYou() {
        let elsewhere = Realtime(asOf: at("2026-12-23 17:00"), calls: [call("355", "4", "2026-12-23 17:20"): .init(isCanceled: true)])
        #expect(!Outlook(home, realtime: elsewhere).isCanceled)
        for (station, time) in [("1", "17:09"), ("74", "17:48")] {
            let skipped = Realtime(asOf: at("2026-12-23 17:00"), calls: [call("355", station, "2026-12-23 \(time)"): .init(isCanceled: true)])
            #expect(Outlook(home, realtime: skipped).isCanceled)
        }
    }

    @Test func aChangeIsAtRiskOnlyWhenTheSecondTrainIsNotAlsoLate() {
        let first = call("310", "4", "2026-12-23 07:13"), second = call("1502", "4", "2026-12-23 07:21")
        let late = Realtime.Call(arrivalDelay: 600, departureDelay: 600)
        #expect(Outlook(changing, realtime: Realtime(asOf: at("2026-12-23 07:00"), calls: [first: late])).mayMissChange)
        #expect(!Outlook(changing, realtime: Realtime(asOf: at("2026-12-23 07:00"), calls: [first: late, second: late])).mayMissChange)
    }

    @Test func aRidePrefersTheFeedUntilItGoesQuiet() throws {
        var ride = Ride(late)
        ride.update(from: realtime)
        #expect(ride.arrival == at("2026-12-23 16:58"))
        #expect(ride.delay(at: at("2026-12-23 16:42"))?.source == .realtime)

        // At Harlem 16 minutes after it was due there.
        let harlem = try #require(schedule.station("4")).coordinate
        ride.observe(harlem, at: at("2026-12-23 16:43"))
        #expect(ride.delay(at: at("2026-12-23 16:43"))?.source == .realtime)
        ride.observe(harlem, at: at("2026-12-23 16:46"))
        #expect(ride.delay(at: at("2026-12-23 16:46"))?.source == .position)
        #expect(abs(ride.arrival.timeIntervalSince(at("2026-12-23 17:27"))) < 5)
    }

    @Test func aRideKeepsItsDelayWhenTheFeedDropsTheTrain() {
        var ride = Ride(late)
        ride.update(from: realtime)
        ride.update(from: Realtime(asOf: at("2026-12-23 17:00"), calls: [:]))
        #expect(ride.arrival == at("2026-12-23 16:58"))
    }

    @Test func aDamagedFeedIsRefusedNotTrusted() {
        #expect(throws: (any Error).self) { try Realtime(feed: Data("<html>Down for maintenance</html>".utf8)) }
        #expect(throws: (any Error).self) { try Realtime(feed: Data()) }
        #expect(throws: (any Error).self) { try Realtime(feed: feed.dropLast()) }
        for length in 0..<feed.count { _ = try? Realtime(feed: feed.prefix(length)) }  // never crashes
    }

    @Test func anEarlyTrainHasANegativeDelay() throws {
        // header { timestamp: 1000 } entity { id: "9", trip_update { stop_time_update { stop_id: "1", departure { delay: -60, time: 940 } } } }
        let minusSixty: [UInt8] = [0xC4] + [UInt8](repeating: 0xFF, count: 8) + [0x01]
        let event: [UInt8] = [0x08] + minusSixty + [0x10, 0xAC, 0x07]
        let update: [UInt8] = [0x1A, UInt8(event.count)] + event + [0x22, 0x01, 0x31]
        let trip: [UInt8] = [0x12, UInt8(update.count)] + update
        let entity: [UInt8] = [0x0A, 0x01, 0x39, 0x1A, UInt8(trip.count)] + trip
        let early = try Realtime(feed: Data([0x0A, 0x03, 0x18, 0xE8, 0x07, 0x12, UInt8(entity.count)] + entity))
        let key = Realtime.Key(train: "9", station: "1", scheduled: Date(timeIntervalSince1970: 1000))
        #expect(early == Realtime(asOf: Date(timeIntervalSince1970: 1000), calls: [key: .init(arrivalDelay: -60, departureDelay: -60)]))
    }
}

@Suite struct ZipTests {
    let zip = try! Data(contentsOf: Bundle.module.url(forResource: "Fixtures/gtfs-stored", withExtension: "zip")!)

    @Test func readsTheScheduleStillZipped() throws {
        #expect(try Schedule(gtfsZip: zip) { $0 }.packed() == schedule.packed())
    }

    @Test func aTruncatedDownloadIsRefused() {
        #expect(throws: (any Error).self) { try Schedule(gtfsZip: zip.dropLast(100)) { $0 } }
        #expect(throws: (any Error).self) { try Schedule(gtfsZip: Data()) { $0 } }
    }
}
