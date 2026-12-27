@testable import CommuteCore
import Foundation
import Testing

/// A subway of its own: the A runs from Elm St to Main St and Oak St, the B from Main St to Pine St, and
/// the C straight from Elm St to Pine St, slowly. The A and the B have a platform each at Main St.
private struct City {
    var calls: [(line: String, start: Int, stops: [(station: Int, minute: Int)])] = []
    var held: [(Int, Int)] = []
    var changes: [Schedule.Change] = []

    static let elm = 0, main = 1, pine = 2, oak = 3

    mutating func train(_ line: String, _ hour: Int, _ minute: Int, _ stops: (Int, Int)...) {
        calls.append((line, hour * 60 + minute, stops.map { (station: $0.0, minute: $0.1) }))
    }

    /// "8:00 A, 8:14 B > 8:20", for each Option from Elm St to Pine St between 8 and 9.
    var found: [String] {
        let stations = [("elm", 0.0), ("main", 0.02), ("pine", 0.04), ("oak", 0.03)].map {
            Station(id: "subway:\($0.0)", name: $0.0, coordinate: Coordinate(latitude: 40.7 + $0.1, longitude: -74))
        }
        let lines = ["A", "B", "C"]
        var trains = Schedule.Trains(), patterns = Schedule.Patterns()
        for (index, train) in calls.enumerated() {
            trains.service.append(0)
            trains.number.append(UInt16(index))
            trains.headsign.append(0)
            trains.line.append(UInt16(lines.firstIndex(of: train.line)!))
            trains.isPeak.append(0)
            trains.path.append(0)
            trains.pattern.append(UInt16(index))
            trains.start.append(UInt32(train.start * 60))
            patterns.append(train.stops.map {
                Schedule.Patterns.Call(station: UInt16($0.station), arrival: UInt16($0.minute * 60), departure: UInt16($0.minute * 60), track: 0, flags: 0)
            })
        }
        let schedule = try! Schedule(
            stations: stations, lines: lines, headsigns: [""], numbers: calls.indices.map(String.init), tracks: [""], paths: [LinePath([])],
            daysByService: [[20261223]], trains: trains, patterns: patterns,
            heldConnections: Set(held.map { Schedule.connection($0.0, $0.1) }), changes: changes, aliases: [:])
        let time = { (date: Date) in DateFormatter.clock.string(from: date) }
        return schedule.options(for: Trip(from: "subway:elm", to: "subway:pine"), leaving: at("2026-12-23 08:00")...at("2026-12-23 09:00")).map { option in
            option.legs.map { "\(time($0.departure)) \($0.line)" }.joined(separator: ", ") + " > \(time(option.arrival))"
        }
    }
}

private extension DateFormatter {
    static let clock: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = Schedule.timeZone
        formatter.dateFormat = "H:mm"
        return formatter
    }()
}

@Suite struct ConnectionTests {
    @Test func metroNorthTakesYouToTheSubway() throws {
        let merged = try Schedule(merging: [schedule, SystemTests().subway])
        let options = merged.options(for: Trip(from: "74", to: "subway:418"), leaving: at("2026-12-23 06:00")...at("2026-12-23 09:00"))
        let option = try #require(options.first)
        #expect(options.count == 1 && option.legs.map(\.line) == ["Harlem", "4"])
        #expect(option.legs[0].destination.id == "1" && option.legs[0].arrival == at("2026-12-23 07:25"))
        // The walk down to the 4 takes four and a half minutes, so not the 7:29.
        #expect(option.legs[1].origin.id == "subway:631" && option.legs[1].departure == at("2026-12-23 07:33"))
        #expect(option.arrival == at("2026-12-23 07:44").addingTimeInterval(30))
    }

    @Test func beingLateCountsTheWalkToTheNextTrain() throws {
        let merged = try Schedule(merging: [schedule, SystemTests().subway])
        let option = try #require(merged.options(for: Trip(from: "74", to: "subway:418"), leaving: at("2026-12-23 06:00")...at("2026-12-23 09:00")).first)
        #expect((270...275).contains(option.legs[1].walk ?? 0) && option.legs[0].walk == nil)
        // It gets in at 7:25, and the 4 leaves at 7:33: 5 minutes late leaves 3 for a walk of four and a half.
        let last = try #require(option.legs[0].calls.last)
        for (late, isMissed) in [(3.0, false), (5.0, true)] {
            let call = Realtime.Call(arrivalDelay: late * 60, departureDelay: late * 60)
            let realtime = Realtime(asOf: at("2026-12-23 07:00"), calls: [
                Realtime.Key(train: option.legs[0].train, station: last.station.id, scheduled: last.departure): call
            ])
            #expect(Outlook(option, realtime: realtime).mayMissChange == isMissed)
            #expect(Ride(following: option, realtime: realtime).mayMissChange == isMissed)
        }
    }

