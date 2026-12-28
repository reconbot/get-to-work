import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Where the apps get train data. The one place that knows whether it's the MTA or our Mirror, which
/// serves the same live bytes (docs/adr/0006-read-the-mta-until-the-mirror-exists.md).
public struct Feeds: Sendable, Equatable {
    private let host: URL?
    private let clientKey: String?

    public static let mta = Feeds(host: nil, clientKey: nil)

    /// Nil without both a host and a key.
    public static func mirror(host: String, clientKey: String) -> Feeds? {
        guard !host.isEmpty, !clientKey.isEmpty, let host = URL(string: "https://\(host)/") else { return nil }
        return Feeds(host: host, clientKey: clientKey)
    }

    /// Where they come from, for the debug report.
    public var source: String { host == nil ? "MTA" : "Mirror" }

    public func realtime(_ feed: LiveFeed) -> URLRequest {
        // The MTA's stays encoded: the slash is part of the feed's name. The Mirror's paths can't change here alone.
        request(host?.appendingPathComponent("realtime/\(feed.rawValue).pb")
            ?? feed.source)
    }

    /// The packed Schedule, unless it's still the one `etag` names, which answers 304. Nil without the
    /// Mirror: the MTA's own files unpack to 134 MB for the subway alone.
    public func schedule(unless etag: String?) -> URLRequest? {
        guard let host else { return nil }
        var request = request(host.appendingPathComponent("packed/3/schedule"))
        if let etag { request.setValue(etag, forHTTPHeaderField: "If-None-Match") }
        return request
    }

    private func request(_ url: URL) -> URLRequest {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        if let clientKey { request.setValue(clientKey, forHTTPHeaderField: "x-client-key") }
        return request
    }
}

/// One of the Realtime Feeds: a railroad's, some of the subway's lines
/// (https://api.mta.info/#/subwayRealTimeFeeds), or the Bee-Line's, which comes from Westchester County
/// (https://planning.westchestercountyny.gov/transportation-planning/gfts-developers-transit-api). The raw values are the Mirror's names.
public enum LiveFeed: String, Sendable, CaseIterable {
    case metroNorth = "mnr", lirr
    case numbers = "subway-numbers", ace = "subway-ace", bdfm = "subway-bdfm", g = "subway-g", jz = "subway-jz"
    case l = "subway-l", nqrw = "subway-nqrw", si = "subway-si"
    case beeLine = "bee-line"

    var system: System {
        switch self {
        case .metroNorth: .metroNorth
        case .lirr: .lirr
        case .beeLine: .beeLine
        default: .subway
        }
    }

    fileprivate var source: URL {
        self == .beeLine ? URL(string: "https://westchester.gmv.com/gtfsrtapi/api/tripupdates")!
            : URL(string: "https://api-endpoint.mta.info/Dataservice/mtagtfsfeeds/\(mtaName)")!
    }

    private var mtaName: String {
        switch self {
        case .metroNorth: "mnr%2Fgtfs-mnr"
        case .lirr: "lirr%2Fgtfs-lirr"
        case .numbers: "nyct%2Fgtfs"
        default: "nyct%2Fgtfs-\(rawValue.dropFirst("subway-".count))"
        }
    }

    /// Those with the Trains of `options`, or Metro-North's when there are none.
    public static func covering(_ options: [Option]) -> Set<LiveFeed> {
        let feeds = options.reduce(into: Set<LiveFeed>()) { $0.formUnion($1.legs.flatMap(covering)) }
        return feeds.isEmpty ? [.metroNorth] : feeds
    }

    /// Those with the Trains of `leg`'s line.
    private static func covering(_ leg: Option.Leg) -> Set<LiveFeed> {
        switch leg.system {
        case .metroNorth: [.metroNorth]
        case .lirr: [.lirr]
        case .beeLine: [.beeLine]
        case .cityBus: []
        case .subway:
            switch leg.line {
            case "A", "C", "E": [.ace]
            case "B", "D", "F", "FX", "M": [.bdfm]
            case "G": [.g]
            case "J", "Z": [.jz]
            case "L": [.l]
            case "N", "Q", "R", "W": [.nqrw]
            case "SIR": [.si]
            // Three shuttles, two of them with the A.
            case "S": [.numbers, .ace]
            default: [.numbers]
            }
        }
    }
}

extension Realtime {
    /// Metro-North's needs no Schedule.
    public init(feed data: Data, from feed: LiveFeed, in schedule: Schedule) throws {
        if feed == .metroNorth { try self.init(feed: data) } else { try self.init(feed: data, of: feed.system, in: schedule) }
    }
}

/// The newest copy of each Realtime Feed the app has read.
public struct LiveFeeds: Sendable {
    private var latest: [LiveFeed: Realtime] = [:]

    public init() {}

    /// Passes over one older than what it has, which a cache can serve. But one from the future, by a server's
    /// mistake, would keep every later one out.
    public mutating func received(_ realtime: Realtime, from feed: LiveFeed, at now: Date = .now) {
        guard let last = latest[feed]?.asOf, realtime.asOf < last, last <= now.addingTimeInterval(300) else { return latest[feed] = realtime }
    }

    public func has(_ feed: LiveFeed) -> Bool { latest[feed] != nil }

    /// As old as the oldest of `feeds`. Nil until one of them has been read.
    public func merged(_ feeds: Set<LiveFeed>) -> Realtime? {
        let held = feeds.compactMap { latest[$0] }
        return held.count > 1 ? Realtime(merging: held) : held.first
    }
}
