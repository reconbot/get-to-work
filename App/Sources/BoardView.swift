import CommuteCore
import SwiftUI

/// The next Trains for the Trip, as stops on a line, with "Now" between them and those too late to catch.
struct BoardView: View {
    let commute: Commute
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var picking: TripEnd? = UserDefaults.standard.bool(forKey: "stations") ? .destination : nil
    /// The Journey on screen: the Ride's, or a preview of another.
    @State private var viewing: Option?
    /// "Go home" is still finding the Train to open.
    @State private var opensRide = false
    @State private var picksStart = UserDefaults.standard.bool(forKey: "when")
    @State private var showsPlaces = UserDefaults.standard.bool(forKey: "places")

    @State private var scroll = ScrollPosition(edge: .top)

    @Environment(\.palette) private var palette

    /// What decides which Trains are listed.
    private struct Listing: Equatable { let start: Date?, ends: TripEnds }
    private var listing: Listing { Listing(start: commute.plannedStart, ends: commute.ends) }

    enum TripEnd: String, Identifiable {
        case origin = "From", destination = "To"
        var id: Self { self }
    }

    var body: some View {
        NavigationStack {
            board
                // Named for the back button of what opens over it.
                .navigationTitle("Trains")
                .toolbar(.hidden, for: .navigationBar)
                .navigationDestination(isPresented: $showsPlaces) { PlacesView(commute: commute) }
                .navigationDestination(item: $viewing) { option in
                    // Following a preview turns it into the Ride.
                    JourneyView(commute: commute, ride: commute.ride.flatMap { $0.option == option ? $0 : nil } ?? commute.preview(option))
                }
        }
        // It also ends by itself, a while after you arrive.
        .onChange(of: commute.ride?.option) { old, new in
            // Ended, or another Train took its place.
            if viewing == old, new == nil || commute.recentSwitch != nil { viewing = new }
        }
        .onChange(of: commute.going) { _, going in
            guard opensRide, going == nil else { return }
            opensRide = false
            viewing = commute.ride?.option
        }
        .sheet(item: $picking) { end in
            StationPicker(title: end.rawValue, schedule: commute.schedule) { pick($0, for: end) }
        }
        .sheet(isPresented: $picksStart) {
            StartPicker(start: commute.plannedStart ?? commute.suggestedStart, range: commute.plannableTimes) { start in
                list { commute.plan(from: start) }
            }
        }
        // One day's Trains look much like another's, so a new list left part way down seems not to have changed.
        .onChange(of: listing) { scroll.scrollTo(edge: .top) }
        // `-demo riding` shows the board with its banner; the journey has its own shot.
        .onAppear {
            if UserDefaults.standard.bool(forKey: "journey") { viewing = commute.ride?.option }
            let place = UserDefaults.standard.integer(forKey: "select")
            if place > 0, commute.upcoming.count > place { commute.select(commute.upcoming[place].option) }
        }
        .task {
            guard UserDefaults.standard.bool(forKey: "preview") else { return }
            while commute.isSearching { try? await Task.sleep(for: .milliseconds(100)) }
            viewing = commute.upcoming.first?.option
        }
        .task {
            guard UserDefaults.standard.bool(forKey: "end") else { return }
            scroll.scrollTo(edge: .bottom)
            guard UserDefaults.standard.bool(forKey: "tomorrow"), (try? await Task.sleep(for: .seconds(2))) != nil else { return }
            listTomorrow()
        }
    }

