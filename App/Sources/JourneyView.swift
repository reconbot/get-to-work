import CommuteCore
import SwiftUI

/// A Journey door to door: the map, and a panel over it with the Train, when you arrive and the line
/// there, which pulls down to leave only the times. It's the one you're on, or a preview of another
/// that you can follow from here.
struct JourneyView: View {
    let commute: Commute
    let ride: Ride
    /// Shows the other Trains, when this is the Journey you're on and so the app's first screen.
    let showOthers: (() -> Void)?
    /// The other Trains are over it.
    let isCovered: Bool
    @State private var isOpen: Bool
    @State private var scroll = ScrollPosition(edge: .top)
    @State private var closedHeight: CGFloat = 170
    /// What stays put above the panel's words at the accessibility sizes.
    @State private var handleHeight: CGFloat = 60
    @State private var lineHeight: CGFloat = 340
    /// How far up the panel is being pulled, while a finger is on it.
    @GestureState private var pull: CGFloat = 0
    /// The runs of Stations opened up, by the ID of their first.
    @State private var unfolded: Set<String> = UserDefaults.standard.bool(forKey: "unfold") ? [Self.passedID, "more-0"] : []
    /// The part of the way you tapped, until you get to the next one.
    @State private var picked: Stretch? = UserDefaults.standard.bool(forKey: "zoom") ? .walkFromTrain : nil
    @Environment(\.palette) private var palette
    @Environment(\.dynamicTypeSize) private var typeSize

    private static let passedID = "passed"

    init(commute: Commute, ride: Ride, isCovered: Bool = false, showOthers: (() -> Void)? = nil) {
        (self.commute, self.ride, self.isCovered, self.showOthers) = (commute, ride, isCovered, showOthers)
        // Your Journey opens on all that's left of it. A preview is for reading the steps.
        let asked = UserDefaults.standard.object(forKey: "steps") == nil ? nil : UserDefaults.standard.bool(forKey: "steps")
        _isOpen = State(initialValue: asked ?? (showOthers == nil))
    }

    private var plan: Plan { commute.plan(ride) }
    /// Nil when there's no Train to leave for.
    private var start: Plan.End? { commute.nextStep(ride).needsAnotherTrain ? nil : plan.start }
    private var isFollowing: Bool { commute.ride?.option == ride.option }
    /// What fills the map while the steps are open: the Walk or Train you're at, or the whole of a Journey you're not on.
    private var current: Stretch {
        // A canceled Train is nothing to walk to.
        guard isFollowing, !commute.nextStep(ride).needsAnotherTrain else { return .whole }
        let stretch = ride.stretch(at: commute.now, plan: plan, position: commute.position)
        // Someone else's Train doesn't end with your Walk.
        return stretch == .walkFromTrain && isElsewhere ? .train(leg: ride.option.legs.count - 1) : stretch
    }
    private var isElsewhere: Bool { commute.presence(on: ride) == .elsewhere }

