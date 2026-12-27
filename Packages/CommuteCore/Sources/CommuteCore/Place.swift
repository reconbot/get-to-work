import Foundation

/// The walk between a Place and its Station, taken to last as long either way.
public struct Walk: Sendable, Hashable, Codable {
    public let duration: TimeInterval
    /// From the Place to the Station.
    public let path: [Coordinate]
    /// Timed along real streets, rather than guessed from the distance.
    public let isMeasured: Bool

    public init(duration: TimeInterval, path: [Coordinate], isMeasured: Bool = true) {
        self.duration = Self.possible.contains(duration) ? duration : Self.possible.upperBound
        self.path = path.filter(\.isSound)
        self.isMeasured = isMeasured
    }

    /// For when there's no connection to ask for a route.
    public static func estimated(from place: Coordinate, to station: Coordinate) -> Walk {
        // Streets run about 1.3 times the straight line, walked at 3 mph.
        Walk(duration: place.metres(to: station) * 1.3 / 1.35, path: [place, station], isMeasured: false)
    }

    /// Further than this, a Station isn't one to walk to unless you said so.
    static let longest: TimeInterval = 1_800

    /// Any other, from Apple Maps or a saved copy, would make a Leave-by time that's no date.
    private static let possible = 0.0...604_800

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(duration: try values.decode(TimeInterval.self, forKey: .duration), path: try values.decode([Coordinate].self, forKey: .path),
                  isMeasured: try values.decode(Bool.self, forKey: .isMeasured))
    }

    /// Nearer than this, in metres, you're at the Station.
    static let shortest = 100.0

    /// Rounded up, so it never promises a shorter walk.
    public var minutes: Int { Self.minutes(duration) }
    static func minutes(_ duration: TimeInterval) -> Int { Int(bounded: (duration / 60).rounded(.up)) }
}

/// Somewhere you searched for or saved: an address, the Station you use for it, and the Walk between them.
public struct Place: Sendable, Hashable, Codable {
    /// What to call it on screen: Apple Maps' name for it, until you give it your own.
    public var name: String?
    /// It's where you live or work, whatever you call it.
    public var role: Role?
    public let address: String
    public let coordinate: Coordinate
    public let station: Station.ID
    public var walk: Walk

    public enum Role: String, Sendable, Codable, CaseIterable, Identifiable {
        case home, work
        public var id: Self { self }
        public var name: String { self == .home ? "Home" : "Work" }
    }

    /// With a role it's called "Home" or "Work" until you give it a name.
    public init(name: String? = nil, role: Role? = nil, address: String, coordinate: Coordinate, station: Station) {
        self.name = name ?? role?.name
        self.role = role
        self.address = address
        self.coordinate = coordinate
        self.station = station.id
        walk = .estimated(from: coordinate, to: station.coordinate)
    }

    /// The same Place with another Station, if that's near enough to walk to.
    func using(_ other: Station) -> Place? {
        if other.id == station { return self }
        let place = Place(name: name, role: role, address: address, coordinate: coordinate, station: other)
        return place.walk.duration <= Walk.longest ? place : nil
    }
}

extension Place {
    /// "home" or "work", for inside a sentence or a Train's row. Nil when you call it something else.
    public var shortName: String? { role.flatMap { name == $0.name ? $0.rawValue : nil } }
}

/// Where you go, and how early you like to be on the platform.
public struct Places: Sendable, Hashable, Codable {
    /// The Stations and addresses you saved.
    public var saved: [Spot] = []
    /// Your own names for some of those Stations.
    var stationNames: [Station.ID: String] = [:]
    /// The Station taken for home's until you set home.
    public var standIn: Station.ID?
    public var minutesToSpare = 3
    /// The addresses the Trip on screen, or your Ride, is from and to. They're for now, so they aren't kept.
    public internal(set) var picked: [Place] = []
    /// Where you are, for the Walk from there. Never kept, and not followed once you're on a Journey.
    var here: Coordinate?
    /// The Stations you picked as such. You're going no further, even if an address you saved is a walk away.
    var pickedStations: Set<Station.ID> = []

    public init(saved: [Spot] = []) { self.saved = saved }

    private enum CodingKeys: String, CodingKey { case saved, stationNames, standIn, minutesToSpare }

