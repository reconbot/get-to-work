@testable import CommuteCore
import Foundation
import Testing

/// The fixture has too few Trains to miss one and take the next, so this has its own: four an evening from
/// Grand Central, and a branch from Harlem.
private let line: Schedule = {
    let folder = URL.temporaryDirectory.appending(path: "switching-\(UUID().uuidString)")
    try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    func write(_ name: String, _ lines: [String]) { try! Data(lines.joined(separator: "\n").utf8).write(to: folder.appending(path: name + ".txt")) }
    write("stops", ["stop_id,stop_name,stop_lat,stop_lon", "1,Grand Central,40.752998,-73.977056", "4,Harlem-125 St,40.805157,-73.939149",
                    "74,White Plains,41.032589,-73.775208", "116,Stamford,41.046611,-73.542846"])
    write("routes", ["route_id,route_long_name", "2,Harlem", "3,New Haven"])
    write("calendar_dates", ["service_id,date,exception_type", "WK,20261223,1"])
    write("transfers", ["from_trip_id,to_trip_id,transfer_type"])
    var trips = ["trip_id,service_id,trip_short_name,trip_headsign,route_id,peak_offpeak"]
    var calls = ["trip_id,stop_sequence,stop_id,arrival_time,departure_time,track,pickup_type,drop_off_type,note_id"]
    func train(_ number: String, _ route: String, _ headsign: String, _ stops: [(String, String)]) {
        trips.append("t\(number),WK,\(number),\(headsign),\(route),0")
        for (index, stop) in stops.enumerated() { calls.append("t\(number),\(index),\(stop.0),\(stop.1):00,\(stop.1):00,1,0,0,") }
    }
    for (number, hour) in [("500", "17:00"), ("530", "17:30"), ("540", "17:40"), ("600", "18:00")] {
        let start = Int(hour.prefix(2))! * 60 + Int(hour.suffix(2))!
        // The 5:40 is an express, in before the 5:30.
        let ride = number == "540" ? 25 : 40
        let clock = { (minutes: Int) in String(format: "%02d:%02d", minutes / 60, minutes % 60) }
        train(number, "2", "White Plains", [("1", clock(start)), ("4", clock(start + 10)), ("74", clock(start + ride))])
    }
    train("715", "3", "Stamford", [("4", "17:15"), ("116", "17:55")])
    train("735", "3", "Stamford", [("4", "17:35"), ("116", "18:15")])
    write("trips", trips)
    write("stop_times", calls)
    return try! Schedule(gtfs: folder)
}()

@Suite struct SwitchingTests {
    private let grandCentral = line.station("1")!, harlem = line.station("4")!, whitePlains = line.station("74")!
    private let start = at("2026-12-23 16:30")

    /// Work is 10 minutes' walk north of Grand Central, so with 3 to spare you leave 13 before a Train.
    private var work: Place {
        let here = Coordinate(latitude: grandCentral.coordinate.latitude + 0.0072, longitude: grandCentral.coordinate.longitude)
        var place = Place(address: "", coordinate: here, station: grandCentral)
        place.walk = Walk(duration: 600, path: [])
        return place
    }

    private func option(_ trains: String..., to: String = "74") -> Option {
        line.options(for: Trip(from: "1", to: to), leaving: start...(start + 10_800)).first { $0.legs.map(\.train) == trains }!
    }

    private func following(_ option: Option, at time: String = "2026-12-23 16:30") -> CommuteState {
        var state = CommuteState(schedule: line, places: Places(work: work), ends: TripEnds(from: "1", to: option.legs.last!.destination.id), at: at(time))
        state.follow(option, at: at(time))
        return state
    }

    private func feed(at time: Date, _ calls: [(leg: Option.Leg, call: Realtime.Call)]) -> Realtime {
        Realtime(asOf: time, calls: Dictionary(uniqueKeysWithValues: calls.flatMap { entry in
            entry.leg.calls.map { (Realtime.Key(train: entry.leg.train, station: $0.station.id, scheduled: $0.departure), entry.call) }
        }))
    }

    private func trains(_ state: CommuteState) -> [String] { state.ride?.option.legs.map(\.train) ?? [] }

    private func locate(_ state: inout CommuteState, _ position: Coordinate, _ time: Date, speed: Double = 0) {
        state.located(at: Fix(coordinate: position, accuracy: 10, speed: speed, course: nil, time: time), isFirst: false, at: time)
        state.tick(to: time)
    }

