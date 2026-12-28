import Foundation
import Testing
@testable import CommuteCore

/// What scripts/fuzz.sh found to stop the app, or would have (docs/adr/0013-nothing-from-outside-is-trusted.md).
/// A trap ends the whole test run, so most only have to come back.
@Suite struct HostileDataTests {
    // MARK: Saved, or from the other device

    /// `value` as it's saved, with the value at `path` replaced.
    private func damaged<Value: Encodable>(_ value: Value, _ path: [any Sendable], _ replacement: Any) throws -> Data {
        func replace(_ json: Any, _ path: ArraySlice<any Sendable>) throws -> Any {
            guard let step = path.first else { return replacement }
            if let index = step as? Int {
                var list = try #require(json as? [Any])
                list[index] = try replace(list[index], path.dropFirst())
                return list
            }
            var object = try #require(json as? [String: Any])
            let key = try #require(step as? String)
            object[key] = try replace(object[key] ?? NSNull(), path.dropFirst())
            return object
        }
        let json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(value))
        return try JSONSerialization.data(withJSONObject: replace(json, path[...]))
    }

    private let ride = Ride(options("74", "1", "2026-12-23 06:00", "2026-12-23 09:00")[0])

    @Test(arguments: [
        (["option", "legs"], "[]"), (["option", "legs", 0, "calls"], "[]"), (["option", "legs", 0, "walk"], "-1"), (["delays"], "[]"),
        (["delays"], "[null, null, null]"), (["delays", 0], #"{"seconds": 1e300, "measuredAt": 0, "source": "feed"}"#),
        (["option", "legs", 0, "calls", 0, "departure"], "1e300"), (["option", "legs", 0, "calls", 0, "station", "coordinate", "latitude"], "91"),
    ] as [([any Sendable], String)])
    func aRideThatCannotBeIsRefused(path: [any Sendable], value: String) throws {
        #expect(try SavedJSON.read(Ride.self, from: JSONEncoder().encode(ride)) == ride)
        let data = try damaged(ride, path, JSONSerialization.jsonObject(with: Data(value.utf8), options: .fragmentsAllowed))
        #expect(throws: DecodingError.self) { try SavedJSON.read(Ride.self, from: data) }
    }

    @Test func aSwitchToATrainNotInTheRideIsRefused() throws {
        let choice = Choice(ride, at: at("2026-12-23 07:00"), switched: Switch(reason: .missed, departure: at("2026-12-23 07:05"), headsign: "", leg: 0))
        #expect(try SavedJSON.read(Choice.self, from: JSONEncoder().encode(choice)) == choice)
        #expect(throws: DecodingError.self) { try SavedJSON.read(Choice.self, from: damaged(choice, ["switched", "leg"], 5)) }
    }

    @Test func oneBadDestinationLeavesTheOthers() throws {
        let station = try #require(schedule.station("74"))
        let home = Place(role: .home, address: "1 Main St", coordinate: station.coordinate, station: station)
        let places = Places(saved: [.address(home), .station("1")])
        let data = try JSONEncoder().encode(places)
        #expect(try SavedJSON.read(Places.self, from: data).saved.count == 2)
        var json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        var saved = try #require(json["saved"] as? [Any])
        saved[0] = ["address": ["_0": "nonsense"]]
        json["saved"] = saved
        #expect(try SavedJSON.read(Places.self, from: JSONSerialization.data(withJSONObject: json)).saved == [.station("1")])
    }

    @Test func aReminderKeepsToTheWeekAndTheDay() throws {
        var reminder = Reminder(to: .station("1"))
        reminder.days = [2]
        #expect(try SavedJSON.read(Reminder.self, from: damaged(reminder, ["days"], [0, 2, 8, -5])).days == [2])
        let late = try SavedJSON.read(Reminder.self, from: damaged(reminder, ["arriveBy"], Int.max))
        #expect(late.arriveBy == 1_439)
        _ = late.time
    }

    @Test func aWalkIsNoLongerThanAWeek() {
        let nowhere = Coordinate(latitude: .nan, longitude: 0), here = Coordinate(latitude: 41, longitude: -73)
        for duration in [Double.infinity, .nan, -1, 1e300] {
            let walk = Walk(duration: duration, path: [here, nowhere])
            #expect(walk.minutes == 10_080 && walk.path == [here])
        }
    }

    // MARK: From a server

    @Test(arguments: ["number", "station", "starts", "day", "sameStation"])
    func aPackedScheduleThatDoesNotAddUpIsRefused(damage: String) throws {
        var packed = try PropertyListDecoder().decode(Schedule.Packed.self, from: schedule.packed())
        switch damage {
        case "number": packed.trainColumns[1].replaceSubrange(0..<2, with: [255, 255])
        case "station": packed.stopColumns[0].replaceSubrange(0..<2, with: [255, 255])
        case "starts": packed.starts.removeLast(4)
        case "day": packed.services[0].append(0)
        default: packed.stations.append(packed.stations[0])
        }
        let data = try PropertyListEncoder().encode(packed)
        #expect(throws: (any Error).self) { try Schedule(packed: data) }
    }

    @Test func aTemperatureNoWeatherHas() throws {
        let hourly = #"""
        {"properties": {"generatedAt": "2026-12-23T12:00:00+00:00", "periods": [{"startTime": "2026-12-23T07:00:00-05:00", "endTime": "2026-12-23T08:00:00-05:00",
        "shortForecast": "Sunny", "temperature": 1e300, "probabilityOfPrecipitation": {"value": 1e300}}]}}
        """#
        #expect(try NationalWeather.forecast(from: Data(hourly.utf8)).hours.count == 1)
    }

    @Test func aFeedFromTheFutureDoesNotKeepLaterOnesOut() {
        let now = at("2026-12-23 07:00")
        var feeds = LiveFeeds()
        feeds.received(Realtime(asOf: now + 86_400, calls: [:]), from: .metroNorth, at: now)
        feeds.received(Realtime(asOf: now, calls: [:]), from: .metroNorth, at: now)
        #expect(feeds.merged([.metroNorth])?.asOf == now)
    }

    @Test func anEndlessAnswerIsGivenUpOn() async throws {
        func answer(_ count: Int) -> AsyncStream<UInt8> {
            AsyncStream { stream in
                for _ in 0..<count { stream.yield(7) }
                stream.finish()
            }
        }
        #expect(try await answer(100).collected(atMost: 100) == Data(repeating: 7, count: 100))
        await #expect(throws: TooLong.self) { try await answer(101).collected(atMost: 100) }
    }

    // MARK: From iOS

    @Test func aPositionThatIsNowhereIsPassedOver() {
        let now = at("2026-12-23 07:00")
        var state = CommuteState(schedule: schedule, places: Places(), at: now)
        for (latitude, longitude) in [(Double.nan, 0), (91, 0), (0, .infinity), (1e300, 1e300)] {
            state.located(at: Fix(coordinate: Coordinate(latitude: latitude, longitude: longitude), accuracy: 5, speed: nil, course: nil, time: now), isFirst: true, at: now)
            #expect(state.position(at: now) == nil)
        }
    }

    @Test func numbersNoIntHolds() {
        #expect(Int(bounded: .nan) == 0 && Int(bounded: 1.9) == 1)
        #expect(Int(bounded: .infinity) > 0 && Int(bounded: -.infinity) < 0)
        #expect(Date(timeIntervalSince1970: 1e300).minutes(from: at("2026-12-23 07:00")) > 0)
    }
}
