import Foundation

/// Somewhere to go or to start from: what a search finds, and what you can save.
public enum Spot: Sendable, Hashable, Codable {
    case station(Station.ID)
    case address(Place)

    /// Up to 0.13, a Reminder was to "home" or "work", wherever that was.
    private enum Stored: Decodable {
        case place(String), station(Station.ID), address(Place)
    }

    public init(from decoder: any Decoder) throws {
        self = switch try Stored(from: decoder) {
        case .place(let name): .old(name)
        case .station(let id): .station(id)
        case .address(let place): .address(place)
        }
    }

    /// `Routine.adopt` puts the saved address in its place.
    static func old(_ name: String) -> Spot { .station("0.13:\(name)") }

    var isStation: Bool { if case .station = self { true } else { false } }

    /// A copy of an address can have an older Walk, so it's known by where it is.
    public func isSame(as other: Spot) -> Bool {
        if case .address(let mine) = self, case .address(let other) = other { return mine.isSameAddress(as: other) }
        return self == other
    }
}

extension Places {
    public func station(for spot: Spot) -> Station.ID {
        switch spot {
        case .station(let id): id
        case .address(let place): place.station
        }
    }

    /// As it's saved now, with its latest name and Walk.
    public func current(_ spot: Spot) -> Spot { savedIndex(of: spot).map { saved[$0] } ?? spot }

    /// What a Station stands for: the address you picked, home or work, or only itself.
    public func spot(at station: Station.ID) -> Spot {
        if let place = picked.first(where: { $0.station == station }) { return current(.address(place)) }
        return usualPlaces.first { $0.station == station }.map(Spot.address) ?? .station(station)
    }

    /// The name you gave a Station.
    public func ownName(of station: Station.ID) -> String? { stationNames[station] }

    /// Calls it that, or by its own name again when there's nothing in it.
    public mutating func rename(_ spot: Spot, to name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let index = savedIndex(of: spot) else { return }
        switch saved[index] {
        case .station(let id): stationNames[id] = name.isEmpty ? nil : name
        case .address(var place):
            place.name = name.isEmpty ? place.role?.name : name
            saved[index] = .address(place)
        }
    }

    /// Saves your home or work, or gives it another address. Home comes first and work next.
    public mutating func set(_ place: Place) {
        if let old = place.role.flatMap({ self[$0] }) { return replace(.address(old), with: .address(place)) }
        saved.insert(.address(place), at: place.role == .home ? 0 : self[.home] == nil ? 0 : 1)
    }

    /// Puts another address, Station or Walk in its place.
    public mutating func replace(_ spot: Spot, with new: Spot) {
        guard let index = savedIndex(of: spot) else { return }
        // Where it is may be another you saved already.
        if let other = savedIndex(of: new), other != index { saved.remove(at: index) } else { saved[index] = new }
        forgetNames()
    }

    /// Of Stations you no longer save.
    private mutating func forgetNames() { stationNames = stationNames.filter { isSaved(.station($0.key)) } }

    private func savedIndex(of spot: Spot) -> Int? { saved.firstIndex { $0.isSame(as: spot) } }

    /// As they'd be with the Trip between these.
    func picking(_ spots: [Spot]) -> Places {
        var places = self
        places.here = nil
        places.picked = spots.compactMap { if case .address(let place) = $0 { place } else { nil } }
        places.pickedStations = Set(spots.compactMap { if case .station(let id) = $0 { id } else { nil } })
        return places
    }

    public func isSaved(_ spot: Spot) -> Bool { savedIndex(of: spot) != nil }

    /// Saves it, or takes it off again.
    public mutating func toggleSaved(_ spot: Spot) {
        if let index = savedIndex(of: spot) { saved.remove(at: index) } else { saved.append(spot) }
        forgetNames()
    }
}

extension Place {
    func isSameAddress(as other: Place) -> Bool { address == other.address && coordinate == other.coordinate }
}

extension Schedule {
    /// An address you searched for, with the Station nearest it. Nil when no Train goes near it.
    public func place(name: String, address: String, at coordinate: Coordinate) -> Place? {
        guard let nearest = nearestStation(to: coordinate), nearest.coordinate.metres(to: coordinate) < Self.farthestAddress else { return nil }
        return Place(name: name, address: address, coordinate: coordinate, station: nearest)
    }

    /// Past this, Apple Maps has found a namesake somewhere else.
    private static let farthestAddress = 30_000.0

    /// Not a bus stop: one is nearly always nearer than the railroad, and the Reach has those as well.
    func nearestStation(to coordinate: Coordinate) -> Station? {
        stations.filter { !$0.system.isBus }.min { $0.coordinate.metres(to: coordinate) < $1.coordinate.metres(to: coordinate) }
    }

    /// Stations whose name has `words` in it. Those that start with it come first, and bus stops last: there are three
    /// times as many as all the rest, so without any words they're left out.
    public func stations(named words: String) -> [Station] {
        let words = words.trimmingCharacters(in: .whitespaces)
        func startsWithIt(_ station: Station) -> Bool { station.name.range(of: words, options: [.caseInsensitive, .diacriticInsensitive, .anchored]) != nil }
        return stations
            .filter { words.isEmpty ? !$0.system.isBus : $0.name.localizedStandardContains(words) }
            .map { (station: $0, rank: ($0.system.isBus ? 2 : 0) + (startsWithIt($0) ? 0 : 1)) }
            .sorted { ($0.rank, $0.station.name, $0.station.id) < ($1.rank, $1.station.name, $1.station.id) }
            .map(\.station)
    }
}

extension CommuteState {
    /// Around the Station of a Place, in metres. Further off, another may be the one to start from.
    static let aroundStation = 2_000.0

    public var hasPicks: Bool { destinationPick != nil || startPick != nil }
    public var destination: Spot? { ends.destination.map(places.spot) }
    public var origin: Spot? { ends.origin.map(places.spot) }

    /// The Station to leave from for `destination`, going by where you are. Nil when that's not known,
    /// or you're there.
    func startingStation(to destination: Station.ID, at time: Date) -> Station.ID? {
        position(at: time).flatMap { startingStation(to: destination, from: $0) }
    }

    func startingStation(to destination: Station.ID, from position: Coordinate) -> Station.ID? {
        let usual = places.usualPlaces.compactMap { schedule.station($0.station) }
            .map { (id: $0.id, metres: $0.coordinate.metres(to: position)) }
            .filter { $0.metres < Self.aroundStation }
            .min { $0.metres < $1.metres }
        if let usual { return usual.id == destination ? nil : usual.id }
        guard let nearest = schedule.nearestStation(to: position), nearest.id != destination else { return nil }
        // Some Stations see no Trains for days, and asking about others takes a long search.
        guard !Trip(from: nearest.id, to: destination).needsConnections else { return nearest.id }
        let running = schedule.startingStation(near: position, to: destination, at: now)?.id
        return running == destination ? nil : running
    }
}
