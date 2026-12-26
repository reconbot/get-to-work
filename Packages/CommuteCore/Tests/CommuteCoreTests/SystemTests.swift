@testable import CommuteCore
import Foundation
import Testing

private func read(_ folder: String, _ system: System) throws -> Schedule {
    try Schedule(gtfs: Bundle.module.url(forResource: "Fixtures/\(folder)", withExtension: nil)!, of: system)
}

private func options(_ schedule: Schedule, _ from: String, _ to: String, _ start: String, _ end: String) -> [Option] {
    schedule.options(for: Trip(from: from, to: to), leaving: at(start)...at(end))
}

@Suite struct SystemTests {
    let lirr = try! read("lirr", .lirr), subway = try! read("subway", .subway)

    @Test func theLIRRHasNoTracksAndHoldsConnections() throws {
        let option = try #require(options(lirr, "lirr:1", "lirr:237", "2026-12-23 06:00", "2026-12-23 09:00").first)
        #expect(option.legs.map(\.train) == ["507", "1507"])
        #expect(option.legs[0].destination.name == "Jamaica" && option.legs[0].track == nil && option.legs[0].isPeak)
        #expect(option.arrival == at("2026-12-23 07:52"))
    }

    @Test func aSubwayPlatformIsItsStation() throws {
        #expect(subway.stations.map(\.id) == ["subway:418", "subway:631"])
        let found = options(subway, "subway:418", "subway:631", "2026-12-23 16:00", "2026-12-23 18:00")
        #expect(found.map(\.legs[0].line) == ["4", "5"])
        #expect(found.map(\.departure) == [at("2026-12-23 17:00"), at("2026-12-23 17:03").addingTimeInterval(30)])
        #expect(found.map(\.duration) == [690, 690])
    }

    @Test func aSubwayTrainGoesByItsLiveID() {
        let found = options(subway, "subway:418", "subway:631", "2026-12-23 16:00", "2026-12-23 18:00")
        #expect(found.map(\.legs[0].train) == ["102000_4..N06R", "102350_5..N01R"])
    }

    @Test func theSubwayRunsByWeekdayExceptOnHolidays() {
        let count = { (day: String) in options(subway, "subway:418", "subway:631", "\(day) 16:00", "\(day) 18:00").count }
        #expect(count("2026-12-24") == 2)
        #expect(count("2026-12-25") == 1)  // Christmas, a Friday, runs as a Sunday
        #expect(count("2026-12-26") == 0)
        #expect(count("2026-12-27") == 1)
        #expect(subway.days == 20261221...20270103)
    }

    @Test func trainsTimedAlikeShareAPattern() {
        // Four Trains, all 11 and a half minutes from Fulton St to Grand Central.
        #expect(subway.trains.count == 4 && subway.patterns.count == 1)
    }

    @Test func mergedAnswersAsEachDoesAlone() throws {
        let merged = try Schedule(packed: Schedule(merging: [schedule, lirr, subway]).packed())
        #expect(merged.stations.count == schedule.stations.count + 5)
        #expect(merged.station("1")?.name == "Grand Central" && merged.station("lirr:1")?.name == "Albertson")
        for (alone, from, to) in [(schedule, "80", "1"), (schedule, "74", "116"), (lirr, "lirr:1", "lirr:237"), (subway, "subway:418", "subway:631")] {
            let expected = options(alone, from, to, "2026-12-23 00:00", "2026-12-23 23:00")
            #expect(!expected.isEmpty && options(merged, from, to, "2026-12-23 00:00", "2026-12-23 23:00") == expected)
            #expect(expected.allSatisfy { $0.legs.allSatisfy { merged.path(of: $0) == alone.path(of: $0) } })
        }
    }

    @Test func mergedCoversOnlyTheDaysAllDo() throws {
        #expect(try Schedule(merging: [schedule, lirr, subway]).days == 20261223...20261224)
        #expect(throws: (any Error).self) { try Schedule(merging: [lirr, schedule.trimmed(to: 20270101...20270314)!]) }
    }

    @Test func aFeedThatLosesAColumnIsRefused() {
        #expect(throws: Schedule.GTFSError.self) { try read("lirr", .metroNorth) }
    }
}
