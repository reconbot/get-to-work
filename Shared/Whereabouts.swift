import CommuteCore
import CoreLocation

/// Position fixes, which need no network. The first picks the Trip's direction. The rest find the
/// Train you're on, or on a Ride measure its delay.
@MainActor
final class Whereabouts {
    private let manager = CLLocationManager()

    static var permission: String {
        let manager = CLLocationManager()
        let accuracy = manager.accuracyAuthorization == .reducedAccuracy ? ", approximate" : ""
        return switch manager.authorizationStatus {
        case .notDetermined: "Not asked yet"
        case .restricted: "Restricted"
        case .denied: "Denied"
        case .authorizedAlways: "Always\(accuracy)"
        case .authorizedWhenInUse: "While using the app\(accuracy)"
        @unknown default: "Unknown"
        }
    }

    /// One good fix, or nil when location isn't allowed or none comes.
    static func current() async -> Coordinate? {
        let manager = CLLocationManager()
        if manager.authorizationStatus == .notDetermined { manager.requestWhenInUseAuthorization() }
        do {
            for try await update in CLLocationUpdate.liveUpdates() {
                if update.authorizationDenied {
                    Debug.note("location", "denied")
                    return nil
                }
                guard let fix = update.location, (0...100).contains(fix.horizontalAccuracy) else { continue }
                return Coordinate(latitude: fix.coordinate.latitude, longitude: fix.coordinate.longitude)
            }
        } catch {
            Debug.note("location", "no fix", error)
        }
        return nil
    }

    func follow(_ commute: Commute) async {
        guard Demo.requested == nil else { return }
        if manager.authorizationStatus == .notDetermined { manager.requestWhenInUseAuthorization() }
        var lastNoted = Date.distantPast
        var isFirst = true
        do {
            for try await update in CLLocationUpdate.liveUpdates() {
                // They come about every second.
                if lastNoted.timeIntervalSinceNow < -60 {
                    lastNoted = .now
                    Debug.note("location", update.location.map { "fix good to \(Int($0.horizontalAccuracy)) m" } ?? "no fix, permission: \(Self.permission)")
                }
                guard let fix = update.location, (0...1_000).contains(fix.horizontalAccuracy) else { continue }
                commute.located(at: Fix(fix), isFirst: isFirst)
                isFirst = false
            }
        } catch {
            // No fix leaves the Trip as chosen and the Ride on its scheduled time.
            Debug.note("location", "stopped", error)
        }
    }
}

extension Fix {
    init(_ location: CLLocation) {
        self.init(coordinate: Coordinate(latitude: location.coordinate.latitude, longitude: location.coordinate.longitude),
                  accuracy: location.horizontalAccuracy,
                  // Core Location gives a negative number for one it can't tell.
                  speed: location.speed >= 0 ? location.speed : nil,
                  course: location.course >= 0 ? location.course : nil,
                  time: location.timestamp)
    }
}
