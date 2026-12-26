@testable import CommuteCore
import Foundation
import Testing

@Suite struct NextStepWordsTests {
    // 6:49 from White Plains, 7:25 at Grand Central.
    let toWork = options("74", "1", "2026-12-23 06:00", "2026-12-23 09:00")[0]
    /// An 8 minute walk with 3 to spare, and 12 minutes at the other end.
    let places = Places(home: place("74", minutes: 8), work: place("1", minutes: 12))

    private static func place(_ id: Station.ID, minutes: Double) -> Place {
        let station = schedule.station(id)!
        var place = Place(address: "1 Main St", coordinate: station.coordinate, station: station)
        place.walk = Walk(duration: minutes * 60, path: [])
        return place
    }

    private func words(_ option: Option, _ now: Date, places: Places? = nil, realtime: Realtime? = nil, presence: Boarding.Presence? = nil) -> NextStepWords {
        var ride = Ride(option)
        if let realtime { ride.update(from: realtime) }
        return NextStepWords(ride, realtime: realtime, places: places ?? self.places, presence: presence, at: now)
    }

    private func live(_ option: Option, _ now: Date, leg: Int = 0, late: TimeInterval = 0, track: String? = nil, isCanceled: Bool = false) -> Realtime {
        let leg = option.legs[leg], call = Realtime.Call(arrivalDelay: late, departureDelay: late, track: track, isCanceled: isCanceled)
        return Realtime(asOf: now, calls: [Realtime.Key(train: leg.train, station: leg.origin.id, scheduled: leg.departure): call])
    }

    @Test func everyScreenSaysTheSameStep() {
        let steps: [(time: String, title: String, sentence: String, names: [String])] = [
            ("06:30", "Leave home in", "Leave home by \(at("2026-12-23 06:38").clock), in 8 min", ["Leave home", "Work"]),
            ("06:40", "Train leaves in", "Walk to White Plains. Leaves White Plains in 9 min", ["Train leaves", "Work"]),
            ("07:24", "Get off next", "Get off at the next stop, Grand Central", ["Get off next", "Work"]),
            ("07:30", "Walk to work", "12 min walk to work", ["Work"]),
            ("07:40", "Arrived at work", "Arrived", ["Work"]),
        ]
        for step in steps {
            let words = words(toWork, at("2026-12-23 \(step.time)"))
            #expect(words.title == step.title && words.sentence == step.sentence && words.times.map(\.name) == step.names, "at \(step.time)")
        }
    }

    @Test func countsTheStopsLeft() {
        let now = at("2026-12-23 06:50"), left = toWork.legs[0].calls.count - 1, next = toWork.legs[0].calls[1].station.name
        let words = words(toWork, now)
        #expect(words.title == "To Grand Central" && words.big == "35" && words.unit == "min")
        #expect(words.sentence == "\(left) stops left, next is \(next)")
        #expect(words.times[0].detail == "in 35 min, \(left) stations" && words.times[1].detail == "12 min walk")
    }

    @Test func withNoWalkItOnlySaysWhenTheTrainLeaves() {
        #expect(words(toWork, at("2026-12-23 06:40"), places: Places()).sentence == "Leaves White Plains in 9 min")
    }

    @Test func aCanceledTrainMeansPickingAnother() {
        for time in ["06:30", "06:40"] {
            let now = at("2026-12-23 \(time)")
            let words = words(toWork, now, realtime: live(toWork, now, isCanceled: true))
            #expect(words.needsAnotherTrain && words.title == "Pick another train" && words.times.isEmpty)
            #expect(words.sentence == "The \(toWork.departure.time) to \(toWork.legs[0].headsign)" && words.detail == words.sentence)
        }
        // On board by then, whatever the Feed says.
        let now = at("2026-12-23 07:00")
        #expect(!words(toWork, now, realtime: live(toWork, now, isCanceled: true)).needsAnotherTrain)
    }

    @Test func aCanceledSecondTrainNamesThatOne() throws {
        let option = try #require(options("74", "116", "2026-12-23 06:00", "2026-12-23 12:00").first { $0.legs.count == 2 })
        let now = option.legs[0].arrival, second = option.legs[1]
        let changing = words(option, now, places: Places(), realtime: live(option, now, leg: 1, isCanceled: true))
        #expect(changing.needsAnotherTrain && changing.sentence == "The \(second.departure.time) to \(second.headsign)")
    }

    @Test func aCanceledTrainIsTrouble() {
        let now = at("2026-12-23 06:30")
        let words = words(toWork, now, realtime: live(toWork, now, isCanceled: true))
        #expect(words.isTrainInTrouble && words.warning == "This train is canceled" && words.delay == "This train is canceled")
    }

    @Test func aLateTrainIsOnlyLate() {
        let now = at("2026-12-23 06:30")
        let words = words(toWork, now, realtime: live(toWork, now, late: 240, track: "2"))
        #expect(!words.isTrainInTrouble && words.warning == nil && words.delay == "About 4 min late, as of \(now.clock)")
    }

    @Test func aTrainYouAreNotOnIsAWarningButNotTrouble() {
        let words = words(toWork, at("2026-12-23 07:24"), presence: .elsewhere)
        #expect(!words.isTrainInTrouble && words.warning == "You're not on this train")
        #expect(words.title == "Gets to Grand Central in" && words.sentence == "You're not on this train. Its next stop is Grand Central")
        // Nor is the walk at the end yours.
        #expect(words.times.map(\.name) == ["Grand Central"])
        #expect(self.words(toWork, at("2026-12-23 07:30"), presence: .elsewhere).sentence == "Arrived")
    }

    @Test func aChangeNamesTheNextTrain() throws {
        let option = try #require(options("74", "116", "2026-12-23 06:00", "2026-12-23 12:00").first { $0.legs.count == 2 })
        let next = option.legs[1], now = option.legs[0].arrival
        let changing = words(option, now, places: Places())
        #expect(changing.sentence == "Change at \(next.origin.name) to the \(next.departure.clock) to \(next.headsign)")
        #expect(changing.times.map(\.name) == ["Next train leaves", "Stamford"])
        let late = words(option, option.departure.addingTimeInterval(-60), places: Places(), realtime: live(option, option.departure, late: 3_600))
        #expect(late.isTrainInTrouble && late.warning == "You may miss your change")
    }

    @Test func aTrackIsPlannedUntilItIsPosted() {
        let now = at("2026-12-23 06:45")
        let posted = words(toWork, now, places: Places(), realtime: live(toWork, now, track: "2"))
        #expect(posted.sentence == "Leaves White Plains in 4 min, track 2" && posted.detail.hasSuffix("from White Plains, track 2"))
        #expect(!words(toWork, now, places: Places()).sentence.contains("track"))
    }
}
