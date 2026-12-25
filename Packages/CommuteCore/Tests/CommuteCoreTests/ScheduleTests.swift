import CommuteCore
import Foundation
import Testing

let schedule: Schedule = {
    let folder = Bundle.module.url(forResource: "Fixtures/gtfs", withExtension: nil)!
    // Through the packed form, as the apps read it.
    return try! Schedule(packed: Schedule(gtfs: folder).packed())
}()

/// "2026-12-23 07:25" in New York.
func at(_ text: String) -> Date {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = Schedule.timeZone
    formatter.dateFormat = "yyyy-MM-dd HH:mm"
    return formatter.date(from: text)!
}

func options(_ from: String, _ to: String, _ start: String, _ end: String) -> [Option] {
    schedule.options(for: Trip(from: from, to: to), leaving: at(start)...at(end))
}

/// White Plains to Grand Central, the pair most tests use.
let usualTrip = Trip(from: "74", to: "1")

@Suite struct ScheduleTests {
    @Test func aDirectTrain() throws {
        let found = options("74", "1", "2026-12-23 06:00", "2026-12-23 09:00")
        let leg = try #require(found.first?.legs.first)
        #expect(found.count == 1 && found[0].legs.count == 1)
        #expect(leg.train == "310" && leg.headsign == "Grand Central" && leg.line == "Harlem" && leg.isPeak && leg.track == "4")
        #expect(leg.departure == at("2026-12-23 06:49") && leg.arrival == at("2026-12-23 07:25"))
        #expect(leg.calls.map(\.station.name) == ["White Plains", "Harlem-125 St", "Grand Central"])
    }

    @Test func aTrainAfterMidnightBelongsToTheDayBefore() {
        let found = options("74", "1", "2026-12-24 00:30", "2026-12-24 02:00")
        #expect(found.map(\.departure) == [at("2026-12-24 01:14")])
        #expect(found.map(\.arrival) == [at("2026-12-24 01:51")])
    }

    @Test func aHolidayRunsItsOwnTrains() {
        #expect(options("74", "1", "2026-12-25 06:00", "2026-12-25 12:00").map(\.legs[0].train) == ["6500"])
    }

    @Test func clockChangesDoNotShiftTheTrains() {
        #expect(options("74", "1", "2027-03-14 00:00", "2027-03-14 12:00").map(\.departure) == [at("2027-03-14 06:00")])
    }

    @Test func aHeldConnectionNeedsNoChangeTime() throws {
        // One minute at North White Plains, for a Train that waits.
        let option = try #require(options("80", "1", "2026-12-23 08:00", "2026-12-23 10:00").first)
        #expect(option.legs.map(\.train) == ["900", "320"])
        #expect(option.legs[0].destination.id == "76")
        #expect(option.arrival == at("2026-12-23 10:25"))
    }

    @Test func otherChangesAllowTimeToCross() throws {
        // 310 reaches Harlem at 7:13. The 7:15 is too tight; the 7:21 is the next.
        let found = options("74", "116", "2026-12-23 06:00", "2026-12-23 09:00")
        #expect(found.map { $0.legs.map(\.train) } == [["310", "1502"]])
        #expect(found.first?.legs[0].destination.id == "4")
    }

    @Test func neverBacktracksOnOneLine() {
        // North on the 355 at 5:48 for the 6:10 express back would work, and nobody wants it.
        #expect(options("74", "1", "2026-12-23 17:00", "2026-12-23 19:00").isEmpty)
    }

    @Test func aStopWhereYouCannotBoardOrGetOffIsNotOffered() {
        #expect(options("4", "1", "2026-12-23 06:00", "2026-12-23 09:00").isEmpty)
        #expect(options("1", "4", "2026-12-23 17:00", "2026-12-23 18:00").isEmpty)
    }

    @Test func theTimetablesEarlyDepartureNoteIsKept() throws {
        let option = try #require(options("4", "74", "2026-12-23 17:00", "2026-12-23 18:00").first)
        #expect(option.legs[0].mayLeaveEarly)
    }

    @Test func daysAndStations() {
        #expect(schedule.days == 20261223...20270314)
        #expect(schedule.covers(at("2027-03-14 23:59")) && !schedule.covers(at("2027-03-15 00:00")))
        #expect(schedule.station("80")?.name == "Mount Kisco, Village")
        #expect(options("74", "74", "2026-12-23 00:00", "2026-12-23 23:00").isEmpty)
    }
}

@Suite struct TripTests {
    @Test func startsAtTheEndYouAreNear() {
        let office = Coordinate(latitude: 40.7549, longitude: -73.9840)
        let house = Coordinate(latitude: 41.0301, longitude: -73.7701)
        #expect(usualTrip.starting(near: house, in: schedule) == usualTrip)
        #expect(usualTrip.starting(near: office, in: schedule) == usualTrip.reversed)
        #expect(usualTrip.reversed.starting(near: office, in: schedule) == usualTrip.reversed)
    }
}

