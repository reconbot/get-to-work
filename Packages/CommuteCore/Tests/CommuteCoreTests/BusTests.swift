@testable import CommuteCore
import Foundation
import Testing

@Suite struct BusTests {
    let buses = try! Schedule(gtfs: Bundle.module.url(forResource: "Fixtures/bee-line", withExtension: nil)!, of: .beeLine)

    private func options(_ from: String, _ to: String, in schedule: Schedule? = nil) -> [Option] {
        (schedule ?? buses).options(for: Trip(from: from, to: to), leaving: at("2026-12-23 16:30")...at("2026-12-23 18:00"))
    }

    @Test func bothSidesOfTheStreetAreOneStop() {
        // The last shares only the name, miles away.
        #expect(buses.stations.map(\.id) == ["bee-line:2", "bee-line:4", "bee-line:39", "bee-line:40", "bee-line:50"])
        #expect(buses.station("bee-line:3")?.id == "bee-line:2")
    }

    @Test func aBusIsNotTheSubwayTrainOfItsNumber() throws {
        let leg = try #require(options("bee-line:39", "bee-line:2").first?.legs.first)
        #expect(leg.line == "6 bus" && leg.lineName == "6 bus" && leg.isBus)
        #expect(leg.name == "6 bus to White Plains" && leg.name(at: "5:00") == "6 bus at 5:00")
    }

    @Test func youCanChangeAtAStopAroundTheCorner() throws {
        let option = try #require(options("bee-line:39", "bee-line:50").first)
        #expect(option.legs.map(\.line) == ["6 bus", "40 bus"] && option.legs[1].walk == TimeInterval(Schedule.changeTime))
        #expect(option.legs[1].origin.name == "Court St at Martine Ave")
    }

    @Test(arguments: [("242ND ST SUBWAY STATION", "242nd St Subway Station"), ("MAIN ST @ ST JOHN'S PL", "Main St at St John's Pl"), ("Main St @ 1st Ave", "Main St at 1st Ave"),
                      ("TARRYTOWN RR STATION", "Tarrytown RR Station")])
    func stopsArentShouted(given: String, read: String) { #expect(Schedule.unshouted(given) == read) }

    @Test func aLateBus() throws {
        var feed = Feed(asOf: "2026-12-23 17:12")
        // Named for another day's timetable, as on the Sunday after Christmas. Its first call has been made, so the Feed has dropped it.
        feed.train("6_N_A1U_1700_Wkd_Sat", [("40", at("2026-12-23 17:14")), ("3", at("2026-12-23 17:43"))])
        let outlook = Outlook(try #require(options("bee-line:39", "bee-line:2").first), realtime: try feed.realtime(.beeLine, buses))
        #expect(outlook.isLive && outlook.arrival == at("2026-12-23 17:43") && outlook.hasLeft(at: at("2026-12-23 17:12")))
    }

    @Test func busesThatEndSoonerDontShortenTheSchedule() throws {
        let merged = try Schedule(packed: Schedule(merging: [schedule, buses]).packed())
        #expect(merged.days == schedule.days && merged.lastDay(of: .beeLine) == 20261223)
        #expect(!options("bee-line:39", "bee-line:2", in: merged).isEmpty)
        // One that's over altogether leaves the rest as they were.
        let after = schedule.trimmed(to: 20261224...20261224)!
        #expect(try Schedule(merging: [after, buses]).lastDay(of: .beeLine) == nil)
    }

    @Test func aStopIsNeverTheStationOfAnAddress() throws {
        let merged = try Schedule(merging: [schedule, buses]), stop = try #require(merged.station("bee-line:2"))
        #expect(merged.nearestStation(to: stop.coordinate)?.system == .metroNorth)
        #expect(merged.stations(around: stop.coordinate).contains { $0.station == stop.id })
    }

    @Test func searchPutsBusStopsAfterStations() throws {
        let merged = try Schedule(merging: [schedule, buses])
        #expect(merged.stations(named: "").allSatisfy { !$0.system.isBus })
        let isBus = merged.stations(named: "t").map(\.system.isBus)
        #expect(isBus.contains(true) && isBus.contains(false) && isBus == isBus.sorted { !$0 && $1 })
    }

    @Test func onlyStopsWithAnotherLineCount() {
        let around = buses.stations(around: buses.station("bee-line:2")!.coordinate).map(\.station)
        #expect(around == ["bee-line:2", "bee-line:4"])
    }
}
