import CommuteCore
import CoreLocation
import UIKit

/// Keeps the app running behind the Lock Screen during a Ride, so a posted Track and a new delay
/// reach your alerts. Location is what iOS lets an app keep running for, with a blue mark on screen
/// while it does. Started on screen, it needs only "While Using" permission:
/// https://developer.apple.com/documentation/corelocation/cllocationmanager/allowsbackgroundlocationupdates
@MainActor
final class RideFollower: NSObject {
    /// Only for the permission.
    private let manager = CLLocationManager()
    /// Set while following, and let go with it, so nothing that may run in the background is left.
    private var updates: CLLocationManager?
    private var mark = UserDefaults.standard.data(forKey: RideFollower.markKey).flatMap { try? SavedJSON.read(LocationMark.self, from: $0) } ?? LocationMark() {
        didSet { UserDefaults.standard.set(try? JSONEncoder().encode(mark), forKey: Self.markKey) }
    }
    private static let markKey = "locationMark"
    /// What runs only while the app is off screen. On screen, `Live` does the same work.
    private var work: [Task<Void, Never>] = []
    private var ending: Task<Void, Never>?
    private weak var commute: Commute?
    private var isOnScreen = false

    private var isNeeded: Bool { commute?.usesBackgroundLocation == true && commute?.ride?.needsFollowing(at: .now) == true }

    func appeared(_ commute: Commute) {
        if self.commute == nil {
            self.commute = commute
            watchRide()
        }
        isOnScreen = true
        cancelWork()
        manager.delegate = self
        if updates == nil, !isNeeded, mark.mayLinger {
            Debug.note("follow", "clearing a location mark that may be left")
            start()
        }
        startOrStop()
    }

    /// The last moment on screen, which is where a run has to end to take the mark with it.
    func leaving() {
        if updates != nil, !isNeeded { stop() }
    }

    func disappeared() {
        isOnScreen = false
        guard updates != nil, let commute, work.isEmpty else { return }
        Debug.note("follow", "going on in the background")
        work = [
            Task { await commute.keepTime() },
            Task { await commute.keepLive(isOnScreen: false) },
            Task { await keepWatch() },
        ]
    }

    /// The Watch can end the Ride while this app is off screen, where no view is there to notice.
    private func watchRide() {
        withObservationTracking { _ = commute?.ride } onChange: { [weak self] in
            // This comes just before the change, and only once.
            Task { @MainActor [weak self] in
                guard let self else { return }
                if !isOnScreen, !isNeeded { stop() }
                watchRide()
            }
        }
    }

    private func startOrStop() {
        ending?.cancel()
        ending = nil
        if isNeeded { return start() }
        guard updates != nil else { return }
        ending = Task {
            try? await Task.sleep(for: .seconds(mark.wait(at: .now)))
            if !Task.isCancelled { stop() }
        }
    }

    private func start() {
        // Only updates started on screen last into the background.
        guard updates == nil, isOnScreen, [.authorizedWhenInUse, .authorizedAlways].contains(manager.authorizationStatus) else { return }
        let updates = CLLocationManager()
        self.updates = updates
        mark.started(at: .now)
        updates.delegate = self
        updates.allowsBackgroundLocationUpdates = true
        updates.showsBackgroundLocationIndicator = true
        // A pause while you wait on the platform would end it for good.
        updates.pausesLocationUpdatesAutomatically = false
        updates.activityType = .otherNavigation
        tuneAccuracy()
        updates.startUpdatingLocation()
        Debug.note("follow", "started")
    }

    private func stop() {
        cancelWork()
        guard let updates else { return }
        if !isOnScreen { stayAwake() }
        updates.stopUpdatingLocation()
        updates.showsBackgroundLocationIndicator = false
        updates.allowsBackgroundLocationUpdates = false
        updates.delegate = nil
        self.updates = nil
        mark.stopped(at: .now, isOnScreen: isOnScreen)
        Debug.note("follow", "stopped \(isOnScreen ? "on screen" : "in the background")\(mark.mayLinger ? ", the location mark may stay" : "")")
    }

    /// Location was all that kept the app running, and iOS may suspend it before the stop gets through.
    private func stayAwake() {
        let task = UIApplication.shared.beginBackgroundTask(withName: "stop following")
        Task {
            try? await Task.sleep(for: .seconds(5))
            UIApplication.shared.endBackgroundTask(task)
        }
    }

    private func cancelWork() {
        work.forEach { $0.cancel() }
        work = []
    }

    /// Ends it when the Train is due in, and notes when iOS stopped the app anyway.
    private func keepWatch() async {
        while !Task.isCancelled {
            guard isNeeded else { return stop() }
            tuneAccuracy()
            let slept = Date.now
            try? await Task.sleep(for: .seconds(30))
            let gap = Date.now.timeIntervalSince(slept)
            if gap > 90 { Debug.note("follow", "iOS paused the app for \(Int(bounded: gap / 60)) min") }
        }
    }

    /// GPS is only worth its battery once the Train is moving.
    private func tuneAccuracy() {
        guard let departure = commute?.ride?.option.departure else { return }
        let accuracy = departure.timeIntervalSinceNow > 120 ? kCLLocationAccuracyHundredMeters : kCLLocationAccuracyNearestTenMeters
        if let updates, updates.desiredAccuracy != accuracy { updates.desiredAccuracy = accuracy }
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
