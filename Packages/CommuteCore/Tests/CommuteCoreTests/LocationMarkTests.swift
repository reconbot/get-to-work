import CommuteCore
import Foundation
import Testing

@Suite struct LocationMarkTests {
    let start = at("2026-12-23 17:00")

    private func mark(after seconds: TimeInterval, isOnScreen: Bool) -> LocationMark {
        var mark = LocationMark()
        mark.started(at: start)
        mark.stopped(at: start + seconds, isOnScreen: isOnScreen)
        return mark
    }

    @Test func aLongEnoughRunStoppedOnScreenClearsIt() {
        #expect(!mark(after: 3, isOnScreen: true).mayLinger)
    }

    @Test func stoppingTooSoonOrOffScreenMayLeaveIt() {
        #expect(mark(after: 0.7, isOnScreen: true).mayLinger)
        #expect(mark(after: 3_600, isOnScreen: false).mayLinger)
    }

    @Test func itMayLingerUntilARunIsKnownToHaveEnded() throws {
        #expect(LocationMark().mayLinger)
        var mark = mark(after: 3, isOnScreen: true)
        mark.started(at: start + 60)
        // The app ended while it ran.
        #expect(try JSONDecoder().decode(LocationMark.self, from: JSONEncoder().encode(mark)).mayLinger)
    }

    @Test func waitsOnlyForTheRestOfTheShortestRun() {
        var mark = LocationMark()
        mark.started(at: start)
        #expect(mark.wait(at: start + 1) == 2)
        #expect(mark.wait(at: start + 60) == 0)
    }
}