@Suite struct RideTests {
    let home = options("1", "74", "2026-12-23 17:00", "2026-12-23 18:00")[0]
    let halfway = Coordinate(latitude: (40.805157 + 41.032589) / 2, longitude: (-73.939149 - 73.775208) / 2)

    @Test func progressFollowsTheSchedule() {
        let ride = Ride(home)
        #expect(ride.progress(at: at("2026-12-23 17:00")) == .waiting)
        #expect(ride.progress(at: at("2026-12-23 17:10")) == .riding(leg: 0, next: schedule.station("4")!, stopsLeft: 2))
        #expect(ride.progress(at: at("2026-12-23 17:30")) == .riding(leg: 0, next: schedule.station("74")!, stopsLeft: 1))
        #expect(ride.progress(at: at("2026-12-23 17:48")) == .arrived)
        #expect(ride.arrival == at("2026-12-23 17:48"))
    }

    @Test func aPositionBehindTheScheduleMovesTheArrival() throws {
        var ride = Ride(home)
        // The Schedule is halfway from Harlem to White Plains at 17:34.
        ride.observe(halfway, at: at("2026-12-23 17:40"))
        #expect(abs(try #require(ride.delay(at: at("2026-12-23 17:40"))).seconds - 360) < 5)
        #expect(abs(ride.arrival.timeIntervalSince(at("2026-12-23 17:54"))) < 5)
        #expect(ride.progress(at: at("2026-12-23 17:50")) == .riding(leg: 0, next: schedule.station("74")!, stopsLeft: 1))
    }

    @Test func aPositionThatCannotTellKeepsTheLastDelay() {
        var ride = Ride(home)
        ride.observe(halfway, at: at("2026-12-23 17:00"))  // not departed yet
        #expect(ride.delay(at: at("2026-12-23 17:40")) == nil)
        ride.observe(halfway, at: at("2026-12-23 17:40"))
        let measured = ride.delay(at: at("2026-12-23 17:40"))
        ride.observe(Coordinate(latitude: 40.75, longitude: -73.5), at: at("2026-12-23 17:41"))  // Long Island
        ride.observe(halfway, at: at("2026-12-23 19:30"))  // two hours behind: another Train
        #expect(measured != nil && ride.delay(at: at("2026-12-23 19:30")) == measured)
    }

    @Test func beingNearTheTrackAfterYouGetOffMovesNothing() throws {
        var ride = Ride(home)
        let whitePlains = schedule.station("74")!.coordinate
        ride.observe(halfway, at: at("2026-12-23 17:40"))
        ride.observe(whitePlains, at: at("2026-12-23 17:55"))
        let arrival = ride.arrival
        #expect(abs(arrival.timeIntervalSince(at("2026-12-23 17:55"))) < 5)
        // Home, beside the track and short of the Station.
        for minute in 58...59 { ride.observe(halfway, at: at("2026-12-23 17:\(minute)")) }
        #expect(ride.arrival == arrival && !ride.needsFollowing(at: at("2026-12-23 17:59")))
        // It outlasts a relaunch.
        ride = try JSONDecoder().decode(Ride.self, from: JSONEncoder().encode(ride))
        ride.observe(halfway, at: at("2026-12-23 18:10"))
        #expect(ride.arrival == arrival)
    }

    @Test func waitingWhereTheTrainArrivesDoesNotMakeItEarly() {
        var ride = Ride(home)
        ride.observe(schedule.station("74")!.coordinate, at: at("2026-12-23 17:45"))
        #expect(ride.arrival == at("2026-12-23 17:48") && ride.needsFollowing(at: at("2026-12-23 17:46")))
    }

    @Test func aLateFirstTrainPutsTheChangeAtRisk() {
        var ride = Ride(options("74", "116", "2026-12-23 06:00", "2026-12-23 09:00")[0])
        let whitePlains = schedule.station("74")!.coordinate
        ride.observe(whitePlains, at: at("2026-12-23 06:52"))
        #expect(!ride.mayMissChange)
        #expect(ride.arrival == at("2026-12-23 08:00"))  // the second Train isn't late
        ride.observe(whitePlains, at: at("2026-12-23 07:04"))
        #expect(ride.mayMissChange)
        #expect(ride.progress(at: at("2026-12-23 07:20")) == .riding(leg: 0, next: schedule.station("4")!, stopsLeft: 1))
    }

    @Test func changingTrains() {
        let ride = Ride(options("74", "116", "2026-12-23 06:00", "2026-12-23 09:00")[0])
        #expect(ride.progress(at: at("2026-12-23 07:15")) == .changing(at: schedule.station("4")!, for: 1))
        #expect(ride.progress(at: at("2026-12-23 07:30")) == .riding(leg: 1, next: schedule.station("116")!, stopsLeft: 1))
    }
}
