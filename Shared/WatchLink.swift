import CommuteCore
import WatchConnectivity

/// Carries the Ride you chose and where you picked to go both ways; the places you saved, their Walks, what the
/// iPhone expects of you and the Schedule from the iPhone to the Watch; and back, the Journeys you skip there and
/// the Watch's debug report, since a Watch can't copy text.
/// WatchConnectivity keeps the last of each until the other device next wakes.
@MainActor
final class WatchLink: NSObject {
    /// The last of everything to send. Sending replaces the whole context, never one key.
    private var latest: [String: Any] = [:]
    /// Set this before sending anything: what's already here arrives as soon as they connect.
    var choiceArrived: ((Choice) -> Void)?
    var picksArrived: ((Picks) -> Void)?

    func send(_ choice: Choice) { send(choice, as: Key.choice) }
    func send(_ picks: Picks) { send(picks, as: Key.picks) }

    private func send(_ value: some Encodable, as key: String) {
        guard let data = Self.pack(value) else { return }
        latest[key] = data
        deliver()
        #if os(watchOS)
        // A context waits until the iPhone app next opens. This wakes it, to schedule the Ride's alerts or drop a reminder.
        guard WCSession.default.activationState == .activated else { return }
        WCSession.default.sendMessage([key: data], replyHandler: nil) { @Sendable error in
            Debug.note("link", "can't wake the iPhone", error)
        }
        #endif
    }

    private nonisolated static func pack(_ value: some Encodable) -> Data? { try? JSONEncoder().encode(value) }

    private func read<Value: Decodable>(_ type: Value.Type, _ data: Data?) -> Value? {
        guard let data else { return nil }
        do { return try SavedJSON.read(type, from: data) } catch {
            Debug.note("link", "can't read the \(type) the \(Self.otherDevice) sent", error)
            return nil
        }
    }

    private func received(choice: Data?, picks: Data?) {
        // The Ride's own Trip should win over a pick, so it's last.
        if let picks = read(Picks.self, picks) { picksArrived?(picks) }
        if let choice = read(Choice.self, choice) { choiceArrived?(choice) }
    }

    #if os(iOS)
    static let otherDevice = "Watch"
    nonisolated static let watchReport = Debug.file("watch-report.txt")

    static var state: String {
        guard WCSession.isSupported() else { return "Not supported" }
        let session = WCSession.default
        guard session.activationState == .activated else { return "Not connected" }
        guard session.isPaired else { return "No Watch paired" }
        guard session.isWatchAppInstalled else { return "App not installed" }
        return session.isReachable ? "App open" : "App installed"
    }

    var skipsArrived: (([Skip]) -> Void)?

    func send(_ places: Places) {
        var places = places.kept
        places.saved = places.saved.map(\.withoutPath)
        send(places, as: Key.places)
    }

    /// The last one sent, or nil until something is.
    private var wristCall: [WristCall]?
    var hasSentWristCall: Bool { wristCall != nil }

    /// Nil withdraws it. A list, because JSON can't hold a bare nil.
    func send(_ call: WristCall?) {
        let latest = [call].compactMap(\.self)
        guard latest != wristCall else { return }
        wristCall = latest
        send(latest, as: Key.wristCall)
    }

    func send(_ expectations: Expectations) {
        // Each Journey has every stop of its Trains, and a context has a size limit.
        guard let data = Self.pack(expectations), let packed = try? (data as NSData).compressed(using: .zlib) as Data else { return }
        latest[Key.expectations] = packed
        deliver()
    }

    // MARK: The Schedule

    private var schedule: (schedule: Schedule, etag: String)?
    private var isPackingSchedule = false
    /// The Watch's copy is a month long, and this replaces it weekly even when the MTA's hasn't changed.
    /// The subway's changes most days, and once a day is often enough for a Watch's battery.
    private nonisolated static let daysSent = 30, resendAfter: TimeInterval = 7 * 86_400, changedAfter: TimeInterval = 86_400

    /// `etag` is nil for the build's own, which the Watch has too.
    func send(_ schedule: Schedule, etag: String?) {
        guard let etag else { return }
        self.schedule = (schedule, etag)
        latest[Key.etag] = etag
        latest[Key.checked] = schedule.asOf
        deliver()
    }

    private func deliverSchedule(over session: WCSession) {
        guard let (schedule, etag) = self.schedule, !isPackingSchedule else { return }
        let defaults = UserDefaults.standard
        if let last = defaults.string(forKey: Key.sentETag), let sent = defaults.object(forKey: Key.sentAt) as? Date,
           abs(sent.timeIntervalSinceNow) < (last == etag ? Self.resendAfter : Self.changedAfter) { return }
        guard !session.outstandingFileTransfers.contains(where: { $0.file.metadata?[Key.etag] as? String == etag }) else { return }

        isPackingSchedule = true
        Task {
            defer { isPackingSchedule = false }
            do {
                let file = try await Task.detached(priority: .utility) {
                    guard let packed = try schedule.trimmed(from: .now, days: Self.daysSent)?.packed() else { throw CocoaError(.fileNoSuchFile) }
                    let file = URL.temporaryDirectory.appending(path: "watch-\(UUID().uuidString).packed")
                    // A sixth of the size, over Bluetooth.
                    try ((packed as NSData).compressed(using: .zlib) as Data).write(to: file)
                    return file
                }.value
                WCSession.default.transferFile(file, metadata: [Key.etag: etag])
                Debug.note("link", "sending the schedule")
            } catch {
                Debug.note("link", "can't pack the schedule", error)
            }
        }
    }
    #else
    private var receiver: ((Places) -> Void)?
    var expectationsArrived: ((Expectations) -> Void)?
    var wristCallArrived: ((WristCall?) -> Void)?

