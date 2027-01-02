import CommuteCore
import MapKit
import SwiftUI

/// The Journey on a map: the track, the Stations still to come and the Train, and the Walks once
/// they're big enough to see. The lines come from the device, so they still draw when the map
/// behind them can't load.
struct JourneyMap: View {
    let commute: Commute
    let ride: Ride
    /// Whether the navigation bar has a title to keep clear of.
    let isTitled: Bool
    /// What to fill the map with.
    let stretch: Stretch
    /// How much of the bottom the panel covers, once it's at rest.
    let panelHeight: CGFloat

    @ScaledMetric(relativeTo: .caption) private var textSize = 13.0
    /// Whether the panel has been measured, which changes its height just after it appears.
    @State private var isSettled = false

    var body: some View {
        // Found once here, not each time the map zooms.
        let tracks = ride.option.legs.map { Track(line: $0.line, points: commute.schedule.path(of: $0).points.map(CLLocationCoordinate2D.init)) }
        GeometryReader { geometry in
            let frame = frame(in: CGSize(width: geometry.size.width, height: geometry.size.height - panelHeight))
            MovingMap(commute: commute, ride: ride, tracks: tracks, textSize: textSize, size: geometry.size, insets: geometry.safeAreaInsets,
                      view: MapView(left: frame.minX, top: frame.minY, width: frame.width, panelHeight: panelHeight), glides: isSettled)
        }
        .task {
            try? await Task.sleep(for: .milliseconds(500))
            isSettled = true
        }
    }

    /// The stretch to show, as large as it fits clear of the buttons.
    private func frame(in size: CGSize) -> MKMapRect {
        let plan = commute.plan(ride), width = Double(size.width), height = Double(size.height)
        let marks = ride.mapMarks(of: stretch, plan: plan, at: commute.now, schedule: commute.schedule, textSize: textSize)

        // Neither SwiftUI nor MapKit says where these are, so they're measured from screenshots.
        var covers = [
            MapBox(left: 0, top: -60, right: 68, bottom: -2), // search or the back button
            MapBox(left: 0, top: height - 32, right: 104, bottom: height), // Apple Maps and Legal
        ]
        if isTitled { covers.append(MapBox(left: width / 2 - 100, top: -60, right: width / 2 + 100, bottom: -2)) }
        if let train = ride.trainPosition(at: commute.now, realtime: commute.realtime, schedule: commute.schedule), !train.isLive {
            let scale = textSize / 13
            covers.append(MapBox(left: width - 160 * scale, top: height - 32 * scale, right: width, bottom: height)) // "Train position estimated"
        }
        // MapKit fades annotations under the navigation bar, whatever the safe area. The track isn't faded.
        // In screenshots on iOS 26, Stations are solid up to about 6 above the safe area, plus 12 for the dot's margin.
        let fit = MapFit(marks, in: MapBox(left: 8, top: -18, right: width - 8, bottom: height - 6), clearOf: covers, leastMetres: 600)
        let world = MKMapSize.world.width
        return MKMapRect(x: fit.left * world, y: fit.top * world, width: max(1, width) * fit.scale * world, height: max(1, height) * fit.scale * world)
    }
}

/// One Train's part of the way.
private struct Track {
    let line: String
    let points: [CLLocationCoordinate2D]
}

/// What the map shows, and the panel it shows it above.
private struct MapView: Equatable {
    /// In map points. The height follows from the space there.
    let left, top, width: Double
    let panelHeight: CGFloat

    /// The same view when the map leaves room for a panel of another height.
    func rect(in size: CGSize, above panelHeight: CGFloat) -> MKMapRect {
        MKMapRect(x: left, y: top, width: width, height: width * max(1, size.height - panelHeight) / max(1, size.width))
    }
}

