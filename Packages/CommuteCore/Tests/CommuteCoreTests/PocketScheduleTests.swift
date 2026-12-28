@testable import CommuteCore
import Foundation
import Testing

@Suite struct PocketScheduleTests {
    private static let whole = try! Schedule(merging: [
        schedule, Schedule(gtfs: fixture("subway"), of: .subway), Schedule(gtfs: ["city-bus", "city-bus-company"].map(fixture), of: .cityBus),
    ])
    private static func fixture(_ name: String) -> URL { Bundle.module.url(forResource: "Fixtures/\(name)", withExtension: nil)! }

    private let evening = at("2026-12-23 17:00")
    private let places: Places = {
        func place(_ role: Place.Role, _ id: Station.ID) -> Spot {
            let station = schedule.station(id)!
            return .address(Place(role: role, address: "1 Main St", coordinate: station.coordinate, station: station))
        }
        return Places(saved: [place(.home, "74"), place(.work, "1")])
    }()

    private func settled(_ state: CommuteState, at time: Date) -> CommuteState {
        var state = state
        while let search = state.search { state.found(search.options(in: state.schedule), for: search, at: time) }
        return state
    }

    private func phone(_ trip: Trip, at time: Date? = nil) -> CommuteState {
        settled(CommuteState(schedule: Self.whole, places: places, ends: TripEnds(trip), at: time ?? evening), at: time ?? evening)
    }

    private func pocket(_ phone: CommuteState, usual: CommuteState.UsualTrains = .empty, at time: Date? = nil) throws -> PocketSchedule {
        let made = try #require(try phone.pocketSchedule(with: usual, warning: nil, at: time ?? evening))
        return try SavedJSON.read(PocketSchedule.self, from: JSONEncoder().encode(made))
    }

    private func watch(_ pocket: PocketSchedule?, at time: Date? = nil) throws -> CommuteState {
        var state = CommuteState(schedule: .empty, places: places, asksIPhone: true, at: time ?? evening)
        if let pocket { state.received(pocket, try pocket.schedule(), at: time ?? evening) }
        return settled(state, at: time ?? evening)
    }

    @Test(arguments: [Trip(from: "1", to: "74"), Trip(from: "74", to: "1"), Trip(from: "1", to: "116"), Trip(from: "1", to: "city-bus:1005"), Trip(from: "subway:418", to: "subway:631")])
    func theWatchListsWhatTheIPhoneDoes(trip: Trip) throws {
        var phone = phone(trip), watch = try watch(pocket(phone))
        #expect(watch.trip == trip && !phone.upcoming.isEmpty)
        for minutes in [0.0, 7, 25] {
            let time = evening.addingTimeInterval(minutes * 60)
            phone.tick(to: time)
            watch.tick(to: time)
            (phone, watch) = (settled(phone, at: time), settled(watch, at: time))
            #expect(watch.upcoming.map(\.option) == phone.upcoming.map(\.option) && watch.earlier.map(\.option) == phone.earlier.map(\.option))
        }
    }

    @Test func itHasOnlyThoseTrainsAndTheStopsBetween() throws {
        let trip = Trip(from: "1", to: "city-bus:1005"), small = try pocket(phone(trip)).schedule()
        #expect(small.trains.count < 20 && small.stations.count < 20)
        #expect(small.station("116") == nil && small.station("74") != nil)  // home's stays, for its name
        #expect(small.covers(evening) && small.asOf == Self.whole.asOf)
    }

    @Test func aDayNotAskedAboutHasNoTrainsRatherThanAFew() throws {
        let trip = Trip(from: "subway:418", to: "subway:631"), small = try pocket(phone(trip)).schedule()
        let tomorrow = at("2026-12-24 12:00")...at("2026-12-24 23:59")
        #expect(small.options(for: trip, leaving: tomorrow).isEmpty && !Self.whole.options(for: trip, leaving: tomorrow).isEmpty)
    }

