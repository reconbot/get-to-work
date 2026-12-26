@testable import CommuteCore
import Foundation
import Testing

@Suite struct WayTests {
    private let now = at("2026-12-23 12:00")
    private let whitePlains = schedule.station("74")!, grandCentral = schedule.station("1")!

    private func place(_ coordinate: Coordinate, _ station: Station.ID = "1") -> Place {
        Place(address: "", coordinate: coordinate, station: schedule.station(station)!)
    }

    private func ways(_ home: Coordinate, _ work: Coordinate, at now: Date? = nil) -> [Way] {
        schedule.ways(from: place(home), to: place(work), at: now ?? self.now)
    }

    @Test func theBestWayComesFirst() throws {
        let ways = ways(whitePlains.coordinate, grandCentral.coordinate)
        let best = try #require(ways.first)
        #expect(best.trip == usualTrip)
        #expect(best.line == "Harlem" && best.change == nil)
        #expect(best.count == 2 && (1_800...3_600).contains(best.ride))
        #expect(best.minutes == best.rideMinutes)
        #expect(Set(ways.map(\.id)).count == ways.count)
    }

    @Test func offersAnotherStationInReach() throws {
        // Between White Plains and North White Plains.
        let other = schedule.station("76")!
        let between = Coordinate(latitude: (whitePlains.coordinate.latitude + other.coordinate.latitude) / 2,
                                 longitude: (whitePlains.coordinate.longitude + other.coordinate.longitude) / 2)
        #expect(Set(ways(between, grandCentral.coordinate).map(\.home.id)).isSuperset(of: ["74", "76"]))
    }

    @Test func describesTheChange() throws {
        // Mount Kisco's Train ends at North White Plains.
        let way = try #require(ways(schedule.station("80")!.coordinate, grandCentral.coordinate).first)
        #expect(way.line == "Harlem" && way.change?.id == "76")
    }

    @Test func leavesOutAWayFarSlowerThanTheBest() {
        // North White Plains is a 31 min Walk from White Plains, and its Trains take longer.
        #expect(ways(whitePlains.coordinate, grandCentral.coordinate).map(\.home.id) == ["74"])
    }

    @Test func theSubwayCanTakeYouNearerToWork() throws {
        let merged = try Schedule(merging: [schedule, SystemTests().subway])
        let downtown = try #require(merged.station("subway:418"))
        let ways = merged.ways(from: place(whitePlains.coordinate, "74"), to: place(downtown.coordinate), at: now)
        #expect(ways.first?.work.id == "subway:418" && ways.first?.change?.id == "subway:631")
    }

    @Test func farFromAnyStationItStillFindsOne() {
        // The World Trade Center, over 5 km from Grand Central.
        let downtown = Coordinate(latitude: 40.7130, longitude: -74.0132)
        #expect(ways(whitePlains.coordinate, downtown).first?.work.id == "1")
    }

    @Test func aHolidayAheadDoesNotCount() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.copyItem(at: #require(Bundle.module.url(forResource: "Fixtures/gtfs", withExtension: nil)), to: folder)
        let days = folder.appending(path: "calendar_dates.txt")
        try (String(contentsOf: days, encoding: .utf8) + "WK,20261228,1\n").write(to: days, atomically: true, encoding: .utf8)
        // Asked on Christmas Eve, the next weekday is Christmas, with one Train.
        let ways = try Schedule(gtfs: folder).ways(from: place(whitePlains.coordinate), to: place(grandCentral.coordinate), at: at("2026-12-24 12:00"))
        #expect(ways.first?.count == 2)
    }

    @Test func usesAWalkAlreadyMeasured() throws {
        var home = place(whitePlains.coordinate, "74")
        home.walk = Walk(duration: 600, path: [])
        let way = try #require(schedule.ways(from: home, to: place(grandCentral.coordinate), at: now).first)
        #expect(way.homeWalk == home.walk && way.minutes == 10 + way.rideMinutes)
    }

    @Test func pastTheScheduleThereAreNone() {
        #expect(ways(whitePlains.coordinate, grandCentral.coordinate, at: at("2027-06-01 12:00")).isEmpty)
    }

    @Test func takingAWayKeepsAWalkAlreadyMeasured() throws {
        var home = Place(address: "Home", coordinate: whitePlains.coordinate, station: schedule.station("76")!)
        home.walk = Walk(duration: 600, path: [])
        var work = Place(address: "Work", coordinate: grandCentral.coordinate, station: grandCentral)
        work.walk = Walk(duration: 300, path: [])
        var places = Places(home: home, work: work)
        places.take(try #require(ways(whitePlains.coordinate, grandCentral.coordinate).first { $0.trip == usualTrip }))
        #expect(places.usualTrip == usualTrip)
        #expect(places.home?.walk.isMeasured == false && places.home?.address == "Home")
        #expect(places.work?.walk == work.walk)
    }
}
