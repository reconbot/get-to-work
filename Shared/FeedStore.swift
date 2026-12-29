import CommuteCore
import Foundation

/// Fetches the Feeds and keeps the last good copy of each, for the next launch with no connection.
struct FeedStore: Sendable {
    /// The Mirror, in a build given its address and key (Config/Base.xcconfig), or the MTA (ADR 0006).
    var feeds = Feeds.mirror(host: setting("MirrorHost"), clientKey: setting("MirrorClientKey")) ?? .mta

    private static func setting(_ key: String) -> String { Bundle.main.object(forInfoDictionaryKey: key) as? String ?? "" }

    private static func file(_ feed: LiveFeed) -> URL { AppGroup.caches.appending(path: "realtime-\(feed.rawValue).pb") }

    /// The last good copy of each, from an earlier launch.
    func saved(_ wanted: Set<LiveFeed>, in schedule: Schedule) -> LiveFeeds {
        wanted.reduce(into: LiveFeeds()) { feeds, feed in
            guard let data = try? Data(contentsOf: Self.file(feed)), let realtime = try? Realtime(feed: data, from: feed, in: schedule) else { return }
            feeds.received(realtime, from: feed)
        }
    }

    /// Fetches `wanted` at once and adds them to `feeds`. Throws when one failed, after the rest are in.
    func refresh(_ feeds: inout LiveFeeds, _ wanted: Set<LiveFeed>, in schedule: Schedule) async throws {
        var problem: (any Error)?
        await withTaskGroup(of: (LiveFeed, Result<Realtime, any Error>).self) { group in
            for feed in wanted {
                group.addTask {
                    do { return (feed, .success(try await realtime(feed, in: schedule))) } catch { return (feed, .failure(error)) }
                }
            }
            for await (feed, result) in group {
                switch result {
                case .success(let realtime): feeds.received(realtime, from: feed)
                case .failure(let error): problem = error
                }
            }
        }
        if let problem { throw problem }
    }

    private func realtime(_ feed: LiveFeed, in schedule: Schedule) async throws -> Realtime {
        let (data, response) = try await URLSession.shared.data(for: feeds.realtime(feed), atMost: 8_000_000)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        let realtime = try Realtime(feed: data, from: feed, in: schedule)
        try? data.write(to: Self.file(feed), options: .atomic)
        return realtime
    }

    /// Whether `error`, from `refresh`, means a server answered without a usable Feed. Any other is the
    /// connection's.
    static func isAnswer(_ error: any Error) -> Bool { (error as? URLError).map { $0.code == .badServerResponse } ?? true }

    /// Whether the phone reaches another server, so `error` isn't the connection's. The error alone
    /// can't say: a tunnel, a train's Wi-Fi sign-in page and a dead server can all give the same one.
    static func isOnline(despite error: any Error) async -> Bool {
        guard (error as? URLError)?.code != .notConnectedToInternet else { return false }
        return (try? await URLSession.shared.data(for: NationalWeather.ping)) != nil
    }
}

extension URLSession {
    /// Gives up on a longer answer. `data(for:)` would take one of any length, and iOS ends an app that runs out of memory.
    func data(for request: URLRequest, atMost limit: Int) async throws -> (Data, URLResponse) {
        let (bytes, response) = try await self.bytes(for: request)
        do {
            guard response.expectedContentLength <= Int64(limit) else { throw TooLong() }
            return (try await bytes.collected(atMost: limit), response)
        } catch {
            bytes.task.cancel()
            throw error
        }
    }
}

// MARK: - The Schedule

extension FeedStore {
    private static let scheduleFile = AppGroup.support.appending(path: "schedule.packed")

    /// The build's own Schedule, which scripts/schedule.sh compresses.
    private static func bundledSchedule() -> Schedule {
        let file = Bundle.main.url(forResource: "schedule", withExtension: "packed")!
        // Force-tried: a build without a readable Schedule has nothing to show, and CI launches it.
        return try! Schedule(packed: (Data(contentsOf: file) as NSData).decompressed(using: .lzfse) as Data)
    }

    private static func downloaded() -> Schedule? {
        guard let saved = try? Data(contentsOf: scheduleFile) else { return nil }
        // Up to 0.21, saved as it came.
        let packed = (try? (saved as NSData).decompressed(using: .lzfse) as Data) ?? saved
        return try? Schedule(packed: packed)
    }

    private static func save(_ packed: Data) throws {
        try FileManager.default.createDirectory(at: AppGroup.support, withIntermediateDirectories: true)
        try (packed as NSData).compressed(using: .lzfse).write(to: scheduleFile, options: .atomic)
    }

