@testable import CommuteCore
import Foundation
import Testing

@Suite struct AlertTests {
    // 6:49 from White Plains, planned from track 4. Harlem, then 7:25 at Grand Central.
    let toWork = options("74", "1", "2026-12-23 06:00", "2026-12-23 09:00")[0]
    // 5:09 from Grand Central.
    let toHome = options("1", "74", "2026-12-23 17:00", "2026-12-23 18:00")[0]
    let early = at("2026-12-23 06:20")
    let whitePlains = schedule.station("74")!, grandCentral = schedule.station("1")!

    /// Home is a kilometre north of White Plains, 8 minutes' walk away.
    var places: Places {
        let house = Coordinate(latitude: whitePlains.coordinate.latitude + 0.009, longitude: whitePlains.coordinate.longitude)
        var home = Place(address: "1 Main St", coordinate: house, station: whitePlains)
        home.walk = Walk(duration: 480, path: [])
        return Places(home: home)
    }

    func feed(_ option: Option, delay: TimeInterval = 0, track: String? = nil, isCanceled: Bool = false) -> Realtime {
        let call = Realtime.Call(arrivalDelay: delay, departureDelay: delay, track: track, isCanceled: isCanceled)
        return Realtime(asOf: early, calls: Dictionary(uniqueKeysWithValues: option.legs.flatMap { leg in
            leg.calls.map { (Realtime.Key(train: leg.train, station: $0.station.id, scheduled: $0.departure), call) }
        }))
    }

    /// A Ride as the Realtime Feed has it.
    func ride(_ option: Option, _ realtime: Realtime? = nil) -> Ride {
        var ride = Ride(option)
        if let realtime { ride.update(from: realtime) }
        return ride
    }

    func update(_ plan: inout AlertPlan, _ option: Option, _ realtime: Realtime? = nil, position: Coordinate? = nil, at now: Date) -> AlertPlan.Changes {
        plan.update(ride(option, realtime), realtime: realtime, places: places, position: position, at: now)
    }

    // MARK: Scheduled ahead, so they need neither the app nor a connection

    @Test func choosingATrainSchedulesBothTimes() {
        var plan = AlertPlan()
        let changes = update(&plan, toWork, at: early)
        #expect(changes.add.map(\.id) == ["leave", "stop-0"])
        // An 8 minute walk and 3 to spare.
        #expect(changes.add[0].at == at("2026-12-23 06:38"))
        #expect(changes.add[0].kind == .leave(from: "home", isCanceled: false))
        // Five minutes out, not as it leaves Harlem 12 minutes away.
        #expect(changes.add[1].at == at("2026-12-23 07:20"))
        #expect(update(&plan, toWork, at: early + 60) == .init())
    }

    @Test func aShortLastStretchWaitsForTheStopBefore() throws {
        let legs = toWork.legs[0]
        let calls = legs.calls.dropLast().map { $0 }
        let last = try #require(calls.last)
        let near = Option.Call(station: grandCentral, arrival: last.departure + 120, departure: last.departure + 120)
        let option = Option(legs: [Option.Leg(train: "310", headsign: "", line: "Harlem", isPeak: true, track: nil, mayLeaveEarly: false, calls: calls + [near])])
        var plan = AlertPlan()
        #expect(update(&plan, option, at: early).add.last?.at == last.departure)
    }

    @Test func eachTrainOfAChangeSaysWhenToGetOff() {
        let option = options("74", "116", "2026-12-23 06:00", "2026-12-23 09:00")[0]
        var plan = AlertPlan()
        #expect(update(&plan, option, at: early).add.map(\.id) == ["leave", "stop-0", "stop-1"])
    }

    @Test func aDelayMovesThemAndAWobbleDoesNot() {
        var plan = AlertPlan()
        _ = update(&plan, toWork, at: early)
        #expect(update(&plan, toWork, feed(toWork, delay: 10, track: "4"), at: early) == .init())
        let late = update(&plan, toWork, feed(toWork, delay: 300, track: "4"), at: early)
        #expect(late.add.map(\.at) == [at("2026-12-23 06:43"), at("2026-12-23 07:25")])
    }

