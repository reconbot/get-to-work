import Foundation

/// A Station on the map, and where its name goes when there's room for it.
public struct StationMark: Sendable, Hashable, Identifiable {
    /// To the right of the Station, on the side the track doesn't run through.
    public enum NameSide: Sendable { case above, below }

    public let station: Station
    /// The line of the first Train that calls there.
    public let line: String
    /// Where you board, change or get off.
    public let isEnd: Bool
    /// Nil when the name would run into a more important one.
    public let nameSide: NameSide?

    public var id: Station.ID { station.id }
}

/// One of the dots that draw a Walk.
public struct WalkDot: Sendable, Hashable, Identifiable {
    /// Metres from the Place.
    public let id: Double
    public let coordinate: Coordinate
}

extension LinePath {
    /// A Walk from a Place to its Station as dots 6 to 12 points apart, clear of the pin and the Station.
    /// Zooming adds or removes every other one, and the rest stay where they are.
    public func dots(metresPerPoint: Double) -> [WalkDot] {
        let lengths = zip(points, points.dropFirst()).map { $0.metres(to: $1) }
        let length = lengths.reduce(0, +)
        guard metresPerPoint > 0, length > 0, length.isFinite else { return [] }
        // No more than 100, however close you zoom.
        let spacing = max(exp2(floor(log2(12 * metresPerPoint))), exp2(ceil(log2(length / 100))))
        var dots: [WalkDot] = [], next = spacing, walked = 0.0
        for (index, part) in lengths.enumerated() {
            while next < walked + part {
                if next > 15 * metresPerPoint, next < length - 11 * metresPerPoint {
                    dots.append(WalkDot(id: next, coordinate: points[index].toward(points[index + 1], (next - walked) / part)))
                }
                next += spacing
            }
            walked += part
        }
        return dots
    }
}

/// The part of a Journey that fills the map: a Walk, or one Train.
public enum Stretch: Sendable, Hashable {
    /// All that's left of it.
    case whole
    case walkToTrain
    /// On that Train, or waiting for it.
    case train(leg: Int)
    /// Between the Station you get off at and the one that leg leaves from.
    case change(to: Int)
    case walkFromTrain
}

extension Ride {
    /// The Stations still to come, after the one last left, which shows where you are between two.
    public func stationsAhead(at now: Date) -> [Station] {
        let from: (leg: Int, call: Int)
        switch progress(at: now) {
        case .waiting: from = (0, 0)
        case .changing(_, let leg): from = (leg, 0)
        case .riding(let leg, _, let stopsLeft): from = (leg, option.legs[leg].calls.count - stopsLeft - 1)
        case .arrived: from = (option.legs.count - 1, option.legs[option.legs.count - 1].calls.count - 1)
        }
        let calls = option.legs[from.leg].calls.dropFirst(from.call) + option.legs.dropFirst(from.leg + 1).flatMap(\.calls)
        return calls.map(\.station).unique
    }

    /// Every Station of the Ride for a map with north up. Names win their room in this order: where
    /// you get off, board and change, then the next Station, then the rest along the way.
    /// - Parameter textSize: the names' font size, in the same points as `metresPerPoint`.
    public func stationMarks(at now: Date, metresPerPoint: Double, textSize: Double) -> [StationMark] {
        let stations = option.legs.flatMap(\.calls).map(\.station).unique
        let ends = [option.legs[option.legs.count - 1].destination] + option.legs.map(\.origin)
        var next: [Station] = []
        if case .riding(_, let station, _) = progress(at: now) { next = [station] }

        var sides: [Station.ID: StationMark.NameSide] = [:]
        var taken: [NameBox] = []
        for station in (ends + next + stations).unique {
            let side = nameSide(of: station, among: stations)
            let box = NameBox(station, side: side, from: stations[0].coordinate, metresPerPoint: metresPerPoint, textSize: textSize)
            guard !taken.contains(where: box.overlaps) else { continue }
            taken.append(box)
            sides[station.id] = side
        }
        return stations.map { station in
            let leg = option.legs.first { $0.calls.contains { $0.station == station } }!
            return StationMark(station: station, line: leg.line, isEnd: ends.contains(station), nameSide: sides[station.id])
        }
    }

