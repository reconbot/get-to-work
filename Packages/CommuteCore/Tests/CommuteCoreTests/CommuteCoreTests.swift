import CommuteCore
import Foundation
import Testing

@Suite struct FeedsTests {
    @Test func theMTAsAddressKeepsItsEncodedSlash() {
        #expect(Feeds.mta.realtime.url?.absoluteString == "https://api-endpoint.mta.info/Dataservice/mtagtfsfeeds/mnr%2Fgtfs-mnr")
        #expect(Feeds.mta.realtime.value(forHTTPHeaderField: "x-client-key") == nil)
    }

    @Test func theMirrorServesBothFeedsBehindTheClientKey() throws {
        let feeds = try #require(Feeds.mirror(host: "d1.cloudfront.net", clientKey: "k"))
        #expect(feeds.realtime.url?.absoluteString == "https://d1.cloudfront.net/realtime/mnr.pb")
        #expect(feeds.schedule(unless: nil).url?.absoluteString == "https://d1.cloudfront.net/static/gtfsmnr.zip")
        #expect(feeds.realtime.value(forHTTPHeaderField: "x-client-key") == "k")
        #expect(feeds.source == "Mirror" && Feeds.mta.source == "MTA")
        #expect(Feeds.mirror(host: "", clientKey: "k") == nil)
        #expect(Feeds.mirror(host: "d1.cloudfront.net", clientKey: "") == nil)
    }

    @Test func anUnchangedScheduleIsNotDownloadedAgain() {
        #expect(Feeds.mta.schedule(unless: "\"abc\"").value(forHTTPHeaderField: "If-None-Match") == "\"abc\"")
        #expect(Feeds.mta.schedule(unless: nil).value(forHTTPHeaderField: "If-None-Match") == nil)
    }
}

@Suite struct FreshnessTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test(arguments: [
        (0, "Live"), (60, "Live"), (61, "Live 1 min ago"), (185, "Live 3 min ago"), (7_300, "Live 2 hr ago"),
        (-20, "Live"),  // the phone's clock runs behind the feed's
    ] as [(TimeInterval, String)])
    func labelsTheAgeOfTheData(age: TimeInterval, label: String) {
        #expect(Freshness(asOf: now.addingTimeInterval(-age), now: now).label == label)
    }

    @Test func withoutRealtimeDataItIsTheSchedule() {
        #expect(Freshness(asOf: nil, now: now).label == "Scheduled only")
    }

    @Test func liveGoesWithoutSaying() {
        #expect(Freshness.live.notice == nil)
        #expect(Freshness.aged(minutes: 3).notice == "Live 3 min ago" && Freshness.scheduledOnly.notice == "Scheduled only")
    }
}

@Suite struct FeedCheckTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func ago(_ seconds: TimeInterval) -> Date { now.addingTimeInterval(-seconds) }

    @Test(arguments: [(20, nil), (300, nil), (301, 5), (720, 12), (3_600, 60)] as [(TimeInterval, Int?)])
    func aFeedThatStoppedUpdatingIsStalled(age: TimeInterval, minutes: Int?) {
        let expected = minutes.map { StalledFeed(minutesOld: $0) }
        #expect(FeedCheck(at: now, newest: ago(age)).stalled(at: now) == expected)
    }

    @Test func dataTooOldToUseHasNoAge() {
        #expect(FeedCheck(at: now, newest: ago(3_601)).stalled(at: now) == StalledFeed(minutesOld: nil))
    }

    @Test func anAnswerWithNoDataIsStalled() {
        #expect(FeedCheck(at: now, newest: nil).stalled(at: now) == StalledFeed(minutesOld: nil))
    }

    @Test func theAgeKeepsCountingBetweenChecks() {
        #expect(FeedCheck(at: ago(60), newest: ago(700)).stalled(at: now) == StalledFeed(minutesOld: 11))
    }

    /// Back on screen after an hour, the data is old because nobody asked, not because the Feed stalled.
    @Test func aCheckFromBeforeSaysNothing() {
        #expect(FeedCheck(at: ago(3_000), newest: ago(3_020)).stalled(at: now) == nil)
        #expect(FeedCheck(at: ago(3_000), newest: ago(4_000)).stalled(at: now) == nil)
    }
}
