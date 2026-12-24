@testable import CommuteCore
import Foundation
import Testing

/// An iPhone's map with the panel up, in points: the safe area starts under the back button.
@Suite struct MapFitTests {
    let room = MapBox(left: 8, top: -50, right: 394, bottom: 175)
    let backButton = MapBox(left: 0, top: -60, right: 68, bottom: -2)
    let locationButton = MapBox(left: 334, top: 8, right: 394, bottom: 68)
    let legal = MapBox(left: 0, top: 149, right: 104, bottom: 181)
    var covers: [MapBox] { [backButton, locationButton, legal] }

    let dot = MapBox(left: -12, top: -12, right: 12, bottom: 12)
    /// A Station with a name of about a dozen letters.
    let named = MapBox(left: -12, top: -12, right: 110, bottom: 17)

    func mark(_ latitude: Double, _ longitude: Double, _ box: MapBox) -> MapMark {
        MapMark(coordinate: Coordinate(latitude: latitude, longitude: longitude), box: box)
    }

    func boxes(_ fit: MapFit, _ marks: [MapMark]) -> [MapBox] {
        marks.map { mark in
            let point = fit.point(of: mark.coordinate)
            return MapBox(left: point.x + mark.box.left, top: point.y + mark.box.top, right: point.x + mark.box.right, bottom: point.y + mark.box.bottom)
        }
    }

    func isClear(_ fit: MapFit, _ marks: [MapMark]) -> Bool {
        boxes(fit, marks).allSatisfy { box in
            box.left >= room.left - 0.01 && box.right <= room.right + 0.01 && box.top >= room.top - 0.01 && box.bottom <= room.bottom + 0.01
                && !covers.contains { box.left < $0.right - 0.01 && $0.left < box.right - 0.01 && box.top < $0.bottom - 0.01 && $0.top < box.bottom - 0.01 }
        }
    }

    @Test func aRouteNorthFillsTheHeightBesideTheBackButton() {
        let marks = [mark(40.7528, -73.9772, named), mark(40.9898, -73.8086, named)]
        let fit = MapFit(marks, in: room, clearOf: covers, leastMetres: 600)
        let height = fit.point(of: marks[0].coordinate).y - fit.point(of: marks[1].coordinate).y
        #expect(isClear(fit, marks))
        // The room is 225 high, and the dots and the lower name take 29.
        #expect(height > 180)
    }

    @Test(arguments: [
        [(40.7528, -73.9772), (40.8052, -73.9390)], // Grand Central to Harlem
        [(40.7528, -73.9772), (41.2971, -72.9266)], // to New Haven, wider than high
        [(40.7528, -73.9772), (41.7061, -73.9378)], // to Poughkeepsie, almost due north
        [(41.0127, -73.6246), (40.9127, -73.8372), (40.7528, -73.9772)],
        [(41.0, -74.0), (40.8, -73.7)], // northwest to southeast
    ])
    func endsAndTheirNamesStayClear(route: [(Double, Double)]) {
        let marks = route.map { mark($0.0, $0.1, named) }
        #expect(isClear(MapFit(marks, in: room, clearOf: covers, leastMetres: 600), marks))
    }

    @Test func oneStationIsShownWithTheStreetsAround() {
        let marks = [mark(40.7528, -73.9772, named)]
        let fit = MapFit(marks, in: room, clearOf: covers, leastMetres: 600)
        let north = fit.point(of: Coordinate(latitude: 40.7528 + 600 / 111_320, longitude: -73.9772))
        #expect(isClear(fit, marks))
        #expect(abs(fit.point(of: marks[0].coordinate).y - north.y - 225) < 5)
    }

    @Test func namesTooLongForTheRoomDontHideTheStations() {
        let long = MapBox(left: -12, top: -12, right: 600, bottom: 17)
        let marks = [mark(40.7528, -73.9772, long), mark(40.9898, -73.8086, long)]
        let fit = MapFit(marks, in: room, clearOf: covers, leastMetres: 600)
        #expect(isClear(fit, marks.map { MapMark(coordinate: $0.coordinate, box: dot) }))
    }

    @Test func noRoomYetStillGivesAFrame() {
        let fit = MapFit([mark(40.7528, -73.9772, named)], in: MapBox(left: 8, top: -50, right: -8, bottom: -6), clearOf: covers, leastMetres: 600)
        #expect(fit.scale.isFinite && fit.scale > 0 && fit.left.isFinite && fit.top.isFinite)
    }
}
