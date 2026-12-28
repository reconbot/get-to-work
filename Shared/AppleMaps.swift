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
        /// Apple's Place ID, the one thing its terms let an app keep. Not every address has one.
        var placeID: String?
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

    /// Around all three railroads: Coney Island up to Wassaic, and the Hudson across to Montauk. It's only a hint.
    static var region: MKCoordinateRegion {
        MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: 41.2, longitude: -73.3),
                           span: MKCoordinateSpan(latitudeDelta: 1.5, longitudeDelta: 2.9))
    }

    /// Takes the words as finished, so an address gets one answer. `AddressFinder` suggests several.
    @MainActor static func search(_ query: String) async throws -> [Address] {
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = query
        request.resultTypes = [.address, .pointOfInterest]
        request.region = region
        return try await search(request, named: query)
    }

    @MainActor fileprivate static func search(_ request: MKLocalSearch.Request, named name: String) async throws -> [Address] {
        try await withCheckedThrowingContinuation { continuation in
            MKLocalSearch(request: request).start { response, error in
                guard let response else { return continuation.resume(throwing: error ?? URLError(.unknown)) }
                continuation.resume(returning: response.mapItems.compactMap { Address($0, named: name) })
            }
        }
    }

    /// What a Place ID stands for now.
    @MainActor static func address(withID placeID: String) async throws -> Address? {
        guard let identifier = MKMapItem.Identifier(rawValue: placeID) else { return nil }
        let request = MKMapItemRequest(mapItemIdentifier: identifier)
        return try await withCheckedThrowingContinuation { continuation in
            request.getMapItem { item, error in
                guard let item else { return continuation.resume(throwing: error ?? URLError(.unknown)) }
                var address = Address(item, named: "")
                // Apple may answer with a newer ID, and it's this one that was kept.
                address?.placeID = placeID
                continuation.resume(returning: address)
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

private extension AppleMaps.Address {
    init?(_ item: MKMapItem, named name: String) {
        let coordinate = Coordinate(item.placemark.coordinate)
        guard coordinate.isSound else { return nil }
        self.init(name: item.name ?? name, detail: item.placemark.title ?? "", coordinate: coordinate, placeID: item.identifier?.rawValue)
    }
}

/// Several matches for an address that may be half typed. Apple's suggestions are only words, so each takes
/// a search of its own to place on a map.
@MainActor final class AddressFinder: NSObject {
    private struct Words: Hashable { let title, subtitle: String }
    private typealias Suggested = CheckedContinuation<Void, any Error>

    private let completer = MKLocalSearchCompleter()
    private var waiting: (id: UUID, continuation: Suggested)?
    /// Apple limits how often an app may search, and the next letter often keeps the same suggestions.
    private var known: [Words: AppleMaps.Address] = [:]
    private static let most = 5

    override init() {
        super.init()
        completer.resultTypes = [.address, .pointOfInterest]
        completer.region = AppleMaps.region
        completer.delegate = self
    }

    func addresses(for query: String) async throws -> [AppleMaps.Address] {
        try await suggest(query)
        try Task.checkCancellation()
        let suggestions = completer.results.prefix(Self.most).map { (words: Words(title: $0.title, subtitle: $0.subtitle), request: MKLocalSearch.Request(completion: $0)) }
        guard !suggestions.isEmpty else { return try await AppleMaps.search(query) }
        var problem: (any Error)?
        let searches = suggestions.filter { known[$0.words] == nil }.map { suggestion in
            Task { (suggestion.words, try await AppleMaps.search(suggestion.request, named: suggestion.words.title).first) }
        }
        for search in searches {
            do {
                let (words, address) = try await search.value
                known[words] = address
            } catch { problem = error }
        }
        var found: [AppleMaps.Address] = []
        for suggestion in suggestions {
            if let address = known[suggestion.words], !found.contains(address) { found.append(address) }
        }
        if found.isEmpty, let problem { throw problem }
        return found
    }

    /// Returns once the completer has its results for `query`.
    private func suggest(_ query: String) async throws {
        // Asked for the same words again, it says nothing.
        if completer.queryFragment == query, !completer.isSearching, !completer.results.isEmpty { return }
        finish(with: CancellationError())
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                waiting = (id, continuation)
                // Set to the same words, it wouldn't search again after a failure.
                if completer.queryFragment == query { completer.queryFragment = "" }
                completer.queryFragment = query
            }
        } onCancel: {
            Task { @MainActor in
                if self.waiting?.id == id { self.finish(with: CancellationError()) }
            }
        }
    }

    private func finish(with error: (any Error)?) {
        let continuation = waiting?.continuation
        waiting = nil
        if let error { continuation?.resume(throwing: error) } else { continuation?.resume() }
    }
}

extension AddressFinder: MKLocalSearchCompleterDelegate {
    // MapKit calls these on the main thread.

    nonisolated func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) {
        MainActor.assumeIsolated {
            guard self.completer.isSearching, let id = waiting?.id else { return finish(with: nil) }
            // The first ones can be for fewer letters, but don't wait on better ones for long.
            Task {
                try? await Task.sleep(for: .milliseconds(500))
                if waiting?.id == id { finish(with: nil) }
            }
        }
    }

    nonisolated func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: any Error) {
        MainActor.assumeIsolated { finish(with: error) }
    }
}

extension Coordinate {
    init(_ coordinate: CLLocationCoordinate2D) { self.init(latitude: coordinate.latitude, longitude: coordinate.longitude) }
}

extension CLLocationCoordinate2D {
    init(_ coordinate: Coordinate) { self.init(latitude: coordinate.latitude, longitude: coordinate.longitude) }
}
#endif