    /// The Walk or Train you're at, or will be first. On the platform the Walk is behind you, even before the Train comes.
    public func stretch(at now: Date, plan: Plan, position: Coordinate?) -> Stretch {
        switch progress(at: now) {
        case .waiting:
            let isThere = position.map { $0.metres(to: option.legs[0].origin.coordinate) < Walk.shortest } ?? false
            return plan.start == nil || isThere ? .train(leg: 0) : .walkToTrain
        case .riding(let leg, _, _), .changing(_, let leg): return .train(leg: leg)
        case .arrived: return plan.finish == nil ? .train(leg: option.legs.count - 1) : .walkFromTrain
        }
    }

    /// What to keep in view: of the Stations still to come, those in `stretch` with their names, and the way between.
    public func mapMarks(of stretch: Stretch, plan: Plan, at now: Date, schedule: Schedule, textSize: Double) -> [MapMark] {
        let stations = option.legs.flatMap(\.calls).map(\.station).unique
        func named(_ station: Station) -> MapMark {
            let side = nameSide(of: station, among: stations)
            let name = NameBox(station, side: side, from: station.coordinate, metresPerPoint: 1, textSize: textSize)
            // The name starts beside the Station's dot.
            return MapMark(coordinate: station.coordinate, box: MapBox(left: -12, top: min(-12, -name.top), right: 13 + name.right, bottom: max(12, -name.bottom)))
        }
        func walk(_ end: Plan.End) -> [MapMark] { [MapMark(end.place.coordinate, radius: 15)] + end.place.walk.path.map { MapMark($0, radius: 6) } }
        func trains(_ legs: ArraySlice<Option.Leg>) -> [MapMark] {
            let ahead = stationsAhead(at: now).filter { station in legs.contains { $0.calls.contains { $0.station == station } } }
            let track = legs.flatMap { leg -> [Coordinate] in
                let calls = leg.calls.map(\.station).filter(ahead.contains)
                guard let first = calls.first, let last = calls.last, first != last else { return [] }
                return schedule.path(of: leg).between(first.coordinate, last.coordinate).simplified(tolerance: 200).points
            }
            return ahead.map(named) + track.map { MapMark($0, radius: 6) }
        }

        switch stretch {
        case .walkToTrain: return [named(option.legs[0].origin)] + (plan.start.map(walk) ?? [])
        case .train(let leg): return trains(option.legs[leg...leg])
        case .change(let leg): return [named(option.legs[leg - 1].destination), named(option.legs[leg].origin)]
        case .walkFromTrain: return [named(option.legs[option.legs.count - 1].destination)] + (plan.finish.map(walk) ?? [])
        case .whole:
            let ends = [now < plan.departure ? plan.start : nil, plan.finish].compactMap(\.self)
            return trains(option.legs[...]) + ends.map { MapMark($0.place.coordinate, radius: 15) }
        }
    }

    /// Track running southwest to northeast leaves the lower right clear; northwest to southeast, the upper.
    private func nameSide(of station: Station, among stations: [Station]) -> StationMark.NameSide {
        let index = stations.firstIndex(of: station)!
        let before = stations[max(0, index - 1)], after = stations[min(stations.count - 1, index + 1)]
        let run = after.coordinate.offset(from: before.coordinate)
        return run.east * run.north >= 0 ? .below : .above
    }
}

/// The room a Station's name takes, in points right of and up from an origin.
private struct NameBox {
    let left, right, bottom, top: Double

    init(_ station: Station, side: StationMark.NameSide, from origin: Coordinate, metresPerPoint: Double, textSize: Double) {
        let (east, north) = station.coordinate.offset(from: origin)
        let height = textSize * 1.3
        left = east / metresPerPoint
        // Station names in Helvetica average 0.50 to 0.52 a letter, measured from a screenshot.
        right = left + Double(station.name.count) * textSize * 0.54
        bottom = north / metresPerPoint - (side == .below ? height : 0)
        top = bottom + height
    }

    func overlaps(_ other: NameBox) -> Bool {
        left < other.right && other.left < right && bottom < other.top && other.bottom < top
    }
}

private extension Array where Element: Hashable {
    /// Each element once, where it first appears.
    var unique: [Element] {
        var seen: Set<Element> = []
        return filter { seen.insert($0).inserted }
    }
}