/// Glides from view to view in one MapKit animation. Moving the camera a step at a time instead leaves the
/// track missing for seconds after a zoom out.
private struct MovingMap: View {
    let commute: Commute
    let ride: Ride
    let tracks: [Track]
    let textSize: Double
    let size: CGSize
    let insets: EdgeInsets
    let view: MapView
    let glides: Bool

    @State private var position = MapCameraPosition.automatic
    /// The room MapKit leaves for the panel. It follows once a glide lands, because MapKit cuts to the new
    /// camera when this changes along with it.
    @State private var clearHeight: CGFloat?
    /// Map points across the view, to within a few percent.
    @State private var visibleWidth: Double?
    @State private var motion = Motion()
    @GestureState private var isTouched = false
    @GestureState private var isPinched = false
    @Environment(\.palette) private var palette

    var body: some View {
        let mapPointsPerPoint = (visibleWidth ?? view.width) / max(1, size.width)
        let latitude = ride.option.legs[0].origin.coordinate.latitude
        map(metresPerPoint: mapPointsPerPoint / MKMapPointsPerMeterAtLatitude(latitude))
            .onMapCameraChange(frequency: .continuous) {
                motion.lastMove = .now
                // Panning only shifts the names, so they're laid out again only for a zoom.
                if abs($0.rect.width / (visibleWidth ?? view.width) - 1) > 0.03 { visibleWidth = $0.rect.width }
            }
            .simultaneousGesture(DragGesture(minimumDistance: 0).updating($isTouched) { _, isTouched, _ in isTouched = true })
            .simultaneousGesture(MagnifyGesture().updating($isPinched) { _, isPinched, _ in isPinched = true })
            .safeAreaPadding(.bottom, clearHeight ?? view.panelHeight)
            // The panel's animation would move the room for it too.
            .transaction(value: view) { $0.animation = nil }
            .onChange(of: view, initial: true) { show() }
            .onChange(of: size) { show() }
            // SwiftUI skips a change that follows others in one frame. A foldable iPhone first lays the panel out in a
            // narrow window, so without this the map keeps room for one far too tall.
            .onChange(of: glides) { land() }
            .task(id: view) {
                guard glides else { return }
                // What `.snappy` takes, and longer when the phone is busy.
                try? await Task.sleep(for: .milliseconds(600))
                await stop(for: .milliseconds(200))
                if !Task.isCancelled { land() }
            }
            .task(id: Room(size: size, insets: insets)) {
                guard glides else { return }
                try? await Task.sleep(for: .milliseconds(600))
                await stop(for: .milliseconds(200))
                if !Task.isCancelled { await settle() }
            }
            .task(id: Attention(isTouched: isTouched || isPinched, isMoved: position.positionedByUser)) {
                guard !isTouched, !isPinched, position.positionedByUser else { return }
                // From when it stops, since a flick glides on after the finger lifts.
                motion.lastMove = .now
                await stop(for: .seconds(1))
                guard !Task.isCancelled else { return }
                withAnimation { position = .rect(motion.rect) }
            }
    }

    private func map(metresPerPoint: Double) -> some View {
        let train = ride.trainPosition(at: commute.now, realtime: commute.realtime, schedule: commute.schedule)
        let plan = commute.plan(ride)
        // Smaller than this, a Place's pin only covers its Station.
        let ends = [plan.start, plan.finish].compactMap { $0 }.filter { end in
            guard let station = commute.schedule.station(end.place.station) else { return false }
            return end.place.coordinate.metres(to: station.coordinate) > 40 * metresPerPoint
        }
        // North stays up, which the sides the names go on depend on.
        return Map(position: $position, interactionModes: [.pan, .zoom]) {
            track
            walks(to: ends, metresPerPoint: metresPerPoint).annotationTitles(.hidden)
            stations(metresPerPoint: metresPerPoint, train: train).annotationTitles(.hidden)
            if let train {
                Annotation("The train", coordinate: CLLocationCoordinate2D(train.coordinate)) {
                    TrainMarker(train: train, symbol: currentLeg.symbol, color: palette.line(currentLeg.line), ring: palette.ring)
                }
                .annotationTitles(.hidden)
            }
            UserAnnotation()
        }
        .mapStyle(.standard(emphasis: .muted, pointsOfInterest: .excludingAll))
        // Empty, or MapKit adds its own.
        .mapControls {}
        .overlay(alignment: .bottomTrailing) {
            if let train, !train.isLive {
                Text("Train position estimated").font(.caption2).foregroundStyle(.secondary).padding(10)
            }
        }
    }