    func send(_ skips: [Skip]) { send(skips, as: Key.skips) }
    private var scheduleChanged: (() -> Void)?

    static let otherDevice = "iPhone"

    static var state: String {
        let session = WCSession.default
        guard session.activationState == .activated else { return "Not connected" }
        guard session.isCompanionAppInstalled else { return "App not installed" }
        return session.isReachable ? "In reach" : "Out of reach"
    }

    func receive(_ receiver: @escaping (Places) -> Void, schedule changed: @escaping () -> Void) {
        self.receiver = receiver
        scheduleChanged = changed
        activate(.default)
    }

    func send(report: String) {
        latest[Key.report] = Data(report.utf8)
        deliver()
    }

    private func received(_ data: Data?, expectations: Data?) {
        if let places = read(Places.self, data) {
            Debug.note("link", "received your destinations")
            receiver?(places)
        }
        if let expectations = read(Expectations.self, expectations.flatMap { try? ($0 as NSData).decompressed(using: .zlib) as Data }) {
            expectationsArrived?(expectations)
        }
    }
    #endif

    private func deliver() {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        guard session.activationState == .activated else { return activate(session) }
        guard !latest.isEmpty else { return }
        #if os(iOS)
        guard session.isPaired, session.isWatchAppInstalled else {
            // The next Watch app to be installed starts with its build's own.
            UserDefaults.standard.removeObject(forKey: Key.sentETag)
            return Debug.note("link", "nothing sent: \(Self.state)")
        }
        deliverSchedule(over: session)
        #endif
        let names = latest.keys.sorted().joined(separator: ", ")
        do {
            try session.updateApplicationContext(latest)
            Debug.note("link", "sent \(names)")
        } catch {
            Debug.note("link", "can't send \(names)", error)
        }
    }

    private func activate(_ session: WCSession) {
        session.delegate = self
        session.activate()
    }
}

private enum Key {
    static let places = "places", choice = "choice", picks = "picks", expectations = "expectations", skips = "skips", wristCall = "wristCall", report = "report", etag = "scheduleETag", checked = "scheduleChecked"
    /// Kept on the iPhone: what the Watch last received, and when.
    static let sentETag = "watchScheduleETag", sentAt = "watchScheduleSent"
}

// WatchConnectivity calls these off the main thread.
extension WatchLink: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        if let error { Debug.note("link", "can't connect", error) }
        guard state == .activated else { return }
        arrived(session.receivedApplicationContext)
        Task { @MainActor in self.deliver() }
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext context: [String: Any]) { arrived(context) }

    #if os(iOS)
    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) { arrived(message) }

    private nonisolated func arrived(_ context: [String: Any]) {
        let choice = context[Key.choice] as? Data, picks = context[Key.picks] as? Data, skips = context[Key.skips] as? Data
        Task { @MainActor in
            self.received(choice: choice, picks: picks)
            if let skips = self.read([Skip].self, skips) { self.skipsArrived?(skips) }
        }
        guard let report = context[Key.report] as? Data else { return }
        try? FileManager.default.createDirectory(at: .applicationSupportDirectory, withIntermediateDirectories: true)
        do { try report.write(to: Self.watchReport, options: .atomic) } catch { Debug.note("link", "can't save the Watch's report", error) }
    }

    nonisolated func session(_ session: WCSession, didFinish transfer: WCSessionFileTransfer, error: Error?) {
        try? FileManager.default.removeItem(at: transfer.file.fileURL)
        if let error { return Debug.note("link", "the Watch didn't get the schedule", error) }
        Debug.note("link", "the Watch has the schedule")
        UserDefaults.standard.set(transfer.file.metadata?[Key.etag] as? String, forKey: Key.sentETag)
        UserDefaults.standard.set(Date.now, forKey: Key.sentAt)
    }

    /// The Watch app was just installed, or another Watch was paired.
    nonisolated func sessionWatchStateDidChange(_ session: WCSession) {
        Task { @MainActor in self.deliver() }
    }

    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}
    nonisolated func sessionDidDeactivate(_ session: WCSession) { session.activate() }
    #else
    private nonisolated func arrived(_ context: [String: Any]) {
        let data = context[Key.places] as? Data, choice = context[Key.choice] as? Data
        let picks = context[Key.picks] as? Data, expectations = context[Key.expectations] as? Data, wristCall = context[Key.wristCall] as? Data
        var isConfirmed = false
        if let etag = context[Key.etag] as? String, let checked = context[Key.checked] as? Date {
            isConfirmed = FeedStore.confirm(etag: etag, checked: checked)
        }
        Task { @MainActor [isConfirmed] in
            self.received(data, expectations: expectations)
            // After your destinations: they pick a Trip, and yours should win.
            self.received(choice: choice, picks: picks)
            if let calls = self.read([WristCall].self, wristCall) { self.wristCallArrived?(calls.first) }
            if isConfirmed { self.scheduleChanged?() }
        }
    }

    /// The file is gone once this returns, so it's read here.
    nonisolated func session(_ session: WCSession, didReceive file: WCSessionFile) {
        do {
            let packed = try (Data(contentsOf: file.fileURL) as NSData).decompressed(using: .zlib) as Data
            try FeedStore.receive(packed, etag: file.metadata?[Key.etag] as? String ?? "")
            Debug.note("link", "received a schedule")
            Task { @MainActor in self.scheduleChanged?() }
        } catch {
            Debug.note("link", "can't read the schedule the iPhone sent", error)
        }
    }
    #endif
}
