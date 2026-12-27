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
        for kind in Places.Kind.allCases { add(Reminder(to: .place(kind)), to: &routine) }
        return routine
    }

    private func add(_ reminder: Reminder, to routine: inout Routine) { routine[reminder.id] = reminder }

    /// Changes each one to there.
    private func change(_ routine: inout Routine, _ spot: Spot, _ change: (inout Reminder) -> Void) {
        for var reminder in routine.reminders(to: spot) {
            change(&reminder)
            routine[reminder.id] = reminder
        }
    }

    /// `id` has the Reminder's in it, which is another at every run.
    private func days(_ journeys: [RoutineJourney]) -> [String] { journeys.map { "\(places.kind(at: places.station(for: $0.destination)!)!.rawValue)-\(Schedule.dayNumber($0.by))" } }

    /// As if you were at home, unless it says where.
    private func journeys(_ routine: Routine, _ places: Places? = nil, at position: Coordinate? = nil, from now: String, days: Int = 7) -> [RoutineJourney] {
        routine.journeys(in: line, places: places ?? self.places, at: position ?? self.places.home!.coordinate, from: at(now), days: days)
    }
    private var atWork: Coordinate { places.work!.coordinate }
    private func trains(_ state: CommuteState) -> [String] { state.ride?.option.legs.map(\.train) ?? [] }
    private func state(at time: String) -> CommuteState { CommuteState(schedule: line, places: places, at: at(time)) }
    private func locate(_ state: inout CommuteState, _ position: Coordinate, _ time: String, speed: Double = 0) {
        state.located(at: Fix(coordinate: position, accuracy: 10, speed: speed, course: nil, time: at(time)), isFirst: true, at: at(time))
    }

    @Test func takesTheLastTrainThatGetsYouThereInTime() {
        // Wednesday, at home. The 7:50 gets you to work at 8:40.
        let next = journeys(routine, from: "2026-12-23 06:00")
        #expect(next.map { $0.option.legs[0].train } == ["730", "730"])
        #expect(days(next) == ["work-20261223", "work-20261224"])
        #expect(next[0].leaveBy == at("2026-12-23 07:17") && next[0].arrival == at("2026-12-23 08:20"))
        // Once you're at work it's the way home, where the 5:25 gets you at 6:15.
        let later = journeys(routine, at: atWork, from: "2026-12-23 09:00")
        #expect(later.map { $0.option.legs[0].train } == ["1720", "1720"] && later.map(\.start) == [.place(.work), .place(.work)])
    }

    @Test func keepsToItsDaysAndDirections() {
        var saturdays = routine
        change(&saturdays, .place(.work)) { $0.days = [7] }
        change(&saturdays, .place(.home)) { $0.isOn = false }
        #expect(days(journeys(saturdays, from: "2026-12-23 06:00")) == ["work-20261226"])
        #expect(journeys(Routine(), from: "2026-12-23 06:00").isEmpty)
    }

    @Test func leavesOutOneYouAreTooLateFor() {
        #expect(journeys(routine, from: "2026-12-24 07:20").isEmpty)
    }

    // MARK: Anywhere else

    /// A Wednesday class at 125th Street, by 5:45 after work.
    private var library: Place { Place(name: "Library", address: "2 Main St", coordinate: line.station("4")!.coordinate, station: line.station("4")!) }
    private var withLibrary: (places: Places, routine: Routine) {
        var places = places, routine = routine
        places.toggleSaved(.address(library))
        var reminder = Reminder(to: .address(library))
        (reminder.days, reminder.arriveBy) = ([4], 17 * 60 + 32)
        add(reminder, to: &routine)
        return (places, routine)
    }

    @Test func leavesFromWhereverYouAre() {
        let (places, routine) = withLibrary
        func next(_ position: Coordinate) -> [RoutineJourney] { journeys(routine, places, at: position, from: "2026-12-23 14:00", days: 1) }
        // Both are left out where you already are.
        #expect(next(atWork).map(\.destination) == [.address(library), .place(.home)] && next(atWork).allSatisfy { $0.start == .place(.work) })
        #expect(next(places.home!.coordinate).isEmpty)
        #expect(next(library.coordinate).map(\.destination) == [.place(.home)] && next(library.coordinate).first?.start == .address(library))
        // Anywhere else within a walk of a Station.
        let walk = Walk.estimated(from: bench, to: line.station("1")!.coordinate).duration
        #expect(next(bench).first?.start == .station("1"))
        #expect(next(bench).first.map { abs($0.option.departure.timeIntervalSince($0.leaveBy) - walk - 180) < 1 } == true)
        // Too far to walk, so there's no telling when to leave.
        #expect(next(Coordinate(latitude: 40.9, longitude: -73.85)).isEmpty)
    }

    /// 2.4 km from work.
    private let bench = Coordinate(latitude: 40.7386, longitude: -73.977)

    @Test func oneDueSoonIsTheGuess() {
        let (places, routine) = withLibrary
        let start = at("2026-12-23 14:00"), soon = at("2026-12-23 16:25")
        var state = CommuteState(schedule: line, places: places, at: start)
        locate(&state, places.work!.coordinate, "2026-12-23 14:00")
        state.expect(journeys(routine, places, at: atWork, from: "2026-12-23 14:00"), at: start)
        #expect(state.destination == .place(.home) && state.due?.destination == .address(library) && state.due?.by == at("2026-12-23 17:32"))
        state.tick(to: at("2026-12-23 16:15"))
        #expect(state.destination == .place(.home))
        // At work the Journey would start, but not from a bench further off.
        locate(&state, bench, "2026-12-23 16:16")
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
        state.expect(journeys(routine, places, at: atWork, from: "2026-12-23 16:50"), at: at("2026-12-23 16:50"))
        #expect(state.destination == .place(.home))
    }

    @Test func itsJourneyCountsTheWalkThere() {
        let (places, routine) = withLibrary
        var state = CommuteState(schedule: line, places: places, at: at("2026-12-23 16:50"))
        locate(&state, places.work!.coordinate, "2026-12-23 16:50")
        state.expect(journeys(routine, places, at: atWork, from: "2026-12-23 16:50"), at: at("2026-12-23 16:50"))
        #expect(state.ride.map { Plan($0, realtime: nil, places: state.places).finish?.name } == "Library")
    }

    @Test func skippingOneDropsItForTheDay() {
        var (places, routine) = withLibrary
        let now = at("2026-12-23 14:00")
        var state = CommuteState(schedule: line, places: places, at: now)
        locate(&state, places.work!.coordinate, "2026-12-23 14:00")
        state.expect(journeys(routine, places, at: atWork, from: "2026-12-23 14:00"), at: now)
        let due = state.due!
        state.go(to: due.destination, at: now)
        state.skip(due, at: now)
        #expect(state.destination == .place(.home) && state.due?.destination == .place(.home))
        routine[due.reminderID]?.skip(on: due.by)
        let today = journeys(routine, places, at: atWork, from: "2026-12-23 14:00", days: 1)
        #expect(today.map(\.destination) == [.place(.home)] && today.map(\.start) == [.place(.work)])
        #expect(routine[due.reminderID]!.isSkipped(on: now) && !routine[due.reminderID]!.isSkipped(on: at("2026-12-30 14:00")))
        routine[due.reminderID]?.unskip()
        #expect(journeys(routine, places, at: atWork, from: "2026-12-23 14:00", days: 1).count == 2)
    }

    @Test func remindsAheadAndAgain() {
        let next = journeys(routine, from: "2026-12-23 06:00", days: 1), leave = at("2026-12-23 07:17")
        var settings = ReminderSettings()
        #expect(settings.notices(of: next, at: at("2026-12-23 06:00")).map(\.at) == [leave])
        settings.minutesBefore = 15
        let both = settings.notices(of: next, at: at("2026-12-23 06:00"))
        #expect(both.map(\.at) == [at("2026-12-23 07:02"), leave] && Set(both.map(\.id)).count == 2)
        // Too late for the first, so it comes when it's time even if you wanted only one.
        settings.repeats = false
        #expect(settings.notices(of: next, at: at("2026-12-23 06:00")).map(\.at) == [at("2026-12-23 07:02")])
        #expect(settings.notices(of: next, at: at("2026-12-23 07:05")).map(\.at) == [leave])
    }

    @Test func forgetsSomewhereYouNoLongerSave() {
        var (places, routine) = withLibrary
        places.toggleSaved(.address(library))
        routine.keepOnly(savedIn: places)
        #expect(routine.reminders.map(\.spot) == [.place(.home), .place(.work)])
    }

    @Test func readsWhatOlderVersionsSaved() throws {
        let from12 = #"{"days":[2,3],"goesToWork":true,"goesHome":false,"atWorkBy":540,"homeBy":1000}"#
        let from13 = #"{"visits":[{"spot":{"place":{"_0":"work"}},"isOn":true,"days":[2,3],"arriveBy":540},{"spot":{"place":{"_0":"home"}},"isOn":false,"days":[2],"arriveBy":1000}]}"#
        for old in [from12, from13] {
            let routine = try JSONDecoder().decode(Routine.self, from: Data(old.utf8)), work = try #require(routine.reminders.first)
            #expect(routine.reminders.count == 1 && work.spot == .place(.work) && work.isOn && work.repeats == .weekly && work.arriveBy == 540 && work.days == [2, 3])
            #expect(try JSONDecoder().decode(Routine.self, from: JSONEncoder().encode(routine)) == routine)
        }
    }

    @Test func comesOnceDailyOrWeekly() {
        var routine = Routine(), reminder = Reminder(to: .place(.work))
        reminder.repeats = .once
        reminder.date = at("2026-12-24 15:00")
        add(reminder, to: &routine)
        #expect(days(journeys(routine, from: "2026-12-23 06:00")) == ["work-20261224"])
        routine.removePast(at: at("2026-12-24 08:00"))
        #expect(!routine.reminders.isEmpty)
        routine.removePast(at: at("2026-12-24 09:00"))
        #expect(routine.reminders.isEmpty)
        reminder.repeats = .daily
        add(reminder, to: &routine)
        // There are Trains on three of these days.
        #expect(days(journeys(routine, from: "2026-12-23 06:00")) == ["work-20261223", "work-20261224", "work-20261226"])
    }

    @Test func comesOnlyFromWhereYouSaid() {
        var routine = Routine(), reminder = Reminder(to: .place(.home))
        reminder.onlyAt = .place(.work)
        add(reminder, to: &routine)
        #expect(journeys(routine, at: atWork, from: "2026-12-23 14:00", days: 1).count == 1)
        #expect(journeys(routine, at: bench, from: "2026-12-23 14:00", days: 1).isEmpty)
        reminder.onlyAt = nil
        add(reminder, to: &routine)
        #expect(journeys(routine, at: bench, from: "2026-12-23 14:00", days: 1).count == 1)
        // Two to the same place each have their own.
        reminder = Reminder(to: .place(.home))
        reminder.arriveBy = 17 * 60 + 55
        add(reminder, to: &routine)
        #expect(Set(journeys(routine, at: atWork, from: "2026-12-23 14:00", days: 1).map(\.id)).count == 2)
    }

    @Test func forgetsOneOnlyFromSomewhereYouNoLongerSave() {
        var (places, routine) = withLibrary
        change(&routine, .place(.home)) { $0.onlyAt = .address(library) }
        places.toggleSaved(.address(library))
        routine.keepOnly(savedIn: places)
        #expect(routine.reminders.map(\.spot) == [.place(.work)])
    }

    @Test func startsByItselfNearHomeWhenItIsTime() {
        var state = state(at: "2026-12-23 06:20")
        locate(&state, places.home!.coordinate, "2026-12-23 06:20")
        state.expect(journeys(routine, from: "2026-12-23 06:20"), at: at("2026-12-23 06:20"))
        #expect(state.ride == nil)
        locate(&state, places.home!.coordinate, "2026-12-23 06:32")
        #expect(trains(state) == ["730"] && state.trip == places.usualTrip)
    }

    @Test func doesNotStartAwayFromHome() {
        var state = state(at: "2026-12-23 07:00")
        state.expect(journeys(routine, from: "2026-12-23 07:00"), at: at("2026-12-23 07:00"))
        // It waits for a fix, however long that takes.
        state.tick(to: at("2026-12-23 07:01"))
        #expect(state.ride == nil)
        locate(&state, line.station("4")!.coordinate, "2026-12-23 07:01")
        state.tick(to: at("2026-12-23 07:02"))
        #expect(state.ride == nil)
    }

    @Test func endingItEndsItForTheDay() {
        var state = state(at: "2026-12-23 07:00")
        state.expect(journeys(routine, from: "2026-12-23 07:00"), at: at("2026-12-23 07:00"))
        locate(&state, places.home!.coordinate, "2026-12-23 07:01")
        #expect(trains(state) == ["730"])
        state.endRide(at: at("2026-12-23 07:02"))
        state.tick(to: at("2026-12-23 07:03"))
        #expect(state.ride == nil)
        #expect(state.routineJourneys.map { $0.isCovered(by: state.choice) } == [true, false])
    }

    @Test func goingEarlyCoversItToo() {
        var state = state(at: "2026-12-23 06:00")
        state.follow(line.options(for: places.usualTrip!, leaving: at("2026-12-23 07:00")...at("2026-12-23 07:15"))[0], at: at("2026-12-23 06:00"))
        let covered = journeys(routine, from: "2026-12-23 06:00").map { $0.isCovered(by: state.choice) }
        #expect(covered == [true, false])
    }

    @Test func waitsWhileYouGoSomewhereElse() {
        var state = state(at: "2026-12-23 07:00")
        state.go(to: .station("4"), at: at("2026-12-23 07:00"))
        state.expect(journeys(routine, from: "2026-12-23 07:00"), at: at("2026-12-23 07:00"))
        locate(&state, line.station("74")!.coordinate, "2026-12-23 07:01")
        #expect(state.ride == nil && state.trip == Trip(from: "74", to: "4"))
    }
}
