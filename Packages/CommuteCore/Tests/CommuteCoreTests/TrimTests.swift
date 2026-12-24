@testable import CommuteCore
import Foundation
import Testing

@Suite struct TrimTests {
    let trimmed = schedule.trimmed(from: at("2026-12-24 12:00"), days: 7)!

    private func options(_ schedule: Schedule, _ from: String, _ to: String, _ start: String, _ end: String) -> [Option] {
        schedule.options(for: Trip(from: from, to: to), leaving: at(start)...at(end))
    }

    @Test func answersTheSameWithinItsDays() throws {
        for (from, to) in [("74", "1"), ("1", "74"), ("80", "1"), ("74", "116"), ("1", "116")] {
            let window = ("2026-12-24 00:00", "2026-12-25 23:00")
            let whole = options(schedule, from, to, window.0, window.1)
            #expect(!whole.isEmpty && options(trimmed, from, to, window.0, window.1) == whole)
        }
    }

    @Test func dropsTheRest() {
        #expect(trimmed.days == 20261223...20261225)
        #expect(options(trimmed, "74", "1", "2027-03-14 00:00", "2027-03-14 12:00").isEmpty)
        #expect(trimmed.trains.count < schedule.trains.count)
        #expect(schedule.trimmed(from: at("2028-01-01 12:00"), days: 7) == nil)
    }

    @Test func keepsItsAgeWhenPacked() throws {
        var dated = trimmed
        dated.asOf = at("2026-12-23 07:20")
        #expect(try Schedule(packed: dated.packed()).asOf == dated.asOf)
        #expect(schedule.asOf == nil)
    }

    @Test func theWatchTakesTheNewerUntilItRunsOut() {
        var bundled = schedule, sent = trimmed
        bundled.asOf = at("2026-12-20 12:00")
        sent.asOf = at("2026-12-23 12:00")
        let isSent = { (time: String) in bundled.replaced(by: sent, at: at(time)).days == sent.days }
        #expect(isSent("2026-12-23 12:00"))
        #expect(!isSent("2026-12-24 12:00"))  // it ends on the 25th
        bundled.asOf = at("2026-12-24 12:00")
        #expect(!isSent("2026-12-23 12:00"))
        #expect(bundled.replaced(by: nil, at: at("2026-12-23 12:00")).days == schedule.days)
    }

    @Test func isOldAfterAWeek() {
        var dated = schedule
        #expect(dated.daysOld(at: at("2026-12-30 12:00")) == nil)
        dated.asOf = at("2026-12-23 12:00")
        #expect(dated.daysOld(at: at("2026-12-30 11:59")) == nil)
        #expect(dated.daysOld(at: at("2026-12-30 12:00")) == 7)
        #expect(dated.daysOld(at: at("2027-01-01 13:00")) == 9)
    }
}