    private struct OldKey: CodingKey {
        let stringValue: String
        var intValue: Int? { nil }
        init(_ role: Place.Role) { stringValue = role.rawValue }
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    /// Up to 0.13, home and work were apart from what you saved, and had no name.
    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self), old = try decoder.container(keyedBy: OldKey.self)
        let first = try Place.Role.allCases.compactMap { role -> Spot? in
            guard var place = try old.decodeIfPresent(Place.self, forKey: OldKey(role)) else { return nil }
            (place.role, place.name) = (role, role.name)
            return .address(place)
        }
        saved = try first + (values.decodeIfPresent(Readable<Spot>.self, forKey: .saved)?.items ?? [])
        stationNames = try values.decodeIfPresent([Station.ID: String].self, forKey: .stationNames) ?? [:]
        standIn = try values.decodeIfPresent(Station.ID.self, forKey: .standIn)
        minutesToSpare = min(max(try values.decode(Int.self, forKey: .minutesToSpare), 0), 60)
    }

    /// Without what's only for now.
    public var kept: Places {
        var kept = self
        (kept.picked, kept.pickedStations, kept.here) = ([], [], nil)
        return kept
    }

    /// Your home or work, or nil until you've set it.
    public subscript(role: Place.Role) -> Place? {
        saved.lazy.compactMap { if case .address(let place) = $0, place.role == role { place } else { nil } }.first
    }

    /// Those two, as far as they're set.
    var usualPlaces: [Place] { Place.Role.allCases.compactMap { self[$0] } }

    private var target: Station.ID { self[.work]?.station ?? Station.grandCentral }

    /// Home to work. The origin is missing until there's a home or a Stand-in away from work.
    public var usualEnds: TripEnds {
        let origin = self[.home]?.station ?? standIn
        return TripEnds(from: origin == target ? nil : origin, to: target)
    }

    public var usualTrip: Trip? { usualEnds.trip }

    /// Takes where you are for home. At work's Station the last Stand-in stays, as the way back.
    public mutating func standIn(near location: Coordinate, in schedule: Schedule, at now: Date) {
        guard self[.home] == nil, let station = schedule.startingStation(near: location, to: target, at: now), station.id != target else { return }
        standIn = station.id
    }

    /// Takes the other end of a Trip you picked to or from work's Station for home.
    public mutating func standIn(from picked: Trip) {
        guard self[.home] == nil, picked.origin != picked.destination else { return }
        if picked.destination == target { standIn = picked.origin }
        if picked.origin == target { standIn = picked.destination }
    }
}

// MARK: - Where you'd go with no Reminder left today

/// Where you are, as far as the last guess goes.
public enum Whereabouts: String, Sendable, Codable {
    case home, work, elsewhere, unknown
}

extension Places {
    /// How near one of their Stations counts as being at home or work, in metres.
    private static let around = 2_000.0

    /// You go to work this early, and later in the day you're already where you want to be at home.
    static let morning = 4..<10
    static func isMorning(_ now: Date) -> Bool { morning.contains(Schedule.calendar.component(.hour, from: now)) }

    public func whereabouts(at position: Coordinate?, in schedule: Schedule) -> Whereabouts {
        guard let position else { return .unknown }
        func metres(_ place: Place?, _ station: Station.ID?) -> Double {
            [place?.coordinate, station.flatMap(schedule.station)?.coordinate].compactMap { $0?.metres(to: position) }.min() ?? .infinity
        }
        let toWork = metres(self[.work], target)
        // With only a Stand-in, you're at one end or the other.
        guard let home = self[.home] else {
            guard let standIn, standIn != target else {
                let system = System(of: target)
                let nearest = schedule.stations.filter { $0.system == system }.min { $0.coordinate.metres(to: position) < $1.coordinate.metres(to: position) }
                return nearest?.id == target ? .work : .home
            }
            return toWork < metres(nil, standIn) ? .work : .home
        }
        let toHome = metres(home, home.station)
        guard min(toHome, toWork) < Self.around else { return .elsewhere }
        return toWork < toHome ? .work : .home
    }

    /// Home from work or anywhere else, and from home to work only in the morning. Without a home of yours, to
    /// work from wherever you are.
    public func lastGuess(from whereabouts: Whereabouts, at now: Date) -> TripEnds {
        switch whereabouts {
        case .home where self[.home] == nil || Self.isMorning(now): usualEnds
        case .home: TripEnds(from: usualEnds.origin, to: nil)
        case .unknown: Self.isMorning(now) ? usualEnds : usualEnds.reversed
        case .work, .elsewhere: usualEnds.reversed
        }
    }
}

extension Schedule {
    /// The Station to suggest for another address: for work, Grand Central when it's a walk away, else the nearest.
    public func suggestedStation(isWork: Bool, near coordinate: Coordinate) -> Station? {
        if isWork, let terminal = station(Station.grandCentral), terminal.coordinate.metres(to: coordinate) < 2_500 { return terminal }
        return nearestStation(to: coordinate)
    }
}
