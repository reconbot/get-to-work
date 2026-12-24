import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Where the apps get train data. The one place that knows whether it's the MTA or our Mirror, which
/// serves the same bytes (docs/adr/0006-read-the-mta-until-the-mirror-exists.md).
public struct Feeds: Sendable, Equatable {
    private let realtimeURL: URL
    private let scheduleURL: URL
    private let clientKey: String?

    public static let mta = Feeds(
        // Kept encoded: the slash is part of the feed's name.
        realtimeURL: URL(string: "https://api-endpoint.mta.info/Dataservice/mtagtfsfeeds/mnr%2Fgtfs-mnr")!,
        scheduleURL: URL(string: "https://rrgtfsfeeds.s3.amazonaws.com/gtfsmnr.zip")!,
        clientKey: nil
    )

    /// These paths are the Mirror's, so they can't change here alone. Nil without both a host and a key.
    public static func mirror(host: String, clientKey: String) -> Feeds? {
        guard !host.isEmpty, !clientKey.isEmpty, let base = URL(string: "https://\(host)/") else { return nil }
        return Feeds(realtimeURL: base.appendingPathComponent("realtime/mnr.pb"),
                     scheduleURL: base.appendingPathComponent("static/gtfsmnr.zip"), clientKey: clientKey)
    }

    /// Where they come from, for the debug report.
    public var source: String { clientKey == nil ? "MTA" : "Mirror" }

    public var realtime: URLRequest { request(realtimeURL) }

    /// The Schedule, unless it's still the one `etag` names, which answers 304.
    public func schedule(unless etag: String?) -> URLRequest {
        var request = request(scheduleURL)
        if let etag { request.setValue(etag, forHTTPHeaderField: "If-None-Match") }
        return request
    }

    private func request(_ url: URL) -> URLRequest {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        if let clientKey { request.setValue(clientKey, forHTTPHeaderField: "x-client-key") }
        return request
    }
}