    @Test func withNoConnectionGPSMovesTheNextStop() {
        var plan = AlertPlan(), ride = Ride(toWork)
        _ = plan.update(ride, realtime: nil, places: places, position: nil, at: early)
        let harlem = toWork.legs[0].calls[1], now = harlem.departure + 240
        ride.observe(harlem.station.coordinate, at: now)
        let changes = plan.update(ride, realtime: nil, places: places, position: harlem.station.coordinate, at: now)
        #expect(changes.add.map(\.id) == ["stop-0"])
        #expect(abs(changes.add[0].at.timeIntervalSince(at("2026-12-23 07:24"))) < 60)
    }

    // MARK: Once each

    @Test func oneThatWentOffStaysQuietWhateverTheDelayDoes() {
        var plan = AlertPlan()
        _ = update(&plan, toWork, at: early)
        let changes = update(&plan, toWork, feed(toWork, delay: 1_200, track: "4"), at: at("2026-12-23 06:39"))
        #expect(changes.add.map(\.id) == ["stop-0"] && changes.remove.isEmpty)
    }

    @Test func oneWhoseTimeIsSuddenlyPastGoesOffNow() {
        var plan = AlertPlan()
        let now = at("2026-12-23 06:41")
        // Ten minutes late, so 6:48 is the time to leave, until it makes the time up.
        _ = update(&plan, toWork, feed(toWork, delay: 600, track: "4"), at: early)
        let changes = update(&plan, toWork, feed(toWork, track: "4"), at: now)
        #expect(changes.add.first?.id == "leave" && changes.add[0].at <= now)
        #expect(update(&plan, toWork, feed(toWork, track: "4"), at: now + 30) == .init())
    }

    @Test func aTimeAlreadyPastWhenYouChooseIsNoNews() {
        var plan = AlertPlan()
        #expect(update(&plan, toWork, at: at("2026-12-23 06:40")).add.map(\.id) == ["stop-0"])
        // Unless a delay gives you the time back.
        #expect(update(&plan, toWork, feed(toWork, delay: 900, track: "4"), at: at("2026-12-23 06:41")).add.map(\.id) == ["leave", "stop-0"])
    }

    @Test func survivesARelaunch() throws {
        var plan = AlertPlan()
        _ = update(&plan, toWork, at: early)
        plan = try JSONDecoder().decode(AlertPlan.self, from: JSONEncoder().encode(plan))
        #expect(update(&plan, toWork, at: early + 60) == .init())
    }

    // MARK: The last call

    private func updateLastCall(_ plan: inout AlertPlan, _ realtime: Realtime? = nil, minutes: Int = 2, position: Coordinate? = nil, at now: Date) -> AlertPlan.Changes {
        plan.update(ride(toWork, realtime), realtime: realtime, places: places, position: position, lastCall: minutes, at: now)
    }

    /// Leave at 6:38, or at 6:41 with nothing to spare.
    @Test func warnsYouBeforeTheLastMomentToLeave() {
        var plan = AlertPlan()
        let changes = updateLastCall(&plan, at: early)
        #expect(changes.add.map(\.id) == ["leave", "last-call", "stop-0"] && changes.add[1].at == at("2026-12-23 06:39"))
        #expect(changes.add[1].kind == .lastCall(from: "home"))
        // Also when you chose the Train too late for the first.
        var late = AlertPlan()
        #expect(updateLastCall(&late, at: at("2026-12-23 06:38") + 30).add.map(\.id) == ["last-call", "stop-0"])
    }

    @Test func leavingWithdrawsTheLastCallBeforeYouAreFar() {
        var plan = AlertPlan()
        _ = updateLastCall(&plan, position: places.home?.coordinate, at: early)
        let door = places.home!.coordinate, corner = Coordinate(latitude: door.latitude - 0.0013, longitude: door.longitude)
        #expect(updateLastCall(&plan, position: corner, at: at("2026-12-23 06:38") + 10).remove == ["last-call"])
    }

    @Test func aLastCallThatIsNoLaterThanLeavingIsLeftOut() {
        for minutes in [0, 3, 10] {
            var plan = AlertPlan()
            #expect(updateLastCall(&plan, minutes: minutes, at: early).add.map(\.id) == ["leave", "stop-0"])
        }
    }

