import CommuteCore
import WatchConnectivity

/// Carries the Ride you chose both ways; home or its Stand-in, work, their Walks and the Schedule
/// from the iPhone to the Watch; and the Watch's debug report back, since a Watch can't copy text.
/// WatchConnectivity keeps the last of each until the other device next wakes.
@MainActor
final class WatchLink: NSObject {
    /// The last of everything to send. Sending replaces the whole context, never one key.
    private var latest: [String: Any] = [:]
    /// Set this before sending anything: what's already here arrives as soon as they connect.
    var choiceArrived: ((Choice) -> Void)?

    func send(_ choice: Choice) {
        latest[Key.choice] = try? JSONEncoder().encode(choice)
        deliver()
        #if os(watchOS)
        // A context waits until the iPhone app next opens. This wakes it, to schedule the Ride's alerts.
        guard WCSession.default.activationState == .activated, let data = latest[Key.choice] else { return }
        WCSession.default.sendMessage([Key.choice: data], replyHandler: nil) { @Sendable error in
            Debug.note("link", "can't wake the iPhone", error)
        }
        #endif
    }

    private func received(choice data: Data?) {
        guard let data else { return }
        do {
            choiceArrived?(try JSONDecoder().decode(Choice.self, from: data))
        } catch {
            Debug.note("link", "can't read the ride the \(Self.otherDevice) sent", error)
        }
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

    func send(_ places: Places) {
        var places = places.kept
        // Nothing on the Watch shows them yet.
        places.saved = []
        // The Watch draws no map, and a context has a size limit.
        for kind in Places.Kind.allCases {
            guard let walk = places[kind]?.walk else { continue }
            places[kind]?.walk = Walk(duration: walk.duration, path: [], isMeasured: walk.isMeasured)
        }
        latest[Key.places] = try? JSONEncoder().encode(places)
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

    private func received(_ data: Data?) {
        guard let data else { return }
        do {
            let places = try JSONDecoder().decode(Places.self, from: data)
            Debug.note("link", "received home and work")
            receiver?(places)
        } catch {
            Debug.note("link", "can't read what the iPhone sent", error)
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
    static let places = "places", choice = "choice", report = "report", etag = "scheduleETag", checked = "scheduleChecked"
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
        let choice = context[Key.choice] as? Data
        Task { @MainActor in self.received(choice: choice) }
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
        var isConfirmed = false
        if let etag = context[Key.etag] as? String, let checked = context[Key.checked] as? Date {
            isConfirmed = FeedStore.confirm(etag: etag, checked: checked)
        }
        Task { @MainActor [isConfirmed] in
            self.received(data)
            // After home and work: they pick a Trip, and the Ride's own should win.
            self.received(choice: choice)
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
