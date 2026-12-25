@testable import CommuteCore
import Foundation
import Testing

@Suite struct RideStopsTests {
    // 5:09 from Grand Central, 5:48 at White Plains.
    let home = options("1", "74", "2026-12-23 17:00", "2026-12-23 18:00")[0]
    /// Six Stations a minute apart, which none of the fixture's Trains call at.
    let local: Option = {
        let start = at("2026-12-23 17:00")
        let calls = (0..<6).map { index in
            let time = start.addingTimeInterval(Double(index) * 60)
            return Option.Call(station: Station(id: "\(index)", name: "\(index)", coordinate: Coordinate(latitude: 41, longitude: -73.8)), arrival: time, departure: time)
        }
        return Option(legs: [.init(train: "1", headsign: "5", line: "Harlem", isPeak: false, track: nil, mayLeaveEarly: false, calls: calls)])
    }()

    @Test func theTrainIsAfterTheLastStopPassed() throws {
        let ride = Ride(home)
        #expect(ride.stops(at: at("2026-12-23 17:08")).allSatisfy { !$0.isPassed })
        #expect(ride.stops(at: at("2026-12-23 17:09")).filter(\.isPassed).map(\.station.id) == ["1"])
        #expect(ride.stops(at: at("2026-12-23 17:48")).allSatisfy { $0.isPassed })

        let now = at("2026-12-23 17:32"), ahead = ride.stops(at: now).filter { !$0.isPassed }
        guard case .riding(_, let next, let stopsLeft) = ride.progress(at: now) else { throw CancellationError() }
        #expect(ahead.first?.station == next && ahead.count == stopsLeft)
    }

    @Test func timesCountHowLateItIs() throws {
        var ride = Ride(home)
        ride.observe(home.legs[0].calls[1].station.coordinate, at: home.legs[0].calls[1].departure.addingTimeInterval(240))
        #expect(ride.stops(at: home.departure).last?.time == home.arrival.addingTimeInterval(240))
    }

    @Test func aChangeIsTwoStops() throws {
        let option = try #require(options("74", "116", "2026-12-23 06:00", "2026-12-23 12:00").first { $0.legs.count == 2 })
        let stops = Ride(option).stops(at: option.departure)
        let ends = stops.filter { $0.kind != .pass }
        #expect(ends.map(\.kind) == [.board, .alight, .board, .alight])
        #expect(ends[1].station == ends[2].station && ends[1].time <= ends[2].time)
        #expect(Set(stops.map(\.id)).count == stops.count)
    }

    @Test func aLongRunOfStopsIsShortened() throws {
        let ride = Ride(local), now = local.departure
        let ahead = ride.stops(at: now).filter { !$0.isPassed }
        try #require(ahead.count > 3)
        #expect(ride.stepsAhead(at: now) == [.stop(ahead[0]), .more(Array(ahead[1..<(ahead.count - 1)])), .stop(ahead[ahead.count - 1])])
    }

    @Test func beforeItLeavesTheWholeRunIsShortened() {
        let stops = Ride(local).stops(at: .distantPast)
        #expect(Ride(local).stepsAhead(at: .distantPast) == [.stop(stops[0]), .more(Array(stops[1..<5])), .stop(stops[5])])
    }

    @Test func aFewStopsAreAllNamed() throws {
        let ride = Ride(local), calls = local.legs[0].calls
        let now = calls[calls.count - 4].arrival
        #expect(ride.stepsAhead(at: now) == ride.stops(at: now).suffix(3).map(RideStep.stop))
        #expect(ride.stepsAhead(at: local.arrival).isEmpty)
    }

    @Test func aChangeStaysWhenStopsAreShortened() throws {
        let option = try #require(options("74", "116", "2026-12-23 06:00", "2026-12-23 12:00").first { $0.legs.count == 2 })
        let steps = Ride(option).stepsAhead(at: option.departure)
        let ends = steps.compactMap { step in if case .stop(let stop) = step, stop.kind != .pass { stop.kind } else { nil } }
        #expect(ends == [.alight, .board, .alight])
        #expect(Set(steps.map(\.id)).count == steps.count)
    }
}
