@testable import CommuteCore
import Foundation
import Testing

private let whitePlains = schedule.station("74")!, grandCentral = schedule.station("1")!

/// A Place whose Walk takes exactly `minutes`.
private func place(_ station: Station, minutes: Double) -> Place {
    var place = Place(address: "1 Main St", coordinate: station.coordinate, station: station)
    place.walk = Walk(duration: minutes * 60, path: [])
    return place
}

private let places = Places(home: place(whitePlains, minutes: 8), work: place(grandCentral, minutes: 12))

@Suite struct PlanTests {
    // 6:49 from White Plains, 7:25 at Grand Central.
    let toWork = options("74", "1", "2026-12-23 06:00", "2026-12-23 09:00")[0]
    // 5:09 from Grand Central, 5:48 at White Plains.
    let home = options("1", "74", "2026-12-23 17:00", "2026-12-23 18:00")[0]

    @Test func countsTheWalksAtBothEnds() {
        let plan = Plan(Outlook(toWork, realtime: nil), places: places)
        // An 8 minute walk and 3 to spare.
        #expect(plan.leaveBy == at("2026-12-23 06:38"))
        #expect(plan.lastCall == at("2026-12-23 06:41"))
        #expect(plan.arrival == at("2026-12-23 07:37"))
        #expect(plan.start?.place.role == .home && plan.finish?.place.role == .work)
    }

    /// What's on screen, in whole minutes: 6:49 less a walk that says 8 min is 6:41, whatever the seconds.
    @Test func theTimesOnScreenAddUp() {
        let places = Places(home: place(whitePlains, minutes: 7.3), work: place(grandCentral, minutes: 11.4))
        let call = Realtime.Call(arrivalDelay: 40, departureDelay: 40)
        let plan = Plan(Outlook(toWork, realtime: Realtime(asOf: at("2026-12-23 06:30"), calls: [
            Realtime.Key(train: "310", station: "74", scheduled: at("2026-12-23 06:49")): call, Realtime.Key(train: "310", station: "1", scheduled: at("2026-12-23 07:25")): call,
        ])), places: places)
        #expect(plan.lastCall == at("2026-12-23 06:41") && plan.leaveBy == at("2026-12-23 06:38") && plan.arrival == at("2026-12-23 07:37"))
    }

    /// Gets in at 7:25:00, and the subway leaves some seconds past the minute.
    @Test(arguments: [(330.0, 350.0, 5), (330, 360, 6), (330, 300, 6), (20, 30, 1)])
    func aWalkYouHaveTimeForFitsTheTimesAroundIt(walk: Double, gap: Double, minutes: Int) {
        let first = toWork.legs[0], leaves = first.arrival + gap
        var next = Option.Leg(train: "4", headsign: "", line: "4", isPeak: false, track: nil, mayLeaveEarly: false, calls: [
            Option.Call(station: grandCentral, arrival: leaves, departure: leaves), Option.Call(station: whitePlains, arrival: leaves + 600, departure: leaves + 600),
        ])
        next.walk = walk
        let ride = Ride(Option(legs: [first, next]))
        #expect(ride.walkMinutes(to: 1) == minutes && ride.walkMinutes(to: 0) == nil)
    }

    @Test func goingHomeSwapsTheWalks() {
        let plan = Plan(Outlook(home, realtime: nil), places: places)
        #expect(plan.leaveBy == at("2026-12-23 16:54"))
        #expect(plan.arrival == at("2026-12-23 17:56"))
    }

    @Test func withNoPlacesItIsStationToStation() {
        let plan = Plan(Outlook(toWork, realtime: nil), places: Places())
        #expect(plan.leaveBy == nil && plan.arrival == toWork.arrival)
    }

    @Test func aLateTrainMovesBothEnds() {
        let key = { Realtime.Key(train: "310", station: $0, scheduled: at($1)) }
        let late = Realtime.Call(arrivalDelay: 300, departureDelay: 300)
        let realtime = Realtime(asOf: at("2026-12-23 06:30"), calls: [key("74", "2026-12-23 06:49"): late, key("1", "2026-12-23 07:25"): late])
        var ride = Ride(toWork)
        ride.update(from: realtime)
        let plan = Plan(ride, realtime: realtime, places: places)
        #expect(plan.leaveBy == at("2026-12-23 06:43") && plan.arrival == at("2026-12-23 07:42"))
    }

