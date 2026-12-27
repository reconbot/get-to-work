import CommuteCore
import CoreLocation
import UIKit

/// Tells where you are each time you've moved a few hundred metres, also with the app closed: iOS starts it for
/// that. It needs "Always" permission, and runs only while you have a Reminder on:
/// https://developer.apple.com/documentation/corelocation/cllocationmanager/startmonitoringsignificantlocationchanges()
@MainActor
final class MoveWatcher: NSObject {
    /// What's in the way of knowing where you are with the app closed. `turnedOff` is by the app's own switch.
    enum Problem { case turnedOff, notAlways, approximate, noBackgroundRefresh }

    /// Nil when you've moved and it can't tell where to.
    var moved: ((Fix?) -> Void)?
    var accessChanged: (() -> Void)?
    var isWanted = false { didSet { if isWanted != oldValue { startOrStop() } } }

    private let manager = CLLocationManager()
    /// For one good fix, when the news of a move comes with a rough one.
    private let closer = CLLocationManager()
    private var isRunning = false
    private static let askedKey = "asked-always"
    private static let goodEnough = 500.0, recent: TimeInterval = 300

    override init() {
        super.init()
        manager.delegate = self
        closer.delegate = self
        closer.desiredAccuracy = kCLLocationAccuracyHundredMeters
    }

    var problem: Problem? {
        guard manager.authorizationStatus == .authorizedAlways else { return .notAlways }
        guard manager.accuracyAuthorization == .fullAccuracy else { return .approximate }
        return UIApplication.shared.backgroundRefreshStatus == .available ? nil : .noBackgroundRefresh
    }

    /// iOS asks only once, and gives no word of it. After that it's up to Settings, and this is false.
    func ask() -> Bool {
        switch manager.authorizationStatus {
        case .notDetermined: break
        case .authorizedWhenInUse where !UserDefaults.standard.bool(forKey: Self.askedKey): break
        default: return false
        }
        // From "not determined" iOS asks for "While Using" first, and for "Always" when it first needs that.
        manager.requestAlwaysAuthorization()
        UserDefaults.standard.set(true, forKey: Self.askedKey)
        return true
    }

    /// Has iOS say where you are now, as starting does.
    func check() {
        guard isRunning else { return startOrStop() }
        manager.stopMonitoringSignificantLocationChanges()
        manager.startMonitoringSignificantLocationChanges()
    }

    private func startOrStop() {
        let isNeeded = isWanted && problem == nil
        guard isNeeded != isRunning else { return }
        isRunning = isNeeded
        if isNeeded { manager.startMonitoringSignificantLocationChanges() } else { manager.stopMonitoringSignificantLocationChanges() }
        Debug.note("location", isNeeded ? "watching for moves" : "no longer watching for moves")
    }

    private func received(_ location: CLLocation, isCloser: Bool) {
        guard isRunning else { return }
        let isGood = (0...Self.goodEnough).contains(location.horizontalAccuracy) && location.timestamp.timeIntervalSinceNow > -Self.recent
        Debug.note("location", "moved, fix good to \(Int(bounded: location.horizontalAccuracy)) m")
        if isGood { moved?(Fix(location)) } else if isCloser { moved?(nil) } else { closer.requestLocation() }
    }
}

// The managers call these on the thread that made them, the main one.
extension MoveWatcher: CLLocationManagerDelegate {
    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let isCloser = manager.desiredAccuracy == kCLLocationAccuracyHundredMeters
        guard let last = locations.last else { return }
        MainActor.assumeIsolated { received(last, isCloser: isCloser) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: any Error) {
        let isCloser = manager.desiredAccuracy == kCLLocationAccuracyHundredMeters
        Debug.note("location", "can't tell where you moved to", error)
        // The other one keeps trying by itself.
        guard isCloser else { return }
        MainActor.assumeIsolated { if isRunning { moved?(nil) } }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        MainActor.assumeIsolated {
            startOrStop()
            accessChanged?()
        }
    }
}
