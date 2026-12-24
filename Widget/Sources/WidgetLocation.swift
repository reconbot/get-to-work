import CoreLocation

/// Where the phone is, when iOS will say: only for a short while after the widget has been on screen.
/// https://developer.apple.com/documentation/widgetkit/accessing-location-information-in-widgets
@MainActor
final class WidgetLocation: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var waiting: CheckedContinuation<CLLocation?, Never>?

    /// Nil when it isn't allowed, or none comes in five seconds: a widget that waits longer may never draw.
    func current() async -> CLLocation? {
        guard manager.isAuthorizedForWidgetUpdates else { return nil }
        if let last = manager.location, last.timestamp.timeIntervalSinceNow > -300 { return last }
        manager.delegate = self
        // Enough to tell home from work, and quicker than a better one.
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
        return await withCheckedContinuation { continuation in
            waiting = continuation
            manager.requestLocation()
            Task {
                try? await Task.sleep(for: .seconds(5))
                finish(nil)
            }
        }
    }

    private func finish(_ location: CLLocation?) {
        waiting?.resume(returning: location)
        waiting = nil
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let latest = locations.last
        Task { @MainActor in finish(latest) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: any Error) {
        Task { @MainActor in finish(nil) }
    }
}
