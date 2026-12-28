import CommuteCore
import Foundation
import Testing

@Suite struct FeedsTests {
    @Test func theMTAsAddressesKeepTheirEncodedSlash() {
        let address = { (feed: LiveFeed) in Feeds.mta.realtime(feed).url?.absoluteString }
        #expect(address(.metroNorth) == "https://api-endpoint.mta.info/Dataservice/mtagtfsfeeds/mnr%2Fgtfs-mnr")
        #expect(address(.lirr) == "https://api-endpoint.mta.info/Dataservice/mtagtfsfeeds/lirr%2Fgtfs-lirr")
        #expect(address(.numbers) == "https://api-endpoint.mta.info/Dataservice/mtagtfsfeeds/nyct%2Fgtfs")
        #expect(address(.ace) == "https://api-endpoint.mta.info/Dataservice/mtagtfsfeeds/nyct%2Fgtfs-ace")
        #expect(address(.beeLine) == "https://westchester.gmv.com/gtfsrtapi/api/tripupdates")
        #expect(Feeds.mta.realtime(.metroNorth).value(forHTTPHeaderField: "x-client-key") == nil)
    }

    @Test func theMirrorServesEveryFeedBehindTheClientKey() throws {
        let feeds = try #require(Feeds.mirror(host: "d1.cloudfront.net", clientKey: "k"))
        #expect(feeds.realtime(.metroNorth).url?.absoluteString == "https://d1.cloudfront.net/realtime/mnr.pb")
        #expect(feeds.realtime(.numbers).url?.absoluteString == "https://d1.cloudfront.net/realtime/subway-numbers.pb")
        #expect(feeds.realtime(.beeLine).url?.absoluteString == "https://d1.cloudfront.net/realtime/bee-line.pb")
        #expect(feeds.schedule(unless: nil)?.url?.absoluteString == "https://d1.cloudfront.net/packed/3/schedule")
        #expect(feeds.realtime(.lirr).value(forHTTPHeaderField: "x-client-key") == "k")
        #expect(feeds.source == "Mirror" && Feeds.mta.source == "MTA")
        #expect(Feeds.mirror(host: "", clientKey: "k") == nil)
        #expect(Feeds.mirror(host: "d1.cloudfront.net", clientKey: "") == nil)
    }

    @Test func anUnchangedScheduleIsNotDownloadedAgain() throws {
        let feeds = try #require(Feeds.mirror(host: "d1.cloudfront.net", clientKey: "k"))
        #expect(feeds.schedule(unless: "\"abc\"")?.value(forHTTPHeaderField: "If-None-Match") == "\"abc\"")
        #expect(feeds.schedule(unless: nil)?.value(forHTTPHeaderField: "If-None-Match") == nil)
        // Only the Mirror has one a phone can read.
        #expect(Feeds.mta.schedule(unless: nil) == nil)
    }

    @Test func anOldCopyNeverReplacesANewerOne() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var feeds = LiveFeeds()
        #expect(feeds.merged([.lirr]) == nil)
        feeds.received(Realtime(asOf: now, calls: [:]), from: .lirr, at: now)
        feeds.received(Realtime(asOf: now - 30, calls: [:]), from: .lirr, at: now)
        #expect(feeds.merged([.lirr])?.asOf == now)
        feeds.received(Realtime(asOf: now - 60, calls: [:]), from: .ace, at: now)
        #expect(feeds.merged([.lirr, .ace, .g])?.asOf == now - 60)
        #expect(feeds.has(.ace) && !feeds.has(.g))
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