    /// The date the Schedule with this ETag was last the MTA's latest, for one unchanged since it was saved.
    private static func checked(_ schedule: Schedule) -> Schedule {
        var schedule = schedule
        if let checked = AppGroup.defaults.object(forKey: Key.checked) as? Date { schedule.asOf = max(checked, schedule.asOf ?? checked) }
        return schedule
    }

    private enum Key {
        static let build = "scheduleBuild", etag = "scheduleETag", checked = "scheduleChecked", asked = "scheduleAsked"
    }

    #if os(iOS)
    /// One downloaded since this build was installed, or the build's own.
    static func savedSchedule() -> Schedule {
        if AppGroup.defaults.string(forKey: Key.build) == build, let saved = downloaded() { return checked(saved) }
        return bundledSchedule()
    }

    /// The downloaded Schedule's ETag, or nil while the build's own is in use.
    static var scheduleETag: String? {
        AppGroup.defaults.string(forKey: Key.build) == build ? AppGroup.defaults.string(forKey: Key.etag) : nil
    }

    private static var build: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "" }

    /// The latest Schedule, asked for every six hours at most, or nil when it isn't time or this build has
    /// no Mirror to ask. iPhone only: the Watch asks it for Trains.
    func newSchedule(replacing current: Schedule) async throws -> Schedule? {
        let defaults = AppGroup.defaults
        let isFromThisBuild = defaults.string(forKey: Key.build) == Self.build
        if isFromThisBuild, let asked = defaults.object(forKey: Key.asked) as? Date, abs(asked.timeIntervalSinceNow) < 21_600 { return nil }

        guard let request = feeds.schedule(unless: Self.scheduleETag) else { return nil }
        let (packed, response) = try await URLSession.shared.data(for: request, atMost: 32_000_000)
        guard let response = response as? HTTPURLResponse else { return nil }
        // The Mirror renews this whenever it checks with the MTA, so a Mirror that stopped checking shows.
        let checked = response.value(forHTTPHeaderField: "Last-Modified").flatMap(Self.date)
        if response.statusCode == 304 {
            defaults.set(Date.now, forKey: Key.asked)
            if let checked { defaults.set(checked, forKey: Key.checked) }
            return Self.checked(current)
        }
        guard response.statusCode == 200 else { throw URLError(.badServerResponse) }

        let schedule = try await Task.detached(priority: .utility) {
            let schedule = try Schedule(packed: packed)
            try Self.save(packed)
            return schedule
        }.value
        defaults.set(Self.build, forKey: Key.build)
        defaults.set(response.value(forHTTPHeaderField: "ETag"), forKey: Key.etag)
        defaults.set(checked ?? schedule.asOf, forKey: Key.checked)
        defaults.set(Date.now, forKey: Key.asked)
        return Self.checked(schedule)
    }

    /// An HTTP header's: "Sat, 26 Dec 2026 17:00:05 GMT".
    private static func date(_ header: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .gmt
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        return formatter.date(from: header)
    }

    // MARK: The widget's

    private static let widgetFile = AppGroup.support.appending(path: "widget.packed")

    /// iOS ends a widget that takes about 30 MB, which the whole Schedule passes. The widget's own build has a smaller one.
    static func widgetSchedule() -> Schedule {
        if let small = (try? Data(contentsOf: widgetFile)).flatMap({ try? Schedule(packed: $0) }),
           small.covers(.now), small.covers(.now.addingTimeInterval(2 * 86_400)) { return small }
        return bundledSchedule()
    }

    /// The coming week of `schedule` on the Trips the app expects you to make, which is all the widget shows.
    static func saveForWidget(_ schedule: Schedule, _ trips: [Trip]) throws {
        guard let packed = try schedule.trimmed(for: trips, from: .now, days: 7)?.packed() else { return }
        try FileManager.default.createDirectory(at: AppGroup.support, withIntermediateDirectories: true)
        try packed.write(to: widgetFile, options: .atomic)
    }
    #else
    private static let pocketFile = AppGroup.support.appending(path: "pocket.json")

    /// CI's screenshots show a fixed moment with no iPhone to ask, so a Debug build has a Schedule of its own (project.yml).
    static func demoSchedule() -> Schedule { bundledSchedule() }

    /// The last the iPhone gave.
    static func savedPocket() -> PocketSchedule? {
        // Up to 0.18 the Watch kept a whole Schedule here.
        try? FileManager.default.removeItem(at: scheduleFile)
        return (try? Data(contentsOf: pocketFile)).flatMap { try? SavedJSON.read(PocketSchedule.self, from: $0) }
    }

    static func save(_ pocket: PocketSchedule) {
        do {
            try FileManager.default.createDirectory(at: AppGroup.support, withIntermediateDirectories: true)
            try JSONEncoder().encode(pocket).write(to: pocketFile, options: .atomic)
        } catch { Debug.note("feed", "can't save the iPhone's trains", error) }
    }
    #endif
}
