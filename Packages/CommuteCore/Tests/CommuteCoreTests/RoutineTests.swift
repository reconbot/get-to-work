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
        for kind in Places.Kind.allCases { routine[.place(kind)].isOn = true }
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
        saturdays[.place(.work)].days = [7]
        saturdays[.place(.home)].isOn = false
        #expect(journeys(saturdays, from: "2026-12-23 06:00").map(\.id) == ["routine-work-20261226"])
        #expect(journeys(Routine(), from: "2026-12-23 06:00").isEmpty)
    }

    @Test func leavesOutOneYouAreTooLateFor() {
        #expect(journeys(routine, from: "2026-12-24 07:20").map(\.id) == ["routine-home-20261224"])
    }

    @Test func needsBothPlaces() {
        #expect(routine.journeys(in: line, places: Places(home: places.home), from: at("2026-12-23 06:00")).isEmpty)
    }

    // MARK: Anywhere else

    /// A Wednesday class at 125th Street, by 5:45 after work.
    private var library: Place { Place(name: "Library", address: "2 Main St", coordinate: line.station("4")!.coordinate, station: line.station("4")!) }
    private var withLibrary: (places: Places, routine: Routine) {
        var places = places, routine = routine
        places.toggleSaved(.address(library))
        routine[.address(library)].isOn = true
        routine[.address(library)].days = [4]
        routine[.address(library)].arriveBy = 17 * 60 + 32
        return (places, routine)
    }

    @Test func leavesFromWhereYouWereBefore() {
        let (places, routine) = withLibrary
        let next = routine.journeys(in: line, places: places, from: at("2026-12-23 06:00"), days: 1)
        #expect(next.map(\.start) == [.place(.home), .place(.work), .address(library)])
        #expect(next.map { $0.option.legs[0].train } == ["730", "1720", "1720"] || next.map { $0.option.legs[0].train } == ["730", "1720", "1725"])
        #expect(next[1].option.legs[0].destination.id == "4" && next[2].option.legs[0].origin.id == "4")
        // Not on a Thursday, when it's from work to home.
        let thursday = routine.journeys(in: line, places: places, from: at("2026-12-24 06:00"), days: 1)
        #expect(thursday.map(\.start) == [.place(.home), .place(.work)])
    }

    @Test func oneDueSoonIsTheGuess() {
        let (places, routine) = withLibrary
        let start = at("2026-12-23 14:00"), soon = at("2026-12-23 16:25")
        var state = CommuteState(schedule: line, places: places, at: start)
        locate(&state, places.work!.coordinate, "2026-12-23 14:00")
        state.expect(routine.journeys(in: line, places: places, from: start), at: start)
        #expect(state.destination == .place(.home) && state.due?.destination == .address(library) && state.due?.by == at("2026-12-23 17:32"))
        state.tick(to: at("2026-12-23 16:15"))
        #expect(state.destination == .place(.home))
        // At work the Journey would start, but not from a bench further off.
        locate(&state, Coordinate(latitude: 40.7386, longitude: -73.977), "2026-12-23 16:16")
        state.tick(to: soon)
        #expect(state.destination == .address(library) && state.trip == Trip(from: "1", to: "4") && !state.hasPicks)
        // It gives way to what you pick, and comes back after.
        state.go(to: .place(.home), at: soon)
        #expect(state.destination == .place(.home))
        state.go(to: nil, at: soon)
        #expect(state.destination == .address(library))
    }

    @Test func itIsntTheGuessOnceYouAreThere() {
        let (places, routine) = withLibrary
        var state = CommuteState(schedule: line, places: places, at: at("2026-12-23 16:50"))
        locate(&state, library.coordinate, "2026-12-23 16:50")
        state.expect(routine.journeys(in: line, places: places, from: at("2026-12-23 16:50")), at: at("2026-12-23 16:50"))
        #expect(state.destination == .place(.home))
    }

    @Test func itsJourneyCountsTheWalkThere() {
        let (places, routine) = withLibrary
        var state = CommuteState(schedule: line, places: places, at: at("2026-12-23 16:50"))
        locate(&state, places.work!.coordinate, "2026-12-23 16:50")
        state.expect(routine.journeys(in: line, places: places, from: at("2026-12-23 16:50")), at: at("2026-12-23 16:50"))
        #expect(state.ride.map { Plan($0, realtime: nil, places: state.places).finish?.name } == "Library")
    }

    @Test func skippingOneDropsItForTheDay() {
        var (places, routine) = withLibrary
        let now = at("2026-12-23 14:00")
        var state = CommuteState(schedule: line, places: places, at: now)
        locate(&state, places.work!.coordinate, "2026-12-23 14:00")
        state.expect(routine.journeys(in: line, places: places, from: now), at: now)
        let due = state.due!
        state.go(to: due.destination, at: now)
        state.skip(due, at: now)
        #expect(state.destination == .place(.home) && state.due?.destination == .place(.home))
        routine[due.destination].skip(on: due.by)
        let today = routine.journeys(in: line, places: places, from: now, days: 1)
        #expect(today.map(\.destination) == [.place(.home)] && today.map(\.start) == [.place(.work)])
        #expect(routine[due.destination].isSkipped(on: now) && !routine[due.destination].isSkipped(on: at("2026-12-30 14:00")))
        // With no work today, there's no going home from it.
        routine[.place(.work)].skip(on: now)
        #expect(routine.journeys(in: line, places: places, from: now, days: 1).isEmpty)
        places.toggleSaved(.address(library))
    }

    @Test func leavesFromWhereYouPick() {
        var (places, routine) = withLibrary
        #expect(routine.start(to: .address(library), places: places) == .place(.work))
        // Home comes after the library on Wednesdays only.
        #expect(routine.start(to: .place(.home), places: places) == nil)
        routine[.place(.home)].from = .place(.work)
        #expect(routine.start(to: .place(.home), places: places) == .place(.work))
        #expect(routine.journeys(in: line, places: places, from: at("2026-12-23 06:00"), days: 1).last?.start == .place(.work))
        routine[.place(.home)].from = .address(library)
        places.toggleSaved(.address(library))
        routine.keepOnly(savedIn: places)
        #expect(routine[.place(.home)].from == nil)
    }

    private func fix(_ position: Coordinate, _ time: String) -> Fix { Fix(coordinate: position, accuracy: 10, speed: 0, course: nil, time: at(time)) }

    @Test func goesByWhereYouAreWhenItIsSoon() {
        let (places, routine) = withLibrary
        func first(_ position: Coordinate, _ time: String) -> RoutineJourney? {
            routine.journeys(in: line, places: places, from: at(time), at: fix(position, time), days: 1).first
        }
        // In the morning you'll have been to work by then.
        #expect(first(places.home!.coordinate, "2026-12-23 10:00")?.start == .place(.work))
        #expect(first(places.work!.coordinate, "2026-12-23 14:00")?.start == .place(.work))
        // There's no reminder for somewhere you already are, and the day's next goes on from there.
        #expect(first(library.coordinate, "2026-12-23 14:00")?.destination == .place(.home))
        // Anywhere else within a walk of a Station.
        let bench = Coordinate(latitude: 40.7386, longitude: -73.977), journey = first(bench, "2026-12-23 14:00")
        #expect(journey?.start == .station("1"))
        let walk = Walk.estimated(from: bench, to: line.station("1")!.coordinate).duration
        #expect(journey.map { abs($0.option.departure.timeIntervalSince($0.leaveBy) - walk - 180) < 1 } == true)
        // Too far to walk, so it goes by the Routine.
        #expect(first(Coordinate(latitude: 40.9, longitude: -73.85), "2026-12-23 14:00")?.start == .place(.work))
        // Hours later you may be anywhere.
        let old = routine.journeys(in: line, places: places, from: at("2026-12-23 16:30"), at: fix(bench, "2026-12-23 12:00"), days: 1).first
        #expect(old?.start == .place(.work))
    }

    @Test func atHomeAlreadyThereIsNoGoingHome() {
        let next = routine.journeys(in: line, places: places, from: at("2026-12-23 14:00"), at: fix(places.home!.coordinate, "2026-12-23 14:00"), days: 1)
        #expect(next.isEmpty)
    }

    @Test func forgetsSomewhereYouNoLongerSave() {
        var (places, routine) = withLibrary
        places.toggleSaved(.address(library))
        routine.keepOnly(savedIn: places)
        #expect(routine.visits.map(\.spot) == [.place(.home), .place(.work)])
    }

    @Test func readsWhatAnOlderVersionSaved() throws {
        let old = #"{"days":[2,3],"goesToWork":true,"goesHome":false,"atWorkBy":540,"homeBy":1000}"#
        let routine = try JSONDecoder().decode(Routine.self, from: Data(old.utf8))
        #expect(routine[.place(.work)].isOn && routine[.place(.work)].arriveBy == 540 && routine[.place(.work)].days == [2, 3])
        #expect(!routine[.place(.home)].isOn && routine[.place(.home)].arriveBy == 1_000)
        #expect(try JSONDecoder().decode(Routine.self, from: JSONEncoder().encode(routine)) == routine)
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

    @Test func waitsWhileYouGoSomewhereElse() {
        var state = state(at: "2026-12-23 07:00")
        state.go(to: .station("4"), at: at("2026-12-23 07:00"))
        state.expect(journeys(routine, from: "2026-12-23 07:00"), at: at("2026-12-23 07:00"))
        locate(&state, line.station("74")!.coordinate, "2026-12-23 07:01")
        #expect(state.ride == nil && state.trip == Trip(from: "74", to: "4"))
    }
}
