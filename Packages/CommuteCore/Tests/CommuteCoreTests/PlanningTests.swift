@testable import CommuteCore
import Foundation
import Testing

@Suite struct PlanningTests {
    private func outlooks(from start: String) -> [Outlook] {
        schedule.options(for: usualTrip, leaving: Schedule.listing(from: at(start))).map { Outlook($0, realtime: nil) }
    }

    @Test func theListRunsToTheEndOfTomorrow() {
        let window = Schedule.listing(from: at("2026-12-23 20:35"))
        #expect(window.lowerBound == at("2026-12-23 20:35"))
        #expect(window.contains(at("2026-12-24 23:59")) && !window.contains(at("2026-12-25 00:00")))
    }

    @Test func aClockChangeDoesNotCutTheListShort() {
        let window = Schedule.listing(from: at("2027-03-13 20:00"))
        #expect(window.contains(at("2027-03-14 23:59")) && !window.contains(at("2027-03-15 00:00")))
    }

    @Test func trainsAreGroupedByTheDayTheyLeave() {
        let days = outlooks(from: "2026-12-23 06:00").byDay
        #expect(days.map(\.start) == [at("2026-12-23 00:00"), at("2026-12-24 00:00")])
        // The 1:14 AM runs in the 23rd's service, but you'd catch it on the 24th.
        #expect(days.last?.outlooks.first?.departure == at("2026-12-24 01:14"))
        #expect([Outlook]().byDay.isEmpty)
    }

    private let places: Places = {
        var places = Places()
        places.standIn = "74"
        return places
    }()

    @Test func suggestsTheNextMorningToWorkAndTheNextAfternoonHome() {
        let evening = at("2026-12-23 20:35")
        #expect(places.suggestedStart(for: usualTrip, after: evening) == at("2026-12-24 07:00"))
        #expect(places.suggestedStart(for: usualTrip.reversed, after: evening) == at("2026-12-24 16:00"))
        #expect(places.suggestedStart(for: usualTrip.reversed, after: at("2026-12-23 09:00")) == at("2026-12-23 16:00"))
    }

    @Test func tomorrowIsTheMorningToWork() {
        for time in ["2026-12-23 00:30", "2026-12-23 06:00", "2026-12-23 17:27"] {
            let plan = places.tomorrow(for: usualTrip.reversed, after: at(time))
            #expect(plan.trip == usualTrip && plan.start == at("2026-12-24 07:00"))
        }
        let other = Trip(from: "1", to: "116")
        #expect(places.tomorrow(for: other, after: at("2026-12-23 17:27")).trip == other)
    }

    @Test func withNoHomeItIsStillTheNextMorning() {
        let plan = Places().tomorrow(for: nil, after: at("2026-12-23 17:27"))
        #expect(plan.trip == nil && plan.start == at("2026-12-24 07:00"))
        #expect(Places().suggestedStart(for: nil, after: at("2026-12-23 17:27")) == at("2026-12-24 07:00"))
    }

    @Test func planningStopsWhereTheScheduleDoes() {
        #expect(schedule.end == at("2027-03-14 23:59"))
    }
}
