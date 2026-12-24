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

@Suite struct JourneyTests {
    // 6:49 from White Plains, 7:25 at Grand Central.
    let toWork = options("74", "1", "2026-12-23 06:00", "2026-12-23 09:00")[0]
    // 5:09 from Grand Central, 5:48 at White Plains.
    let home = options("1", "74", "2026-12-23 17:00", "2026-12-23 18:00")[0]

    @Test func countsTheWalksAtBothEnds() {
        let journey = Journey(Outlook(toWork, realtime: nil), places: places)
        // An 8 minute walk and 3 to spare.
        #expect(journey.leaveBy == at("2026-12-23 06:38"))
        #expect(journey.arrival == at("2026-12-23 07:37"))
        #expect(journey.start?.kind == .home && journey.finish?.kind == .work)
    }

    @Test func goingHomeSwapsTheWalks() {
        let journey = Journey(Outlook(home, realtime: nil), places: places)
        #expect(journey.leaveBy == at("2026-12-23 16:54"))
        #expect(journey.arrival == at("2026-12-23 17:56"))
    }

    @Test func withNoPlacesItIsStationToStation() {
        let journey = Journey(Outlook(toWork, realtime: nil), places: Places())
        #expect(journey.leaveBy == nil && journey.arrival == toWork.arrival)
        #expect(journey.stage(at: at("2026-12-23 06:00")) == .onTrain)
        #expect(journey.stage(at: at("2026-12-23 07:25")) == .arrived)
    }

    @Test func goesThroughItsStages() {
        let journey = Journey(Ride(toWork), realtime: nil, places: places)
        let stages: [(String, Journey.Stage)] = [
            ("06:37", .beforeLeaving), ("06:38", .walkingToTrain), ("06:49", .onTrain), ("07:25", .walkingFromTrain), ("07:37", .arrived),
        ]
        for (time, stage) in stages { #expect(journey.stage(at: at("2026-12-23 \(time)")) == stage) }
    }

    @Test func aLateTrainMovesBothEnds() {
        let key = { Realtime.Key(train: "310", station: $0, scheduled: at($1)) }
        let late = Realtime.Call(arrivalDelay: 300, departureDelay: 300)
        let realtime = Realtime(asOf: at("2026-12-23 06:30"), calls: [key("74", "2026-12-23 06:49"): late, key("1", "2026-12-23 07:25"): late])
        var ride = Ride(toWork)
        ride.update(from: realtime)
        let journey = Journey(ride, realtime: realtime, places: places)
        #expect(journey.leaveBy == at("2026-12-23 06:43") && journey.arrival == at("2026-12-23 07:42"))
    }

    @Test func allowsForATrainThatMayLeaveEarly() throws {
        let early = try #require(options("4", "74", "2026-12-23 17:00", "2026-12-23 18:00").first)
        let harlem = Places(work: place(schedule.station("4")!, minutes: 10))
        // 5:20, but it can go at 5:15.
        #expect(Journey(Outlook(early, realtime: nil), places: harlem).leaveBy == at("2026-12-23 17:02"))
    }

    @Test func anEstimatedWalkSaysSo() {
        let nearby = Coordinate(latitude: whitePlains.coordinate.latitude + 0.005, longitude: whitePlains.coordinate.longitude)
        let walk = Place(address: "", coordinate: nearby, station: whitePlains).walk
        #expect(!walk.isMeasured && walk.minutes == 9)  // 557 m in a straight line
    }

    @Test func suggestsTheNearestStationAndGrandCentralForWorkWhenItIsAWalkAway() {
        #expect(schedule.suggestedStation(for: .home, near: Coordinate(latitude: 41.03, longitude: -73.78))?.id == "74")
        #expect(schedule.suggestedStation(for: .work, near: Coordinate(latitude: 40.758, longitude: -73.985))?.id == "1")
        #expect(schedule.suggestedStation(for: .work, near: Coordinate(latitude: 41.2, longitude: -73.73))?.id == "80")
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