    @Test func aCanceledTrainGivesWayToTheOneThatGetsInFirst() {
        var state = following(option("500"))
        state.received(feed(at: start, [(option("500").legs[0], .init(isCanceled: true))]), at: start + 5)
        // The 5:40 express beats the 5:30.
        #expect(trains(state) == ["540"])
        #expect(state.recentSwitch == Switch(reason: .canceled, departure: at("2026-12-23 17:00"), headsign: "White Plains", leg: 0))
        #expect(state.choice?.ride == state.ride && state.choice?.madeAt == start + 5)
    }

    @Test func aCanceledTrainStaysWhenNothingElseRuns() {
        var state = following(option("600"))
        state.received(feed(at: start, [(option("600").legs[0], .init(isCanceled: true))]), at: start + 5)
        #expect(trains(state) == ["600"] && state.recentSwitch == nil)
    }

    @Test func oneCanceledOnTheWayThereCountsYouAsWalking() {
        // 5:20 is past the 5:17 Leave-by for the 5:30, so with no position you're most likely on your way to it.
        var state = following(option("530"))
        state.received(feed(at: at("2026-12-23 17:20"), [(option("530").legs[0], .init(isCanceled: true)), (option("540").legs[0], .init(isCanceled: true))]), at: at("2026-12-23 17:20"))
        #expect(trains(state) == ["600"])
    }

    @Test func stillAtWorkTooLateToWalkToIt() {
        var state = following(option("500"))
        locate(&state, work.coordinate, at("2026-12-23 16:49"))
        #expect(trains(state) == ["500"])  // hurrying would still do it
        locate(&state, work.coordinate, at("2026-12-23 16:52"))
        #expect(trains(state) == ["540"] && state.recentSwitch?.reason == .missed)
    }

    @Test func withNoPositionItCannotTellAndStays() {
        var state = following(option("500"))
        for minute in 50...59 { state.tick(to: at("2026-12-23 16:\(minute)")) }
        #expect(trains(state) == ["500"])
    }

    @Test func onYourWayOrAlreadyMovingItStays() {
        var state = following(option("500"))
        locate(&state, grandCentral.coordinate, at("2026-12-23 16:55"))
        #expect(trains(state) == ["500"])
        var riding = following(option("500"))
        locate(&riding, work.coordinate, at("2026-12-23 16:55"), speed: 15)
        #expect(trains(riding) == ["500"])
    }

    @Test func oneChosenTooLateToWalkToIsYourCall() {
        var state = following(option("500"), at: "2026-12-23 16:55")
        locate(&state, work.coordinate, at("2026-12-23 16:56"))
        #expect(trains(state) == ["500"])
    }

    @Test func aTrainThatLeftWithoutYou() {
        var state = following(option("500"))
        locate(&state, grandCentral.coordinate, at("2026-12-23 16:59"))
        // Back out of the Station, away from the track.
        let street = Coordinate(latitude: 40.7530, longitude: -73.9850)
        locate(&state, street, at("2026-12-23 17:12"))
        #expect(trains(state) == ["540"] && state.recentSwitch?.reason == .missed)
    }

    @Test func meetingSomeoneOffATrainIsNotMissingIt() {
        var state = following(option("500"))
        let car = Coordinate(latitude: whitePlains.coordinate.latitude, longitude: whitePlains.coordinate.longitude - 0.07)
        locate(&state, car, at("2026-12-23 17:12"))
        #expect(state.presence == .elsewhere && trains(state) == ["500"])
    }

    @Test func aMissedChangeReplacesOnlyTheRest() throws {
        let first = option("500", "715", to: "116"), late = Realtime.Call(arrivalDelay: 600, departureDelay: 600), onTime = Realtime.Call()
        var state = following(first)
        let time = at("2026-12-23 17:12")
        // Until the Feed has the second Train, it may wait.
        state.received(feed(at: time, [(first.legs[0], late)]), at: time)
        #expect(trains(state) == ["500", "715"])
        state.received(feed(at: time + 30, [(first.legs[0], late), (first.legs[1], onTime)]), at: time + 30)
        #expect(trains(state) == ["500", "735"])
        #expect(state.recentSwitch?.reason == .missedChange && state.recentSwitch?.leg == 1)
        #expect(try #require(state.ride?.delay(at: time + 30)).seconds == 600)
        // Still the news until the new Train leaves.
        state.tick(to: at("2026-12-23 17:36"))
        #expect(state.recentSwitch == nil && trains(state) == ["500", "735"])
    }

