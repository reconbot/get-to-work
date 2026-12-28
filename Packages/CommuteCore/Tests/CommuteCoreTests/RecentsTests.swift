@testable import CommuteCore
import Foundation
import Testing

@Suite struct RecentsTests {
    private func library() throws -> Place {
        try #require(schedule.place(name: "Library", address: "2 Main St", at: schedule.station("74")!.coordinate))
    }

    @Test func theNewestComesFirstAndOnce() {
        var recents = Recents()
        for item in [Recents.Item.station("1"), .place("I1"), .station("74"), .station("1")] { recents.add(item) }
        #expect(recents.items == [.station("1"), .station("74"), .place("I1")])
    }

    @Test func theOldestDropsOff() {
        var recents = Recents()
        for id in 1...7 { recents.add(.station("\(id)")) }
        #expect(recents.items == ["7", "6", "5", "4", "3"].map(Recents.Item.station))
    }

    @Test func anAddressWithNoIDIsNeverSaved() throws {
        let recents = Recents([.station("1"), .passing(try library()), .place("I1")])
        let saved = try JSONEncoder().encode(recents)
        #expect(try SavedJSON.read(Recents.self, from: saved).items == [.station("1"), .place("I1")])
        #expect(!String(decoding: saved, as: UTF8.self).contains("Main St"))
    }

    @Test func oneThatCantBeReadLeavesTheOthers() throws {
        let saved = Data(#"[{"station":{"_0":"1"}},{"bus":{}},7,{"place":{"_0":"I1"}}]"#.utf8)
        #expect(try SavedJSON.read(Recents.self, from: saved).items == [.station("1"), .place("I1")])
    }
}
