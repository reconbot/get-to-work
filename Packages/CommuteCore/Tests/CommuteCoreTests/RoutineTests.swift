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
        for place in [places.home!, places.work!] { add(Reminder(to: .address(place)), to: &routine) }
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
    private func days(_ journeys: [RoutineJourney]) -> [String] { journeys.map { "\(places.station(for: $0.destination) == "1" ? "work" : "home")-\(Schedule.dayNumber($0.by))" } }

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
        #expect(later.map { $0.option.legs[0].train } == ["1720", "1720"] && later.map(\.start) == [.address(places.work!), .address(places.work!)])
    }

    @Test func keepsToItsDaysAndDirections() {
        var saturdays = routine
        change(&saturdays, .address(places.work!)) { $0.days = [7] }
        change(&saturdays, .address(places.home!)) { $0.isOn = false }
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
        #expect(next(atWork).map(\.destination) == [.address(library), .address(places.home!)] && next(atWork).allSatisfy { $0.start == .address(places.work!) })
        #expect(next(places.home!.coordinate).isEmpty)
        #expect(next(library.coordinate).map(\.destination) == [.address(places.home!)] && next(library.coordinate).first?.start == .address(library))
        // Anywhere else within a walk of a Station.
        let walk = Walk.estimated(from: bench, to: line.station("1")!.coordinate).duration
        #expect(next(bench).first?.start == .station("1"))
        #expect(next(bench).first.map { abs($0.option.departure.timeIntervalSince($0.leaveBy) - (walk / 60).rounded(.up) * 60 - 180) < 1 } == true)
        // Too far to walk, so there's no telling when to leave.
        #expect(next(Coordinate(latitude: 40.9, longitude: -73.85)).isEmpty)
    }

    /// 2.4 km from work.
    private let bench = Coordinate(latitude: 40.7386, longitude: -73.977)

    @Test func oneDueSoonIsTheGuess() {
        let (places, routine) = withLibrary
        let start = at("2026-12-23 14:00"), soon = at("2026-12-23 15:15")
        var state = CommuteState(schedule: line, places: places, at: start)
        locate(&state, places.work!.coordinate, "2026-12-23 14:00")
        state.expect(journeys(routine, places, at: atWork, from: "2026-12-23 14:00"), at: start)
        #expect(state.destination == .address(places.home!) && state.due?.destination == .address(library) && state.due?.by == at("2026-12-23 17:32"))
        // Two hours before you'd have to leave.
        state.tick(to: at("2026-12-23 14:55"))
        #expect(state.destination == .address(places.home!))
        state.tick(to: soon)
        #expect(state.ride == nil)
        #expect(state.destination == .address(library) && state.trip == Trip(from: "1", to: "4") && !state.hasPicks)
        // It gives way to what you pick, and comes back after.
        state.go(to: .address(places.home!), at: soon)
        #expect(state.destination == .address(places.home!))
        state.go(to: nil, at: soon)
        #expect(state.destination == .address(library))
    }

    @Test func itIsntTheGuessOnceYouAreThere() {
        let (places, routine) = withLibrary
        var state = CommuteState(schedule: line, places: places, at: at("2026-12-23 16:50"))
        locate(&state, library.coordinate, "2026-12-23 16:50")
        state.expect(journeys(routine, places, at: atWork, from: "2026-12-23 16:50"), at: at("2026-12-23 16:50"))
        #expect(state.destination == .address(places.home!))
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
        #expect(state.destination == .address(places.home!) && state.due?.destination == .address(places.home!))
        routine[due.reminderID]?.setSkipped(true, on: due.by)
        let today = journeys(routine, places, at: atWork, from: "2026-12-23 14:00", days: 1)
        #expect(today.map(\.destination) == [.address(places.home!)] && today.map(\.start) == [.address(places.work!)])
        #expect(routine[due.reminderID]!.isSkipped(on: now) && !routine[due.reminderID]!.isSkipped(on: at("2026-12-30 14:00")))
        routine[due.reminderID]?.setSkipped(false, on: due.by)
        #expect(journeys(routine, places, at: atWork, from: "2026-12-23 14:00", days: 1).count == 2)
    }

    @Test func aDayYouSkipIsOnlyThatDay() throws {
        var routine = routine
        let bedtime = at("2026-12-22 23:00"), tomorrow = at("2026-12-23 23:00")
        func skip(_ isSkipped: Bool) { for reminder in routine.reminders { routine[reminder.id]?.setSkipped(isSkipped, on: tomorrow) } }
        skip(true)
        // Also once the app has worked them out again somewhere else.
        #expect(Set(days(journeys(routine, from: "2026-12-22 23:00", days: 3))) == ["work-20261224"])
        #expect(!days(journeys(routine, at: atWork, from: "2026-12-23 08:00", days: 2)).contains("home-20261223"))
        #expect(try JSONDecoder().decode(Routine.self, from: JSONEncoder().encode(routine)) == routine)
        skip(false)
        #expect(days(journeys(routine, from: "2026-12-22 23:00", days: 3)).contains("work-20261223"))
        skip(true)
        routine.removePast(at: at("2026-12-24 01:00"))
        #expect(!routine.reminders[0].isSkipped(on: tomorrow))
    }

    @Test func theDaysYouSkipAreListedUntilTheyreOver() {
        var reminder = Reminder(to: .address(places.work!))
        let bedtime = at("2026-12-22 23:00"), wednesday = at("2026-12-23 08:30"), thursday = at("2026-12-24 08:30")
        #expect(reminder.next(after: bedtime) == wednesday && reminder.skips(after: bedtime).isEmpty)
        reminder.setSkipped(true, on: wednesday)
        #expect(reminder.next(after: bedtime) == thursday && reminder.skips(after: bedtime) == [wednesday])
        reminder.setSkipped(true, on: thursday)
        #expect(reminder.next(after: bedtime) == at("2026-12-25 08:30") && reminder.skips(after: bedtime) == [wednesday, thursday])
        // The same day once it's today, and gone once it's over.
        #expect(reminder.skips(after: at("2026-12-23 08:00")) == [wednesday, thursday] && reminder.skips(after: wednesday) == [thursday])
        reminder.setSkipped(false, on: thursday)
        #expect(reminder.next(after: bedtime) == thursday)
        // Not one of its days any more.
        reminder.days = [5]
        #expect(reminder.skips(after: bedtime).isEmpty)
        // Nothing left to skip in the week.
        reminder.setSkipped(true, on: thursday)
        #expect(reminder.next(after: bedtime) == nil && reminder.skips(after: bedtime) == [thursday])
        reminder.isOn = false
        #expect(reminder.skips(after: bedtime).isEmpty)
    }

    @Test func remindsAheadAndAgain() {
        let next = journeys(routine, from: "2026-12-23 06:00", days: 1), leave = at("2026-12-23 07:17")
        var settings = ReminderSettings()
        settings.lastCallMinutes = 0
        #expect(settings.notices(of: next, at: at("2026-12-23 06:00")).map(\.at) == [leave])
        settings.minutesBefore = 15
        let both = settings.notices(of: next, at: at("2026-12-23 06:00"))
        #expect(both.map(\.at) == [at("2026-12-23 07:02"), leave] && Set(both.map(\.id)).count == 2)
        // Too late for the first, so it comes when it's time even if you wanted only one.
        settings.repeats = false
        #expect(settings.notices(of: next, at: at("2026-12-23 06:00")).map(\.at) == [at("2026-12-23 07:02")])
        #expect(settings.notices(of: next, at: at("2026-12-23 07:05")).map(\.at) == [leave])
    }

    /// Leave at 7:17 with 3 to spare, so the Last call is 7:20.
    @Test func warnsOfTheLastCall() throws {
        let next = journeys(routine, from: "2026-12-23 06:00", days: 1)
        var settings = ReminderSettings()
        let notices = settings.notices(of: next, at: at("2026-12-23 06:00"))
        #expect(notices.map(\.at) == [at("2026-12-23 07:17"), at("2026-12-23 07:18")] && notices.map(\.isLastCall) == [false, true])
        #expect(notices[1].id.hasPrefix(next[0].id) && notices[1].id != notices[0].id)
        #expect(settings.notices(of: next, at: at("2026-12-23 07:17")).map(\.isLastCall) == [true])
        // It would come with the one to leave.
        settings.lastCallMinutes = 3
        #expect(settings.notices(of: next, at: at("2026-12-23 06:00")).map(\.isLastCall) == [false])
    }

    /// A 5:40 a 10 minute walk away.
    @Test func theExampleCountsBackFromTheTrain() {
        var settings = ReminderSettings()
        settings.minutesBefore = 15
        let example = LeaveExample(settings, minutesToSpare: 3)
        #expect([example.notice, example.leaveBy, example.warning, example.lastCall, example.train].map { $0?.time } == ["5:12", "5:27", "5:28", "5:30", "5:40"])
        #expect(LeaveExample(settings, minutesToSpare: 2).warning == nil)
    }

    @Test func settingsSavedBeforeTheLastCallGetTheUsualTwoMinutes() throws {
        let saved = Data(#"{"minutesBefore":5,"repeats":true,"hasSound":true,"isTimeSensitive":false}"#.utf8)
        let settings = try JSONDecoder().decode(ReminderSettings.self, from: saved)
        #expect(settings.lastCallMinutes == 2 && settings.minutesBefore == 5)
    }

    @Test func forgetsSomewhereYouNoLongerSave() {
        var (places, routine) = withLibrary
        places.toggleSaved(.address(library))
        routine.keepOnly(savedIn: places)
        #expect(routine.reminders.map(\.spot) == [.address(places.home!), .address(places.work!)])
    }

    @Test func readsWhatOlderVersionsSaved() throws {
        let from12 = #"{"days":[2,3],"goesToWork":true,"goesHome":false,"atWorkBy":540,"homeBy":1000}"#
        let from13 = #"{"visits":[{"spot":{"place":{"_0":"work"}},"isOn":true,"days":[2,3],"arriveBy":540},{"spot":{"place":{"_0":"home"}},"isOn":false,"days":[2],"arriveBy":1000}]}"#
        for old in [from12, from13] {
            let routine = try JSONDecoder().decode(Routine.self, from: Data(old.utf8)), work = try #require(routine.reminders.first)
            var adopted = routine
            adopted.adopt(places)
            #expect(adopted.reminders.map(\.spot) == [.address(places.work!)])
            #expect(routine.reminders.count == 1 && work.isOn && work.repeats == .weekly && work.arriveBy == 540 && work.days == [2, 3])
            #expect(try JSONDecoder().decode(Routine.self, from: JSONEncoder().encode(routine)) == routine)
        }
    }

    @Test func comesOnceDailyOrWeekly() {
        var routine = Routine(), reminder = Reminder(to: .address(places.work!))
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
        var routine = Routine(), reminder = Reminder(to: .address(places.home!))
        reminder.onlyAt = .address(places.work!)
        add(reminder, to: &routine)
        #expect(journeys(routine, at: atWork, from: "2026-12-23 14:00", days: 1).count == 1)
        #expect(journeys(routine, at: bench, from: "2026-12-23 14:00", days: 1).isEmpty)
        reminder.onlyAt = nil
        add(reminder, to: &routine)
        #expect(journeys(routine, at: bench, from: "2026-12-23 14:00", days: 1).count == 1)
        // Two to the same place each have their own.
        reminder = Reminder(to: .address(places.home!))
        reminder.arriveBy = 17 * 60 + 55
        add(reminder, to: &routine)
        #expect(Set(journeys(routine, at: atWork, from: "2026-12-23 14:00", days: 1).map(\.id)).count == 2)
    }

    @Test func forgetsOneOnlyFromSomewhereYouNoLongerSave() {
        var (places, routine) = withLibrary
        change(&routine, .address(places.home!)) { $0.onlyAt = .address(library) }
        places.toggleSaved(.address(library))
        routine.keepOnly(savedIn: places)
        #expect(routine.reminders.map(\.spot) == [.address(places.work!)])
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

    // MARK: Live Activities

    /// At home on Wednesday morning, when nothing has been chosen. Leave at 7:17 for the 7:30, and at 7:20 at the latest.
    private func morning(_ time: String) -> CommuteState {
        var state = state(at: "2026-12-23 \(time)")
        state.expect(journeys(routine, from: "2026-12-23 \(time)"), at: at("2026-12-23 \(time)"))
        return state
    }

    @Test func liveActivitiesAreReadyBeforeTheRoutineNeedsThem() throws {
        let live = morning("06:00").liveJourneys(at: at("2026-12-23 06:00"))
        #expect(live.map(\.start) == [at("2026-12-23 06:32"), at("2026-12-24 06:32")] && live.allSatisfy { $0.journey?.id == $0.id })
        let card = live[0].card
        #expect(card.step.name == "Must leave home" && card.step.date == at("2026-12-23 07:20") && card.step.detail == "Leave at 7:17 for the 7:30 train")
        #expect(card.next?.name == "Train leaves" && card.next?.date == at("2026-12-23 07:30") && card.changesAt == at("2026-12-23 07:21"))
        #expect(card.stops.map { "\($0.name) \($0.date.time)" } == ["Leave 7:17", "Train 7:30", "Work 8:20"])
        // Attributes and all, iOS allows 4 KB.
        #expect(try JSONEncoder().encode(card).count < 2_000)
    }

    @Test func aStartedLiveActivityOutlastsTheRoutine() throws {
        let now = at("2026-12-23 07:25"), started = try #require(morning("07:00").routineJourneys.first)
        var state = state(at: "2026-12-23 07:25")
        let onTheWay = Coordinate(latitude: 41.0, longitude: -73.8)
        #expect(state.liveJourneys(started: started, position: onTheWay, at: now).map(\.id) == [started.id])
        #expect(state.liveJourneys(started: started, position: onTheWay, at: now).first?.card.step.name == "Train leaves")
        #expect(state.liveJourneys(started: started, position: onTheWay, at: at("2026-12-23 08:00")).first?.card.step.name == "Get off next")
        // You're there, you've had time to be, or the Train went without you.
        #expect(state.liveJourneys(started: started, position: atWork, at: now).isEmpty)
        #expect(state.liveJourneys(started: started, at: at("2026-12-23 08:20")).isEmpty)
        #expect(state.liveJourneys(started: started, position: places.home!.coordinate, at: at("2026-12-23 07:31")).isEmpty)
        // Following a Train takes its place, and ending that ends it.
        state.follow(started.option, at: now)
        #expect(state.liveJourneys(started: started, at: now).map(\.id) == [started.option.id])
        state.endRide(at: now)
        #expect(state.liveJourneys(started: started, at: now).isEmpty)
    }

    @Test func aFollowedTrainsLiveActivityStartsAtOnceUnlessItIsHoursOff() throws {
        var state = morning("06:00")
        let now = at("2026-12-23 06:00"), option = try #require(line.options(for: Trip(from: "1", to: "74"), leaving: at("2026-12-23 16:50")...at("2026-12-23 17:10")).first)
        state.follow(option, at: now)
        #expect(state.liveJourneys(at: now).first?.start == at("2026-12-23 16:02"))
        #expect(state.liveJourneys(at: at("2026-12-23 14:30")).first?.start == at("2026-12-23 14:30"))
        #expect(state.liveJourneys(at: at("2026-12-23 17:39")).first?.isOver == false)
        let last = try #require(state.liveJourneys(at: at("2026-12-23 17:41")).first)
        #expect(last.isOver && last.end == at("2026-12-23 17:50") && last.card.step.name == "Walk to home" && last.card.next?.name == "Arrived")
    }

    @Test func aLiveActivityChangesOnlyForNews() throws {
        let state = morning("06:00"), option = try #require(state.routineJourneys.first).option, leg = option.legs[0]
        func card(_ time: String, late: Double) -> JourneyCard {
            let call = Realtime.Call(arrivalDelay: late * 60, departureDelay: late * 60)
            let realtime = Realtime(asOf: at("2026-12-23 \(time)"), calls: Dictionary(uniqueKeysWithValues: leg.calls.map { (Realtime.Key(train: leg.train, station: $0.station.id, scheduled: $0.departure), call) }))
            var ride = Ride(option)
            ride.update(from: realtime)
            return JourneyCard(ride, realtime: realtime, places: places, presence: nil, hasSetOff: false, at: at("2026-12-23 \(time)"))
        }
        #expect(!card("07:01", late: 0).isNews(after: card("07:00", late: 0)) && card("07:05", late: 0).isNews(after: card("07:00", late: 0)))
        #expect(card("07:01", late: 4).isNews(after: card("07:00", late: 0)))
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

/// What the widget shows without the app.
extension RoutineTests {
    private func expectedTrips(_ time: String, at position: Coordinate?, followsMoves: Bool = true, _ change: (inout CommuteState) -> Void = { _ in }) -> [ExpectedTrip] {
        let (places, routine) = withLibrary, now = at("2026-12-23 " + time)
        var state = CommuteState(schedule: line, places: places, at: now)
        if let position { state.expect(journeys(routine, places, at: position, from: "2026-12-23 " + time), at: now) }
        change(&state)
        return state.expectedTrips(from: now, at: position.map { Fix(coordinate: $0, accuracy: 10, speed: 0, course: nil, time: now) }, followsMoves: followsMoves)
    }

    private func destination(_ expectedTrips: [ExpectedTrip], _ time: String) -> Station.ID? { expectedTrips.current(at: at(time))?.ends.destination }

    @Test func theyTurnWhereTheAppWould() throws {
        let latest = expectedTrips("14:00", at: atWork)
        #expect(destination(latest, "2026-12-23 14:30") == "74")
        // Two hours before the Reminder for the library, then home again.
        #expect(destination(latest, "2026-12-23 15:30") == "4")
        #expect(latest.current(at: at("2026-12-23 15:30"))?.destination == .address(library))
        #expect(latest.trips(from: at("2026-12-23 14:00")).prefix(2) == [Trip(from: "1", to: "74"), Trip(from: "1", to: "4")])
        #expect(try JSONDecoder().decode([ExpectedTrip].self, from: JSONEncoder().encode(latest)) == latest)
        // The same a minute later, so there's nothing new to tell the widget.
        #expect(expectedTrips("14:01", at: atWork) == latest)
    }

    @Test func atHomeThereIsNoneInTheEveningAndWorkInTheMorning() {
        let latest = expectedTrips("19:00", at: places.home!.coordinate)
        #expect(destination(latest, "2026-12-23 20:00") == nil && latest.current(at: at("2026-12-23 20:00"))?.trip == nil)
        #expect(destination(latest, "2026-12-24 06:00") == "1")
    }

    @Test func whereYouWereSeenLapsesWhenTheAppWouldntKnowYouMoved() {
        let latest = expectedTrips("19:00", at: places.home!.coordinate, followsMoves: false)
        #expect(destination(latest, "2026-12-23 20:59") == nil && destination(latest, "2026-12-23 21:01") == "74")
    }

    @Test func whatYouPickedLastsAnHourAndAnAddressYouDidntSaveIsLeftOut() throws {
        var stray = library
        stray = Place(name: "Stray", address: "9 Side St", coordinate: Coordinate(latitude: stray.coordinate.latitude + 0.001, longitude: stray.coordinate.longitude), station: line.station("4")!)
        let latest = expectedTrips("12:00", at: atWork) { $0.go(to: .address(stray), at: at("2026-12-23 12:00")) }
        #expect(destination(latest, "2026-12-23 12:59") == "4" && destination(latest, "2026-12-23 13:01") == "74")
        #expect(!String(decoding: try JSONEncoder().encode(latest), as: UTF8.self).contains("Stray"))
    }
}

/// The Watch, which shows what the iPhone worked out.
extension RoutineTests {
    private func watch(_ time: String, told latest: Expectations, skips: [Skip] = []) throws -> CommuteState {
        var state = CommuteState(schedule: line, places: withLibrary.0, at: at("2026-12-23 " + time))
        let sent = try JSONDecoder().decode(Expectations.self, from: JSONEncoder().encode(latest))
        state.received(sent, without: skips, at: at("2026-12-23 " + time))
        return state
    }

    private var told: Expectations {
        let (places, routine) = withLibrary
        return Expectations(journeys(routine, places, at: atWork, from: "2026-12-23 14:00"), expectedTrips("14:00", at: atWork), at: at("2026-12-23 14:00"))
    }

    @Test func theWatchGoesWhereTheIPhoneSaysWithoutAPosition() throws {
        var state = try watch("14:30", told: told)
        #expect(state.trip == Trip(from: "1", to: "74") && state.due?.destination.isSame(as: .address(library)) == true)
        state.tick(to: at("2026-12-23 15:30"))
        #expect(state.trip == Trip(from: "1", to: "4"))
    }

    @Test func skippingOnTheWatchHoldsUntilTheIPhoneHasHeard() throws {
        // Each run of `told` makes Reminders of its own.
        let told = told
        let due = try #require(try watch("14:30", told: told).due), skip = Skip(due, at: at("2026-12-23 14:31"))
        // What's kept arrives again at each launch.
        #expect(try watch("14:40", told: told, skips: [skip]).due?.id != due.id)
        // You changed your mind on the iPhone later.
        let later = Expectations(told.journeys, told.trips, at: at("2026-12-23 14:45"))
        #expect(try watch("14:46", told: later, skips: [skip]).due?.id == due.id)
        #expect([skip].adding(Skip(due, at: at("2026-12-23 15:00"))).count == 1)
        #expect([skip].adding(Skip(told.journeys.last!, at: at("2026-12-26 15:00"))).count == 1)
    }

    @Test func theNewestPickWinsOnBothDevices() throws {
        var phone = state(at: "2026-12-23 12:00"), watch = phone
        phone.go(to: .station("4"), at: at("2026-12-23 12:00"))
        let first = try #require(phone.picks)
        watch.received(first, at: at("2026-12-23 12:01"))
        #expect(watch.trip?.destination == "4" && watch.destinationPick == .station("4"))
        watch.swap(at: at("2026-12-23 12:02"))
        phone.received(try #require(watch.picks), at: at("2026-12-23 12:03"))
        #expect(phone.trip == watch.trip && phone.trip?.origin == "4")
        // The first comes round again.
        watch.received(first, at: at("2026-12-23 12:04"))
        #expect(watch.trip?.origin == "4")
        // Taking the pick back reaches the other one too.
        phone.go(to: nil, at: at("2026-12-23 12:05"))
        phone.start(from: nil, at: at("2026-12-23 12:05"))
        watch.received(try #require(phone.picks), at: at("2026-12-23 12:06"))
        #expect(watch.destinationPick == nil && watch.startPick == nil)
    }

    @Test func turningTheTripRoundReachesTheOther() throws {
        var phone = state(at: "2026-12-23 12:00"), watch = phone
        watch.swap(at: at("2026-12-23 12:00"))
        phone.received(try #require(watch.picks), at: at("2026-12-23 12:01"))
        #expect(phone.trip == watch.trip)
        // Hours later it's over on both.
        var late = state(at: "2026-12-23 16:00")
        let trip = late.trip
        late.received(try #require(watch.picks), at: at("2026-12-23 16:00"))
        #expect(late.trip == trip)
    }

    @Test func anAddressYouDidntSaveGoesAsItsStation() {
        let stray = Place(name: "Stray", address: "9 Side St", coordinate: line.station("4")!.coordinate, station: line.station("4")!)
        let picks = Picks(destination: .address(stray), start: .address(places.home!), ends: nil, madeAt: at("2026-12-23 12:00")).shared(places)
        #expect(picks.destination == .station("4") && picks.start?.isSame(as: .address(places.home!)) == true)
    }
}

/// Picking where to go on the widget.
extension RoutineTests {
    private func timeline(_ time: String, at position: Coordinate?, choosingFor minutes: Double = 0, _ change: ([ExpectedTrip], [ExpectedTrip]) -> [ExpectedTrip] = { expected, _ in expected }) -> NextTrainsTimeline {
        let now = at("2026-12-23 " + time), places = withLibrary.0
        let offered = CommuteState(schedule: line, places: places, at: now).destinations(from: position)
        return NextTrainsTimeline(from: now, schedule: line, realtime: nil, places: places, expectedTrips: change(expectedTrips(time, at: position), offered),
                                  destinations: offered, choosingUntil: now.addingTimeInterval(minutes * 60))
    }

    @Test func atHomeAtNightItOffersYourDestinationsWithTheirNextTrain() throws {
        let asked = timeline("01:00", at: places.home!.coordinate).moments
        // Not home, where you are. The 7:10 is the first Train to work.
        #expect(asked[0].trip == nil && asked[0].choices.map(\.destination.ends.destination) == ["1", "4"])
        #expect(asked[0].choices[0].next?.outlook.option.legs[0].train == "710" && asked[0].choices[0].next?.plan.leaveBy == at("2026-12-23 06:57"))
        // From 4 AM it goes by itself, and nothing repeats each minute until then.
        #expect(asked[1].date == at("2026-12-23 04:00") && asked[1].trip == Trip(from: "74", to: "1") && asked[1].choices.isEmpty)
    }

    @Test func whatYouPickThereLastsAnHour() throws {
        let picked = timeline("01:00", at: places.home!.coordinate) { expected, offered in expected.picking(offered[1], at: at("2026-12-23 01:00")) }.moments
        #expect(picked[0].trip == Trip(from: "74", to: "4") && picked[0].trains.next?.plan.finish?.place == library)
        let after = try #require(picked.first { $0.date >= at("2026-12-23 02:00") })
        #expect(after.trip == nil && !after.choices.isEmpty)
        #expect(picked.last { $0.date < at("2026-12-23 08:00") }?.trip == Trip(from: "74", to: "1"))
    }

    @Test func changingItAsksForAWhile() throws {
        let changing = timeline("14:00", at: atWork, choosingFor: 2).moments
        #expect(changing[0].trip != nil && changing[0].choices.count == 2)
        #expect(changing.first { $0.date >= at("2026-12-23 14:02") }?.choices.isEmpty == true)
    }

    @Test func theLockScreenNeverAsks() {
        let expected = expectedTrips("01:00", at: places.home!.coordinate), offered = ExpectedTrip.destinations(withLibrary.0)
        #expect(expected.current(at: at("2026-12-23 01:00"))?.trip == nil)
        #expect(expected.filled(with: offered.last).allSatisfy { $0.trip != nil })
        #expect(expected.filled(with: nil) == expected && Set(offered.map(\.id)).count == offered.count)
        #expect(offered.map(\.trip) == [Trip(from: "1", to: "74"), Trip(from: "74", to: "1"), Trip(from: "74", to: "4")])
    }

    @Test func aPickOnTheWidgetReachesTheApp() {
        var state = state(at: "2026-12-23 12:00")
        state.received(.widget(.station("4"), at: at("2026-12-23 12:00")), at: at("2026-12-23 12:01"))
        #expect(state.destinationPick == .station("4") && state.trip?.destination == "4")
    }
}
