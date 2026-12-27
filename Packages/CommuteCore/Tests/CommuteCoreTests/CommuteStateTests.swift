@testable import CommuteCore
import Foundation
import Testing

@Suite struct CommuteStateTests {
    private static let evening = at("2026-12-23 17:00")
    private let whitePlains = schedule.station("74")!.coordinate, grandCentral = schedule.station("1")!.coordinate
    /// Train 355: 5:09 from Grand Central, 5:20 at Harlem, 5:48 at White Plains.
    private let train = options("1", "74", "2026-12-23 17:00", "2026-12-23 18:00")[0]
    /// On its track half way from Harlem, where it's due about 5:34.
    private var halfway: Coordinate { schedule.path(of: train.legs[0]).between(schedule.station("4")!.coordinate, whitePlains).point(at: 0.5)! }
    private let toWork = TripEnds(usualTrip), wayHome = TripEnds(usualTrip.reversed)

    private func place(_ station: Station.ID, metresNorth: Double = 0) -> Place {
        let station = schedule.station(station)!, there = station.coordinate
        return Place(address: "1 Main St", coordinate: Coordinate(latitude: there.latitude + metresNorth / 111_320, longitude: there.longitude), station: station)
    }

    private func state(_ places: Places? = nil, ends: TripEnds? = nil, ride: Ride? = nil, choice: Choice? = nil, at now: Date = evening) -> CommuteState {
        CommuteState(schedule: schedule, places: places ?? Places(home: place("74"), work: place("1")), ends: ends, ride: ride, choice: choice, at: now)
    }

    private func fix(_ position: Coordinate, _ time: Date, accuracy: Double = 10, speed: Double = 0) -> Fix {
        Fix(coordinate: position, accuracy: accuracy, speed: speed, course: speed > 0 ? 30 : nil, time: time)
    }

    private func locate(_ state: inout CommuteState, _ position: Coordinate, _ time: Date, accuracy: Double = 10, speed: Double = 0, isFirst: Bool = false) {
        state.located(at: fix(position, time, accuracy: accuracy, speed: speed), isFirst: isFirst, at: time)
    }

    // MARK: The Walk from where you are

    /// About 9 minutes south of Harlem-125 St, and near no Place.
    private var nearHarlem: Coordinate {
        let harlem = schedule.station("4")!.coordinate
        return Coordinate(latitude: harlem.latitude - 0.005, longitude: harlem.longitude)
    }

