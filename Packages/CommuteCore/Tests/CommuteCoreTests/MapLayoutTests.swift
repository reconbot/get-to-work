@testable import CommuteCore
import Foundation
import Testing

@Suite struct MapLayoutTests {
    // Leaves Grand Central at 5:09, Harlem-125 St at 5:20, and gets to White Plains at 5:48.
    let home = Ride(options("1", "74", "2026-12-23 17:00", "2026-12-23 18:00")[0])

    @Test func looksAheadFromTheStationLastLeft() {
        let ahead = { home.stationsAhead(at: at($0)).map(\.id) }
        #expect(ahead("2026-12-23 17:00") == ["1", "4", "74"])
        #expect(ahead("2026-12-23 17:15") == ["1", "4", "74"])
        #expect(ahead("2026-12-23 17:30") == ["4", "74"])
        #expect(ahead("2026-12-23 17:50") == ["74"])
    }

    @Test func aChangeStationIsMarkedOnce() throws {
        let change = try #require(options("74", "116", "2026-12-23 06:00", "2026-12-23 09:00").first { $0.legs.count == 2 })
        let marks = Ride(change).stationMarks(at: at("2026-12-23 06:00"), metresPerPoint: 100, textSize: 12)
        #expect(Set(marks.map(\.id)).count == marks.count)
        #expect(marks.first { $0.station == change.legs[1].origin }?.isEnd == true)
    }

    @Test func namesEveryStationWithRoom() {
        let marks = home.stationMarks(at: at("2026-12-23 17:00"), metresPerPoint: 60, textSize: 12)
        #expect(marks.map(\.nameSide) == [.below, .below, .below])
        #expect(marks.map(\.isEnd) == [true, false, true])
    }

    @Test func whenCrowdedTheEndsKeepTheirNames() {
        // 5.8 km from Grand Central to Harlem is under 12 points here, and 23 km to White Plains is 46.
        let marks = home.stationMarks(at: at("2026-12-23 17:00"), metresPerPoint: 500, textSize: 12)
        #expect(marks.map { $0.nameSide != nil } == [true, false, true])
    }

    @Test func namesKeepClearOfTrackRunningNorthwest() {
        let station = { Station(id: $0, name: $0, coordinate: Coordinate(latitude: $1, longitude: $2)) }
        let calls = [station("A", 41, -73.9), station("B", 41.1, -74), station("C", 41.2, -74.1)]
            .map { Option.Call(station: $0, arrival: at("2026-12-23 17:00"), departure: at("2026-12-23 17:00")) }
        let leg = Option.Leg(train: "1", headsign: "C", line: "Hudson", isPeak: false, track: nil, mayLeaveEarly: false, calls: calls)
        let marks = Ride(Option(legs: [leg])).stationMarks(at: at("2026-12-23 16:00"), metresPerPoint: 60, textSize: 12)
        #expect(marks.map(\.nameSide) == [.above, .above, .above])
    }

    @Test func aTrainYouOnlyLookAtFitsWhole() {
        let marks = { home.mapMarks(of: .whole, plan: plan(home), at: at($0), schedule: schedule, textSize: 12) }
        let waiting = marks("2026-12-23 17:00"), riding = marks("2026-12-23 17:30")
        #expect(waiting.contains { $0.coordinate == grandCentral && $0.box.right > 80 && $0.box.bottom > $0.box.right / 10 })
        #expect(waiting.contains { $0.coordinate == office } && waiting.contains { $0.coordinate == house })
        #expect(riding.allSatisfy { $0.coordinate.metres(to: grandCentral) > 3_000 })
    }

    // MARK: - Each stretch of a Journey

    /// A few blocks from Grand Central, and from White Plains.
    let office = Coordinate(latitude: 40.7560, longitude: -73.9800), house = Coordinate(latitude: 41.0300, longitude: -73.7800)
    let grandCentral = schedule.station("1")!.coordinate, whitePlains = schedule.station("74")!.coordinate

    func plan(_ ride: Ride) -> Plan {
        let places = Places(home: Place(address: "", coordinate: house, station: schedule.station("74")!),
                            work: Place(address: "", coordinate: office, station: schedule.station("1")!))
        return Plan(ride, realtime: nil, places: places)
    }

    @Test func theMapGoesFromWalkToTrainToWalk() {
        let stretch = { home.stretch(at: at($0), plan: plan(home), position: $1) }
        #expect(stretch("2026-12-23 16:55", office) == .walkToTrain)
        #expect(stretch("2026-12-23 16:55", nil) == .walkToTrain)
        // Waiting on the platform, the walk is behind you.
        #expect(stretch("2026-12-23 17:05", grandCentral) == .train(leg: 0))
        #expect(stretch("2026-12-23 17:30", nil) == .train(leg: 0))
        #expect(stretch("2026-12-23 17:50", nil) == .walkFromTrain)
    }

    @Test func withNoWalksTheMapStaysOnTheTrain() {
        let stretch = { home.stretch(at: at($0), plan: Plan(home, realtime: nil, places: Places()), position: nil) }
        #expect(stretch("2026-12-23 16:55") == .train(leg: 0) && stretch("2026-12-23 17:50") == .train(leg: 0))
    }

    @Test func changingLooksAheadToTheNextTrain() throws {
        let option = try #require(options("74", "116", "2026-12-23 06:00", "2026-12-23 09:00").first { $0.legs.count == 2 })
        let ride = Ride(option), nowhere = Plan(ride, realtime: nil, places: Places())
        #expect(ride.stretch(at: option.legs[0].departure, plan: nowhere, position: nil) == .train(leg: 0))
        #expect(ride.stretch(at: option.legs[0].arrival, plan: nowhere, position: nil) == .train(leg: 1))
        let marks = { ride.mapMarks(of: .train(leg: $0), plan: nowhere, at: at("2026-12-23 06:00"), schedule: schedule, textSize: 12) }
        let start = option.legs[0].origin.coordinate, end = option.legs[1].destination.coordinate
        #expect(marks(0).contains { $0.coordinate == start } && !marks(0).contains { $0.coordinate == end })
        #expect(marks(1).contains { $0.coordinate == end } && !marks(1).contains { $0.coordinate == start })
    }

    @Test func aChangeFitsTheTwoStationsYouWalkBetween() throws {
        let merged = try Schedule(merging: [schedule, SystemTests().subway])
        let option = try #require(merged.options(for: Trip(from: "74", to: "subway:418"), leaving: at("2026-12-23 06:00")...at("2026-12-23 09:00")).first)
        let ride = Ride(option), nowhere = Plan(ride, realtime: nil, places: Places())
        let marks = ride.mapMarks(of: .change(to: 1), plan: nowhere, at: at("2026-12-23 06:00"), schedule: merged, textSize: 12)
        #expect(marks.map(\.coordinate) == [option.legs[0].destination.coordinate, option.legs[1].origin.coordinate])
    }

    @Test func aWalkFitsOnlyItsTwoEnds() {
        let marks = { home.mapMarks(of: $0, plan: plan(home), at: at("2026-12-23 16:55"), schedule: schedule, textSize: 12) }
        let there = marks(.walkToTrain), back = marks(.walkFromTrain)
        #expect(there.contains { $0.coordinate == office } && there.contains { $0.coordinate == grandCentral })
        #expect(there.allSatisfy { $0.coordinate.metres(to: grandCentral) < 1_000 })
        #expect(back.contains { $0.coordinate == house } && back.contains { $0.coordinate == whitePlains })
        #expect(back.allSatisfy { $0.coordinate.metres(to: whitePlains) < 2_000 })
    }
}