    @Test func aCanceledSecondTrainReplacesOnlyTheRestOnceYouAreRiding() {
        let first = option("500", "715", to: "116"), time = at("2026-12-23 17:05")
        var state = following(first)
        state.received(feed(at: time, [(first.legs[0], .init()), (first.legs[1], .init(isCanceled: true))]), at: time)
        #expect(trains(state) == ["500", "735"] && state.recentSwitch?.leg == 1)
    }

    @Test func theOtherDeviceTakesTheSwitchAndItsReason() throws {
        var state = following(option("500"))
        state.received(feed(at: start, [(option("500").legs[0], .init(isCanceled: true))]), at: start + 5)
        let sent = try JSONDecoder().decode(Choice.self, from: JSONEncoder().encode(#require(state.choice)))
        var other = following(option("500"))
        other.received(sent, at: start + 10)
        #expect(trains(other) == ["540"] && other.recentSwitch == state.recentSwitch)
        // An earlier version sends no reason.
        let old = try JSONDecoder().decode(Choice.self, from: Data(#"{"madeAt":0}"#.utf8))
        #expect(old.switched == nil && old.ride == nil)
    }

    /// The 5:00 is canceled, and the 5:40 takes its place 5 seconds after `start`.
    private func switchedState() -> CommuteState {
        var state = following(option("500"))
        state.received(feed(at: start, [(option("500").legs[0], .init(isCanceled: true))]), at: start + 5)
        return state
    }

    @Test func theNewsClearsAWhileAfterYouSeeIt() {
        var state = switchedState()
        // Nobody has looked yet.
        state.tick(to: start + 900)
        #expect(state.recentSwitch != nil)
        state.sawSwitch(at: start + 900)
        state.tick(to: start + 1_020)
        #expect(state.recentSwitch != nil)
        // Looking again doesn't start it over.
        state.sawSwitch(at: start + 1_020)
        state.tick(to: start + 1_080)
        #expect(state.recentSwitch == nil && trains(state) == ["540"])
    }

    @Test func theNewsClearsAtATapAndTheNextSwitchIsNewsAgain() {
        var state = switchedState()
        state.clearSwitch(at: start + 10)
        #expect(state.recentSwitch == nil && trains(state) == ["540"])
        state.received(feed(at: start + 60, [(option("500").legs[0], .init(isCanceled: true)), (option("540").legs[0], .init(isCanceled: true))]), at: start + 60)
        #expect(trains(state) == ["600"] && state.recentSwitch?.departure == at("2026-12-23 17:40"))
    }

    @Test func clearingTheNewsOnOneDeviceClearsItOnTheOther() throws {
        var state = switchedState(), other = following(option("500"))
        func sent() throws -> Choice { try JSONDecoder().decode(Choice.self, from: JSONEncoder().encode(#require(state.choice))) }
        other.received(try sent(), at: start + 10)
        other.sawSwitch(at: start + 10)
        #expect(other.recentSwitch != nil)
        state.clearSwitch(at: start + 20)
        #expect(try sent().endsNews(of: other.choice))
        other.received(try sent(), at: start + 21)
        #expect(other.recentSwitch == nil && trains(other) == ["540"])
        // A later time to clear it, still on its way, doesn't bring it back.
        var late = try sent()
        late.newsEnds = start + 200
        other.received(late, at: start + 22)
        #expect(other.recentSwitch == nil)
    }

    @Test func clearingTheNewsLeavesTheAlertsAlone() {
        var plan = AlertPlan(), state = switchedState()
        func update() -> AlertPlan.Changes {
            plan.update(state.ride, switched: state.recentSwitch, realtime: state.realtime, places: state.places, position: nil, at: state.now)
        }
        #expect(update().add.map(\.id) == ["switched", "leave", "stop-0"])
        state.clearSwitch(at: start + 10)
        #expect(update() == .init())
    }

    @Test func oneAlertSaysSoAndTheOldOnesGo() {
        var plan = AlertPlan(), state = following(option("500"))
        func update() -> AlertPlan.Changes {
            plan.update(state.ride, switched: state.recentSwitch, realtime: state.realtime, places: state.places, position: nil, at: state.now)
        }
        #expect(update().add.map(\.id) == ["leave", "stop-0"])
        state.received(feed(at: start, [(option("500").legs[0], .init(isCanceled: true))]), at: start + 5)
        let changes = update()
        #expect(changes.remove == ["leave", "stop-0"])
        #expect(changes.add.map(\.id) == ["switched", "leave", "stop-0"] && changes.add[1].at == at("2026-12-23 17:27"))
        #expect(update() == .init())
    }
}
