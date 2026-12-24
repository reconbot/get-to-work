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
}