    var body: some View {
        GeometryReader { geometry in
            // As tall as the line, up to where the map would be too small to read.
            let words = self.closedHeight + (scrollsWhole ? handleHeight : 0)
            // Large words would leave nothing of the map, so they scroll.
            let closedHeight = scrollsWhole ? min(words, geometry.size.height * 0.45) : words
            let openHeight = max(closedHeight, min(words + lineHeight, geometry.size.height * 0.75))
            let height = min(openHeight, max(closedHeight, (isOpen ? openHeight : closedHeight) + pull))
            ZStack(alignment: .bottom) {
                // For where the panel comes to rest, so the map moves once and not with the finger.
                JourneyMap(commute: commute, ride: ride, isTitled: !isFollowing, stretch: isOpen ? picked ?? current : .whole, panelHeight: isOpen ? openHeight : closedHeight)
                    // Names twice this size would hide the map. The steps have them at full size.
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                VStack(spacing: 0) {
                    if scrollsWhole {
                        handle
                        scrolling {
                            closedPanel
                            steps
                        }
                    } else {
                        closedPanel
                        // Always there, or they'd fade in place while the panel slides away from them.
                        scrolling { steps }
                            .opacity(isOpen || height > closedHeight ? 1 : 0)
                            .accessibilityHidden(!isOpen && height <= closedHeight)
                    }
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
        // `-down <points>`: what CI photographs.
        .task {
            let down = UserDefaults.standard.double(forKey: "down")
            if down > 0, (try? await Task.sleep(for: .seconds(1))) != nil { scroll.scrollTo(y: down) }
        }
        .onChange(of: current) { picked = nil }
        .onChange(of: ride.option) { picked = nil }
        .onChange(of: isOpen) {
            if !isOpen { picked = nil }
            // Both ways, because pulling the panel up shows the steps before it counts as open.
            scroll.scrollTo(edge: .top)
        }
        // The panel says the rest, but not which day a preview is for.
        .titledOverMap(isFollowing ? "" : ride.option.departure.day(from: commute.now))
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbar {
            if let showOthers {
                ToolbarItem(placement: .topBarLeading) {
                    Button(action: showOthers) { Image(systemName: "magnifyingglass").fontWeight(.bold).foregroundStyle(palette.text) }
                        .accessibilityLabel("Search other trains and destinations")
                }
            }
        }
    }

    /// At the accessibility sizes the summary can be taller than the panel, so it scrolls along with the steps.
    private var scrollsWhole: Bool { typeSize.isAccessibilitySize }

    /// What pulls the panel up when the words in it scroll, and the button, always in reach.
    private var handle: some View {
        VStack(spacing: 4) {
            Capsule().fill(palette.past).frame(width: 36, height: 5)
            HStack(spacing: 10) {
                Button { isOpen.toggle() } label: {
                    HStack(spacing: 10) {
                        StopMark(kind: .train(currentLeg)).accessibilityHidden(true)
                        // Without where it ends, which would take two more lines.
                        Text(currentLeg.lineName ?? currentLeg.departure.time).font(.helvetica(18, bold: true)).lineLimit(1).minimumScaleFactor(0.7)
                        Spacer(minLength: 0)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(currentLeg.name(at: currentLeg.departure.time))
                .accessibilityHint(isOpen ? "Hides the steps" : "Shows every step")
                mainButton.dynamicTypeSize(...DynamicTypeSize.accessibility2)
            }
        }
        .contentShape(.rect)
        .highPriorityGesture(pulling)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { handleHeight = $0 }
    }

    private func scrolling(@ViewBuilder _ content: () -> some View) -> some View {
        ScrollView { VStack(spacing: 0, content: content).padding(.bottom, 8) }.scrollPosition($scroll)
    }

    /// What shows without pulling the panel up.
    private var closedPanel: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Over the summary and not in it, because that's a button itself.
            summary.overlay(alignment: .topTrailing) { if !scrollsWhole { mainButton.padding(.top, 19).padding(.trailing, 16) } }
            // Outside the summary too, for a tap of its own.
            if isFollowing, let change = commute.recentSwitch { news(change) }
            if !isFollowing, commute.ride != nil {
                Text("This replaces the train you're taking now.")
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

    /// Go and End take turns in one spot.
    @ViewBuilder private var mainButton: some View {
        if isFollowing {
            EndJourneyButton(font: Self.buttonFont) { commute.endRide() }
        } else {
            Button { commute.follow(ride.option) } label: { JourneyButtonLabel(kind: .follow, font: Self.buttonFont) }
                .buttonStyle(.plain)
                .accessibilityLabel("Go with this \(currentLeg.noun)")
        }
    }

    private var summary: some View {
        let words = commute.nextStep(ride)
        return Button { isOpen.toggle() } label: {
            VStack(alignment: .leading, spacing: 10) {
                if scrollsWhole { largeSummary(words) } else {
                    Capsule().fill(palette.past).frame(width: 36, height: 5).frame(maxWidth: .infinity)
                    HStack(spacing: 10) {
                        StopMark(kind: .train(currentLeg)).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(currentLeg.lineName == nil ? currentLeg.name(at: currentLeg.departure.time) : currentLeg.name).font(.helvetica(18, bold: true)).lineLimit(1).minimumScaleFactor(0.7)
                            if let boards = boards(words) { Text(boards).font(.helvetica(14)).foregroundStyle(palette.faint) }
                            DelayLabel(words: words, size: 14)
                        }
                        Spacer(minLength: 0)
                        // Keeps the space that the real one is drawn over.
                        JourneyButtonLabel(kind: isFollowing ? .end : .follow, font: Self.buttonFont).frame(height: 0).hidden()
                    }
                    if words.needsAnotherTrain { Text(words.title).font(.helvetica(28, bold: true)) }
                    HStack(alignment: .top, spacing: 16) {
                        ForEach(words.times, id: \.name) { time in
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
                }
                if isElsewhere { note("You don't seem to be on this \(currentLeg.noun).") } else if isFollowing { ThenNote(commute: commute, ride: ride) }
                if isFollowing || !commute.isAhead(ride.option), let warning = commute.feedWarning { WarningLabel(text: warning) }
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, scrollsWhole ? 16 : 20)
            .padding(.top, scrollsWhole ? 0 : 8)
            .padding(.bottom, 12)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityHint(isOpen ? "Hides the steps" : "Shows every step")
        // Where it scrolls, a drag on it is for that.
        .highPriorityGesture(pulling, isEnabled: !scrollsWhole)
    }

    /// Before you set out, the Train to be in time for may not be the first: "From Grand Central, track 40".
    private func boards(_ words: NextStepWords) -> String? {
        guard isWaiting, currentLeg.origin != ride.option.legs[0].origin, !words.isTrainInTrouble else { return nil }
        return ["From \(currentLeg.origin.name)", Outlook(ride.option, realtime: commute.realtime).trackWords(leg: ride.option.mainLeg)].compactMap(\.self).joined(separator: ", ")
    }

    /// At the accessibility sizes: both times first, a line each, then what's behind them. `handle` has the Train.
    @ViewBuilder private func largeSummary(_ words: NextStepWords) -> some View {
        if words.needsAnotherTrain { Text(words.title).font(.helvetica(26, bold: true)) }
        if words.isTrainInTrouble { DelayLabel(words: words, size: 14) }
        VStack(alignment: .leading, spacing: 0) {
            ForEach(words.times, id: \.name) { time in
                NameAndTime {
                    Text(time.name).font(.helvetica(14, bold: true))
                    Text(time.date.time).font(.helvetica(26, bold: true))
                }
            }
        }
        // The steps say what the other one does.
        if let detail = words.times.first?.detail { Text(detail.prefix(1).uppercased() + detail.dropFirst()).font(.helvetica(14)) }
        if let boards = boards(words) { Text(boards).font(.helvetica(14)).foregroundStyle(palette.faint) }
        if !words.isTrainInTrouble { DelayLabel(words: words, size: 14) }
    }

    /// Global, because the panel moves under the finger.
    private var pulling: some Gesture {
        DragGesture(minimumDistance: 10, coordinateSpace: .global)
            .updating($pull) { value, pull, _ in pull = -value.translation.height }
            .onEnded { value in
                if abs(value.predictedEndTranslation.height) > 60 { isOpen = value.predictedEndTranslation.height < 0 }
            }
    }

    private func news(_ change: Switch) -> some View {
        Button { withAnimation(.snappy) { commute.clearSwitch() } } label: {
            note("\(change.words), so this is your train now.", isClearable: true)
        }
        .buttonStyle(.plain)
        .accessibilityHint("Clears this message")
        .highPriorityGesture(pulling, isEnabled: !scrollsWhole)
        .news(of: change, in: commute, isShown: !isCovered)
        .padding(.horizontal, 20)
        .padding(.bottom, 12)
    }

    private func note(_ words: String, isClearable: Bool = false) -> some View {
        HStack(spacing: 10) {
            Text(words).font(.helvetica(15, bold: true)).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
            if isClearable { Image(systemName: "xmark").font(.system(size: 13, weight: .bold)).foregroundStyle(palette.faint).accessibilityHidden(true) }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(palette.chip, in: .rect(cornerRadius: 10))
        .contentShape(.rect)
    }

    private var isWaiting: Bool { ride.progress(at: commute.now) == .waiting }

    /// The Train you're on, or the one to be in time for.
    private var currentLeg: Option.Leg {
        switch ride.progress(at: commute.now) {
        case .waiting: ride.option.legs[ride.option.mainLeg]
        case .riding(let leg, _, _): ride.option.legs[leg]
        case .changing(_, let leg): ride.option.legs[leg]
        case .arrived: ride.option.legs[ride.option.legs.count - 1]
        }
    }

    /// The Journey as one line: dotted on foot, and each Train's own color. Long runs of Stations fold
    /// into a row, which opens and closes them.
    private var steps: some View {
        let stations = stationRows, passed = stations.prefix { $0.isPassed }
        // One or two are no longer than the row that would stand for them.
        let foldsPassed = passed.count > 2, showsPassed = !foldsPassed || unfolded.contains(Self.passedID)
        return VStack(spacing: 0) {
            VStack(spacing: 0) {
                if passed.isEmpty, let start, let leaveBy = plan.leaveBy {
                    LineRow(mark: StopMark(kind: .place(start.symbol)), above: .none, below: .walk) {
                        VStack(spacing: 0) {
                            entry(start.leaving, leaveBy, isMain: true)
                            // This and the walk add up to the train.
                            if let lastCall = plan.lastCall, lastCall != leaveBy { entry("Last call", lastCall) }
                        }
                    }
                    walk("\(start.place.walk.line) to \(ride.option.legs[0].origin.name)\(plan.mayLeaveEarly ? ", and the \(ride.option.legs[0].noun) may leave 5 min early" : "")", .walkToTrain)
                }
                if foldsPassed {
                    foldRow(Self.passedID, closed: "\(passed.count) stations passed", open: "Hide passed stations", above: .none, color: palette.past, isPast: true)
                }
                if showsPassed {
                    ForEach(passed) { station($0, isFirst: !foldsPassed && $0.id == stations.first?.id) }
                }
                trainRow
                ahead(Array(stations.dropFirst(passed.count)), startsLine: passed.isEmpty)
                if let finish = plan.finish, !isElsewhere {
                    walk(finish.place.walk, to: finish.nameInSentence, .walkFromTrain)
                    LineRow(mark: StopMark(kind: .place(finish.symbol)), above: .walk, below: .none) {
                        entry(finish.name, plan.arrival, isMain: true)
                    }
                }
            }
            .padding(.vertical, 8)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { lineHeight = $0 }
            if isFollowing { notes }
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
            if row.stops[0].kind == .board, row.stops[0].leg > 0, !row.isPassed { change(to: row.stops[0].leg) }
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

    /// One Station of the line. A change is one row for both Trains, unless you walk to another Station.
    private struct StationRow: Identifiable {
        let stops: [RideStop]
        var id: String { stops[0].id }
        var isPassed: Bool { stops.allSatisfy { $0.isPassed } }
    }

    private var stationRows: [StationRow] {
        var rows: [StationRow] = []
        for stop in ride.stops(at: commute.now) {
            if stop.kind == .board, ride.option.legs[stop.leg].walk == nil, let last = rows.last?.stops[0] {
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
        let isWalkedTo = isFirst && !row.isPassed && start != nil || first.kind == .board && first.leg > 0
        let walksOn = last.kind == .alight && last.leg + 1 < ride.option.legs.count
        let above: LineTrack = isWalkedTo ? .walk : isFirst ? .none : .line(color(first))
        let below: LineTrack = last.kind != .alight ? .line(color(last)) : walksOn ? .walk : plan.finish == nil || isElsewhere ? .none : .walk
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
            let train = ride.option.legs[leg]
            let isAboard = commute.presence(on: ride) == .aboard
            LineRow(mark: StopMark(kind: .train(train)), above: .line(palette.past), below: .line(palette.line(train.line))) {
                Text(!isAboard ? "The \(train.noun) is here" : stopsLeft == 1 ? "You're here, get off next" : "You're here").font(.helvetica(16, bold: true)).padding(.vertical, 10)
            }
        }
    }

    private func train(_ index: Int) -> some View {
        let leg = ride.option.legs[index]
        let track = Outlook(ride.option, realtime: commute.realtime).trackWords(leg: index)
        let fare: String? = !leg.system.isRailroad ? nil : leg.isPeak ? "peak" : "off-peak"
        let line = [leg.name, track, fare].compactMap { $0 }.joined(separator: ", ")
        return LineRow(above: .line(palette.line(leg.line)), below: .line(palette.line(leg.line))) {
            zooming(to: .train(leg: index)) { Text(line).multilineTextAlignment(.leading) }
        }
    }

    /// The MTA gives times to walk between its Stations, or it's a guess.
    private func change(to index: Int) -> some View {
        walk("About \(ride.walkMinutes(to: index) ?? 0) min walk to \(ride.option.legs[index].origin.name)", .change(to: index))
    }

    private func walk(_ walk: Walk, to destination: String, _ stretch: Stretch) -> some View { self.walk("\(walk.line) to \(destination)", stretch) }

    private func walk(_ words: String, _ stretch: Stretch) -> some View {
        LineRow(above: .walk, below: .walk) {
            zooming(to: stretch) { Label(words, systemImage: "figure.walk") }
        }
    }

    /// The way between two stops: tapping it fills the map with it, and tapping it again goes back to where you are.
    private func zooming(to stretch: Stretch, @ViewBuilder _ words: () -> some View) -> some View {
        let isPicked = picked == stretch, isShown = picked == nil && stretch == current
        return Button { picked = isPicked || stretch == current ? nil : stretch } label: {
            HStack {
                words()
                Spacer(minLength: 8)
                Image(systemName: isPicked ? "minus.magnifyingglass" : "plus.magnifyingglass").opacity(isShown ? 0 : 1).accessibilityHidden(true)
            }
            .font(.helvetica(15, bold: isPicked))
            .foregroundStyle(isPicked ? palette.text : palette.faint)
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        // Without the fading that `disabled` brings: these are words to read as well.
        .allowsHitTesting(!isShown)
        .accessibilityRemoveTraits(isShown ? .isButton : [])
        .accessibilityHint(isShown ? "" : isPicked ? "Zooms the map back" : "Zooms the map to this part")
        .accessibilityAddTraits(isPicked ? .isSelected : [])
    }

    private func entry(_ name: String, _ time: Date, isMain: Bool = false, isPast: Bool = false) -> some View {
        Beside(alignment: .firstTextBaseline) {
            Text(name)
            BesideSpacer(minLength: 8)
            Text(time.time).monospacedDigit()
        }
        .font(.helvetica(isMain ? 20 : isPast ? 15 : 17, bold: isMain))
        .foregroundStyle(isPast ? palette.faint : palette.text)
        .frame(maxWidth: .infinity, alignment: .leading)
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