    private var board: some View {
        VStack(spacing: 0) {
            header
            UmbrellaSign(commute: commute)
            ScrollView {
                LazyVStack(spacing: 0) {
                    if let warning = commute.feedWarning { WarningLabel(text: warning).padding(16) }
                    if let warning = commute.scheduleWarning { WarningLabel(text: warning).padding(16) }
                    if commute.plannedStart == nil, let nearby = commute.nearby { nearbyPanel(nearby) }
                    if let missing = commute.missingEnd { ask(missing) } else if commute.upcoming.isEmpty, commute.earlier.isEmpty { empty } else { line }
                    Text(commute.scheduleLine)
                        .font(.helvetica(13))
                        .foregroundStyle(palette.faint)
                        .multilineTextAlignment(.center)
                        .padding(16)
                }
            }
            .scrollPosition($scroll)
        }
        .foregroundStyle(palette.text)
        .background(palette.ground)
        .tint(palette.line("Harlem"))
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let ride = commute.ride { banner(ride) } else if commute.knowsHomeAndWork { goButtons }
        }
    }

    /// Every Train as a stop: those just gone or out of reach, now, then those to come.
    @ViewBuilder private var line: some View {
        let earlier = commute.plannedStart == nil ? commute.earlier : []
        let days = commute.upcoming.byDay
        let color = palette.line(commute.upcoming.first?.option.legs[0].line ?? "Harlem")
        // A time you picked has no Train to hurry for.
        let trains = commute.plannedStart == nil ? NextTrains(commute.upcoming, places: commute.places, at: commute.now) : nil
        LineBend(way: .arriving, color: earlier.isEmpty ? color : palette.past)
        ForEach(earlier) { row($0, as: .past) }
        if commute.plannedStart == nil { nowRow(above: earlier.isEmpty ? color : palette.past, below: color) }
        ForEach(days) { day in
            // Today goes without saying, unless you picked a time in it.
            if commute.plannedStart != nil || day.start > commute.now { dayRow(day.start, color: color, isFirst: day == days.first) }
            ForEach(day.outlooks) { row($0, as: role(of: $0, in: trains)) }
        }
        if commute.upcoming.isEmpty { empty } else { LineBend(way: .leaving, color: color) }
    }

    private func role(of outlook: Outlook, in trains: NextTrains?) -> TrainRow.Role {
        if outlook.option == commute.selected ?? trains?.next?.outlook.option {
            return .selected(outlook.isCanceled ? nil : Countdown(to: outlook, places: commute.places, at: commute.now))
        }
        if let trains, outlook == trains.goNow?.outlook { return .goNow(minutesLeft: trains.minutesLeft) }
        return .later
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 0) {
                    Button { picking = .destination } label: {
                        Text(commute.destinationLine).font(.helvetica(28, bold: true)).frame(minHeight: 36)
                    }
                    .accessibilityAddTraits(.isHeader)
                    Button { picking = .origin } label: {
                        Text(commute.originLine).font(.helvetica(17)).foregroundStyle(palette.faint).frame(minHeight: 32)
                    }
                }
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                Spacer(minLength: 0)
                round("Home and work", "house") { showsPlaces = true }
                round("Swap stations", "arrow.up.arrow.down") { withAnimation { commute.swap() } }
            }
            // Beside the chips the freshness wraps to two lines; large type needs a line of its own.
            let row = typeSize > .large ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
            row {
                HStack(spacing: 8) {
                    chip("Now", isOn: commute.plannedStart == nil) { list { commute.plan(from: nil) } }
                    chip("Tomorrow", isOn: commute.isPlanningTomorrow) { listTomorrow() }
                    chip("Pick a time", isOn: commute.plannedStart != nil && !commute.isPlanningTomorrow) { picksStart = true }
                }
                .layoutPriority(1)
                // Still in sight once the warning has scrolled away.
                if let notice = commute.freshnessNotice {
                    Text(notice)
                        .font(.helvetica(13, bold: commute.feedWarning != nil))
                        .foregroundStyle(commute.feedWarning != nil ? palette.warning : palette.text)
                        .multilineTextAlignment(typeSize > .large ? .leading : .trailing)
                        .lineLimit(2)
                        .minimumScaleFactor(0.7)
                        .frame(maxWidth: .infinity, alignment: typeSize > .large ? .leading : .trailing)
                }
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    private func listTomorrow() { list { if !commute.isPlanningTomorrow { commute.planTomorrow() } } }

    /// Asking again for the list already on screen goes back to its top.
    private func list(_ change: () -> Void) {
        let old = listing
        change()
        if listing == old { withAnimation { scroll.scrollTo(edge: .top) } }
    }

    private func round(_ name: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            RoundLabel(symbol: symbol)
        }
        .accessibilityLabel(name)
    }

    private func chip(_ name: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(name)
                .font(.helvetica(15, bold: isOn))
                .lineLimit(1)
                .foregroundStyle(isOn ? palette.ground : palette.text)
                .padding(.horizontal, 13)
                .frame(minHeight: 44)
                .background(isOn ? palette.text : palette.chip, in: .capsule)
        }
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func pick(_ station: Station.ID, for end: TripEnd) {
        commute.choose(end == .origin ? commute.ends.picking(origin: station) : commute.ends.picking(destination: station))
    }

    /// Drawn like the map's sign for changing trains.
    private func nowRow(above: Color, below: Color) -> some View {
        let label = Text("Now \(commute.now.time)").font(.helvetica(14, bold: true))
        // The sign sits over the line, so a hidden copy gives the row its height.
        return LineRow(above: .line(above), below: .line(below)) { label.padding(.vertical, 16).hidden() }
            .overlay(alignment: .leading) {
                label
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .background { Capsule().fill(palette.ground).strokeBorder(palette.text, lineWidth: 3) }
                    .padding(.leading, 24)
            }
            .accessibilityElement(children: .combine)
    }

    private func dayRow(_ day: Date, color: Color, isFirst: Bool) -> some View {
        LineRow(above: .line(color), below: .line(color)) {
            HStack {
                Text(day.day(from: commute.now)).font(.helvetica(18, bold: true)).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                if isFirst, let start = commute.plannedStart {
                    Button { picksStart = true } label: { Text("After \(start.clock)").font(.helvetica(15)).underline().frame(minHeight: 44) }
                        .buttonStyle(.plain)
                        .accessibilityHint("Picks another day or time")
                }
            }
            .padding(.vertical, isFirst ? 0 : 12)
        }
    }

    private func ask(_ missing: (title: String, hint: String)) -> some View {
        let color = LineTrack.line(palette.line("Harlem"))
        return VStack(spacing: 0) {
            LineBend(way: .arriving, color: palette.line("Harlem"))
            LineRow(mark: StopMark(kind: .goNow), above: color, below: color) {
                Text(missing.title).font(.helvetica(26, bold: true)).padding(.top, 8).padding(.bottom, 6)
            }
            LineRow(above: color, below: color) {
                VStack(alignment: .leading, spacing: 12) {
                    Text(missing.hint).font(.helvetica(16)).foregroundStyle(palette.faint).padding(.bottom, 8)
                    Button("Pick a station") { picking = commute.ends.origin == nil ? .origin : .destination }.buttonStyle(WideButtonStyle())
                    Button("Set home and work") { showsPlaces = true }.buttonStyle(WideButtonStyle(kind: .second))
                }
                .padding(.bottom, 16)
            }
            LineBend(way: .leaving, color: palette.line("Harlem"))
        }
    }

    @ViewBuilder private var empty: some View {
        if commute.isSearching {
            ProgressView("Looking for trains").padding(.vertical, 60)
        } else {
            let isPlanned = commute.plannedStart != nil
            let hours = isPlanned ? "No trains in the 3 hours after that" : "No trains in the next 3 hours"
            let days = isPlanned ? "No trains that day or the next" : "No trains today or tomorrow"
            ContentUnavailableView(commute.trip?.needsConnections == true ? hours : days, systemImage: "tram",
                                   description: Text("The app looks for direct trains and trips with changes."))
        }
    }

    private func nearbyPanel(_ ride: Ride) -> some View {
        Button { viewing = ride.option } label: { NearbyPanel(commute: commute, ride: ride) }
            .buttonStyle(.plain)
            .accessibilityHint("Shows the journey")
    }

    /// Tapping a Train to come makes it the large one, and tapping that opens its Journey. One that's
    /// too late to catch has no countdown to show, so its first tap opens its Journey.
    @ViewBuilder private func row(_ outlook: Outlook, as role: TrainRow.Role) -> some View {
        let option = outlook.option
        // The Ride knows the GPS delay too, so the row agrees with the banner.
        let ride = commute.ride.flatMap { $0.option == option ? $0 : nil }
        let train = TrainRow(outlook: outlook, plan: ride.map { commute.plan($0) } ?? commute.plan(outlook), role: role, now: commute.now, isRiding: ride != nil)
        switch role {
        case .selected:
            Button { viewing = option } label: { train }
                .buttonStyle(.plain)
                .accessibilityAddTraits(.isSelected)
                .accessibilityHint(ride != nil ? "Shows your journey" : "Shows the journey")
        case .past:
            Button { viewing = option } label: { train }.buttonStyle(.plain).accessibilityHint("Shows the journey")
        case .goNow, .later:
            Button { withAnimation { commute.select(option) } } label: { train }.buttonStyle(.plain).accessibilityHint("Makes this train the large one")
        }
    }

    /// The way the list is going comes filled in.
    private var goButtons: some View {
        HStack(spacing: 8) {
            ForEach([Places.Kind.home, .work]) { kind in
                Button { go(to: kind) } label: {
                    if commute.going == kind { ProgressView().accessibilityLabel("Looking for trains") } else { Text(kind.goWords) }
                }
                .buttonStyle(WideButtonStyle(kind: commute.ends.destination == commute.places[kind]?.station ? .main : .second, height: 46))
                .accessibilityHint("Starts a journey on the train that gets in first")
            }
        }
        .disabled(commute.going != nil)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(palette.ground)
        .overlay(alignment: .top) { palette.text.frame(height: 3) }
    }

    private func go(to kind: Places.Kind) {
        commute.go(to: kind)
        if let ride = commute.ride { viewing = ride.option } else { opensRide = commute.going != nil }
    }

    private func banner(_ ride: Ride) -> some View {
        let words = commute.nextStep(ride)
        return Button { viewing = ride.option } label: {
            HStack(spacing: 14) {
                StopMark(kind: .train, line: ride.option.legs[0].line).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(commute.arrivalLine(ride)).font(.helvetica(20, bold: true))
                    Text(words.sentence).font(.helvetica(15))
                    DelayLabel(words: words, size: 13)
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").fontWeight(.bold)
            }
            .foregroundStyle(palette.text)
            .padding(16)
            .background(palette.ground)
            .overlay(alignment: .top) { palette.text.frame(height: 3) }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

/// Something wrong with the data behind the answers.
struct WarningLabel: View {
    let text: String
    @Environment(\.palette) private var palette

    var body: some View {
        Label(text, systemImage: "exclamationmark.triangle.fill")
            .font(.helvetica(15, bold: true))
            .foregroundStyle(palette.warning)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// How late the Train is, or in the warning color what's wrong with it.
struct DelayLabel: View {
    let words: NextStepWords
    let size: CGFloat
    @Environment(\.palette) private var palette

    var body: some View {
        Text(words.delay)
            .font(.helvetica(size, bold: words.isTrainInTrouble))
            .foregroundStyle(words.isTrainInTrouble ? palette.hurry : palette.faint)
    }
}
