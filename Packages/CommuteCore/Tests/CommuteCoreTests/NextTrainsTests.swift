@testable import CommuteCore
import Foundation
import Testing

private let whitePlains = schedule.station("74")!, grandCentral = schedule.station("1")!
private let day = "2026-12-23 "

private func place(_ station: Station, minutes: Double) -> Place {
    var place = Place(address: "", coordinate: station.coordinate, station: station)
    place.walk = Walk(duration: minutes * 60, path: [])
    return place
}

/// An 8 minute walk at home, 9 at work, and 3 to spare.
private let places = Places(home: place(whitePlains, minutes: 8), work: place(grandCentral, minutes: 9))

private func outlook(_ leaves: String, _ arrives: String, late: Double = 0, canceled: Bool = false) -> Outlook {
    let leg = Option.Leg(train: leaves, headsign: "", line: "Harlem", isPeak: true, track: nil, mayLeaveEarly: false, calls: [
        Option.Call(station: grandCentral, arrival: at(day + leaves), departure: at(day + leaves)),
        Option.Call(station: whitePlains, arrival: at(day + arrives), departure: at(day + arrives)),
    ])
    let key = Realtime.Key(train: leaves, station: "1", scheduled: at(day + leaves))
    let call = Realtime.Call(arrivalDelay: late * 60, departureDelay: late * 60, isCanceled: canceled)
    return Outlook(Option(legs: [leg]), realtime: Realtime(asOf: at(day + "17:00"), calls: [key: call]))
}

/// The Grand Central evening the mockups use.
private let mockups = [outlook("17:38", "18:13"), outlook("17:40", "18:24"), outlook("17:57", "18:32"), outlook("17:58", "18:45")]

private extension NextTrains.Entry { var train: String { outlook.option.legs[0].train } }

@Suite struct NextTrainsTests {
    private func evening(at time: String) -> NextTrains { NextTrains(mockups, places: places, at: at(day + time)) }

    @Test func theNextTrainLeavesYouYourMinutesToSpare() {
        let trains = evening(at: "17:26")
        #expect(trains.next?.train == "17:38" && trains.goNow == nil)
        #expect(trains.later.map(\.train) == ["17:40", "17:57", "17:58"])
    }

    @Test(arguments: [("17:27", 2), ("17:28", 1)])
    func anEarlierTrainIsStillInReachWithoutThem(time: String, left: Int) {
        let trains = evening(at: time)
        #expect(trains.goNow?.train == "17:38" && trains.minutesLeft == left)
        #expect(trains.next?.train == "17:40")
    }

    @Test func itStaysInReachThroughTheLastMinute() {
        let trains = evening(at: "17:29")
        #expect(trains.goNow?.train == "17:38" && trains.minutesLeft == 0)
        #expect(trains.next?.train == "17:57")
        // The 5:40 is in reach too, but the 5:38 gets in first.
        #expect(evening(at: "17:30").goNow?.train == "17:40")
        #expect(evening(at: "17:32").goNow == nil)
    }

    @Test func neverHurriesYouForATrainThatGetsInNoSooner() {
        let trains = NextTrains([outlook("17:38", "18:30"), outlook("17:40", "18:24")], places: places, at: at(day + "17:27"))
        #expect(trains.goNow == nil && trains.next?.train == "17:40")
    }

    @Test func aLateTrainIsJudgedByWhenItWillLeave() {
        let trains = NextTrains([outlook("17:38", "18:13", late: 4), outlook("17:57", "18:32")], places: places, at: at(day + "17:30"))
        #expect(trains.next?.train == "17:38" && trains.next?.journey.leaveBy == at(day + "17:30"))
    }

    @Test func skipsACanceledTrainAndNamesIt() {
        let outlooks = [outlook("17:38", "18:13"), outlook("17:40", "18:24", canceled: true), outlook("17:57", "18:32")]
        let trains = NextTrains(outlooks, places: places, at: at(day + "17:28"))
        #expect(trains.goNow?.train == "17:38" && trains.next?.train == "17:57")
        #expect(trains.canceled?.option.legs[0].train == "17:40")
        // Too late to have caught it anyway.
        #expect(NextTrains(outlooks, places: places, at: at(day + "17:29")).canceled == nil)
    }

    @Test func withNoWalkItIsTheFirstToLeave() {
        let trains = NextTrains(mockups, places: Places(), at: at(day + "17:39"))
        #expect(trains.next?.train == "17:40" && trains.goNow == nil)
        #expect(trains.next?.journey.leaveBy == nil)
    }

    @Test func nothingLeft() {
        let trains = NextTrains(mockups, places: places, at: at(day + "18:30"))
        #expect(trains.next == nil && trains.goNow == nil && trains.later.isEmpty)
    }

