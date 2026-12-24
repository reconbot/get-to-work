import CommuteCore
import Foundation
import Testing

@Suite struct DebugLogTests {
    private let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString)/debug.log")
    private let time = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func aNoteOutlivesTheAppThatWroteIt() {
        DebugLog(file: file).note("feed", "failed", at: time)
        DebugLog(file: file).note("app", "launched", at: time.addingTimeInterval(1.5))
        #expect(DebugLog(file: file).text == """
            2027-01-15T08:00:00.000Z feed: failed
            2027-01-15T08:00:01.500Z app: launched

            """)
    }

    @Test func aNoteStaysOnOneLine() {
        let log = DebugLog(file: file)
        log.note("maps", "two\nlines", at: time)
        #expect(log.text == "2027-01-15T08:00:00.000Z maps: two lines\n")
    }

    @Test func aFullLogDropsItsOldestLinesWhole() {
        let log = DebugLog(file: file, limit: 1_000)
        for number in 1...100 { log.note("n", "note \(number)", at: time) }
        #expect(log.text.utf8.count <= 1_000)
        #expect(log.text.hasPrefix("2027-01-15T08:00:00.000Z n: note "))
        #expect(log.text.hasSuffix("n: note 100\n"))
    }

    @Test func theTailStartsAtAWholeLine() {
        let log = DebugLog(file: file)
        log.note("a", "é first", at: time)
        log.note("b", "last", at: time)
        // One byte short of both lines.
        #expect(log.tail(log.text.utf8.count - 1) == "2027-01-15T08:00:00.000Z b: last\n")
        #expect(log.tail(10_000) == log.text)
    }

    @Test func clearingEmptiesIt() {
        let log = DebugLog(file: file)
        log.note("a", "b")
        log.clear()
        #expect(log.text.isEmpty)
        log.note("c", "d", at: time)
        #expect(log.text == "2027-01-15T08:00:00.000Z c: d\n")
    }

    @Test func notesFromManyThreadsAllArrive() async {
        let log = DebugLog(file: file)
        await withTaskGroup(of: Void.self) { group in
            for number in 0..<200 { group.addTask { log.note("n", "\(number)") } }
        }
        #expect(log.text.split(separator: "\n").count == 200)
    }
}