    @Test func theLastCallMovesWithADelayAndTheSetting() {
        var plan = AlertPlan()
        _ = updateLastCall(&plan, at: early)
        #expect(updateLastCall(&plan, minutes: 1, at: early).add.map(\.at) == [at("2026-12-23 06:40")])
        let late = updateLastCall(&plan, feed(toWork, delay: 300, track: "4"), minutes: 1, at: early)
        #expect(late.add.first { $0.id == "last-call" }?.at == at("2026-12-23 06:45"))
        #expect(updateLastCall(&plan, feed(toWork, delay: 300, track: "4"), minutes: 0, at: early).remove == ["last-call"])
        #expect(updateLastCall(&plan, feed(toWork, isCanceled: true), at: early).add.map(\.id) == ["leave"])
    }

    @Test func theWatchIsToldOnlyOfALastCallStillToCome() {
        var plan = AlertPlan()
        _ = updateLastCall(&plan, at: early)
        let time = at("2026-12-23 06:39")
        #expect(plan.lastCall(after: early)?.at == time && plan.lastCall(after: time) == nil)
        let call = WristCall(at: time, title: "", body: "")
        #expect(call.wait(from: time - 90) == 90 && call.wait(from: time) == nil && call.wait(from: .distantPast) == nil)
    }

    // MARK: Withdrawn

    @Test func onYourWayNeedsNoLeaveNow() {
        var plan = AlertPlan()
        _ = update(&plan, toWork, position: places.home?.coordinate, at: early)
        #expect(update(&plan, toWork, position: whitePlains.coordinate, at: early + 300).remove == ["leave"])
    }

    @Test func endingTheRideWithdrawsThem() {
        var plan = AlertPlan()
        _ = update(&plan, toWork, at: early)
        #expect(plan.update(nil, realtime: nil, places: places, position: nil, at: early).remove == ["leave", "stop-0"])
        #expect(plan == AlertPlan())
    }

    @Test func aCanceledTrainSaysSoWhenYouWouldLeave() {
        var plan = AlertPlan()
        _ = update(&plan, toWork, at: early)
        let changes = update(&plan, toWork, feed(toWork, isCanceled: true), at: early + 60)
        #expect(changes.add.map(\.kind) == [.leave(from: "home", isCanceled: true)])
        #expect(changes.remove == ["stop-0"])
    }

    // MARK: Tracks

    @Test func aTrackIsNewsOnceItsPosted() {
        var plan = AlertPlan()
        let now = at("2026-12-23 16:45")
        _ = update(&plan, toHome, feed(toHome), at: now)
        let posted = update(&plan, toHome, feed(toHome, track: "106"), at: now + 60)
        #expect(posted.add == [JourneyAlert(kind: .track("106", isChange: false), leg: 0, at: now + 60)])
        #expect(update(&plan, toHome, feed(toHome, track: "106"), at: now + 90) == .init())
        #expect(update(&plan, toHome, feed(toHome, track: "32"), at: now + 120).add.map(\.kind) == [.track("32", isChange: true)])
    }

    @Test func aTrackYouSawAsYouChoseIsNoNews() {
        var plan = AlertPlan()
        let changes = update(&plan, toHome, feed(toHome, track: "106"), at: at("2026-12-23 16:55"))
        #expect(!changes.add.contains { $0.id == "track-0" })
    }

    @Test func thePlannedTrackIsNoNewsButAnotherIs() {
        var plan = AlertPlan()
        _ = update(&plan, toWork, at: early)
        #expect(update(&plan, toWork, feed(toWork, track: "4"), at: early + 60) == .init())
        var other = AlertPlan()
        _ = update(&other, toWork, at: early)
        #expect(update(&other, toWork, feed(toWork, track: "2"), at: early + 60).add.map(\.kind) == [.track("2", isChange: true)])
    }

    @Test func aTrainThatHasLeftHasNoTrackToFind() {
        var plan = AlertPlan()
        _ = update(&plan, toHome, feed(toHome), at: at("2026-12-23 16:45"))
        #expect(update(&plan, toHome, feed(toHome, track: "106"), at: at("2026-12-23 17:10")).add.isEmpty)
    }

    @Test func runsOffScreenOnlyAroundTheRide() {
        let ride = Ride(toHome)
        #expect(ride.feedInterval(at: at("2026-12-23 16:00")) == 120)
        #expect(ride.feedInterval(at: at("2026-12-23 16:50")) == 30)
        #expect(ride.feedInterval(at: at("2026-12-23 17:20")) == 120)
        #expect(!ride.needsFollowing(at: at("2026-12-23 08:00")))
        #expect(ride.needsFollowing(at: at("2026-12-23 17:20")) && !ride.needsFollowing(at: at("2026-12-23 17:50")))
    }
}