    @Test(arguments: [("00:30", false), ("04:00", true), ("11:59", true), ("12:00", false), ("23:00", false)])
    func theLikelyTripGoesToWorkInTheMorning(time: String, toWork: Bool) {
        #expect(places.likelyTrip(at: at(day + time)) == (toWork ? usualTrip : usualTrip.reversed))
    }
}

@Suite struct CountdownTests {
    private func countdown(at time: String, places: Places = places) -> Countdown? {
        let now = at(day + time)
        return NextTrains(mockups, places: places, at: now).countdown(at: now)
    }

    /// The 5:38 is a 9 minute walk and 3 to spare away.
    @Test(arguments: [("17:15", 11), ("17:25", 1), ("17:26", 0)])
    func countsToWhenYouHaveToLeave(time: String, minutes: Int) throws {
        let countdown = try #require(countdown(at: time))
        #expect(countdown.goal == .leaving && countdown.entry.train == "17:38")
        #expect(countdown.minutes == minutes && countdown.date == at(day + "17:26"))
        #expect(countdown.later.map(\.train) == ["17:40", "17:57", "17:58"])
    }

    @Test func onceTheLeaveByTimeHasGoneItSaysWhatIsLeft() throws {
        let countdown = try #require(countdown(at: "17:27"))
        #expect(countdown.goal == .goingNow(minutesLeft: 2) && countdown.entry.train == "17:38")
        #expect(countdown.minutes == 0 && countdown.later.map(\.train) == ["17:40", "17:57", "17:58"])
    }

    @Test func movesOnWhenTheTrainIsOutOfReach() {
        #expect(countdown(at: "17:32")?.entry.train == "17:57")
        #expect(countdown(at: "18:30") == nil)
    }

    @Test func withNoWalkItCountsToTheTrain() throws {
        let countdown = try #require(countdown(at: "17:27", places: Places()))
        #expect(countdown.goal == .train && countdown.minutes == 11 && countdown.date == at(day + "17:38"))
    }

    @Test(arguments: [("16:26", nil), ("16:27", 59)])
    func anHourAheadItGivesTheTime(time: String, minutes: Int?) {
        #expect(countdown(at: time)?.minutes == minutes)
    }

    /// The 5:57 is to be left for by 5:45, or 5:48 with nothing to spare.
    @Test(arguments: [("17:15", Countdown.Goal.leaving, 30), ("17:45", .leaving, 0), ("17:46", .goingNow(minutesLeft: 2), 0),
                      ("17:48", .goingNow(minutesLeft: 0), 0), ("17:49", .train, 8)])
    func countsToAnyTrainYouSelect(time: String, goal: Countdown.Goal, minutes: Int) {
        let countdown = Countdown(to: mockups[2], places: places, at: at(day + time))
        #expect(countdown.goal == goal && countdown.minutes == minutes && countdown.entry.train == "17:57")
    }

    @Test func selectingTheNextTrainChangesNothing() throws {
        for time in ["17:15", "17:26", "17:27"] {
            let shown = try #require(countdown(at: time)), selected = Countdown(to: shown.entry.outlook, places: places, at: at(day + time))
            #expect(selected.goal == shown.goal && selected.date == shown.date && selected.minutes == shown.minutes)
        }
    }

    @Test func aSelectedTrainWithNoWalkCountsToTheTrain() {
        let countdown = Countdown(to: mockups[2], places: Places(), at: at(day + "17:50"))
        #expect(countdown.goal == .train && countdown.minutes == 7)
    }
}

@Suite struct OutOfReachTests {
    private func isOutOfReach(_ outlook: Outlook = mockups[0], at time: String, from position: Coordinate? = nil, places: Places = places) -> Bool {
        outlook.isOutOfReach(from: position, places: places, at: at(day + time))
    }

    /// The 5:38 is a 9 minute walk away, and has left by 5:39.
    @Test(arguments: [("17:26", false), ("17:29", false), ("17:30", true), ("17:38", true), ("17:39", false)])
    func onceYouCannotWalkToItInTime(time: String, expected: Bool) {
        #expect(isOutOfReach(at: time) == expected)
    }

    @Test func aDelayBringsItBack() {
        #expect(!isOutOfReach(outlook("17:38", "18:13", late: 4), at: "17:32"))
    }

    @Test func withNoWalkNothingIs() {
        #expect(!isOutOfReach(at: "17:38", places: Places()))
    }

    @Test func notOnceYouAreOnYourWay() {
        let there = grandCentral.coordinate, office = Coordinate(latitude: there.latitude + 0.009, longitude: there.longitude)
        var work = Place(address: "", coordinate: office, station: grandCentral)
        work.walk = Walk(duration: 540, path: [])
        let places = Places(home: places.home, work: work)
        #expect(!isOutOfReach(at: "17:36", from: there, places: places))
        #expect(isOutOfReach(at: "17:36", from: office, places: places))
    }
}