    /// Waits until the camera has been still for as long as that.
    private func stop(for time: Duration) async {
        while !Task.isCancelled, .now < motion.lastMove + time {
            try? await Task.sleep(until: motion.lastMove + time, clock: .continuous)
        }
    }

    private func show() {
        guard glides else { return land() }
        motion.rect = view.rect(in: size, above: clearHeight ?? view.panelHeight)
        // Once you've moved the map, it comes back by itself.
        guard !position.positionedByUser else { return }
        // The panel's own animation, so they move as one.
        withAnimation(.snappy) { position = .rect(motion.rect) }
    }

    /// Changes the room for the panel and what fills it together, which leaves the map where it is.
    private func land() {
        motion.rect = view.rect(in: size, above: view.panelHeight)
        withTransaction(Transaction(animation: nil)) {
            clearHeight = view.panelHeight
            if !position.positionedByUser { position = .rect(motion.rect) }
        }
        // At once, or MapKit may draw a frame of the new view in the old room, far zoomed out.
        UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first?.layoutIfNeeded()
    }

    /// Fits the map again once the screen has changed under it. MapKit can keep the edges the screen had halfway
    /// through folding, and draw the track off its Stations, until the camera moves. The same camera again isn't a move.
    private func settle() async {
        land()
        guard !position.positionedByUser else { return }
        let hair = motion.rect.width * 0.001
        position = .rect(motion.rect.insetBy(dx: hair, dy: hair))
        try? await Task.sleep(for: .milliseconds(50))
        if !Task.isCancelled, !position.positionedByUser { position = .rect(motion.rect) }
    }

    // In parts, which the compiler can type-check in reasonable time.

    @MapContentBuilder private var track: some MapContent {
        // MapKit has no way to turn off town names and road numbers, so this fades them.
        // Polygons draw over lines on the same level, so most of the fading is a level below the track.
        MapPolygon(points: MKMapRect.world.corners)
            .foregroundStyle(Color(.systemBackground).opacity(0.45))
            .mapOverlayLevel(level: .aboveRoads)
        MapPolygon(points: MKMapRect.world.corners)
            .foregroundStyle(Color(.systemBackground).opacity(0.25))
            .mapOverlayLevel(level: .aboveLabels)
        ForEach(Array(tracks.enumerated()), id: \.offset) { _, track in
            MapPolyline(coordinates: track.points).stroke(palette.ring, lineWidth: 8).mapOverlayLevel(level: .aboveLabels)
            MapPolyline(coordinates: track.points).stroke(palette.line(track.line), lineWidth: 5).mapOverlayLevel(level: .aboveLabels)
        }
    }

    @MapContentBuilder private func walks(to ends: [Plan.End], metresPerPoint: Double) -> some MapContent {
        ForEach(ends, id: \.self) { end in
            // Not a dashed MapPolyline: MapKit draws that as a picture, and stretches it into a blob when you zoom in.
            ForEach(LinePath(end.place.walk.path).dots(metresPerPoint: metresPerPoint)) { dot in
                Annotation("", coordinate: CLLocationCoordinate2D(dot.coordinate)) {
                    Circle().fill(palette.text).frame(width: 5, height: 5).allowsHitTesting(false).accessibilityHidden(true)
                }
            }
            // MapKit's own dot marks where you are.
            if !end.isHere {
                Annotation(end.name, coordinate: CLLocationCoordinate2D(end.place.coordinate)) {
                    Image(systemName: end.symbol)
                        .font(.caption)
                        .foregroundStyle(palette.ground)
                        .frame(width: 26, height: 26)
                        .background(palette.next, in: .rect(cornerRadius: 6))
                }
            }
        }
    }

