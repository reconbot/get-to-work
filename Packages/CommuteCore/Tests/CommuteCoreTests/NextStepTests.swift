@testable import CommuteCore
import Foundation
import Testing

@Suite struct NextStepTests {
    // 6:49 from White Plains, 7:25 at Grand Central.
    let toWork = options("74", "1", "2026-12-23 06:00", "2026-12-23 09:00")[0]

    private func place(_ id: Station.ID, minutes: Double) -> Place {
        let station = schedule.station(id)!
        var place = Place(address: "1 Main St", coordinate: station.coordinate, station: station)
        place.walk = Walk(duration: minutes * 60, path: [])
        return place
    }

    private func step(_ option: Option, _ time: String, places: Places = Places()) -> NextStep {
        let ride = Ride(option)
        return NextStep(ride, plan: Plan(ride, realtime: nil, places: places), at: at("2026-12-23 \(time)"))
    }

    @Test func goesDoorToDoor() {
        // An 8 minute walk and 3 to spare, then 12 minutes at the other end.
        let places = Places(home: place("74", minutes: 8), work: place("1", minutes: 12))
        let steps: [(String, NextStep.Kind, String)] = [
            ("06:30", .leave(Plan.End(place: places.home!, isSaved: true)), "06:41"), ("06:42", .board(leg: 0), "06:49"), ("06:50", .getOff(leg: 0, isNext: false), "07:25"),
            ("07:24", .getOff(leg: 0, isNext: true), "07:25"), ("07:30", .walk(Plan.End(place: places.work!, isSaved: true)), "07:37"), ("07:37", .arrived, "07:37"),
        ]
        for (time, kind, date) in steps {
            let step = step(toWork, time, places: places)
            #expect(step.kind == kind && step.date == at("2026-12-23 \(date)"), "at \(time)")
        }
    }

    @Test func withNoPlacesItIsStationToStation() {
        #expect(step(toWork, "06:30").kind == .board(leg: 0))
        #expect(step(toWork, "07:25").kind == .arrived)
    }

    @Test func aChangeIsGettingOffThenBoarding() throws {
        let option = try #require(options("74", "116", "2026-12-23 06:00", "2026-12-23 12:00").first { $0.legs.count == 2 })
        let first = option.legs[0], ride = Ride(option), plan = Plan(ride, realtime: nil, places: Places())
        let aboard = NextStep(ride, plan: plan, at: first.departure)
        #expect(aboard.date == first.arrival)
        guard case .getOff(leg: 0, _) = aboard.kind else { throw CancellationError() }
        let changing = NextStep(ride, plan: plan, at: first.arrival)
        #expect(changing.kind == .board(leg: 1) && changing.date == option.legs[1].departure)
    }
}