    @Test func allowsForATrainThatMayLeaveEarly() throws {
        let early = try #require(options("4", "74", "2026-12-23 17:00", "2026-12-23 18:00").first)
        let harlem = Places(work: place(schedule.station("4")!, minutes: 10))
        // 5:20, but it can go at 5:15.
        #expect(Plan(Outlook(early, realtime: nil), places: harlem).leaveBy == at("2026-12-23 17:02"))
        #expect(Plan(Outlook(early, realtime: nil), places: harlem).lastCall == at("2026-12-23 17:05"))
    }

    @Test func anEstimatedWalkSaysSo() {
        let nearby = Coordinate(latitude: whitePlains.coordinate.latitude + 0.005, longitude: whitePlains.coordinate.longitude)
        let walk = Place(address: "", coordinate: nearby, station: whitePlains).walk
        #expect(!walk.isMeasured && walk.minutes == 9)  // 557 m in a straight line
    }

    @Test func suggestsTheNearestStationAndGrandCentralForWorkWhenItIsAWalkAway() {
        #expect(schedule.suggestedStation(isWork: false, near: Coordinate(latitude: 41.03, longitude: -73.78))?.id == "74")
        #expect(schedule.suggestedStation(isWork: true, near: Coordinate(latitude: 40.758, longitude: -73.985))?.id == "1")
        #expect(schedule.suggestedStation(isWork: true, near: Coordinate(latitude: 41.2, longitude: -73.73))?.id == "80")
    }
}

@Suite struct MapTests {
    let home = options("1", "74", "2026-12-23 17:00", "2026-12-23 18:00")[0]

    @Test func theTrackRunsTheWayYouTravel() throws {
        // The Schedule draws it southbound.
        let path = schedule.path(of: home.legs[0]).points
        #expect(path.count > 3)
        #expect(try #require(path.first).metres(to: grandCentral.coordinate) < 200)
        #expect(try #require(path.last).metres(to: whitePlains.coordinate) < 200)
    }

    @Test func withNoShapeItJoinsTheStations() throws {
        let holiday = try #require(options("74", "1", "2026-12-25 06:00", "2026-12-25 12:00").first)
        #expect(schedule.path(of: holiday.legs[0]).points == [whitePlains.coordinate, grandCentral.coordinate])
    }

    @Test func simplifyingKeepsTheBends() {
        let point = { Coordinate(latitude: 41 + $0, longitude: -73.5 + $1) }
        let path = LinePath([point(0, 0), point(0.01, 0.00001), point(0.02, 0), point(0.02, 0.02)])
        #expect(path.simplified(tolerance: 5).points == [point(0, 0), point(0.02, 0), point(0.02, 0.02)])
    }

    @Test func aWalksDotsKeepTheirPlacesAsTheMapZooms() {
        let point = { Coordinate(latitude: 41 + $0, longitude: -73.5) }
        // About 1,112 metres, in two parts.
        let walk = LinePath([point(0), point(0.003), point(0.01)])
        let near = walk.dots(metresPerPoint: 3), far = walk.dots(metresPerPoint: 6)
        #expect(Set(far).isSubset(of: near) && far.count < near.count)
        for (dots, scale) in [(near, 3.0), (far, 6.0)] {
            let gaps = zip(dots, dots.dropFirst()).map { $0.coordinate.metres(to: $1.coordinate) / scale }
            #expect(gaps.allSatisfy { (5.9...12.1).contains($0) })
            // Clear of the Place's pin and the Station.
            #expect(dots.allSatisfy { $0.coordinate.metres(to: point(0)) > 14 * scale && $0.coordinate.metres(to: point(0.01)) > 10 * scale })
        }
    }

    @Test func aWalkHasOnlySoManyDotsHoweverClose() {
        let walk = LinePath([Coordinate(latitude: 41, longitude: -73.5), Coordinate(latitude: 41.02, longitude: -73.5)])
        #expect((50...100).contains(walk.dots(metresPerPoint: 0.05).count))
        #expect(walk.dots(metresPerPoint: 1_000).isEmpty && walk.dots(metresPerPoint: 0).isEmpty && LinePath([]).dots(metresPerPoint: 3).isEmpty)
    }

