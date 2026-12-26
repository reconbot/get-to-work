import Foundation

/// The walk between a Place and its Station, taken to last as long either way.
public struct Walk: Sendable, Hashable, Codable {
    public let duration: TimeInterval
    /// From the Place to the Station.
    public let path: [Coordinate]
    /// Timed along real streets, rather than guessed from the distance.
    public let isMeasured: Bool

    public init(duration: TimeInterval, path: [Coordinate], isMeasured: Bool = true) {
        self.duration = duration
        self.path = path
        self.isMeasured = isMeasured
    }

    /// For when there's no connection to ask for a route.
    public static func estimated(from place: Coordinate, to station: Coordinate) -> Walk {
        // Streets run about 1.3 times the straight line, walked at 3 mph.
        Walk(duration: place.metres(to: station) * 1.3 / 1.35, path: [place, station], isMeasured: false)
    }

    /// Further than this, a Station isn't one to walk to unless you said so.
    static let longest: TimeInterval = 1_800

    /// Nearer than this, in metres, you're at the Station.
    static let shortest = 100.0

    /// Rounded up, so it never promises a shorter walk.
    public var minutes: Int { Int((duration / 60).rounded(.up)) }
}

/// Home, work or somewhere you searched for: an address, the Station you use for it, and the Walk between them.
public struct Place: Sendable, Hashable, Codable {
    /// What to call it on screen. Home and work have none, as they go by those words.
    public var name: String?
    public let address: String
    public let coordinate: Coordinate
    public let station: Station.ID
    public var walk: Walk

    public init(name: String? = nil, address: String, coordinate: Coordinate, station: Station) {
        self.name = name
        self.address = address
        self.coordinate = coordinate
        self.station = station.id
        walk = .estimated(from: coordinate, to: station.coordinate)
    }

    /// The same Place with another Station, if that's near enough to walk to.
    func using(_ other: Station) -> Place? {
        if other.id == station { return self }
        let place = Place(name: name, address: address, coordinate: coordinate, station: other)
        return place.walk.duration <= Walk.longest ? place : nil
    }
}

/// Where you live and work, and how early you like to be on the platform.
public struct Places: Sendable, Hashable, Codable {
    public var home: Place?
    public var work: Place?
    /// The Station taken for home's until you set home.
    public var standIn: Station.ID?
    public var minutesToSpare = 3
    /// The Stations and addresses you starred.
    public var saved: [Spot] = []
    /// The addresses the Trip on screen, or your Ride, is from and to. They're for now, so they aren't kept.
    public internal(set) var picked: [Place] = []
    /// Where you are, for the Walk from there. Never kept, and not followed once you're on a Journey.
    var here: Coordinate?
    /// The Stations you picked as such. You're going no further, even if home is a walk away.
    var pickedStations: Set<Station.ID> = []

    public enum Kind: String, Sendable, Codable, CaseIterable, Identifiable {
        case home, work
        public var id: Self { self }
    }

    public init(home: Place? = nil, work: Place? = nil) {
        self.home = home
        self.work = work
    }

    private enum CodingKeys: String, CodingKey { case home, work, standIn, minutesToSpare, saved }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        home = try values.decodeIfPresent(Place.self, forKey: .home)
        work = try values.decodeIfPresent(Place.self, forKey: .work)
        standIn = try values.decodeIfPresent(Station.ID.self, forKey: .standIn)
        minutesToSpare = try values.decode(Int.self, forKey: .minutesToSpare)
        // Not in what 0.12 and earlier saved.
        saved = try values.decodeIfPresent([Spot].self, forKey: .saved) ?? []
    }

    /// Without what's only for now.
    public var kept: Places {
        var kept = self
        (kept.picked, kept.pickedStations, kept.here) = ([], [], nil)
        return kept
    }

    public subscript(kind: Kind) -> Place? {
        get { kind == .home ? home : work }
        set { if kind == .home { home = newValue } else { work = newValue } }
    }

    func kind(at station: Station.ID) -> Kind? { Kind.allCases.first { self[$0]?.station == station } }

    private var target: Station.ID { work?.station ?? Station.grandCentral }

    /// Home to work. The origin is missing until there's a home or a Stand-in away from work.
    public var usualEnds: TripEnds {
        let origin = home?.station ?? standIn
        return TripEnds(from: origin == target ? nil : origin, to: target)
    }

    public var usualTrip: Trip? { usualEnds.trip }

    /// The Usual Trip, starting at the end nearer to `location`.
    public func usualEnds(startingNear location: Coordinate?, in schedule: Schedule) -> TripEnds {
        guard let location else { return usualEnds }
        if let usualTrip { return TripEnds(usualTrip.starting(near: location, in: schedule)) }
        let system = System(of: target)
        let nearest = schedule.stations.filter { $0.system == system }.min { $0.coordinate.metres(to: location) < $1.coordinate.metres(to: location) }
        return nearest?.id == target ? usualEnds.reversed : usualEnds
    }

    /// Takes where you are for home. At work's Station the last Stand-in stays, as the way back.
    public mutating func standIn(near location: Coordinate, in schedule: Schedule, at now: Date) {
        guard home == nil, let station = schedule.startingStation(near: location, to: target, at: now), station.id != target else { return }
        standIn = station.id
    }

    /// Takes the other end of a Trip you picked to or from work's Station for home.
    public mutating func standIn(from picked: Trip) {
        guard home == nil, picked.origin != picked.destination else { return }
        if picked.destination == target { standIn = picked.origin }
        if picked.origin == target { standIn = picked.destination }
    }
}

extension Schedule {
    /// The Station to suggest for a new Place: for work, Grand Central when it's a walk away, else the nearest.
    public func suggestedStation(for kind: Places.Kind, near coordinate: Coordinate) -> Station? {
        if kind == .work, let terminal = station(Station.grandCentral), terminal.coordinate.metres(to: coordinate) < 2_500 { return terminal }
        return stations.min { $0.coordinate.metres(to: coordinate) < $1.coordinate.metres(to: coordinate) }
    }
}