    @MapContentBuilder private func stations(metresPerPoint: Double, train: TrainPosition?) -> some MapContent {
        ForEach(ride.stationMarks(at: commute.now, metresPerPoint: metresPerPoint, textSize: textSize)) { mark in
            // MapKit may draw a Station over the Train whatever their order here, so leave it out.
            let isUnderTrain = train.map { $0.coordinate.metres(to: mark.station.coordinate) < 16 * metresPerPoint } ?? false
            let coordinate = CLLocationCoordinate2D(mark.station.coordinate)
            if !isUnderTrain {
                Annotation(mark.station.name, coordinate: coordinate) { StationDot(mark: mark) }
            }
            if let side = mark.nameSide {
                Annotation(mark.station.name, coordinate: coordinate, anchor: side == .below ? .topLeading : .bottomLeading) {
                    Text(mark.station.name)
                        .font(.custom(mark.isEnd ? "HelveticaNeue-Bold" : "HelveticaNeue-Medium", fixedSize: textSize))
                        .foregroundStyle(palette.text)
                        .fixedSize()
                        .padding(.leading, isUnderTrain ? 20 : 13)
                        .accessibilityHidden(true)
                }
            }
        }
    }

    private var currentLeg: Option.Leg {
        switch ride.progress(at: commute.now) {
        case .riding(let leg, _, _), .changing(_, let leg): ride.option.legs[leg]
        case .waiting, .arrived: ride.option.legs[0]
        }
    }
}

/// Not observed, or every frame of a pan would draw the map again.
private final class Motion {
    /// When the camera last moved.
    var lastMove = ContinuousClock.now
    /// Where the map belongs now, which the clock can change while you look elsewhere.
    var rect = MKMapRect.world
}

/// The screen around the map. A change starts the wait to fit the map to it again.
private struct Room: Equatable {
    let size: CGSize
    let insets: EdgeInsets
}

/// What you're doing with the map. A change starts the wait to go back to the Train again.
private struct Attention: Equatable {
    let isTouched: Bool
    let isMoved: Bool
}

private struct StationDot: View {
    let mark: StationMark
    @Environment(\.palette) private var palette

    var body: some View {
        let size: CGFloat = mark.isEnd ? 17 : 6
        Circle()
            .fill(palette.next)
            .stroke(palette.ring, lineWidth: mark.isEnd ? 3 : 0)
            .frame(width: size, height: size)
    }
}

/// Points along the track. Filled in when the Realtime Feed says where the Train is, and an outline
/// when that's worked out from the Schedule.
private struct TrainMarker: View {
    let train: TrainPosition
    let symbol: String
    let color, ring: Color

    var body: some View {
        ZStack {
            if let bearing = train.bearing {
                Image(systemName: "arrowtriangle.up.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(train.isLive ? .white : color)
                    .frame(width: 44, height: 44, alignment: .top)
                    .rotationEffect(.degrees(bearing))
            }
            Image(systemName: symbol)
                .font(.system(size: 13))
                .foregroundStyle(train.isLive ? .white : color)
                .frame(width: 26, height: 26)
                .background(train.isLive ? color : ring, in: .circle)
                .overlay { Circle().stroke(train.isLive ? ring : color, lineWidth: 2.5) }
        }
        .shadow(color: .black.opacity(0.3), radius: 2)
        .accessibilityElement()
        .accessibilityLabel(train.isLive ? "The train" : "The train, about here")
    }
}

private extension MKMapRect {
    var corners: [MKMapPoint] {
        [MKMapPoint(x: minX, y: minY), MKMapPoint(x: maxX, y: minY), MKMapPoint(x: maxX, y: maxY), MKMapPoint(x: minX, y: maxY)]
    }
}
