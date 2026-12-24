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

    private let variant = UserDefaults.standard.integer(forKey: "variant")
    @Namespace private var scope
    @State private var position = MapCameraPosition.automatic
    /// Map points across the view, to within a few percent.
    @State private var visibleWidth: Double?
    @State private var motion = Motion()
    @GestureState private var isTouched = false
    @GestureState private var isPinched = false
    @ScaledMetric(relativeTo: .caption) private var textSize = 13.0
    @Environment(\.palette) private var palette

    private static let timeAlone: Duration = .seconds(1)
    /// Longer after the location button, which you tapped to look at where you are.
    private static let timeWithYou: Duration = .seconds(10)

    var body: some View {
        GeometryReader { geometry in
            let frame = frame(in: geometry.size)
            let mapPointsPerPoint = (visibleWidth ?? frame.width) / max(1, geometry.size.width)
            let latitude = ride.option.legs[0].origin.coordinate.latitude
            map(metresPerPoint: mapPointsPerPoint / MKMapPointsPerMeterAtLatitude(latitude))
                .modifier(Raised(variant: variant, inset: geometry.safeAreaInsets.top))
                .overlay(alignment: .topTrailing) {
                    if variant == 1 { MapUserLocationButton(scope: scope).buttonBorderShape(.circle).padding(16) }
                    if variant == 3 { MapUserLocationButton(scope: scope).buttonBorderShape(.circle).controlSize(.large).padding(16) }
                }
                .mapScope(scope)
                .onMapCameraChange(frequency: .continuous) {
                    motion.lastMove = .now
                    // Panning only shifts the names, so they're laid out again only for a zoom.
                    if abs($0.rect.width / (visibleWidth ?? frame.width) - 1) > 0.03 { visibleWidth = $0.rect.width }
                }
                .simultaneousGesture(DragGesture(minimumDistance: 0).updating($isTouched) { _, isTouched, _ in isTouched = true })
                .simultaneousGesture(MagnifyGesture().updating($isPinched) { _, isPinched, _ in isPinched = true })
                .onChange(of: Fit(size: geometry.size, frame: [frame.minX, frame.minY, frame.width, frame.height]), initial: true) { old, new in
                    // Moving the panel asks for a new fit, even if you'd moved the map.
                    let isResized = old.size != new.size
                    guard isResized ? !isTouched && !isPinched : !position.positionedByUser else { return }
                    withAnimation(isResized ? .snappy : nil) { position = .rect(frame) }
                }
                .task(id: Attention(isTouched: isTouched || isPinched, isMoved: position.positionedByUser, followsYou: position.followsUserLocation)) {
                    guard !isTouched, !isPinched else { return }
                    if position.followsUserLocation {
                        try? await Task.sleep(for: Self.timeWithYou)
                    } else if position.positionedByUser {
                        // From when it stops, since a flick glides on after the finger lifts.
                        motion.lastMove = .now
                        while !Task.isCancelled, .now < motion.lastMove + Self.timeAlone {
                            try? await Task.sleep(until: motion.lastMove + Self.timeAlone, clock: .continuous)
                        }
                    } else {
                        return
                    }
                    guard !Task.isCancelled else { return }
                    // Framed again, because the clock has moved on since the wait began.
                    withAnimation { position = .rect(self.frame(in: geometry.size)) }
                }
        }
    }

    private func map(metresPerPoint: Double) -> some View {
        let train = ride.trainPosition(at: commute.now, realtime: commute.realtime, schedule: commute.schedule)
        let journey = commute.journey(ride)
        // Smaller than this, a Place's pin only covers its Station.
        let ends = [journey.start, journey.finish].compactMap { $0 }.filter { end in
            guard let station = commute.schedule.station(end.place.station) else { return false }
            return end.place.coordinate.metres(to: station.coordinate) > 40 * metresPerPoint
        }
        // North stays up, which the sides the names go on depend on.
        return Map(position: $position, interactionModes: [.pan, .zoom], scope: scope) {
            track
            walks(to: ends).annotationTitles(.hidden)
            stations(metresPerPoint: metresPerPoint, train: train).annotationTitles(.hidden)
            if let train {
                Annotation("Your train", coordinate: CLLocationCoordinate2D(train.coordinate)) {
                    TrainMarker(train: train, color: palette.line(currentLine), ring: palette.ring)
                }
                .annotationTitles(.hidden)
            }
            UserAnnotation()
        }
        .mapStyle(.standard(emphasis: .muted, pointsOfInterest: .excludingAll))
        .mapControls { if variant != 1, variant != 3 { MapUserLocationButton() } }
        .overlay(alignment: .bottomTrailing) {
            if let train, !train.isLive {
                Text("Train position estimated").font(.caption2).foregroundStyle(.secondary).padding(10)
            }
        }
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
        ForEach(Array(ride.option.legs.enumerated()), id: \.offset) { _, leg in
            let track = commute.schedule.path(of: leg).points.map(CLLocationCoordinate2D.init)
            MapPolyline(coordinates: track).stroke(palette.ring, lineWidth: 12).mapOverlayLevel(level: .aboveLabels)
            MapPolyline(coordinates: track).stroke(palette.line(leg.line), lineWidth: 9).mapOverlayLevel(level: .aboveLabels)
        }
    }

    @MapContentBuilder private func walks(to ends: [Journey.End]) -> some MapContent {
        ForEach(ends, id: \.self) { end in
            MapPolyline(coordinates: end.place.walk.path.map(CLLocationCoordinate2D.init))
                .stroke(palette.text, style: StrokeStyle(lineWidth: 4, lineCap: .round, dash: [1, 7]))
                .mapOverlayLevel(level: .aboveLabels)
            Annotation(end.kind.name, coordinate: CLLocationCoordinate2D(end.place.coordinate)) {
                Image(systemName: end.kind.symbol)
                    .font(.caption)
                    .foregroundStyle(palette.ground)
                    .frame(width: 26, height: 26)
                    .background(palette.next, in: .rect(cornerRadius: 6))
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

    private var currentLine: String {
        switch ride.progress(at: commute.now) {
        case .riding(let leg, _, _), .changing(_, let leg): ride.option.legs[leg].line
        case .waiting, .arrived: ride.option.legs[0].line
        }
    }

    /// The stretch still to go, as large as it fits clear of the buttons. It can run up beside the back
    /// button, above the safe area.
    private func frame(in size: CGSize) -> MKMapRect {
        let journey = commute.journey(ride), width = Double(size.width), height = Double(size.height)
        var marks = ride.mapMarks(at: commute.now, schedule: commute.schedule, textSize: textSize)
        if let finish = journey.finish { marks.append(MapMark(finish.place.coordinate, radius: 15)) }
        if let start = journey.start, commute.now < journey.departure { marks.append(MapMark(start.place.coordinate, radius: 15)) }

        // Neither SwiftUI nor MapKit says where these are, so they're measured from screenshots.
        var covers = [
            MapBox(left: 0, top: -60, right: 68, bottom: -2), // back button
            MapBox(left: width - 68, top: 8, right: width, bottom: 68), // location button
            MapBox(left: 0, top: height - 32, right: 104, bottom: height), // Apple Maps and Legal
        ]
        if isTitled { covers.append(MapBox(left: width / 2 - 100, top: -60, right: width / 2 + 100, bottom: -2)) }
        if let train = ride.trainPosition(at: commute.now, realtime: commute.realtime, schedule: commute.schedule), !train.isLive {
            covers.append(MapBox(left: width - 160, top: height - 32, right: width, bottom: height)) // "Train position estimated"
        }
        // The status bar ends about 50 above the safe area, which starts under the navigation bar.
        let fit = MapFit(marks, in: MapBox(left: 8, top: -50, right: width - 8, bottom: height - 6), clearOf: covers, leastMetres: 600)
        let world = MKMapSize.world.width
        let lift = variant == 1 || variant == 3 || variant == 4 ? 54.0 : 0
        return MKMapRect(x: fit.left * world, y: (fit.top - lift * fit.scale) * world, width: max(1, width) * fit.scale * world, height: max(1, height + lift) * fit.scale * world)
    }
}

private struct Raised: ViewModifier {
    let variant: Int
    let inset: CGFloat
    func body(content: Content) -> some View {
        switch variant {
        case 1, 3, 4: content.safeAreaPadding(.top, max(0, inset - 54)).ignoresSafeArea(.container, edges: .top)
        case 2: if #available(iOS 26, *) { content.scrollEdgeEffectHidden(true, for: .top) } else { content }
        default: content
        }
    }
}

/// When the camera last moved. Not observed, or every frame of a pan would draw the map again.
private final class Motion {
    var lastMove = ContinuousClock.now
}

/// The space the panel leaves for the map, and what to show in it.
private struct Fit: Equatable {
    let size: CGSize
    let frame: [Double]
}

/// What you're doing with the map. A change starts the wait to go back to the Train again.
private struct Attention: Equatable {
    let isTouched: Bool
    let isMoved: Bool
    let followsYou: Bool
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
            Image(systemName: "tram.fill")
                .font(.system(size: 13))
                .foregroundStyle(train.isLive ? .white : color)
                .frame(width: 26, height: 26)
                .background(train.isLive ? color : ring, in: .circle)
                .overlay { Circle().stroke(train.isLive ? ring : color, lineWidth: 2.5) }
        }
        .shadow(color: .black.opacity(0.3), radius: 2)
        .accessibilityElement()
        .accessibilityLabel(train.isLive ? "Your train" : "Your train, about here")
    }
}

private extension MKMapRect {
    var corners: [MKMapPoint] {
        [MKMapPoint(x: minX, y: minY), MKMapPoint(x: maxX, y: minY), MKMapPoint(x: maxX, y: maxY), MKMapPoint(x: minX, y: maxY)]
    }
}
