import CoreLocation

/// Where the phone is, when iOS will say: only for a short while after the widget has been on screen.
/// https://developer.apple.com/documentation/widgetkit/accessing-location-information-in-widgets
@MainActor
final class WidgetLocation: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var waiting: CheckedContinuation<CLLocation?, Never>?

    /// Nil when it isn't allowed, or none comes in five seconds: a widget that waits longer may never draw.
    func current() async -> CLLocation? {
        guard manager.isAuthorizedForWidgetUpdates else {
            note("not allowed now")
            return nil
        }
        if let last = manager.location, last.timestamp.timeIntervalSinceNow > -300 {
            note("used the last one")
            return last
        }
        manager.delegate = self
        // Enough to tell home from work, and quicker than a better one.
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
        return await withCheckedContinuation { continuation in
            waiting = continuation
            note("asked")
            manager.requestLocation()
            Task {
                try? await Task.sleep(for: .seconds(5))
                finish(nil, "gave up")
            }
        }
    }

    private func finish(_ location: CLLocation?, _ outcome: String) {
        guard let waiting else { return }
        self.waiting = nil
        // Giving up doesn't end the request, which holds on to location until it's answered or canceled:
        // https://developer.apple.com/documentation/corelocation/cllocationmanager/requestlocation()
        manager.stopUpdatingLocation()
        note(outcome)
        waiting.resume(returning: location)
    }

    private func note(_ text: String) { AppGroup.widgetLog.note("location", text) }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let latest = locations.last
        Task { @MainActor in finish(latest, "got one") }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: any Error) {
        let error = error as NSError
        let outcome = "none: \(error.domain) \(error.code)"
        Task { @MainActor in finish(nil, outcome) }
    }
}