    private func leaveBy(_ state: CommuteState) throws -> Date? { Plan(try #require(state.upcoming.first), places: state.places).leaveBy }

    @Test func awayFromYourPlacesTheWalkCountsFromWhereYouAre() throws {
        var state = state(at: at("2026-12-23 17:00"))
        locate(&state, nearHarlem, Self.evening, isFirst: true)
        state.go(to: .address(state.places.home!), at: Self.evening)
        // The 5:20 may go at 5:15. Take off 9 minutes to walk and 3 to spare.
        let plan = Plan(try #require(state.upcoming.first), places: state.places)
        #expect(plan.start?.isHere == true && plan.leaveBy?.clock == at("2026-12-23 17:03").clock)
        #expect(state.places.kept.here == nil)
    }

    @Test func atTheStationOrMovingThereIsNoWalkToCount() throws {
        var state = state()
        locate(&state, schedule.station("4")!.coordinate, Self.evening, isFirst: true)
        state.go(to: .address(state.places.home!), at: Self.evening)
        #expect(try leaveBy(state) == nil)
        locate(&state, nearHarlem, Self.evening + 10, speed: 12)
        #expect(try leaveBy(state) == nil)
    }

    @Test func aStationYouPickedToStartFromHasNoWalk() throws {
        var state = state()
        locate(&state, nearHarlem, Self.evening, isFirst: true)
        state.start(from: .station("4"), at: Self.evening)
        #expect(try leaveBy(state) == nil)
    }

    @Test func walkingToTheTrainYouFollowKeepsItsLeaveByTime() throws {
        var state = state()
        locate(&state, nearHarlem, Self.evening, isFirst: true)
        state.go(to: .address(state.places.home!), at: Self.evening)
        let option = try #require(state.upcoming.first).option
        state.follow(option, at: Self.evening)
        let leaveBy = Plan(try #require(state.ride), realtime: nil, places: state.places).leaveBy
        locate(&state, schedule.station("4")!.coordinate, Self.evening + 300)
        let later = Plan(try #require(state.ride), realtime: nil, places: state.places).leaveBy
        #expect(leaveBy != nil && later == leaveBy)
    }

    // MARK: Which way the Trip goes

    @Test func theFirstFixPicksTheDirectionAndLaterOnesDoNot() {
        let morning = at("2026-12-23 07:00")
        var state = state(at: morning)
        #expect(state.ends == toWork)
        locate(&state, grandCentral, morning, isFirst: true)
        #expect(state.ends == wayHome)
        locate(&state, whitePlains, morning + 60)
        #expect(state.ends == wayHome)
    }

    @Test func atHomeInTheEveningItAsksWhereTo() {
        var state = state()
        locate(&state, whitePlains, Self.evening, isFirst: true)
        #expect(state.ends == TripEnds(from: "74", to: nil) && state.upcoming.isEmpty)
        // Tomorrow it's to work again, and back to asking after.
        state.planTomorrow(at: Self.evening)
        #expect(state.ends == toWork && !state.upcoming.isEmpty)
        state.plan(from: nil, at: Self.evening + 10)
        #expect(state.ends == TripEnds(from: "74", to: nil))
    }

    @Test func fromAnywhereElseItsHome() {
        var state = state()
        locate(&state, schedule.station("80")!.coordinate, Self.evening, isFirst: true)
        #expect(state.ends == TripEnds(from: "80", to: "74"))
    }

    @Test func aSwapStandsUntilYouComeBack() {
        let morning = at("2026-12-23 07:00")
        var state = state(at: morning)
        state.choose(state.ends.reversed, at: morning)
        locate(&state, whitePlains, morning + 10, isFirst: true)
        #expect(state.ends == wayHome)
        state.returned(at: morning + 60)
        locate(&state, whitePlains, morning + 61, isFirst: true)
        #expect(state.ends == toWork)
    }

    @Test func aBetterFixMayStillChangeTheStandInForHalfAMinute() {
        let elsewhere = schedule.station("80")!.coordinate
        var state = state(Places())
        #expect(state.trip == nil)
        locate(&state, elsewhere, Self.evening, accuracy: 500, isFirst: true)
        #expect(state.places.standIn == "80")
        var late = state
        locate(&state, whitePlains, Self.evening + 20)
        #expect(state.places.standIn == "74")
        locate(&late, whitePlains, Self.evening + 40)
        #expect(late.places.standIn == "80")
    }

    @Test func stationsYouPickedOutlastTheNearestForAnHour() {
        for (minutes, origin) in [(59.0, "116"), (61, "74")] {
            var state = state(Places())
            state.choose(TripEnds(from: "116", to: "1"), at: Self.evening)
            let back = Self.evening + minutes * 60
            state.returned(at: back)
            locate(&state, whitePlains, back, isFirst: true)
            #expect(state.ends == TripEnds(from: origin, to: "1") || state.ends == TripEnds(from: "1", to: origin))
        }
    }

    @Test func movingHomeChangesTheTripButAStandInLeavesOneYouPicked() {
        var state = state()
        state.choose(TripEnds(from: "116", to: "4"), at: Self.evening)
        var places = state.places
        places.standIn = "80"
        state.change(places, at: Self.evening)
        #expect(state.ends == TripEnds(from: "116", to: "4"))
        places.home = place("80")
        state.change(places, at: Self.evening)
        #expect(state.ends == TripEnds(from: "1", to: "80"))
    }

    // MARK: Nearby and the Ride

    @Test func theTrainYouAreOnTurnsTheTripRound() {
        var state = state()
        state.tick(to: at("2026-12-23 17:34"))
        locate(&state, halfway, at("2026-12-23 17:34"), speed: 25)
        #expect(state.nearby?.option == train && state.ends == wayHome)
        #expect(!state.earlier.contains { $0.option == train })
        // Unless you picked that way yourself.
        var picked = self.state()
        picked.choose(toWork, at: Self.evening)
        picked.tick(to: at("2026-12-23 17:34"))
        locate(&picked, halfway, at("2026-12-23 17:34"), speed: 25)
        #expect(picked.nearby == nil && picked.ends == toWork)
    }

    @Test func nearbyOutlastsFiveMinutesWithNoFix() {
        var state = state(ends: wayHome, at: at("2026-12-23 17:34"))
        locate(&state, halfway, at("2026-12-23 17:34"), speed: 25)
        state.tick(to: at("2026-12-23 17:39"))
        #expect(state.nearby != nil)
        state.tick(to: at("2026-12-23 17:40"))
        #expect(state.nearby == nil)
    }

    @Test func boardingWhatIsNearbyKeepsItsDelayAndPutsYouAboard() {
        var state = state(ends: wayHome, at: at("2026-12-23 17:38"))
        locate(&state, halfway, at("2026-12-23 17:38"), speed: 25)
        let nearby = state.nearby
        state.follow(train, at: at("2026-12-23 17:39"))
        #expect(nearby?.delay(at: state.now) != nil && state.ride == nearby)
        #expect(state.presence == .aboard && state.nearby == nil)
        #expect(state.choice == Choice(nearby, at: at("2026-12-23 17:39")))
    }

    @Test func aRideEndsHalfAnHourAfterYouArrive() {
        var state = state(ends: wayHome)
        state.follow(train, at: Self.evening)
        let end = Plan(Ride(train), realtime: nil, places: state.places).arrival + 1_800
        state.tick(to: end)
        #expect(state.ride != nil)
        state.tick(to: end + 1)
        #expect(state.ride == nil)
        // The other device still has it, and can't bring it back.
        #expect(state.choice?.ride != nil)
        state.received(state.choice!, at: end + 2)
        #expect(state.ride == nil)
    }

    @Test func theLaterChoiceStandsAndShowsItsTrip() {
        var state = state()
        state.received(Choice(Ride(train), at: Self.evening), at: Self.evening + 5)
        #expect(state.ride?.option == train && state.ends == wayHome)
        state.received(Choice(nil, at: Self.evening - 60), at: Self.evening + 10)
        #expect(state.ride != nil)
        state.received(Choice(nil, at: Self.evening + 6), at: Self.evening + 10)
        #expect(state.ride == nil)
    }

    // MARK: The list

    @Test func aTrainOutOfReachIsEarlierUntilYouAreOnYourWay() {
        // Half an hour's walk from the Station, so the 5:09 is out of reach.
        let work = place("1", metresNorth: -1_900)
        var state = state(Places(home: place("74"), work: work), ends: wayHome)
        #expect(state.earlier.last?.option == train)
        locate(&state, grandCentral, Self.evening + 5)
        #expect(state.upcoming.first?.option == train)
        // Eleven minutes on, that position no longer says where you are. But one you selected stays.
        var lost = CommuteState(schedule: schedule, places: state.places, ends: wayHome, at: Self.evening)
        locate(&lost, grandCentral, Self.evening - 660)
        lost.tick(to: Self.evening)
        #expect(lost.earlier.last?.option == train)
        lost.select(train, at: Self.evening)
        lost.tick(to: Self.evening + 60)
        #expect(lost.upcoming.first?.option == train && lost.selected == train)
        lost.returned(at: Self.evening + 3_601)
        #expect(lost.selected == nil)
    }

    @Test func realtimeIsDroppedAfterAnHour() {
        var state = state(ends: wayHome)
        let key = Realtime.Key(train: "355", station: "1", scheduled: at("2026-12-23 17:09"))
        let feed = { (time: Date, late: TimeInterval) in Realtime(asOf: time, calls: [key: .init(arrivalDelay: late, departureDelay: late)]) }
        state.received(feed(Self.evening, 300), at: Self.evening + 5)
        #expect(state.upcoming.first?.minutesLate == 5)
        state.tick(to: Self.evening + 3_600)
        #expect(state.realtime != nil)
        state.tick(to: Self.evening + 3_601)
        #expect(state.realtime == nil)
    }

    // MARK: Planning ahead

    @Test func tomorrowTurnsTheTripRoundAndNowPutsItBack() {
        var state = state(ends: wayHome)
        #expect(!state.isPlanningTomorrow)
        state.planTomorrow(at: Self.evening)
        #expect(state.isPlanningTomorrow && state.ends == toWork)
        #expect(state.upcoming.allSatisfy { $0.departure >= at("2026-12-24 07:00") } && !state.upcoming.isEmpty)
        state.plan(from: nil, at: Self.evening + 60)
        #expect(state.plannedStart == nil && state.ends == wayHome)
        // Stations picked meanwhile stay.
        state.planTomorrow(at: Self.evening)
        state.choose(TripEnds(from: "116", to: "1"), at: Self.evening)
        state.plan(from: nil, at: Self.evening)
        #expect(state.ends == TripEnds(from: "116", to: "1"))
    }

    @Test func aPlanLastsAnHourAwayOrUntilItsTimeComes() {
        var state = state()
        let start = at("2026-12-23 21:00")
        state.plan(from: start, at: Self.evening)
        state.returned(at: Self.evening + 3_600)
        #expect(state.plannedStart == start)
        var away = state
        away.returned(at: Self.evening + 3_601)
        #expect(away.plannedStart == nil)
        state.tick(to: start)
        #expect(state.plannedStart == nil)
    }
}
