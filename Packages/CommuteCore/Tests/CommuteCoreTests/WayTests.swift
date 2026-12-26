@testable import CommuteCore
import Foundation
import Testing

/// A weekday between two Stations near home, East and West, and Grand Central, for what a missed Train costs.
/// West's Trains are farther apart.
private func line(_ extra: [(route: String, stops: [(String, String)])] = []) throws -> Schedule {
    let folder = URL.temporaryDirectory.appending(path: "ways-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    func write(_ name: String, _ lines: [String]) throws { try Data(lines.joined(separator: "\n").utf8).write(to: folder.appending(path: name + ".txt")) }
    try write("stops", ["stop_id,stop_name,stop_lat,stop_lon", "1,Grand Central,40.752998,-73.977056", "4,Harlem-125 St,40.805157,-73.939149",
                        "10,East,41.032589,-73.775208", "11,West,41.032589,-73.785208"])
    try write("routes", ["route_id,route_long_name", "2,Harlem", "3,New Haven"])
    try write("calendar_dates", ["service_id,date,exception_type", "WK,20261223,1", "WK,20261224,1"])
    try write("transfers", ["from_trip_id,to_trip_id,transfer_type"])
    let east = [("09:00", "09:40"), ("09:20", "10:00"), ("09:50", "10:30"), ("10:20", "11:00")].map { [("10", $0.0), ("1", $0.1)] }
        + [("19:00", "19:40"), ("19:15", "19:55"), ("20:15", "20:55")].map { [("1", $0.0), ("10", $0.1)] }
    let west = [("09:00", "09:40"), ("10:40", "11:20")].map { [("11", $0.0), ("1", $0.1)] }
        + [("19:00", "19:40"), ("20:10", "20:50")].map { [("1", $0.0), ("11", $0.1)] }
    var trips = ["trip_id,service_id,trip_short_name,trip_headsign,route_id,peak_offpeak"]
    var calls = ["trip_id,stop_sequence,stop_id,arrival_time,departure_time,track,pickup_type,drop_off_type,note_id"]
    for (number, train) in ((east + west).map { (route: "2", stops: $0) } + extra).enumerated() {
        trips.append("t\(number),WK,\(number),Somewhere,\(train.route),0")
        for (index, stop) in train.stops.enumerated() { calls.append("t\(number),\(index),\(stop.0),\(stop.1):00,\(stop.1):00,1,0,0,") }
    }
    try write("trips", trips)
    try write("stop_times", calls)
    return try Schedule(gtfs: folder)
}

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

    // MARK: What a missed Train costs

    private func ways(on schedule: Schedule) -> [Way] {
        let home = Place(address: "", coordinate: schedule.station("10")!.coordinate, station: schedule.station("10")!)
        let work = Place(address: "", coordinate: schedule.station("1")!.coordinate, station: schedule.station("1")!)
        return schedule.ways(from: home, to: work, at: at("2026-12-22 12:00"))
    }

    @Test func missingATrainCostsTheWaitForTheNextBothWays() throws {
        let way = try #require(ways(on: line()).first { $0.home.id == "10" })
        // To work 20, 30 and 30 min. The 9:50's next is the 10:20, past the rush. Going home 15 and 60.
        #expect(way.setback?.usualMinutes == 30 && way.setback?.worstMinutes == 60)
        #expect(way.setback?.words == "Miss a train: usually 30 min late, 60 min at worst")
    }

    @Test func missingTheChangeCountsWhenItCostsMore() throws {
        // Miss the 9:25 and a direct Train gets in 5 min later. Miss its change at Harlem and it's an hour.
        let schedule = try line([("3", [("10", "09:25"), ("4", "09:40")]), ("2", [("4", "09:45"), ("1", "09:55")]),
                                 ("2", [("10", "09:26"), ("1", "10:00")]), ("2", [("4", "11:15"), ("1", "11:25")])])
        let way = try #require(ways(on: schedule).first { $0.home.id == "10" })
        #expect(way.setback?.worstMinutes == 90)
    }

    @Test func missingTheLastTrainCostsUntilTheNextDay() throws {
        // Harlem's only Train is at 9 AM, and it runs again the next day.
        let schedule = try line([("2", [("4", "09:00"), ("1", "09:10")])])
        let harlem = Place(address: "", coordinate: schedule.station("4")!.coordinate, station: schedule.station("4")!)
        let work = Place(address: "", coordinate: schedule.station("1")!.coordinate, station: schedule.station("1")!)
        let way = try #require(schedule.ways(from: harlem, to: work, at: at("2026-12-22 12:00")).first { $0.home.id == "4" })
        #expect(way.setback?.worstMinutes == 1_440)
        #expect(way.setback?.words == "Miss a train: 24 hours late")
    }

    @Test func onlyAWayClearlyWorseThanTheRestIsTheRiskiest() throws {
        let ways = try ways(on: line())
        #expect(ways.first { $0.home.id == "11" }?.setback?.worstMinutes == 100)
        #expect(ways.riskiest?.home.id == "11")
        #expect(Array(ways.prefix(1)).riskiest == nil)
        // With a 9:45 and a 7:25 PM for West too, its worst is the 55 min from 9:45 to 10:40, near East's 60.
        let closer = try self.ways(on: line([("2", [("11", "09:45"), ("1", "10:25")]), ("2", [("1", "19:25"), ("11", "20:05")])]))
        #expect(closer.first { $0.home.id == "11" }?.setback?.worstMinutes == 55)
        #expect(closer.riskiest == nil)
    }
}
