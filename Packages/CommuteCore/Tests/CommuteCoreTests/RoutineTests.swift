@testable import CommuteCore
import Foundation
import Testing

/// Two weekdays and a Saturday of a few Trains each way between White Plains and Grand Central.
private let line: Schedule = {
    let folder = URL.temporaryDirectory.appending(path: "routine-\(UUID().uuidString)")
    try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    func write(_ name: String, _ lines: [String]) { try! Data(lines.joined(separator: "\n").utf8).write(to: folder.appending(path: name + ".txt")) }
    write("stops", ["stop_id,stop_name,stop_lat,stop_lon", "1,Grand Central,40.752998,-73.977056", "4,Harlem-125 St,40.805157,-73.939149",
                    "74,White Plains,41.032589,-73.775208"])
    write("routes", ["route_id,route_long_name", "2,Harlem"])
    write("calendar_dates", ["service_id,date,exception_type", "WK,20261223,1", "WK,20261224,1", "WK,20261226,1"])
    write("transfers", ["from_trip_id,to_trip_id,transfer_type"])
    var trips = ["trip_id,service_id,trip_short_name,trip_headsign,route_id,peak_offpeak"]
    var calls = ["trip_id,stop_sequence,stop_id,arrival_time,departure_time,track,pickup_type,drop_off_type,note_id"]
    func train(_ number: String, _ headsign: String, _ stops: [(String, String)]) {
        trips.append("t\(number),WK,\(number),\(headsign),2,0")
        for (index, stop) in stops.enumerated() { calls.append("t\(number),\(index),\(stop.0),\(stop.1):00,\(stop.1):00,1,0,0,") }
    }
    train("710", "Grand Central", [("74", "07:10"), ("4", "07:40"), ("1", "07:50")])
    train("730", "Grand Central", [("74", "07:30"), ("4", "08:00"), ("1", "08:10")])
    train("750", "Grand Central", [("74", "07:50"), ("4", "08:20"), ("1", "08:30")])
    train("1700", "White Plains", [("1", "17:00"), ("4", "17:10"), ("74", "17:40")])
    train("1720", "White Plains", [("1", "17:20"), ("4", "17:30"), ("74", "17:50")])
    train("1725", "White Plains", [("1", "17:25"), ("4", "17:35"), ("74", "18:05")])
    write("trips", trips)
    write("stop_times", calls)
    return try! Schedule(gtfs: folder)
}()

@Suite struct RoutineTests {
    /// Each 10 minutes' walk from its Station, so with 3 to spare you leave 13 before a Train.
    private let places: Places = {
        func place(_ station: Station.ID) -> Place {
            let station = line.station(station)!
            var place = Place(address: "", coordinate: Coordinate(latitude: station.coordinate.latitude + 0.0072, longitude: station.coordinate.longitude), station: station)
            place.walk = Walk(duration: 600, path: [])
            return place
        }
        return Places(home: place("74"), work: place("1"))
    }()

    private var routine: Routine {
        var routine = Routine()
        (routine.goesToWork, routine.goesHome) = (true, true)
        return routine
    }

    private func journeys(_ routine: Routine, from now: String) -> [RoutineJourney] { routine.journeys(in: line, places: places, from: at(now)) }
    private func trains(_ state: CommuteState) -> [String] { state.ride?.option.legs.map(\.train) ?? [] }
    private func state(at time: String) -> CommuteState { CommuteState(schedule: line, places: places, at: at(time)) }
    private func locate(_ state: inout CommuteState, _ position: Coordinate, _ time: String, speed: Double = 0) {
        state.located(at: Fix(coordinate: position, accuracy: 10, speed: speed, course: nil, time: at(time)), isFirst: true, at: at(time))
    }

    @Test func takesTheLastTrainThatGetsYouThereInTime() {
        // Wednesday. The 7:50 gets you to work at 8:40, and the 5:25 home at 6:15.
        let next = journeys(routine, from: "2026-12-23 06:00")
        #expect(next.map { $0.option.legs[0].train } == ["730", "1720", "730", "1720"])
        #expect(next.map(\.id) == ["routine-work-20261223", "routine-home-20261223", "routine-work-20261224", "routine-home-20261224"])
        #expect(next[0].leaveBy == at("2026-12-23 07:17") && next[0].arrival == at("2026-12-23 08:20"))
    }

    @Test func keepsToItsDaysAndDirections() {
        var saturdays = routine
        (saturdays.days, saturdays.goesHome) = ([7], false)
        #expect(journeys(saturdays, from: "2026-12-23 06:00").map(\.id) == ["routine-work-20261226"])
        #expect(journeys(Routine(), from: "2026-12-23 06:00").isEmpty)
    }

