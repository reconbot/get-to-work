import Foundation

/// Somewhere to go or to start from: what a search finds, and what you can save.
public enum Spot: Sendable, Hashable, Codable {
    case place(Places.Kind)
    case station(Station.ID)
    case address(Place)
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

    /// The saved copy of an address keeps an older Walk, so it's known by where it is.
    private func savedIndex(of spot: Spot) -> Int? {
        saved.firstIndex { old in
            if case .address(let old) = old, case .address(let new) = spot { return old.isSameAddress(as: new) }
            return old == spot
        }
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
