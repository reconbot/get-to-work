import CommuteCore
import SwiftUI

/// A Journey door to door: the map, and a panel over it with the Train, when you arrive and the line
/// there, which pulls down to leave only the times. It's the one you're on, or a preview of another
/// that you can follow from here.
struct JourneyView: View {
    let commute: Commute
    let ride: Ride
    @State private var isOpen = UserDefaults.standard.object(forKey: "steps") == nil || UserDefaults.standard.bool(forKey: "steps")
    @State private var closedHeight: CGFloat = 170
    @State private var lineHeight: CGFloat = 340
    /// How far up the panel is being pulled, while a finger is on it.
    @GestureState private var pull: CGFloat = 0
    /// The runs of Stations opened up, by the ID of their first.
    @State private var unfolded: Set<String> = UserDefaults.standard.bool(forKey: "unfold") ? [Self.passedID, "more-0"] : []
    @Environment(\.dismiss) private var dismiss
    @Environment(\.palette) private var palette

    private static let passedID = "passed"

    private var journey: Journey { commute.journey(ride) }
    private var isFollowing: Bool { commute.ride?.option == ride.option }
    private var isElsewhere: Bool { commute.presence(on: ride) == .elsewhere }

    var body: some View {
        GeometryReader { geometry in
            // As tall as the line, up to where the map would be too small to read.
            let openHeight = max(closedHeight, min(closedHeight + lineHeight, geometry.size.height * 0.75))
            let height = min(openHeight, max(closedHeight, (isOpen ? openHeight : closedHeight) + pull))
            ZStack(alignment: .bottom) {
                // For where the panel comes to rest, so the map moves once and not with the finger.
                JourneyMap(commute: commute, ride: ride, isTitled: !isFollowing)
                    .safeAreaPadding(.bottom, isOpen ? openHeight : closedHeight)
                    // The map animates to its new frame itself, which needs the final size straight away.
                    .animation(nil, value: isOpen)
                    .animation(nil, value: unfolded)
                VStack(spacing: 0) {
                    closedPanel
                    // Only while it's in view, so VoiceOver doesn't read what's off the screen.
                    if isOpen || height > closedHeight { steps }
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
            .animation(.snappy, value: unfolded)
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
            summary.overlay(alignment: .topTrailing) { mainButton.padding(.top, 19).padding(.trailing, 16) }
            if !isFollowing, commute.ride != nil {
                Text("Following this one ends the journey you're on now.")
                    .font(.helvetica(13))
                    .foregroundStyle(palette.faint)
                    .padding(.horizontal, 20)
                    .padding(.bottom, 12)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { closedHeight = $0 }
    }

    private static let buttonFont = Font.helvetica(17, bold: true)

    /// Follow and End take turns in one spot.
    @ViewBuilder private var mainButton: some View {
        if isFollowing {
            EndJourneyButton(font: Self.buttonFont) {
                dismiss()
                commute.endRide()
            }
        } else {
            Button { commute.board(ride.option) } label: { JourneyButtonLabel(kind: .follow, font: Self.buttonFont) }
                .buttonStyle(.plain)
                .accessibilityLabel("Follow this train")
        }
    }

    private var summary: some View {
        Button { isOpen.toggle() } label: {
            VStack(alignment: .leading, spacing: 10) {
                Capsule().fill(palette.past).frame(width: 36, height: 5).frame(maxWidth: .infinity)
                HStack(spacing: 10) {
                    StopMark(kind: .train, line: currentLeg.line).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(currentLeg.departure.time) to \(currentLeg.headsign)").font(.helvetica(18, bold: true)).lineLimit(1).minimumScaleFactor(0.7)
                        Text(commute.delayLine(ride))
                            .font(.helvetica(14, bold: ride.mayMissChange))
                            .foregroundStyle(ride.mayMissChange ? palette.hurry : palette.faint)
                    }
                    Spacer(minLength: 0)
                    // Keeps the space that the real one is drawn over.
                    JourneyButtonLabel(kind: isFollowing ? .end : .follow, font: Self.buttonFont).frame(height: 0).hidden()
                }
                HStack(alignment: .top, spacing: 16) {
                    ForEach(times, id: \.name) { time in
                        VStack(alignment: .leading, spacing: 0) {
                            Text(time.name).font(.helvetica(15, bold: true))
                            Text(time.date.time, tightenedBy: 1.5).font(.helvetica(44, bold: true))
                            Text(time.detail).font(.helvetica(14)).foregroundStyle(palette.faint)
                        }
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityElement(children: .combine)
                    }
                }
                if isElsewhere {
                    Text("You're not on this train, just following it.")
                        .font(.helvetica(15, bold: true))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(palette.chip, in: .rect(cornerRadius: 10))
                }
                if isFollowing || !commute.isAhead(ride.option), let warning = commute.feedWarning { WarningLabel(text: warning) }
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

    /// The Train you're on, or the next one you'll board.
    private var currentLeg: Option.Leg {
        switch ride.progress(at: commute.now) {
        case .waiting: ride.option.legs[0]
        case .riding(let leg, _, _): ride.option.legs[leg]
        case .changing(_, let leg): ride.option.legs[leg]
        case .arrived: ride.option.legs[ride.option.legs.count - 1]
        }
    }

    private struct JourneyTime {
        let name: String
        let date: Date
        let detail: String
    }

    /// The next thing to do, and the end of the Journey.
    private var times: [JourneyTime] {
        let step = NextStep(ride, journey: journey, at: commute.now), legs = ride.option.legs
        let countdown = step.date.countdown(from: commute.now), last = legs[legs.count - 1].destination.name
        let end = if let finish = journey.finish {
            JourneyTime(name: finish.kind.name, date: journey.arrival, detail: "\(last) \(journey.trainArrival.time)")
        } else {
            JourneyTime(name: last, date: journey.trainArrival, detail: journey.trainArrival.countdown(from: commute.now))
        }
        switch step.kind {
        case .leave(let start): return [JourneyTime(name: "Leave \(start.rawValue)", date: step.date, detail: countdown), end]
        case .board(let leg): return [JourneyTime(name: leg > 0 ? "Next train leaves" : legs[0].isBus ? "Bus leaves" : "Train leaves", date: step.date, detail: countdown), end]
        case .getOff(let leg, let isNext):
            let isLast = leg == legs.count - 1
            guard case .riding(_, let next, let stopsLeft) = ride.progress(at: commute.now) else { return [end] }
            let name = isNext && !isElsewhere ? (isLast ? "Get off next" : "Change next") : legs[leg].destination.name
            let first = JourneyTime(name: name, date: step.date, detail: isNext ? countdown : "\(countdown), \(stopsLeft) stations")
            // Someone else's Train doesn't end with your Walk.
            if isElsewhere { return isNext ? [first] : [first, JourneyTime(name: "Next station", date: nextArrival ?? step.date, detail: next.name)] }
            if isLast, let finish = journey.finish {
                return [first, JourneyTime(name: finish.kind.name, date: journey.arrival, detail: finish.place.walk.line)]
            }
            return isLast ? [first] : [first, end]
        case .walk, .arrived: return [isElsewhere ? JourneyTime(name: last, date: journey.trainArrival, detail: "Arrived") : end]
        }
    }

    private var nextArrival: Date? { ride.stops(at: commute.now).first { !$0.isPassed }?.time }

    /// The Journey as one line: dotted on foot, and each Train's own color. Long runs of Stations fold
    /// into a row, which opens and closes them.
    private var steps: some View {
        let stations = stationRows, passed = stations.prefix { $0.isPassed }
        // One or two are no longer than the row that would stand for them.
        let foldsPassed = passed.count > 2, showsPassed = !foldsPassed || unfolded.contains(Self.passedID)
        return ScrollView {
            VStack(spacing: 0) {
                VStack(spacing: 0) {
                    if passed.isEmpty, let start = journey.start, let leaveBy = journey.leaveBy {
                        LineRow(mark: StopMark(kind: .place(start.kind)), above: .none, below: .walk) {
                            entry("Leave \(start.kind.rawValue) by", leaveBy, isMain: true)
                        }
                        walk(start.place.walk, to: ride.option.legs[0].origin.name)
                    }
                    if foldsPassed {
                        foldRow(Self.passedID, closed: "\(passed.count) stations passed", open: "Hide passed stations", above: .none, color: palette.past, isPast: true)
                    }
                    if showsPassed {
                        ForEach(passed) { station($0, isFirst: !foldsPassed && $0.id == stations.first?.id) }
                    }
                    trainRow
                    ahead(Array(stations.dropFirst(passed.count)), startsLine: passed.isEmpty)
                    if let finish = journey.finish, !isElsewhere {
                        walk(finish.place.walk, to: finish.kind.rawValue)
                        LineRow(mark: StopMark(kind: .place(finish.kind)), above: .walk, below: .none) {
                            entry(finish.kind.name, journey.arrival, isMain: true)
                        }
                    }
                }
                .padding(.vertical, 8)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { lineHeight = $0 }
                if isFollowing { notes }
            }
            .padding(.bottom, 8)
        }
    }

    @ViewBuilder private func ahead(_ stations: [StationRow], startsLine: Bool) -> some View {
        let folds = ride.stepsAhead(at: commute.now).compactMap { step -> Fold? in
            guard case .more(let stops) = step else { return nil }
            return Fold(id: step.id, stops: stops)
        }
        let hidden = Set(folds.filter { !unfolded.contains($0.id) }.flatMap(\.stops).map(\.id))
        ForEach(stations) { row in
            if let fold = folds.first(where: { $0.stops[0].id == row.id }) {
                let color = palette.line(ride.option.legs[fold.stops[0].leg].line)
                foldRow(fold.id, closed: "\(fold.stops.count) \(startsLine ? "stations between" : "more stations")",
                        open: "Hide \(fold.stops.count) stations", above: .line(color), color: color)
            }
            if !hidden.contains(row.id) { station(row, isFirst: startsLine && row.id == stations.first?.id) }
            if let boarding = row.stops.last, boarding.kind == .board { train(boarding.leg) }
        }
    }

    private struct Fold {
        let id: String
        let stops: [RideStop]
    }

    private func foldRow(_ id: String, closed: String, open: String, above: LineTrack, color: Color, isPast: Bool = false) -> some View {
        let isUnfolded = unfolded.contains(id)
        return Button { unfolded.formSymmetricDifference([id]) } label: {
            LineRow(mark: StopMark(kind: .goNow), above: above, below: .line(color)) {
                HStack {
                    Text(isUnfolded ? open : closed)
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.down").font(.system(size: 14, weight: .bold)).rotationEffect(.degrees(isUnfolded ? 180 : 0)).accessibilityHidden(true)
                }
                .font(.helvetica(17))
                .foregroundStyle(isPast ? palette.faint : palette.text)
                .frame(minHeight: 44)
            }
        }
        .buttonStyle(.plain)
        .accessibilityValue(isUnfolded ? "Open" : "Closed")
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
        let below: LineTrack = last.kind != .alight ? .line(color(last)) : journey.finish == nil || isElsewhere ? .none : .walk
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
    @ViewBuilder private var trainRow: some View {
        if case .riding(let leg, _, let stopsLeft) = ride.progress(at: commute.now) {
            let line = ride.option.legs[leg].line
            let isAboard = commute.presence(on: ride) == .aboard
            LineRow(mark: StopMark(kind: .train, line: line), above: .line(palette.past), below: .line(palette.line(line))) {
                Text(!isAboard ? "The train is here" : stopsLeft == 1 ? "You're here, get off next" : "You're here").font(.helvetica(16, bold: true)).padding(.vertical, 10)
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
