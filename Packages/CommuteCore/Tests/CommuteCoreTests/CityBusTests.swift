@testable import CommuteCore
import Foundation
import Testing

@Suite struct CityBusTests {
    let buses = try! Schedule(gtfs: ["city-bus", "city-bus-company"].map { Bundle.module.url(forResource: "Fixtures/\($0)", withExtension: nil)! }, of: .cityBus)

    private func options(_ from: String, _ to: String, in schedule: Schedule? = nil) -> [Option] {
        (schedule ?? buses).options(for: Trip(from: from, to: to), leaving: at("2026-12-23 17:00")...at("2026-12-23 18:00"))
    }

    @Test func thePartsShareTheirStopsAndLines() throws {
        // 1003 is the other side of 1002's street.
        #expect(buses.stations.map(\.id) == ["1001", "1002", "1004", "1005", "2001"].map { "city-bus:\($0)" })
        #expect(buses.linesByStation()["city-bus:1001"] == ["M42 bus", "QM21 bus"])
        #expect(buses.lastDay(of: .cityBus) == 20261231)
        let leg = try #require(options("city-bus:1001", "city-bus:2001").first?.legs.first)
        #expect(leg.name == "QM21 bus to Jamaica via Lexington Av" && leg.isBus)
    }

    @Test func readsPaddedCoordinates() throws {
        #expect(buses.station("city-bus:1001")?.coordinate == Coordinate(latitude: 40.7529, longitude: -73.9787))
    }

    @Test(arguments: [("SELECT BUS SOUTH FERRY via 2 AV", "South Ferry via 2 Av"), ("CO-OP CITY BAY PLAZA", "Co-Op City Bay Plaza"), ("JFK AIRPORT via FARMERS BL", "JFK Airport via Farmers Bl")])
    func signsArentShouted(given: String, read: String) { #expect(Schedule.cityHeadsign(given) == read) }

    @Test func busesOfOneLineAreToldApartByWhenTheySetOut() throws {
        let found = options("city-bus:1001", "city-bus:1002")
        #expect(found.map { $0.legs[0].train } == ["M42 bus 61800", "M42 bus 62100"] && Set(found.map(\.id)).count == 2)
    }

    @Test func aBusAfterATrainSaysItsTimesAreScheduled() throws {
        let merged = try Schedule(merging: [schedule, buses]), option = try #require(options("city-bus:1001", "city-bus:1005", in: merged).first)
        #expect(option.legs.map(\.line) == ["M42 bus", "M15-SBS bus"] && !option.hasRealtime)
        #expect(Outlook(option, realtime: nil).trainWords(leg: 1) == "5:25 from 2 Av/E 42 St, scheduled")
        #expect(option.legs.map(\.kind) == ["M42 bus", "M15-SBS bus"])
        let waiting = NextStepWords(Ride(option), realtime: nil, places: Places(), presence: nil, at: option.departure.addingTimeInterval(-300))
        #expect(waiting.title == "M42 bus leaves in" && waiting.times[0].name == "M42 bus leaves")
        #expect(LiveFeed.covering([option]) == [.metroNorth])
    }

    @Test func youCanWalkFromTheTrainToTheBusOutside() throws {
        let merged = try Schedule(merging: [schedule, buses]), found = options("1", "city-bus:1005", in: merged)
        let option = try #require(found.first)
        #expect(option.legs.map(\.line) == ["M42 bus", "M15-SBS bus"] && option.legs[0].origin.id == "city-bus:1001")
        // Five minutes at least between Systems, counted from when you set out.
        #expect(options("1", "city-bus:1002", in: merged).map(\.departure) == [at("2026-12-23 17:10"), at("2026-12-23 17:15")])
        let late = merged.options(for: Trip(from: "1", to: "city-bus:1002"), leaving: at("2026-12-23 17:07")...at("2026-12-23 18:00"))
        #expect(late.map(\.departure) == [at("2026-12-23 17:15")])
    }

    @Test func nobodyWalksAcrossARiver() {
        let island = Coordinate(latitude: 40.7591, longitude: -73.9533), york = Coordinate(latitude: 40.7615, longitude: -73.9576)
        let marbleHill = Coordinate(latitude: 40.8746, longitude: -73.9098), itsRailroad = Coordinate(latitude: 40.8743, longitude: -73.9109)
        #expect(Water.isBetween(island, york) && Water.isBetween(york, island) && !Water.isBetween(marbleHill, itsRailroad))
        func station(_ id: String, _ place: Coordinate) -> Station { Station(id: id, name: id, coordinate: place) }
        #expect(Schedule.walk(between: station("subway:B06", island), and: station("city-bus:402330", york)) == nil)
        #expect(Schedule.walk(between: station("subway:106", marbleHill), and: station("11", itsRailroad)) != nil)
    }

    @Test func packingKeepsEveryCall() throws {
        for whole in [try Schedule(merging: [schedule, buses]), schedule, buses] {
            let read = try Schedule(packed: whole.packed())
            #expect(read.patterns.firstCall == whole.patterns.firstCall && read.patterns.station == whole.patterns.station)
            #expect(read.patterns.arrival == whole.patterns.arrival && read.patterns.departure == whole.patterns.departure)
            #expect(read.patterns.track == whole.patterns.track && read.patterns.flags == whole.patterns.flags)
        }
    }

    @Test func earlierVersionsStillGetEveryCallInFull() throws {
        let packed = try PropertyListDecoder().decode(Schedule.FirstPacked.self, from: schedule.packedForFirstVersions())
        #expect(packed.callColumns.map(\.count) == [Int](repeating: schedule.patterns.station.count * 2, count: 5))
        #expect(packed.firstCall.count == schedule.patterns.firstCall.count * 4 && packed.stations == schedule.stations)
    }

    @Test func timesCutShortAreNoSchedule() throws {
        var packed = try PropertyListDecoder().decode(Schedule.Packed.self, from: buses.packed())
        packed.times.removeLast()
        let data = try PropertyListEncoder().encode(packed)
        #expect(throws: Schedule.PackError.self) { try Schedule(packed: data) }
    }

    @Test func theWidgetsOwnGoesWithoutThem() throws {
        let small = try #require(Schedule(merging: [schedule, buses]).withoutCityBuses())
        #expect(small.stations == schedule.stations && small.lastDay(of: .cityBus) == nil && small.days == schedule.days)
    }

    @Test func theWidgetKeepsOnlyTheLinesAtYourStops() throws {
        let merged = try Schedule(merging: [schedule, buses]), trip = Trip(from: "city-bus:1001", to: "city-bus:1002")
        let small = try #require(merged.trimmed(for: [trip], from: at("2026-12-23 12:00"), days: 2))
        #expect(small.stations.filter { $0.system == .cityBus }.map(\.id) == ["city-bus:1001", "city-bus:1002", "city-bus:2001"])
        #expect(options(trip.origin, trip.destination, in: small).map(\.id) == options(trip.origin, trip.destination).map(\.id))
    }
}