    @Test func leavesOutOneYouAreTooLateFor() {
        #expect(journeys(routine, from: "2026-12-24 07:20").map(\.id) == ["routine-home-20261224"])
    }

    @Test func needsBothPlaces() {
        #expect(routine.journeys(in: line, places: Places(home: places.home), from: at("2026-12-23 06:00")).isEmpty)
    }

    @Test func startsByItselfNearHomeWhenItIsTime() {
        var state = state(at: "2026-12-23 06:20")
        locate(&state, places.home!.coordinate, "2026-12-23 06:20")
        state.expect(journeys(routine, from: "2026-12-23 06:20"), at: at("2026-12-23 06:20"))
        #expect(state.ride == nil)
        state.tick(to: at("2026-12-23 06:32"))
        #expect(trains(state) == ["730"] && state.trip == places.usualTrip)
    }

    @Test func doesNotStartAwayFromHome() {
        var state = state(at: "2026-12-23 07:00")
        state.expect(journeys(routine, from: "2026-12-23 07:00"), at: at("2026-12-23 07:00"))
        // It waits for a first fix.
        #expect(state.ride == nil)
        locate(&state, line.station("4")!.coordinate, "2026-12-23 07:00")
        state.tick(to: at("2026-12-23 07:01"))
        #expect(state.ride == nil)
    }

    @Test func startsWithNoPositionAfterAWhile() {
        var state = state(at: "2026-12-23 07:00")
        state.expect(journeys(routine, from: "2026-12-23 07:00"), at: at("2026-12-23 07:00"))
        state.tick(to: at("2026-12-23 07:01"))
        #expect(trains(state) == ["730"])
    }

    @Test func endingItEndsItForTheDay() {
        var state = state(at: "2026-12-23 07:00")
        state.expect(journeys(routine, from: "2026-12-23 07:00"), at: at("2026-12-23 07:00"))
        state.tick(to: at("2026-12-23 07:01"))
        state.endRide(at: at("2026-12-23 07:02"))
        state.tick(to: at("2026-12-23 07:03"))
        #expect(state.ride == nil)
        #expect(state.routineJourneys.map { $0.isCovered(by: state.choice) } == [true, false, false, false])
    }

    @Test func goingEarlyCoversItToo() {
        var state = state(at: "2026-12-23 06:00")
        state.follow(line.options(for: places.usualTrip!, leaving: at("2026-12-23 07:00")...at("2026-12-23 07:15"))[0], at: at("2026-12-23 06:00"))
        let covered = journeys(routine, from: "2026-12-23 06:00").map { $0.isCovered(by: state.choice) }
        #expect(covered == [true, false, false, false])
    }

    @Test func goHomeTakesTheTrainThatGetsThereFirst() {
        var state = state(at: "2026-12-23 17:05")
        state.go(to: .home, at: at("2026-12-23 17:05"))
        #expect(trains(state) == ["1720"] && state.trip == places.usualTrip?.reversed && state.going == nil)
        #expect(state.choice?.ride == state.ride)
    }

    @Test func goHomeFromSomewhereElseStartsNearYou() {
        var state = state(at: "2026-12-23 17:05")
        locate(&state, line.station("4")!.coordinate, "2026-12-23 17:05")
        state.go(to: .home, at: at("2026-12-23 17:05"))
        // Harlem has no Place, so the 5:10 is there to catch, but the 5:20 from Grand Central gets in later.
        #expect(state.trip == Trip(from: "4", to: "74") && trains(state) == ["1700"])
    }

    @Test func goingWithNoTrainsShowsTheEmptyList() {
        var state = state(at: "2026-12-26 23:00")
        state.go(to: .home, at: at("2026-12-26 23:00"))
        #expect(state.ride == nil && state.going == nil && state.upcoming.isEmpty)
    }

    @Test func goingWaitsForALongSearch() throws {
        var work = places
        let subway = Station(id: "subway:229", name: "Fulton St", coordinate: Coordinate(latitude: 40.7103, longitude: -74.0077))
        work.work = Place(address: "", coordinate: subway.coordinate, station: subway)
        var state = CommuteState(schedule: line, places: work, at: at("2026-12-23 07:00"))
        state.go(to: .work, at: at("2026-12-23 07:00"))
        let search = try #require(state.search)
        #expect(state.going == .work && state.ride == nil)
        state.found([], for: search, at: at("2026-12-23 07:00"))
        #expect(state.going == nil && state.ride == nil)
    }

    @Test func pickingStationsCallsItOff() {
        var state = state(at: "2026-12-23 07:00")
        state.go(to: .work, at: at("2026-12-23 07:00"))
        state.endRide(at: at("2026-12-23 07:00"))
        state.choose(TripEnds(from: "4", to: "74"), at: at("2026-12-23 07:00"))
        #expect(state.ride == nil && state.going == nil)
    }
}