    @Test func theAppListsItWithTheFeedsItsTrainsAreIn() throws {
        let merged = try Schedule(merging: [schedule, SystemTests().subway])
        let start = at("2026-12-23 06:00"), trip = Trip(from: "74", to: "subway:418")
        var state = CommuteState(schedule: merged, ends: TripEnds(trip), at: start)
        let search = try #require(state.search)
        #expect(state.upcoming.isEmpty)
        state.found(merged.options(for: search.trip, leaving: search.window), for: search, at: start)
        #expect(state.search == nil && state.liveFeeds == [.metroNorth, .numbers])
        let option = try #require(state.upcoming.first?.option)
        // Searched once, and still right an hour on.
        for minutes in [30.0, 59, 95] {
            state.tick(to: start + minutes * 60)
            #expect(state.upcoming.map(\.option) == (option.departure >= state.now ? [option] : []))
        }
        #expect(state.search != nil)
        // Once you've turned to another Trip, its answer is no use.
        state.choose(TripEnds(usualTrip), at: start)
        #expect(state.search == nil && state.liveFeeds == [.metroNorth])
        let listed = state.upcoming
        state.found([], for: search, at: start)
        #expect(state.upcoming == listed)
    }

    @Test func theWidgetKeepsOnlyTheLinesYouUse() throws {
        let merged = try Schedule(merging: [schedule, SystemTests().subway])
        let start = at("2026-12-23 06:00"), window = start...at("2026-12-23 09:00"), trip = Trip(from: "74", to: "subway:418")
        let across = try #require(merged.trimmed(for: [trip], from: start, days: 1))
        #expect(across.options(for: trip, leaving: window) == merged.options(for: trip, leaving: window))
        let along = try #require(merged.trimmed(for: [usualTrip], from: start, days: 1))
        #expect(along.options(for: usualTrip, leaving: window) == merged.options(for: usualTrip, leaving: window))
        #expect(along.options(for: trip, leaving: window).isEmpty)
    }

    @Test func severalLinesCanCallAtAStation() throws {
        let lines = try SystemTests().subway.linesByStation()
        #expect(lines["subway:631"]?.contains("4") == true)
    }

    @Test func aChangeTakesThreeMinutes() {
        var city = City()
        city.train("A", 8, 0, (City.elm, 0), (City.main, 10))
        city.train("B", 8, 12, (City.main, 0), (City.pine, 6))
        city.train("B", 8, 14, (City.main, 0), (City.pine, 6))
        #expect(city.found == ["8:00 A, 8:14 B > 8:20"])
    }

    @Test func aChangeTakesAsLongAsTheScheduleSays() {
        var city = City()
        city.train("A", 8, 0, (City.elm, 0), (City.main, 10))
        city.train("B", 8, 14, (City.main, 0), (City.pine, 6))
        city.train("B", 8, 16, (City.main, 0), (City.pine, 6))
        city.changes = [Schedule.Change(from: 1, to: 1, seconds: 300)]
        #expect(city.found == ["8:00 A, 8:16 B > 8:22"])
    }

    @Test func aTrainThatWaitsForYoursNeedsNoTime() {
        var city = City()
        city.train("A", 8, 0, (City.elm, 0), (City.main, 10))
        city.train("B", 8, 11, (City.main, 0), (City.pine, 6))
        city.train("B", 8, 20, (City.main, 0), (City.pine, 6))
        city.held = [(0, 1)]
        #expect(city.found == ["8:00 A, 8:11 B > 8:17"])
    }

    @Test func youCanWalkBetweenStations() {
        var city = City()
        city.train("A", 8, 0, (City.elm, 0), (City.oak, 10))
        city.train("B", 8, 13, (City.main, 0), (City.pine, 6))
        city.train("B", 8, 16, (City.main, 0), (City.pine, 6))
        #expect(city.found.isEmpty)
        city.changes = [Schedule.Change(from: 3, to: 1, seconds: 240)]
        #expect(city.found == ["8:00 A, 8:16 B > 8:22"])
    }

    @Test func onlyTheLastTrainThatMakesItIsListed() {
        var city = City()
        city.train("A", 8, 0, (City.elm, 0), (City.main, 10))
        city.train("A", 8, 5, (City.elm, 0), (City.main, 10))
        city.train("B", 8, 20, (City.main, 0), (City.pine, 6))
        #expect(city.found == ["8:05 A, 8:20 B > 8:26"])
    }

    @Test func aChangeHasToSaveThreeMinutesButEveryDirectTrainIsListed() {
        var city = City()
        city.train("C", 8, 0, (City.elm, 0), (City.pine, 22))
        city.train("A", 8, 0, (City.elm, 0), (City.main, 10))
        city.train("B", 8, 14, (City.main, 0), (City.pine, 6))
        #expect(city.found == ["8:00 C > 8:22"])
        city.train("C", 8, 1, (City.elm, 0), (City.pine, 30))
        #expect(city.found == ["8:00 C > 8:22", "8:01 C > 8:31"])
    }

    @Test func aLongWaitIsNoConnection() {
        var city = City()
        city.train("A", 8, 0, (City.elm, 0), (City.main, 10))
        city.train("B", 9, 41, (City.main, 0), (City.pine, 6))
        #expect(city.found.isEmpty)
    }

    @Test func twoAnswersForOneDepartureLeaveTheSimpler() {
        var city = City()
        city.train("A", 8, 0, (City.elm, 0), (City.main, 5))
        city.train("B", 8, 10, (City.main, 0), (City.pine, 12))
        // Changing twice gets you in 2 min sooner, which isn't worth it.
        city.train("C", 8, 10, (City.main, 0), (City.oak, 3))
        city.train("B", 8, 17, (City.oak, 0), (City.pine, 3))
        #expect(city.found == ["8:00 A, 8:10 B > 8:22"])
        // Four is.
        city.calls[3].stops[1].minute = 1
        #expect(city.found == ["8:00 A, 8:10 C, 8:17 B > 8:18"])
    }
}
