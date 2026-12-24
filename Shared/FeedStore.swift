import CommuteCore
import Foundation

/// Fetches the Feeds and keeps the last good copy of each, for the next launch with no connection.
struct FeedStore: Sendable {
    /// The Mirror, in a build given its address and key (Config/Base.xcconfig), or the MTA (ADR 0006).
    var feeds = Feeds.mirror(host: setting("MirrorHost"), clientKey: setting("MirrorClientKey")) ?? .mta

    private static func setting(_ key: String) -> String { Bundle.main.object(forInfoDictionaryKey: key) as? String ?? "" }

    private static let realtimeFile = AppGroup.caches.appending(path: "realtime.pb")

    func savedRealtime() -> Realtime? {
        (try? Data(contentsOf: Self.realtimeFile)).flatMap { try? Realtime(feed: $0) }
    }

    func realtime() async throws -> Realtime {
        let (data, response) = try await URLSession.shared.data(for: feeds.realtime)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        let realtime = try Realtime(feed: data)
        try? data.write(to: Self.realtimeFile, options: .atomic)
        return realtime
    }

    /// Whether `error`, from `realtime()`, means a server answered without a usable Feed. Any other is the
    /// connection's.
    static func isAnswer(_ error: any Error) -> Bool { (error as? URLError).map { $0.code == .badServerResponse } ?? true }

    /// Whether the phone reaches another server, so `error` isn't the connection's. The error alone
    /// can't say: a tunnel, a train's Wi-Fi sign-in page and a dead server can all give the same one.
    static func isOnline(despite error: any Error) async -> Bool {
        guard (error as? URLError)?.code != .notConnectedToInternet else { return false }
        return (try? await URLSession.shared.data(for: NationalWeather.ping)) != nil
    }
}

// MARK: - The Schedule

extension FeedStore {
    private static let scheduleFile = AppGroup.support.appending(path: "schedule.packed")

    /// The build's own Schedule (scripts/schedule.sh).
    private static func bundledSchedule() -> Schedule {
        let file = Bundle.main.url(forResource: "schedule", withExtension: "packed")!
        // Force-tried: a build without a readable Schedule has nothing to show, and CI launches it.
        return try! Schedule(packed: Data(contentsOf: file))
    }

    private static func downloaded() -> Schedule? { (try? Data(contentsOf: scheduleFile)).flatMap { try? Schedule(packed: $0) } }

    private static func save(_ packed: Data) throws {
        try FileManager.default.createDirectory(at: AppGroup.support, withIntermediateDirectories: true)
        try packed.write(to: scheduleFile, options: .atomic)
    }

    /// The date the Schedule with this ETag was last the MTA's latest, for one unchanged since it was saved.
    private static func checked(_ schedule: Schedule) -> Schedule {
        var schedule = schedule
        if let checked = AppGroup.defaults.object(forKey: Key.checked) as? Date { schedule.asOf = max(checked, schedule.asOf ?? checked) }
        return schedule
    }

    private enum Key {
        static let build = "scheduleBuild", etag = "scheduleETag", checked = "scheduleChecked"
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

    /// The latest Schedule, asked for every six hours at most, or nil when it isn't time. iPhone only:
    /// unpacking the Feed takes more memory than the Watch allows, so the iPhone sends it a smaller one.
    func newSchedule(replacing current: Schedule) async throws -> Schedule? {
        let defaults = AppGroup.defaults
        let isFromThisBuild = defaults.string(forKey: Key.build) == Self.build
        if isFromThisBuild, let checked = defaults.object(forKey: Key.checked) as? Date, abs(checked.timeIntervalSinceNow) < 21_600 { return nil }

        let (zip, response) = try await URLSession.shared.data(for: feeds.schedule(unless: Self.scheduleETag))
        guard let response = response as? HTTPURLResponse else { return nil }
        if response.statusCode == 304 {
            defaults.set(Date.now, forKey: Key.checked)
            return Self.checked(current)
        }
        guard response.statusCode == 200 else { throw URLError(.badServerResponse) }

        let schedule = try await Task.detached(priority: .utility) {
            var schedule = try Schedule(gtfsZip: zip)
            schedule.asOf = .now
            try Self.save(schedule.packed())
            return schedule
        }.value
        defaults.set(Self.build, forKey: Key.build)
        defaults.set(response.value(forHTTPHeaderField: "ETag"), forKey: Key.etag)
        defaults.set(Date.now, forKey: Key.checked)
        return schedule
    }
    #else
    /// The build's own, or a newer one the iPhone sent.
    static func savedSchedule() -> Schedule { bundledSchedule().replaced(by: downloaded().map(checked), at: .now) }

    /// Keeps what the iPhone sent, once it's known to be readable.
    static func receive(_ packed: Data, etag: String) throws {
        let schedule = try Schedule(packed: packed)
        try save(packed)
        AppGroup.defaults.set(etag, forKey: Key.etag)
        AppGroup.defaults.set(schedule.asOf, forKey: Key.checked)
    }

    /// The iPhone found the Schedule with this ETag unchanged. False when the Watch has another.
    static func confirm(etag: String, checked: Date) -> Bool {
        guard AppGroup.defaults.string(forKey: Key.etag) == etag else { return false }
        AppGroup.defaults.set(checked, forKey: Key.checked)
        return true
    }
    #endif
}
