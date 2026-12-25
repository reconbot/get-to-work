import Foundation

/// A rectangle on the screen, in points right of and down from an origin.
public struct MapBox: Sendable, Hashable {
    public let left, top, right, bottom: Double

    public init(left: Double, top: Double, right: Double, bottom: Double) {
        (self.left, self.top, self.right, self.bottom) = (left, top, right, bottom)
    }
}

/// Something to keep in view on the map, and the room it takes around where it is.
public struct MapMark: Sendable, Hashable {
    public let coordinate: Coordinate
    public let box: MapBox

    public init(coordinate: Coordinate, box: MapBox) {
        (self.coordinate, self.box) = (coordinate, box)
    }

    public init(_ coordinate: Coordinate, radius: Double) {
        self.init(coordinate: coordinate, box: MapBox(left: -radius, top: -radius, right: radius, bottom: radius))
    }
}

/// The closest view of some marks, north up, that keeps them clear of what covers the map.
/// In Web Mercator, as MapKit draws, with the world 1 wide.
public struct MapFit: Sendable, Hashable {
    /// How much of the world a point on the screen covers.
    public let scale: Double
    /// Where in the world the screen's origin is.
    public let left, top: Double

    /// - Parameters:
    ///   - leastMetres: the least the room's shorter side shows, or one Station would be only a street corner.
    public init(_ marks: [MapMark], in room: MapBox, clearOf covers: [MapBox], leastMetres: Double) {
        let latitude = marks.first?.coordinate.latitude ?? 0
        let shorter = max(1, min(room.right - room.left, room.bottom - room.top))
        let least = leastMetres / (40_075_017 * cos(latitude * .pi / 180)) / shorter
        // Names can be too long for the room at any scale. The places still have to fit.
        let bare = marks.map { mark in
            let box = mark.box
            return MapMark(coordinate: mark.coordinate, box: MapBox(left: max(-12, box.left), top: max(-12, box.top), right: min(12, box.right), bottom: min(12, box.bottom)))
        }
        self = Self.closest(marks, in: room, clearOf: covers, least: least)
            ?? Self.closest(bare, in: room, clearOf: covers, least: least)
            ?? Self.centered(marks, in: room, least: least)
    }

    private init(scale: Double, left: Double, top: Double) {
        (self.scale, self.left, self.top) = (scale, left, top)
    }

    public func point(of coordinate: Coordinate) -> (x: Double, y: Double) {
        let (x, y) = Self.project(coordinate)
        return ((x - left) / scale, (y - top) / scale)
    }

    private static func project(_ coordinate: Coordinate) -> (x: Double, y: Double) {
        (coordinate.longitude / 360 + 0.5, 0.5 - asinh(tan(coordinate.latitude * .pi / 180)) / (2 * .pi))
    }

    private static func centered(_ marks: [MapMark], in room: MapBox, least: Double) -> MapFit {
        let places = marks.map { project($0.coordinate) }
        let xs = places.map(\.x), ys = places.map(\.y)
        let minX = xs.min() ?? 0.5, maxX = xs.max() ?? 0.5, minY = ys.min() ?? 0.5, maxY = ys.max() ?? 0.5
        let scale = max(least, (maxX - minX) / max(1, room.right - room.left), (maxY - minY) / max(1, room.bottom - room.top))
        return MapFit(scale: scale, left: (minX + maxX) / 2 - (room.left + room.right) / 2 * scale, top: (minY + maxY) / 2 - (room.top + room.bottom) / 2 * scale)
    }

    /// Zooms out from the closest the places alone allow until everything has a clear spot.
    private static func closest(_ marks: [MapMark], in room: MapBox, clearOf covers: [MapBox], least: Double) -> MapFit? {
        guard !marks.isEmpty else { return nil }
        let start = centered(marks, in: room, least: least)
        var scale = start.scale
        for _ in 0..<120 {
            let boxes = marks.map { mark in
                let (x, y) = project(mark.coordinate)
                let right = (x - start.left) / scale, down = (y - start.top) / scale
                return MapBox(left: right + mark.box.left, top: down + mark.box.top, right: right + mark.box.right, bottom: down + mark.box.bottom)
            }
            if let shift = clearShift(of: boxes, in: room, clearOf: covers) {
                return MapFit(scale: scale, left: start.left - shift.x * scale, top: start.top - shift.y * scale)
            }
            scale *= 1.03
        }
        return nil
    }

    /// How far to move the boxes, together, to be in the room and clear: the spot nearest its middle.
    private static func clearShift(of boxes: [MapBox], in room: MapBox, clearOf covers: [MapBox]) -> (x: Double, y: Double)? {
        let minX = room.left - boxes.map(\.left).min()!, maxX = room.right - boxes.map(\.right).max()!
        let minY = room.top - boxes.map(\.top).min()!, maxY = room.bottom - boxes.map(\.bottom).max()!
        guard minX <= maxX, minY <= maxY else { return nil }
        let middle = (x: (minX + maxX) / 2, y: (minY + maxY) / 2)

        var best: (x: Double, y: Double)?, bestDistance = Double.infinity
        for y in [minY, maxY, middle.y] + Array(stride(from: minY, to: maxY, by: 4)) {
            // The moves right that would put a box under a cover.
            let blocked = boxes.flatMap { box in
                covers.filter { box.top + y < $0.bottom && $0.top < box.bottom + y }.map { (from: $0.left - box.right, to: $0.right - box.left) }
            }
            var right = middle.x, left = middle.x
            for span in blocked.sorted(by: { $0.from < $1.from }) where span.from < right && right < span.to { right = span.to }
            for span in blocked.sorted(by: { $0.to > $1.to }) where span.from < left && left < span.to { left = span.from }
            for x in [left, right] where x >= minX && x <= maxX {
                let distance = hypot(x - middle.x, y - middle.y)
                if distance < bestDistance { (best, bestDistance) = ((x, y), distance) }
            }
        }
        return best
    }
}
