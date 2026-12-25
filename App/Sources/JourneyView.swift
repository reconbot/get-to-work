import CommuteCore
import SwiftUI

/// A Journey door to door: the map, and a panel over it with when you arrive, which pulls up to show
/// every step on the way. It's the one you're on, or a preview of another that you can follow
/// from here.
struct JourneyView: View {
    let commute: Commute
    let ride: Ride
    @State private var isOpen = UserDefaults.standard.bool(forKey: "steps")
    @State private var closedHeight: CGFloat = 130
    /// How far up the panel is being pulled, while a finger is on it.
    @GestureState private var pull: CGFloat = 0
    @State private var showsPassed = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.palette) private var palette

    private var journey: Journey { commute.journey(ride) }
    private var isFollowing: Bool { commute.ride?.option == ride.option }

    var body: some View {
        GeometryReader { geometry in
            let openHeight = max(closedHeight, geometry.size.height * 0.75)
            let height = min(openHeight, max(closedHeight, (isOpen ? openHeight : closedHeight) + pull))
            ZStack(alignment: .bottom) {
                // For where the panel comes to rest, so the map moves once and not with the finger.
                JourneyMap(commute: commute, ride: ride, isTitled: !isFollowing)
                    .safeAreaPadding(.bottom, isOpen ? openHeight : closedHeight)
                    // The map animates to its new frame itself, which needs the final size straight away.
                    .animation(nil, value: isOpen)
                VStack(spacing: 0) {
                    closedPanel
                    // Only while it's in view, so VoiceOver doesn't read what's off the screen.
                    if height > closedHeight { steps }
                }
                .frame(height: height, alignment: .top)
                .frame(maxWidth: .infinity)
                .background {
                    palette.ground
                        .overlay(alignment: .top) { palette.text.frame(height: 3) }
                        .ignoresSafeArea(edges: .bottom)
                }
            }
            .foregroundStyle(palette.text)
            .animation(.snappy, value: isOpen)
            .animation(.snappy, value: pull == 0)
        }
        // The panel says the rest, but not which day a preview is for.
        .navigationTitle(isFollowing ? "" : ride.option.departure.day(from: commute.now))
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
    }

    /// What shows without pulling the panel up.
    private var closedPanel: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Over the summary and not in it, because that's a button itself.
            summary.overlay(alignment: .topTrailing) {
                if isFollowing { endButton.padding(.top, 19).padding(.trailing, 16) }
            }
            if !isFollowing {
                VStack(alignment: .leading, spacing: 6) {
                    Button("Follow this train") { commute.board(ride.option) }.buttonStyle(WideButtonStyle())
                    if commute.ride != nil {
                        Text("This ends the journey you're on now.").font(.helvetica(13)).foregroundStyle(palette.faint)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 12)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { closedHeight = $0 }
    }

    private static let endFont = Font.helvetica(17, bold: true)

    private var endButton: some View {
        EndJourneyButton(font: Self.endFont) {
            dismiss()
            commute.endRide()
        }
    }

    private var summary: some View {
        Button { isOpen.toggle() } label: {
            VStack(alignment: .leading, spacing: 4) {
                Capsule().fill(palette.past).frame(width: 36, height: 5).frame(maxWidth: .infinity).padding(.bottom, 4)
                HStack(spacing: 8) {
                    Text(commute.arrivalLine(ride), tightenedBy: 1).font(.helvetica(34, bold: true)).lineLimit(1).minimumScaleFactor(0.5)
                    // Keeps the space that the real one is drawn over.
                    if isFollowing {
                        Spacer(minLength: 0)
                        EndJourneyLabel(font: Self.endFont).frame(height: 0).hidden()
                    }
                }
                Text(commute.progressLine(ride)).font(.helvetica(17))
                Text(commute.delayLine(ride))
                    .font(.helvetica(15, bold: ride.mayMissChange))
                    .foregroundStyle(ride.mayMissChange ? palette.hurry : palette.faint)
                if isFollowing || !commute.isAhead(ride.option), let warning = commute.feedWarning { WarningLabel(text: warning).padding(.top, 4) }
            }
            .multilineTextAlignment(.leading)
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 12)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityHint(isOpen ? "Hides the steps" : "Shows every step")
        // Global, because the panel moves under the finger.
        .highPriorityGesture(DragGesture(minimumDistance: 10, coordinateSpace: .global)
            .updating($pull) { value, pull, _ in pull = -value.translation.height }
            .onEnded { value in
                if abs(value.predictedEndTranslation.height) > 60 { isOpen = value.predictedEndTranslation.height < 0 }
            })
    }

    /// The Journey as one line: dotted on foot, and each Train's own color.
    private var steps: some View {
        let stations = stationRows, passed = stations.prefix { $0.isPassed }
        // One or two are no longer than the row that would stand for them.
        let hidesPassed = passed.count > 2 && !showsPassed
        return ScrollView {
            VStack(spacing: 0) {
                if passed.isEmpty, let start = journey.start, let leaveBy = journey.leaveBy {
                    LineRow(mark: StopMark(kind: .place(start.kind)), above: .none, below: .walk) {
                        entry("Leave \(start.kind.rawValue) by", leaveBy, isMain: true)
                    }
                    walk(start.place.walk, to: ride.option.legs[0].origin.name)
                }
                if hidesPassed {
                    Button { showsPassed = true } label: {
                        LineRow(mark: StopMark(kind: .past), above: .none, below: .line(palette.past)) {
                            entry("\(passed[0].stops[0].station.name), \(passed.count - 1) more stops", passed[0].stops[0].time, isPast: true)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Shows the stops you've passed")
                    you
                }
                ForEach(stations.dropFirst(hidesPassed ? passed.count : 0)) { row in
                    station(row, isFirst: row.id == stations.first?.id)
                    if row.id == passed.last?.id { you }
                    if !row.isPassed, let boarding = row.stops.last, boarding.kind == .board { train(boarding.leg) }
                }
                if let finish = journey.finish {
                    walk(finish.place.walk, to: finish.kind.rawValue)
                    LineRow(mark: StopMark(kind: .place(finish.kind)), above: .walk, below: .none) {
                        entry(finish.kind.name, journey.arrival, isMain: true)
                    }
                }
                if isFollowing { notes }
            }
            .padding(.vertical, 8)
        }
    }

    /// One Station of the line. A change is one row for both Trains.
    private struct StationRow: Identifiable {
        let stops: [RideStop]
        var id: String { stops[0].id }
        var isPassed: Bool { stops.allSatisfy { $0.isPassed } }
    }

    private var stationRows: [StationRow] {
        var rows: [StationRow] = []
        for stop in ride.stops(at: commute.now) {
            if stop.kind == .board, let last = rows.last?.stops[0] {
                rows[rows.count - 1] = StationRow(stops: [last, stop])
            } else {
                rows.append(StationRow(stops: [stop]))
            }
        }
        return rows
    }

    private func color(_ stop: RideStop) -> Color { stop.isPassed ? palette.past : palette.line(ride.option.legs[stop.leg].line) }

    @ViewBuilder private func station(_ row: StationRow, isFirst: Bool) -> some View {
        let first = row.stops[0], last = row.stops[row.stops.count - 1]
        let isWalkedTo = isFirst && !row.isPassed && journey.start != nil
        let above: LineTrack = isWalkedTo ? .walk : isFirst ? .none : .line(color(first))
        let below: LineTrack = last.kind != .alight ? .line(color(last)) : journey.finish == nil ? .none : .walk
        if row.stops.count > 1 {
            LineRow(above: above, below: below) {
                VStack(spacing: 10) {
                    entry(first.station.name, first.time, isMain: true)
                    entry("Change to the \(last.time.time)", last.time)
                }
            }
            // The map's sign for a change: one mark across both lines.
            .overlay(alignment: .leading) {
                Capsule().fill(palette.ground).strokeBorder(palette.text, lineWidth: 3.5)
                    .frame(width: 24)
                    .padding(.vertical, 6)
                    .padding(.leading, LineRowMetrics.centre - 12)
                    .accessibilityHidden(true)
            }
        } else {
            let isMain = first.kind != .pass && !row.isPassed
            LineRow(mark: StopMark(kind: row.isPassed ? .past : isMain ? .next : .minor), above: above, below: below) {
                entry(first.station.name, first.time, isMain: isMain, isPast: row.isPassed)
            }
        }
    }

    /// The Train's place between the last Station passed and the next.
    @ViewBuilder private var you: some View {
        if case .riding(let leg, _, _) = ride.progress(at: commute.now) {
            let train = ride.option.legs[leg]
            LineRow(mark: StopMark(kind: .train, line: train.line), above: .line(palette.past), below: .line(palette.line(train.line))) {
                let isYours = isFollowing || commute.nearby?.option == ride.option
                Text("\(isYours ? "You, on the" : "The") \(train.departure.time) to \(train.headsign)").font(.helvetica(15, bold: true)).padding(.vertical, 10)
            }
        }
    }

    private func train(_ index: Int) -> some View {
        let leg = ride.option.legs[index]
        let track: String? = switch Outlook(ride.option, realtime: commute.realtime).legs[index].track {
        case _ where leg.isBus: nil
        case .posted(let track): "track \(track)"
        case .planned(let track): "planned track \(track)"
        case nil: nil
        }
        let name = leg.isBus ? "Bus to \(leg.headsign)" : "Train \(leg.train) to \(leg.headsign)"
        let line = [name, track, leg.isPeak ? "peak" : "off-peak"].compactMap { $0 }.joined(separator: ", ")
        return LineRow(above: .line(palette.line(leg.line)), below: .line(palette.line(leg.line))) {
            Text(line).font(.helvetica(15)).foregroundStyle(palette.faint).padding(.vertical, 8)
        }
    }

    private func walk(_ walk: Walk, to destination: String) -> some View {
        LineRow(above: .walk, below: .walk) {
            Label("\(walk.line) to \(destination)", systemImage: "figure.walk")
                .font(.helvetica(15))
                .foregroundStyle(palette.faint)
                .padding(.vertical, 12)
        }
    }

    private func entry(_ name: String, _ time: Date, isMain: Bool = false, isPast: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(name)
            Spacer(minLength: 8)
            Text(time.time).monospacedDigit()
        }
        .font(.helvetica(isMain ? 20 : isPast ? 15 : 17, bold: isMain))
        .foregroundStyle(isPast ? palette.faint : palette.text)
        .padding(.vertical, isMain ? 10 : 7)
        .accessibilityElement(children: .combine)
    }

    private var notes: some View {
        VStack(alignment: .leading, spacing: 12) {
            if commute.alertsAreOff, let settings = URL(string: UIApplication.openNotificationSettingsURLString) {
                Link("Turn on alerts in Settings", destination: settings).font(.helvetica(15, bold: true)).underline()
            }
            Text("Times count how late the train is running: from the MTA, or by GPS when there's no connection.")
            Text("Alerts tell you when to leave, when a track is posted or changes, and before your stop. They tap your Watch when your iPhone is locked.")
        }
        .font(.helvetica(13))
        .foregroundStyle(palette.faint)
        .padding(.horizontal, 20)
        .padding(.top, 20)
    }
}
