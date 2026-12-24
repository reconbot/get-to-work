import Foundation

/// The course of a track or a walk, for the map.
public struct LinePath: Sendable, Hashable {
    public let points: [Coordinate]

    public init(_ points: [Coordinate]) { self.points = points }

    /// The part from the point nearest `start` to the point nearest `end`, in that order whichever
    /// way the path was drawn.
    func between(_ start: Coordinate, _ end: Coordinate) -> LinePath {
        guard let from = nearest(to: start), let to = nearest(to: end) else { return LinePath([start, end]) }
        let isForward = (from.segment, from.along) <= (to.segment, to.along)
        let (first, last) = isForward ? (from, to) : (to, from)
        let inside = first.segment < last.segment ? Array(points[(first.segment + 1)...last.segment]) : []
        let part = [first.point] + inside + [last.point]
        return LinePath(isForward ? part : part.reversed())
    }

    /// The same course, drawn so that `start` comes before `end`.
    func directed(from start: Coordinate, to end: Coordinate) -> LinePath {
        guard let from = nearest(to: start), let to = nearest(to: end) else { return self }
        return (from.segment, from.along) <= (to.segment, to.along) ? self : LinePath(points.reversed())
    }

    /// Which way the path runs where it's nearest `target`, in degrees clockwise from north.
    func bearing(at target: Coordinate) -> Double? {
        guard let segment = nearest(to: target)?.segment else { return nil }
        let run = points[segment + 1].offset(from: points[segment])
        return atan2(run.east, run.north) * 180 / .pi
    }

    /// The point `fraction` of the way along, by distance.
    func point(at fraction: Double) -> Coordinate? {
        guard var here = points.first else { return nil }
        let lengths = zip(points, points.dropFirst()).map { $0.metres(to: $1) }
        var left = lengths.reduce(0, +) * min(1, max(0, fraction))
        for (next, length) in zip(points.dropFirst(), lengths) {
            if left < length { return here.toward(next, left / length) }
            left -= length
            here = next
        }
        return here
    }

    func distance(to target: Coordinate) -> Double {
        nearest(to: target)?.point.metres(to: target) ?? .infinity
    }

    private func nearest(to target: Coordinate) -> (segment: Int, along: Double, point: Coordinate)? {
        var best: (segment: Int, along: Double, point: Coordinate)?
        var bestDistance = Double.infinity
        for (segment, (from, to)) in zip(points, points.dropFirst()).enumerated() {
            let end = to.offset(from: from), here = target.offset(from: from)
            let lengthSquared = end.east * end.east + end.north * end.north
            let along = lengthSquared > 0 ? min(1, max(0, (here.east * end.east + here.north * end.north) / lengthSquared)) : 0
            let point = from.toward(to, along)
            let distance = point.metres(to: target)
            if distance < bestDistance { (best, bestDistance) = ((segment, along, point), distance) }
        }
        return best
    }

    /// Drops points that move the line less than `tolerance` metres (Douglas-Peucker).
    func simplified(tolerance: Double) -> LinePath {
        guard points.count > 2 else { return self }
        var keeps = [Bool](repeating: false, count: points.count)
        keeps[0] = true
        keeps[points.count - 1] = true
        var spans = [(0, points.count - 1)]
        while let (first, last) = spans.popLast() {
            guard last - first > 1 else { continue }
            let chord = LinePath([points[first], points[last]])
            var furthest = (index: 0, distance: tolerance)
            for index in (first + 1)..<last {
                let distance = chord.nearest(to: points[index])!.point.metres(to: points[index])
                if distance > furthest.distance { furthest = (index, distance) }
            }
            guard furthest.index > 0 else { continue }
            keeps[furthest.index] = true
            spans += [(first, furthest.index), (furthest.index, last)]
        }
        return LinePath(zip(points, keeps).filter(\.1).map(\.0))
    }
}

private extension Coordinate {
    func toward(_ other: Coordinate, _ fraction: Double) -> Coordinate {
        Coordinate(latitude: latitude + (other.latitude - latitude) * fraction,
                   longitude: longitude + (other.longitude - longitude) * fraction)
    }
}

extension Schedule {
    /// The track a leg runs on, between its two Stations. Straight lines between its calls when the
    /// Schedule doesn't say.
    public func path(of leg: Option.Leg) -> LinePath {
        guard let whole = trainPath(of: leg) else { return LinePath(leg.calls.map(\.station.coordinate)) }
        return whole.between(leg.origin.coordinate, leg.destination.coordinate)
    }

    /// All the track a leg's Train covers, before you board and after you get off too.
    func trainPath(of leg: Option.Leg) -> LinePath? {
        guard let number = numbers.firstIndex(of: leg.train).map(UInt16.init),
              let origin = index(of: leg.origin.id).map(UInt16.init), let destination = index(of: leg.destination.id).map(UInt16.init),
              let train = (0..<trains.count).first(where: { train in
                  guard trains.number[train] == number else { return false }
                  let stations = calls.station[trains.calls(of: train)]
                  return stations.contains(origin) && stations.contains(destination)
              })
        else { return nil }
        let path = paths[Int(trains.path[train])]
        return path.points.count > 1 ? path : nil
    }
}
