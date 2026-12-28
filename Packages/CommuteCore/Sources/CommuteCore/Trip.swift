import Foundation

public struct Coordinate: Sendable, Hashable, Codable {
    public let latitude: Double
    public let longitude: Double

    public init(latitude: Double, longitude: Double) {
        self.latitude = latitude
        self.longitude = longitude
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(latitude: try values.decode(Double.self, forKey: .latitude), longitude: try values.decode(Double.self, forKey: .longitude))
        guard isSound else { throw DecodingError.unsound(decoder.codingPath, "Nowhere on Earth") }
    }

    /// Metres east and north of `origin`. Flat-earth, which is well under 1% off across the railroad.
    func offset(from origin: Coordinate) -> (east: Double, north: Double) {
        let metresPerDegree = 111_320.0
        return ((longitude - origin.longitude) * metresPerDegree * cos(origin.latitude * .pi / 180),
                (latitude - origin.latitude) * metresPerDegree)
    }

    public func metres(to other: Coordinate) -> Double {
        let (east, north) = other.offset(from: self)
        return (east * east + north * north).squareRoot()
    }
}

/// One System's station. `id` is its GTFS `stop_id`, and which System that's from.
public struct Station: Sendable, Hashable, Identifiable, Codable {
    public let id: String
    public let name: String
    public let coordinate: Coordinate

    /// Where the app goes until you set work.
    public static let grandCentral: ID = "1"

    public var system: System { System(of: id) }

    public init(id: String, name: String, coordinate: Coordinate) {
        self.id = id
        self.name = name
        self.coordinate = coordinate
    }
}

/// The pair of Stations an answer is about, by ID. Any pair works; the Usual Trip is the one shown first.
public struct Trip: Sendable, Hashable, Codable {
    public var origin: Station.ID
    public var destination: Station.ID

    public init(from origin: Station.ID, to destination: Station.ID) {
        self.origin = origin
        self.destination = destination
    }

    /// It uses the subway, a bus or two Systems. Within a railroad, one change is enough.
    public var needsConnections: Bool {
        let system = System(of: origin)
        return !system.isRailroad || system != System(of: destination)
    }

    public var reversed: Trip { Trip(from: destination, to: origin) }

    /// This Trip or its reverse, whichever starts at the end nearer to `location`.
    public func starting(near location: Coordinate, in schedule: Schedule) -> Trip {
        guard let start = schedule.station(origin), let end = schedule.station(destination) else { return self }
        return location.metres(to: end.coordinate) < location.metres(to: start.coordinate) ? reversed : self
    }
}

/// A Trip that may still be waiting for you to say where from, or where to.
public struct TripEnds: Sendable, Hashable, Codable {
    public var origin: Station.ID?
    public var destination: Station.ID?

    public init(from origin: Station.ID?, to destination: Station.ID?) {
        self.origin = origin
        self.destination = destination
    }

    public init(_ trip: Trip) { self.init(from: trip.origin, to: trip.destination) }

    /// Nil until both ends are known.
    public var trip: Trip? {
        guard let origin, let destination else { return nil }
        return Trip(from: origin, to: destination)
    }

    public var reversed: TripEnds { TripEnds(from: destination, to: origin) }
}

extension Schedule {
    /// The Station of `target`'s System nearest `location` that has a Train there today or tomorrow, or
    /// `target` itself. A few Stations see no Trains for days.
    func startingStation(near location: Coordinate, to target: Station.ID, at now: Date) -> Station? {
        let system = System(of: target)
        let nearest = stations.filter { $0.system == system }.sorted { $0.coordinate.metres(to: location) < $1.coordinate.metres(to: location) }
        return nearest.prefix(3).first {
            $0.id == target || !options(for: Trip(from: $0.id, to: target), leaving: Self.listing(from: now, for: Trip(from: $0.id, to: target))).isEmpty
        } ?? nearest.first
    }
}
