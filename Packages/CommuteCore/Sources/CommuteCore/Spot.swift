import Foundation

/// Somewhere to go or to start from: what a search finds, and what you can save.
public enum Spot: Sendable, Hashable, Codable {
    case place(Places.Kind)
    case station(Station.ID)
    case address(Place)

    var isStation: Bool { if case .station = self { true } else { false } }

    /// A copy of an address can have an older Walk, so it's known by where it is.
    public func isSame(as other: Spot) -> Bool {
        if case .address(let mine) = self, case .address(let other) = other { return mine.isSameAddress(as: other) }
        return self == other
    }

    /// The same at every launch.
    var key: String {
        switch self {
        case .place(let kind): kind.rawValue
        case .station(let id): "station-\(id)"
        case .address(let place): "address-\(place.coordinate.latitude),\(place.coordinate.longitude)"
        }
    }
}

extension Places {
    /// The Station you'd use for it. Home and work may not be set.
    public func station(for spot: Spot) -> Station.ID? {
        switch spot {
        case .place(let kind): self[kind]?.station
        case .station(let id): id
        case .address(let place): place.station
        }
    }

    /// What a Station stands for: the address you picked, home or work, or only itself.
    public func spot(at station: Station.ID) -> Spot {
        if let place = picked.first(where: { $0.station == station }) { return .address(place) }
        return kind(at: station).map { .place($0) } ?? .station(station)
    }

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

    /// Saves it, or takes it off again. Home and work are always there.
    public mutating func toggleSaved(_ spot: Spot) {
        if case .place = spot { return }
        if let index = savedIndex(of: spot) { saved.remove(at: index) } else { saved.append(spot) }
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

    func nearestStation(to coordinate: Coordinate) -> Station? {
        stations.min { $0.coordinate.metres(to: coordinate) < $1.coordinate.metres(to: coordinate) }
    }

    /// Stations whose name has `words` in it. Those that start with it come first.
    public func stations(named words: String) -> [Station] {
        let words = words.trimmingCharacters(in: .whitespaces)
        func startsWithIt(_ station: Station) -> Bool { station.name.range(of: words, options: [.caseInsensitive, .diacriticInsensitive, .anchored]) != nil }
        return stations
            .filter { words.isEmpty || $0.name.localizedStandardContains(words) }
            .map { (station: $0, rank: startsWithIt($0) ? 0 : 1) }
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
        guard let position = position(at: time) else { return nil }
        let usual = [places.home, places.work].compactMap { $0.flatMap { schedule.station($0.station) } }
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