    @Test func usualTripsComeToo() throws {
        let state = phone(Trip(from: "1", to: "74"))
        let morning = ExpectedTrip(from: at("2026-12-24 04:00"), ends: TripEnds(from: "74", to: "1"), start: nil, destination: nil)
        let usual = state.usualTrains([morning], at: evening), small = try pocket(state, usual: usual)
        #expect(small.trips.contains(Trip(from: "74", to: "1")) && small.trips.contains(Trip(from: "1", to: "74")))
        let window = at("2026-12-24 06:00")...at("2026-12-24 07:00"), trip = Trip(from: "74", to: "1")
        #expect(try small.schedule().options(for: trip, leaving: window) == Self.whole.options(for: trip, leaving: window))
    }

    @Test func theIPhoneDecidesWhereYouStart() throws {
        var state = try watch(pocket(phone(Trip(from: "1", to: "74"))))
        // The nearest Station it knows of may not be the nearest there is.
        let harlem = try #require(schedule.station("4")).coordinate
        state.located(at: Fix(coordinate: harlem, accuracy: 10, speed: 0, course: nil, time: evening), isFirst: true, at: evening)
        #expect(state.trip == Trip(from: "1", to: "74"))
    }

    @Test func anAnswerToAnOlderPickLeavesTheNewOneAlone() throws {
        var phone = phone(Trip(from: "1", to: "74")), watch = try watch(pocket(phone))
        watch.go(to: .station("116"), at: evening + 5)
        let old = try pocket(phone)
        #expect(!watch.isAnswered(by: old))
        watch.received(old, try old.schedule(), at: evening + 6)
        #expect(watch.trip?.destination == "116")

        phone.received(try #require(watch.picks).shared(places), at: evening + 7)
        let new = try pocket(phone, at: evening + 7)
        watch.received(new, try new.schedule(), at: evening + 8)
        #expect(watch.isAnswered(by: new) && watch.trip == phone.trip && !watch.upcoming.isEmpty)
    }

    @Test func whatCouldReplaceARideComesWithIt() throws {
        var phone = phone(Trip(from: "74", to: "1"))
        phone.follow(try #require(phone.upcoming.first).option, at: evening)
        phone.choose(TripEnds(from: "1", to: "116"), at: evening)
        let small = try pocket(phone).schedule(), trip = Trip(from: "74", to: "1"), window = evening...(evening + 7_200)
        #expect(small.options(for: trip, leaving: window).map(\.id) == Self.whole.options(for: trip, leaving: window).map(\.id))
    }

    @Test func withNothingFromTheIPhoneThereAreNoTrains() throws {
        let state = try watch(nil)
        #expect(state.upcoming.isEmpty && !state.schedule.covers(evening) && state.trip != nil)
        #expect(try Schedule(packed: Schedule.empty.packed()).stations.isEmpty)
        let past = phone(Trip(from: "1", to: "74"), at: at("2029-01-01 12:00"))
        #expect(try past.pocketSchedule(with: .empty, warning: nil, at: at("2029-01-01 12:00")) == nil)
    }

    @Test func aStationTheIPhoneFoundHasItsName() throws {
        let request = StationRequest(words: "2 Av", near: nil), lines = Self.whole.linesByStation()
        let found = Self.whole.answer(request, lines: lines)
        #expect(!found.isEmpty && found.allSatisfy { $0.station.name.contains("2 Av") && !$0.lines.isEmpty })
        var state = try watch(pocket(phone(Trip(from: "1", to: "74"))))
        let listed = state.upcoming.map(\.option)
        state.met(found.map(\.station), at: evening)
        #expect(state.schedule.station(found[0].id)?.name == found[0].station.name && state.upcoming.map(\.option) == listed)
        #expect(Self.whole.answer(StationRequest(words: " ", near: nil), lines: lines).isEmpty)
        #expect(Self.whole.answer(StationRequest(words: "", near: schedule.station("74")!.coordinate), lines: lines).first?.id == "74")
    }

    @Test func liveTimesFitItsTrains() throws {
        let trip = Trip(from: "1", to: "74"), feed = try Data(contentsOf: Self.fixture("realtime.pb"))
        let small = try pocket(phone(trip)).schedule()
        let live = try Realtime(feed: feed, from: .metroNorth, in: small), all = try Realtime(feed: feed, from: .metroNorth, in: Self.whole)
        for option in small.options(for: trip, leaving: evening...(evening + 7_200)) { #expect(Outlook(option, realtime: live) == Outlook(option, realtime: all)) }
    }
}