@Suite struct SightingTests {
    @Test(arguments: [(Places.Kind.home, "00:46"), (.home, "17:00"), (.work, "09:30"), (.work, "18:00")])
    func whereYouWereSeenBeatsTheClock(end: Places.Kind, time: String) {
        let now = at(day + time)
        let trip = places.likelyTrip(at: now, sighting: Sighting(end: end, seenAt: now.addingTimeInterval(-3_600)))
        #expect(trip == (end == .home ? usualTrip : usualTrip.reversed))
    }

    @Test func anOldSightingLeavesItToTheClock() {
        let morning = Sighting(end: .home, seenAt: at(day + "08:00"))
        #expect(places.likelyTrip(at: at(day + "17:00"), sighting: morning) == usualTrip.reversed)
    }

    @Test func theNearerEndIsTheOneYouAreAt() {
        let now = at(day + "12:00")
        #expect(places.sighting(near: whitePlains.coordinate, at: now, in: schedule) == Sighting(end: .home, seenAt: now))
        #expect(places.sighting(near: grandCentral.coordinate, at: now, in: schedule)?.end == .work)
        #expect(Places().sighting(near: grandCentral.coordinate, at: now, in: schedule) == nil)
    }

    /// iOS may show the last entries for hours, so the turn has to be in the timeline.
    @Test func theTimelineTurnsWhenTheSightingGetsOld() throws {
        let start = at(day + "16:50")
        let moments = NextTrainsTimeline(from: start, schedule: schedule, realtime: nil, places: places,
                                         sighting: Sighting(end: .home, seenAt: start)).moments
        #expect(moments[0].trip == usualTrip)
        let turn = try #require(moments.first { $0.trip == usualTrip.reversed })
        #expect(abs(turn.date.timeIntervalSince(start) - 7_200) <= 60)
    }
}

@Suite struct NextTrainsTimelineTests {
    @Test func withNoHomeThereIsNoTripToShow() {
        let moments = NextTrainsTimeline(from: at(day + "16:50"), schedule: schedule, realtime: nil, places: Places()).moments
        #expect(moments.allSatisfy { $0.trip == nil && $0.trains.next == nil })
        var places = Places()
        places.standIn = "74"
        #expect(NextTrainsTimeline(from: at(day + "16:50"), schedule: schedule, realtime: nil, places: places).moments[0].trip == usualTrip.reversed)
    }

    private func timeline(_ time: String, realtime: Realtime? = nil) -> NextTrainsTimeline {
        NextTrainsTimeline(from: at(day + time).addingTimeInterval(20), schedule: schedule, realtime: realtime, places: places)
    }

    @Test func startsNowThenRunsOnTheMinute() {
        let moments = timeline("16:50").moments
        #expect(moments[0].date == at(day + "16:50").addingTimeInterval(20))
        #expect(moments[1].date == at(day + "16:51") && moments[2].date == at(day + "16:52"))
        #expect(moments.map(\.date) == moments.map(\.date).sorted())
        #expect(moments.count < 250)
    }

    /// Whatever iOS shows at any minute has to match an answer worked out then.
    @Test(arguments: ["05:30", "09:00", "16:50", "23:30"])
    func everyMinuteShowsWhatAFreshRunWould(start: String) throws {
        let moments = timeline(start).moments
        for minute in 1...600 {
            let date = at(day + start).addingTimeInterval(Double(minute) * 60)
            let shown = try #require(moments.last { $0.date <= date })
            let trip = places.likelyTrip(at: date)
            let options = schedule.options(for: try #require(trip), leaving: date.addingTimeInterval(-7_200)...Schedule.listing(from: date).upperBound)
            let fresh = NextTrains(options.map { Outlook($0, realtime: nil) }, places: places, at: date)
            #expect(shown.trip == trip, "\(date)")
            #expect(shown.trains.next == fresh.next && shown.trains.goNow == fresh.goNow, "\(date)")
            #expect(shown.isByTheMinute == (minute <= 180), "\(date)")
            if shown.isByTheMinute { #expect(shown.date == date) }
        }
    }

    @Test func liveDataAgesAndThenLapses() throws {
        let key = Realtime.Key(train: "355", station: "1", scheduled: at(day + "17:09"))
        let realtime = Realtime(asOf: at(day + "16:50"), calls: [key: .init(arrivalDelay: 240, departureDelay: 240)])
        let moments = timeline("16:50", realtime: realtime).moments
        #expect(moments[0].freshness == .live && moments[0].trains.next?.outlook.minutesLate == 4)
        #expect(moments[5].freshness == .aged(minutes: 5))
        #expect(try #require(moments.last).freshness == .scheduledOnly)
    }

    @Test func asksForMoreRunsWhileCommuting() {
        #expect(timeline("17:00").refresh == at(day + "17:15").addingTimeInterval(20))
        #expect(timeline("13:00").refresh == at(day + "14:00").addingTimeInterval(20))
    }
}
