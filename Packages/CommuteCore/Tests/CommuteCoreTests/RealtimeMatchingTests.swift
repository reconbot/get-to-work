@testable import CommuteCore
import Foundation
import Testing

/// Writes just enough of a Realtime Feed to test with.
private struct Feed {
    private var entities = Data()
    let asOf: Date

    init(asOf: String) { self.asOf = at(asOf) }

    private static func varint(_ value: Int) -> Data {
        var value = UInt64(value), data = Data()
        while value > 127 { data.append(UInt8(value & 127 | 128)); value >>= 7 }
        return data + [UInt8(value)]
    }

    private static func field(_ number: Int, _ value: Int) -> Data { varint(number << 3) + varint(value) }
    private static func field(_ number: Int, _ value: Data) -> Data { varint(number << 3 | 2) + varint(value.count) + value }
    private static func field(_ number: Int, _ value: String) -> Data { field(number, Data(value.utf8)) }

    /// `stops` have the time each is now expected, or none.
    mutating func train(_ trip: String, day: String = "20261223", isCanceled: Bool = false, _ stops: [(id: String, time: Date?)], track: String? = nil) {
        var update = Self.field(1, Self.field(1, trip) + Self.field(3, day) + Self.field(4, isCanceled ? 3 : 0))
        for stop in stops {
            let event = stop.time.map { Self.field(2, Int($0.timeIntervalSince1970)) }
            update += Self.field(2, (event.map { Self.field(2, $0) + Self.field(3, $0) } ?? Data()) + Self.field(4, stop.id)
                + (track.map { Self.field(1005, Self.field(1, $0)) } ?? Data()))
        }
        entities += Self.field(2, Self.field(1, trip) + Self.field(3, update))
    }

    func realtime(_ system: System, _ schedule: Schedule) throws -> Realtime {
        try Realtime(feed: Self.field(1, Self.field(3, Int(asOf.timeIntervalSince1970))) + entities, of: system, in: schedule)
    }
}

@Suite struct RealtimeMatchingTests {
    let subway = SystemTests().subway, lirr = SystemTests().lirr

    /// The 4 that leaves Fulton St at 5:00 and gets to Grand Central at 5:11:30.
    private func the4(_ realtime: Realtime) throws -> Outlook {
        let options = subway.options(for: Trip(from: "subway:418", to: "subway:631"), leaving: at("2026-12-23 16:55")...at("2026-12-23 17:01"))
        return Outlook(try #require(options.first), realtime: realtime)
    }

    @Test func aLateSubwayTrain() throws {
        var feed = Feed(asOf: "2026-12-23 16:58")
        feed.train("102000_4..N06R", [("418N", at("2026-12-23 17:02")), ("631N", at("2026-12-23 17:14"))])
        let outlook = try the4(feed.realtime(.subway, subway))
        #expect(outlook.isLive && outlook.minutesLate == 2 && !outlook.isCanceled)
        #expect(outlook.departure == at("2026-12-23 17:02") && outlook.arrival == at("2026-12-23 17:14"))
    }

    @Test func aSubwayTrainNamedWithoutItsPath() throws {
        for trip in ["102000_4..N", "102000_4..N03X001"] {
            var feed = Feed(asOf: "2026-12-23 16:58")
            feed.train(trip, [("418N", at("2026-12-23 17:03")), ("631N", at("2026-12-23 17:15"))])
            #expect(try the4(feed.realtime(.subway, subway)).minutesLate == 3)
        }
        // Another direction is another Train.
        var feed = Feed(asOf: "2026-12-23 16:58")
        feed.train("102000_4..S", [("418S", at("2026-12-23 17:03"))])
        #expect(try !the4(feed.realtime(.subway, subway)).isLive)
    }

    @Test func aStationTheSubwayNoLongerListsIsBehindTheTrain() throws {
        var feed = Feed(asOf: "2026-12-23 16:59")
        feed.train("102000_4..N06R", [("631N", at("2026-12-23 17:09"))])
        let outlook = try the4(feed.realtime(.subway, subway))
        // It left early, before the Schedule says it's due.
        #expect(outlook.hasLeft(at: at("2026-12-23 16:59")))
        #expect(outlook.arrival == at("2026-12-23 17:09"))
    }

    @Test func aSubwayTrainTheFeedForgotIsNotRunning() throws {
        var feed = Feed(asOf: "2026-12-23 17:30")
        feed.train("102000_4..N06R", [("418N", at("2026-12-23 17:02")), ("631N", at("2026-12-23 17:14"))])
        #expect(try !the4(feed.realtime(.subway, subway)).isLive)
    }

    @Test func aCanceledLIRRTrainHasNoTimes() throws {
        let options = lirr.options(for: Trip(from: "lirr:1", to: "lirr:237"), leaving: at("2026-12-23 06:00")...at("2026-12-23 09:00"))
        let option = try #require(options.first)
        let trip = { (leg: Int) in "GO203_26_\(option.legs[leg].train)" }
        let calls = { (leg: Int, late: Double?) in option.legs[leg].calls.map { call in
            (id: String(call.station.id.dropFirst(5)), time: late.map { call.departure.addingTimeInterval($0 * 60) })
        } }
        var feed = Feed(asOf: "2026-12-23 06:00")
        feed.train(trip(0), calls(0, 4), track: "2")
        feed.train(trip(1), isCanceled: true, calls(1, nil))
        let outlook = Outlook(option, realtime: try feed.realtime(.lirr, lirr))
        #expect(outlook.minutesLate == 4 && outlook.legs[0].track == .posted("2") && !outlook.legs[0].isCanceled)
        #expect(outlook.legs[1].isCanceled && outlook.isCanceled)
    }

    @Test func anotherDaysTrainIsAnother() throws {
        var feed = Feed(asOf: "2026-12-23 16:58")
        feed.train("102000_4..N06R", day: "20261224", [("418N", at("2026-12-24 17:02"))])
        #expect(try !the4(feed.realtime(.subway, subway)).isLive)
    }

    @Test func severalFeedsAreAsOldAsTheOldest() throws {
        var new = Feed(asOf: "2026-12-23 16:58")
        new.train("102000_4..N06R", [("418N", at("2026-12-23 17:02"))])
        let merged = try Realtime(merging: [new.realtime(.subway, subway), Feed(asOf: "2026-12-23 16:50").realtime(.lirr, lirr)])
        #expect(merged.asOf == at("2026-12-23 16:50"))
        #expect(try the4(merged).minutesLate == 2)
    }
}
