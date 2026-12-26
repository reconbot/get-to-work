#if os(iOS)
import CommuteCore
import CoreLocation
import MapKit

/// Addresses and walking routes, which need a connection. Apple sees the addresses asked about.
enum AppleMaps {
    struct Address: Sendable, Hashable, Identifiable {
        let name: String
        let detail: String
        let coordinate: Coordinate
        var id: Self { self }
        /// `detail` without the name it often starts with, or the country.
        var shortDetail: String {
            let rest = detail.hasPrefix("\(name), ") ? String(detail.dropFirst(name.count + 2)) : detail
            return rest.replacingOccurrences(of: ", United States", with: "")
        }
        /// "Bryant Park, New York", or just the address when it has no name of its own.
        var label: String { detail.hasPrefix(name) || detail.isEmpty ? (detail.isEmpty ? name : detail) : "\(name), \(detail)" }
    }

    // MapKit's results aren't Sendable, so each is turned into ours inside its callback.

    static func search(_ query: String) async throws -> [Address] {
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = query
        request.resultTypes = [.address, .pointOfInterest]
        // Around all three railroads: Coney Island up to Wassaic, and the Hudson across to Montauk. It's only a hint.
        request.region = MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: 41.2, longitude: -73.3),
                                            span: MKCoordinateSpan(latitudeDelta: 1.5, longitudeDelta: 2.9))
        return try await withCheckedThrowingContinuation { continuation in
            MKLocalSearch(request: request).start { response, error in
                guard let response else { return continuation.resume(throwing: error ?? URLError(.unknown)) }
                continuation.resume(returning: response.mapItems.map { item in
                    Address(name: item.name ?? query, detail: item.placemark.title ?? "", coordinate: Coordinate(item.placemark.coordinate))
                })
            }
        }
    }

    static func address(at coordinate: Coordinate) async throws -> Address {
        try await withCheckedThrowingContinuation { continuation in
            CLGeocoder().reverseGeocodeLocation(CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)) { placemarks, error in
                guard let found = placemarks?.first else { return continuation.resume(throwing: error ?? URLError(.unknown)) }
                let detail = [found.locality, found.administrativeArea].compactMap { $0 }.joined(separator: ", ")
                continuation.resume(returning: Address(name: found.name ?? "Current location", detail: detail, coordinate: coordinate))
            }
        }
    }

    /// A still map with `coordinate` in the middle, or nil with no connection.
    @MainActor static func picture(around coordinate: Coordinate, size: CGSize, isDark: Bool) async -> UIImage? {
        let options = MKMapSnapshotter.Options()
        options.region = MKCoordinateRegion(center: CLLocationCoordinate2D(coordinate), latitudinalMeters: 500, longitudinalMeters: 500)
        options.size = size
        options.traitCollection = UITraitCollection(userInterfaceStyle: isDark ? .dark : .light)
        let snapshotter = MKMapSnapshotter(options: options)
        let picture: UIImage? = await withCheckedContinuation { continuation in
            snapshotter.start { snapshot, _ in continuation.resume(returning: snapshot?.image) }
        }
        // It stops if nothing holds on to it.
        return withExtendedLifetime(snapshotter) { picture }
    }

    static func walk(from place: Coordinate, to station: Coordinate) async throws -> Walk {
        let request = MKDirections.Request()
        request.source = MKMapItem(placemark: MKPlacemark(coordinate: CLLocationCoordinate2D(place)))
        request.destination = MKMapItem(placemark: MKPlacemark(coordinate: CLLocationCoordinate2D(station)))
        request.transportType = .walking
        return try await withCheckedThrowingContinuation { continuation in
            MKDirections(request: request).calculate { response, error in
                guard let route = response?.routes.first else { return continuation.resume(throwing: error ?? URLError(.unknown)) }
                var points = [CLLocationCoordinate2D](repeating: .init(), count: route.polyline.pointCount)
                route.polyline.getCoordinates(&points, range: NSRange(location: 0, length: points.count))
                continuation.resume(returning: Walk(duration: route.expectedTravelTime, path: points.map(Coordinate.init)))
            }
        }
    }
}

extension Coordinate {
    init(_ coordinate: CLLocationCoordinate2D) { self.init(latitude: coordinate.latitude, longitude: coordinate.longitude) }
}

extension CLLocationCoordinate2D {
    init(_ coordinate: Coordinate) { self.init(latitude: coordinate.latitude, longitude: coordinate.longitude) }
}
#endif
