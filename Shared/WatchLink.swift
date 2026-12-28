import CommuteCore
import WatchConnectivity

/// Carries the Ride you chose and where you picked to go both ways; the places you saved, their Walks, what the
/// iPhone expects of you and the Watch's Pocket Schedule from the iPhone to the Watch; and back, the Journeys you skip
/// there and the Watch's debug report, since a Watch can't copy text.
/// WatchConnectivity keeps the last of each until the other device next wakes. What the Watch asks for comes at once.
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

    /// What's sent has a size limit: 64 KB for a message.
    private nonisolated static func packTightly(_ value: some Encodable) -> Data? { pack(value).flatMap { try? ($0 as NSData).compressed(using: .zlib) as Data } }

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
        guard let packed = Self.packTightly(expectations) else { return }
        latest[Key.expectations] = packed
        deliver()
    }

    // MARK: What the Watch asks for

    /// Set these before sending anything too: iOS may have started the app only for the Watch's question.
    var pocketWanted: (@MainActor (PocketRequest) async -> PocketSchedule?)?
    var stationsWanted: (@MainActor (StationRequest) async -> [FoundStation])?

    /// One nobody asked for, so the Watch has it before you leave the iPhone behind.
    func send(_ pocket: PocketSchedule) {
        guard let packed = Self.packTightly(pocket) else { return }
        latest[Key.pocket] = packed
        deliver()
    }

    var hasWatch: Bool { WCSession.isSupported() && WCSession.default.activationState == .activated && WCSession.default.isPaired && WCSession.default.isWatchAppInstalled }

    private func answer(_ question: Question) async -> [String: Any] {
        if let request = read(PocketRequest.self, question.pocket) {
            Debug.note("link", "the Watch asked for trains")
            let packed = await pocketWanted?(request).flatMap(Self.packTightly)
            return packed.map { [Key.pocket: $0] } ?? [:]
        }
        if let request = read(StationRequest.self, question.stations) {
            return Self.pack(await stationsWanted?(request) ?? []).map { [Key.stations: $0] } ?? [:]
        }
        return [:]
    }
    #else
    private var receiver: ((Places) -> Void)?
    var expectationsArrived: ((Expectations) -> Void)?
    var wristCallArrived: ((WristCall?) -> Void)?

    func send(_ skips: [Skip]) { send(skips, as: Key.skips) }
    var pocketArrived: ((PocketSchedule) -> Void)?
    /// The iPhone came into reach.
    var reached: (() -> Void)?

    static let otherDevice = "iPhone"

    static var state: String {
        let session = WCSession.default
        guard session.activationState == .activated else { return "Not connected" }
        guard session.isCompanionAppInstalled else { return "App not installed" }
        return session.isReachable ? "In reach" : "Out of reach"
    }

    func receive(_ receiver: @escaping (Places) -> Void) {
        self.receiver = receiver
        activate(.default)
    }

    // MARK: What the Watch asks for

    /// Wakes the iPhone app if it isn't running. Throws when the iPhone is out of reach, and gives nil when it has no answer.
    func ask(_ request: PocketRequest) async throws -> PocketSchedule? {
        read(PocketSchedule.self, Self.unpacked(try await ask(request, as: Key.askPocket, answer: Key.pocket)))
    }

    func ask(_ request: StationRequest) async throws -> [FoundStation] {
        read([FoundStation].self, try await ask(request, as: Key.askStations, answer: Key.stations)) ?? []
    }

    private func ask(_ request: some Encodable, as key: String, answer: String) async throws -> Data? {
        guard WCSession.default.activationState == .activated, let data = Self.pack(request) else { throw WCError(.sessionNotActivated) }
        return try await withCheckedThrowingContinuation { continuation in
            // Both run off the main thread, and only one of them does.
            WCSession.default.sendMessage([key: data]) { @Sendable reply in continuation.resume(returning: reply[answer] as? Data) }
                errorHandler: { @Sendable error in continuation.resume(throwing: error) }
        }
    }

    private nonisolated static func unpacked(_ data: Data?) -> Data? { data.flatMap { try? ($0 as NSData).decompressed(using: .zlib) as Data } }

    func send(report: String) {
        latest[Key.report] = Data(report.utf8)
        deliver()
    }

    private func received(_ data: Data?, expectations: Data?, pocket: Data?) {
        if let places = read(Places.self, data) {
            Debug.note("link", "received your destinations")
            receiver?(places)
        }
        if let expectations = read(Expectations.self, Self.unpacked(expectations)) {
            expectationsArrived?(expectations)
        }
        if let pocket = read(PocketSchedule.self, Self.unpacked(pocket)) { pocketArrived?(pocket) }
    }
    #endif

    private func deliver() {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        guard session.activationState == .activated else { return activate(session) }
        guard !latest.isEmpty else { return }
        #if os(iOS)
        guard session.isPaired, session.isWatchAppInstalled else { return Debug.note("link", "nothing sent: \(Self.state)") }
        #endif
        let names = latest.keys.sorted().joined(separator: ", ")
        do {
            try session.updateApplicationContext(latest)
            Debug.note("link", "sent \(names)")
        } catch {
            Debug.note("link", "can't send \(names)", error)
            // The largest by far. The Watch can still ask for it, and the rest has to get there.
            if latest.removeValue(forKey: Key.pocket) != nil { deliver() }
        }
    }

    private func activate(_ session: WCSession) {
        session.delegate = self
        session.activate()
    }
}

private enum Key {
    static let places = "places", choice = "choice", picks = "picks", expectations = "expectations", skips = "skips", wristCall = "wristCall", report = "report", pocket = "pocket", stations = "stations"
    static let askPocket = "askPocket", askStations = "askStations"
}

#if os(iOS)
private struct Question: Sendable { let pocket, stations: Data? }

/// WatchConnectivity hands over a closure that isn't marked as safe to call from another thread, though it is.
private struct Reply: @unchecked Sendable { let send: ([String: Any]) -> Void }
#endif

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

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        let question = Question(pocket: message[Key.askPocket] as? Data, stations: message[Key.askStations] as? Data), reply = Reply(send: replyHandler)
        Task { @MainActor in reply.send(await self.answer(question)) }
    }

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
        let pocket = context[Key.pocket] as? Data
        Task { @MainActor in
            self.received(data, expectations: expectations, pocket: pocket)
            // After your destinations: they pick a Trip, and yours should win.
            self.received(choice: choice, picks: picks)
            if let calls = self.read([WristCall].self, wristCall) { self.wristCallArrived?(calls.first) }
        }
    }

    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        guard session.isReachable else { return }
        Task { @MainActor in self.reached?() }
    }
    #endif
}
