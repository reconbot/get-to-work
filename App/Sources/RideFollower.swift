import CommuteCore
import CoreLocation

/// Keeps the app running behind the Lock Screen during a Ride, so a posted Track and a new delay
/// reach your alerts. Location is what iOS lets an app keep running for, with a blue mark on screen
/// while it does. Started on screen, it needs only "While Using" permission:
/// https://developer.apple.com/documentation/corelocation/cllocationmanager/allowsbackgroundlocationupdates
@MainActor
final class RideFollower: NSObject {
    private let manager = CLLocationManager()
    private var session: CLBackgroundActivitySession?
    /// What runs only while the app is off screen. On screen, `Live` does the same work.
    private var work: [Task<Void, Never>] = []
    private weak var commute: Commute?
    private var isOnScreen = false

    /// Whether a session was started and never ended. iOS keeps one after the app
    /// ends, with its blue mark. Builds before this was saved may have left one, so not knowing counts.
    /// https://developer.apple.com/videos/play/wwdc2023/10180/
    static var mayBeRunning: Bool {
        get { UserDefaults.standard.object(forKey: runningKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: runningKey) }
    }
    private static let runningKey = "backgroundSession"

    private var isAllowed: Bool { [.authorizedWhenInUse, .authorizedAlways].contains(manager.authorizationStatus) }
    private var isNeeded: Bool { commute?.ride?.needsFollowing(at: .now) ?? false }

    func appeared(_ commute: Commute) {
        self.commute = commute
        isOnScreen = true
        cancelWork()
        manager.delegate = self
        startOrStop()
    }

    func disappeared() {
        isOnScreen = false
        // One left by an earlier run does nothing off screen but show the mark.
        guard session != nil else { return stop() }
        guard let commute, work.isEmpty else { return }
        Debug.note("follow", "going on in the background")
        work = [
            Task { await commute.keepTime() },
            Task { await commute.keepLive(isOnScreen: false) },
            Task { await keepWatch() },
        ]
    }

    private func startOrStop() {
        guard isNeeded else { return stop() }
        // Only a session started on screen lasts into the background.
        guard session == nil, isOnScreen, isAllowed else { return }
        session = CLBackgroundActivitySession()
        Self.mayBeRunning = true
        manager.allowsBackgroundLocationUpdates = true
        manager.showsBackgroundLocationIndicator = true
        // A pause while you wait on the platform would end it for good.
        manager.pausesLocationUpdatesAutomatically = false
        manager.activityType = .otherNavigation
        tuneAccuracy()
        manager.startUpdatingLocation()
        Debug.note("follow", "started")
    }

    private func stop() {
        cancelWork()
        if session == nil, Self.mayBeRunning, isAllowed {
            // A new one takes over the one iOS kept, which nothing else can end.
            session = CLBackgroundActivitySession()
            Debug.note("follow", "ending what an earlier run may have left")
        }
        guard session != nil else { return }
        manager.stopUpdatingLocation()
        manager.allowsBackgroundLocationUpdates = false
        session?.invalidate()
        session = nil
        Self.mayBeRunning = false
        Debug.note("follow", "stopped")
    }

    private func cancelWork() {
        work.forEach { $0.cancel() }
        work = []
    }

    /// Ends it when the Ride does, and notes when iOS stopped the app anyway.
    private func keepWatch() async {
        while !Task.isCancelled {
            guard isNeeded else { return stop() }
            tuneAccuracy()
            let slept = Date.now
            try? await Task.sleep(for: .seconds(30))
            let gap = Date.now.timeIntervalSince(slept)
            if gap > 90 { Debug.note("follow", "iOS paused the app for \(Int(gap / 60)) min") }
        }
    }

    /// GPS is only worth its battery once the Train is moving.
    private func tuneAccuracy() {
        guard let departure = commute?.ride?.option.departure else { return }
        let accuracy = departure.timeIntervalSinceNow > 120 ? kCLLocationAccuracyHundredMeters : kCLLocationAccuracyNearestTenMeters
        if manager.desiredAccuracy != accuracy { manager.desiredAccuracy = accuracy }
    }
}

// The manager calls these on the thread that made it, the main one.
extension RideFollower: CLLocationManagerDelegate {
    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        MainActor.assumeIsolated {
            guard !isOnScreen, let fix = locations.last, (0...1_000).contains(fix.horizontalAccuracy) else { return }
            commute?.located(at: Fix(fix), isFirst: false)
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: any Error) {
        // It keeps trying by itself after "location unknown", as in a tunnel.
        guard (error as? CLError)?.code != .locationUnknown else { return }
        Debug.note("follow", "no location", error)
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        MainActor.assumeIsolated { startOrStop() }
    }
}