    @Test func aTrainWithNoFeedIsPlacedByTheClock() throws {
        let ride = Ride(home)
        #expect(ride.trainPosition(at: at("2026-12-23 17:00"), realtime: nil, schedule: schedule) == nil)
        let harlem = schedule.station("4")!.coordinate
        // It's at Harlem at 5:20, half way there at 5:14:30.
        let near = try #require(ride.trainPosition(at: at("2026-12-23 17:20").addingTimeInterval(-5), realtime: nil, schedule: schedule))
        #expect(!near.isLive && near.coordinate.metres(to: harlem) < 250)
        let half = try #require(ride.trainPosition(at: at("2026-12-23 17:14").addingTimeInterval(30), realtime: nil, schedule: schedule))
        #expect((2_500...4_500).contains(half.coordinate.metres(to: harlem)))
        #expect(ride.trainPosition(at: at("2026-12-23 17:48"), realtime: nil, schedule: schedule) == nil)
    }

    @Test func theFeedsPositionWinsWhileItIsFresh() throws {
        let here = schedule.station("56")!.coordinate
        let call = Realtime.Key(train: "355", station: "1", scheduled: at("2026-12-23 17:09"))
        let realtime = Realtime(asOf: at("2026-12-23 17:30"), calls: [call: .init()], positions: ["355": here])
        let position = { Ride(home).trainPosition(at: at($0), realtime: realtime, schedule: schedule) }
        let live = try #require(position("2026-12-23 17:31"))
        #expect(live.isLive && live.coordinate == here)
        #expect(position("2026-12-23 17:40")?.isLive == false)
        // The same number runs again tomorrow.
        let tomorrow = options("1", "74", "2026-12-24 17:00", "2026-12-24 18:00")[0]
        #expect(Ride(tomorrow).trainPosition(at: at("2026-12-23 17:31"), realtime: realtime, schedule: schedule) == nil)
    }

    @Test func theTrainPointsTheWayItIsGoing() throws {
        // The Harlem line runs north-northeast.
        let north = try #require(Ride(home).trainPosition(at: at("2026-12-23 17:40"), realtime: nil, schedule: schedule)?.bearing)
        #expect((0...70).contains(north))
        let toWork = options("74", "1", "2026-12-23 06:00", "2026-12-23 09:00")[0]
        let south = try #require(Ride(toWork).trainPosition(at: at("2026-12-23 07:00"), realtime: nil, schedule: schedule)?.bearing)
        #expect((-180 ... -110).contains(south))
    }

    @Test func aTrainStillToComePointsTowardYou() throws {
        // The 6:49 from White Plains, seen up the line at North White Plains.
        let toWork = options("74", "1", "2026-12-23 06:00", "2026-12-23 09:00")[0]
        let upTheLine = schedule.station("76")!.coordinate
        let call = Realtime.Key(train: toWork.legs[0].train, station: "74", scheduled: toWork.departure)
        let realtime = Realtime(asOf: at("2026-12-23 06:40"), calls: [call: .init()], positions: [toWork.legs[0].train: upTheLine])
        let train = Ride(toWork).trainPosition(at: at("2026-12-23 06:40"), realtime: realtime, schedule: schedule)
        #expect(try #require(train?.bearing).magnitude > 90)
    }

    @Test func aPositionFarFromTheLineIsIgnored() throws {
        let call = Realtime.Key(train: "355", station: "1", scheduled: at("2026-12-23 17:09"))
        let stamford = schedule.station("116")!.coordinate
        let realtime = Realtime(asOf: at("2026-12-23 17:30"), calls: [call: .init()], positions: ["355": stamford])
        let position = Ride(home).trainPosition(at: at("2026-12-23 17:30"), realtime: realtime, schedule: schedule)
        #expect(try #require(position).isLive == false)
    }

    @Test func readsPositionsFromTheFeed() throws {
        let feed = try Data(contentsOf: Bundle.module.url(forResource: "Fixtures/realtime", withExtension: "pb")!)
        // 1244 was coming into Stamford.
        let train = options("1", "116", "2026-12-23 16:00", "2026-12-23 16:30")[0]
        let position = try #require(try Realtime(feed: feed).position(of: train.legs[0]))
        #expect(position.metres(to: schedule.station("116")!.coordinate) < 1_000)
    }
}
