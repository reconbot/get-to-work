import CommuteCore
import SwiftUI

/// The next Trains for the Trip, as stops on a line, with "Now" between them and those too late to catch.
struct BoardView: View {
    let commute: Commute
    /// Closes it, when it's the sheet over the Journey you're on.
    var close: (() -> Void)?
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var picking: TripEnd? = UserDefaults.standard.bool(forKey: "search") ? .destination : UserDefaults.standard.bool(forKey: "from") ? .origin : nil
    /// The Option on screen as a preview.
    @State private var viewing: Option?
    /// The Train from the departures whose Stations you're choosing from.
    @State private var boarding: Option?
    /// That Train as far as the Station you chose, until the sheet has gone and its Journey can open.
    @State private var boarded: Option?
    @State private var picksStart = UserDefaults.standard.bool(forKey: "when")
    @State private var showsPlaces = UserDefaults.standard.bool(forKey: "places")

    /// At the accessibility sizes those already gone are folded away.
    @State private var showsEarlier = false
    @State private var scroll = ScrollPosition(edge: .top)

    @Environment(\.palette) private var palette

    /// What decides which Trains are listed.
    private struct Listing: Equatable { let start: Date?, ends: TripEnds }
    private var listing: Listing { Listing(start: commute.plannedStart, ends: commute.ends) }

    enum TripEnd: Identifiable {
        case origin, destination
        var id: Self { self }
    }

    var body: some View {
        NavigationStack {
            board
                // Named for the back button of what opens over it.
                .navigationTitle("Trains")
                .toolbar(.hidden, for: .navigationBar)
                .navigationDestination(isPresented: $showsPlaces) { SettingsView(commute: commute) }
                .navigationDestination(item: $viewing) { JourneyView(commute: commute, ride: commute.preview($0)) }
        }
        .sheet(item: $picking) { end in
            SpotPicker(commute: commute, isStart: end == .origin) { end == .origin ? commute.start(from: $0) : commute.go(to: $0) }
        }
        .sheet(item: $boarding, onDismiss: showBoarded) { option in
            GettingOffPicker(ride: commute.preview(option)) { boarded = option.gettingOff(at: $0) }
        }
        .sheet(isPresented: $picksStart) {
            StartPicker(start: commute.plannedStart ?? commute.suggestedStart, range: commute.plannableTimes) { start in
                list { commute.plan(from: start) }
            }
        }
        // One day's Trains look much like another's, so a new list left part way down seems not to have changed.
        .onChange(of: listing) { scroll.scrollTo(edge: .top) }
        .onAppear {
            if UserDefaults.standard.bool(forKey: "due"),
               let theater = commute.schedule.place(name: "Beacon Theatre", address: "2124 Broadway, New York", at: Coordinate(latitude: 40.7805, longitude: -73.9812)) {
                commute.places.toggleSaved(.address(theater))
                var reminder = Reminder(to: .address(theater))
                reminder.arriveBy = 19 * 60 + 30
                commute.routine[reminder.id] = reminder
                commute.planRoutine()
            }
            if let station = UserDefaults.standard.string(forKey: "pick") { commute.go(to: .station(station)) }
            if UserDefaults.standard.bool(forKey: "theater"),
               let theater = commute.schedule.place(name: "Beacon Theatre", address: "2124 Broadway, New York", at: Coordinate(latitude: 40.7805, longitude: -73.9812)) {
                commute.places.toggleSaved(.address(theater))
                let reminder = Reminder(to: .address(theater))
                commute.routine[reminder.id] = reminder
                commute.planRoutine()
                commute.go(to: .address(theater))
                if UserDefaults.standard.bool(forKey: "leaves-work") { commute.start(from: commute.places[.work].map(Spot.address)) }
            }
            if let station = UserDefaults.standard.string(forKey: "leaving") { commute.start(from: .station(station)) }
            if UserDefaults.standard.bool(forKey: "getting-off") { boarding = commute.departures.first?.ways.first?.outlooks.first?.option }
            let place = UserDefaults.standard.integer(forKey: "select")
            if place > 0, commute.upcoming.count > place { commute.select(commute.upcoming[place].option) }
        }
        .task {
            guard UserDefaults.standard.bool(forKey: "preview") else { return }
            // As the list first appears, now and then nothing opens over it.
            try? await Task.sleep(for: .milliseconds(400))
            while commute.isSearching { try? await Task.sleep(for: .milliseconds(100)) }
            viewing = commute.upcoming.first?.option
        }
        // `-down <points>`: what CI photographs.
        .task {
            let down = UserDefaults.standard.double(forKey: "down")
            if down > 0, (try? await Task.sleep(for: .seconds(1))) != nil { scroll.scrollTo(y: down) }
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
            if let close {
                HStack {
                    Text("Other trains").font(.helvetica(26, bold: true)).accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 8)
                    Button("Done", action: close).font(.helvetica(17, bold: true)).buttonStyle(.plain).frame(minHeight: 44)
                }
                .padding(.horizontal, 20)
                .padding(.top, 12)
            }
            if !isLargeType { top }
            ScrollView {
                LazyVStack(spacing: 0) {
                    // It would leave the Trains no room.
                    if isLargeType { top }
                    Group {
                        if let warning = commute.feedWarning { WarningLabel(text: warning).padding(16) }
                        if let warning = commute.scheduleWarning { WarningLabel(text: warning).padding(16) }
                    }
                    .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                    if commute.plannedStart == nil, let nearby = commute.nearby { nearbyPanel(nearby) }
                    if let missing = commute.missingEnd {
                        ask(missing)
                        departures
                    } else if commute.upcoming.isEmpty, commute.earlier.isEmpty { empty } else { line }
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
    }

    private var isLargeType: Bool { typeSize.isAccessibilitySize }

    @ViewBuilder private var top: some View {
        // Controls, which stop growing where a bar's do, so that the next Train is on the first screen. Holding one shows it large:
        // https://developer.apple.com/documentation/swiftui/view/accessibilityshowslargecontentviewer()
        header.dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        UmbrellaSign(commute: commute)
    }

    /// Every Train as a stop: those just gone or out of reach, now, then those to come.
    @ViewBuilder private var line: some View {
        let earlier = commute.plannedStart == nil ? commute.earlier : []
        let days = commute.upcoming.byDay
        let color = palette.line(commute.upcoming.first.map { $0.option.legs[$0.option.mainLeg].line } ?? "Harlem")
        // With a time you picked, or on a Journey, there's no Train to hurry for.
        let trains = commute.plannedStart == nil && commute.ride == nil ? NextTrains(commute.upcoming, places: commute.places, at: commute.now) : nil
        if !isLargeType { LineBend(way: .arriving, color: earlier.isEmpty ? color : palette.past) }
        if isLargeType, !earlier.isEmpty { earlierFold(earlier.count) }
        if !isLargeType || showsEarlier { ForEach(earlier) { row($0, as: .past) } }
        if commute.plannedStart == nil, !isLargeType || showsEarlier { nowRow(above: earlier.isEmpty ? color : palette.past, below: color) }
        ForEach(days) { day in
            // Today goes without saying, unless you picked a time in it.
            if commute.plannedStart != nil || day.start > commute.now { dayRow(day.start, color: color, isFirst: day == days.first) }
            ForEach(day.outlooks) { row($0, as: role(of: $0, in: trains)) }
        }
        if commute.upcoming.isEmpty { empty } else { LineBend(way: .leaving, color: color) }
    }

    private func earlierFold(_ count: Int) -> some View {
        Button { withAnimation { showsEarlier.toggle() } } label: {
            LineRow(mark: StopMark(kind: .past), above: .none, below: .line(palette.past)) {
                HStack(spacing: 8) {
                    Text(count == 1 ? "1 earlier train" : "\(count) earlier trains").font(.helvetica(15))
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.down").font(.system(size: 14, weight: .bold)).rotationEffect(.degrees(showsEarlier ? 180 : 0)).accessibilityHidden(true)
                }
                .foregroundStyle(palette.faint)
                .frame(minHeight: 44)
            }
        }
        .buttonStyle(.plain)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .accessibilityValue(showsEarlier ? "Open" : "Closed")
    }

    private func role(of outlook: Outlook, in trains: NextTrains?) -> TrainRow.Role {
        if outlook.option == commute.selected ?? trains?.next?.outlook.option {
            // On a Journey the count would be to leave a place you've already left.
            return .selected(outlook.isCanceled || commute.ride != nil ? nil : Countdown(to: outlook, places: commute.places, at: commute.now))
        }
        if let trains, outlook == trains.goNow?.outlook { return .goNow(minutesLeft: trains.minutesLeft) }
        return .later
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                bar
                round("Settings", "gearshape.fill") { showsPlaces = true }
            }
            from
            DueLine(commute: commute)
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

    /// Where the list goes. It holds the app's guess until you pick something else.
    private var bar: some View {
        let words = commute.destination.map(commute.words)
        return HStack(spacing: 0) {
            Button { picking = .destination } label: {
                HStack(spacing: 9) {
                    Image(systemName: "magnifyingglass").fontWeight(.bold)
                    if let words {
                        let name = Text(words.name).font(.helvetica(21, bold: true))
                        // Beside a long name there's room for only a sliver of it.
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 9) {
                                name
                                Text(words.detail).font(.helvetica(16)).foregroundStyle(palette.faint)
                            }
                            name
                        }
                    } else {
                        Text("Where to?").font(.helvetica(19)).foregroundStyle(palette.faint)
                    }
                    Spacer(minLength: 0)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .padding(.leading, 16)
                .frame(minHeight: 52)
                .contentShape(.rect)
            }
            .accessibilityLabel(words.map { "To \($0.name), \($0.detail)" } ?? "Where to?")
            .accessibilityHint("Searches for a destination")
            .accessibilityShowsLargeContentViewer { Label(words?.name ?? "Where to?", systemImage: "magnifyingglass") }
            if commute.destinationPick != nil, let spot = commute.destination {
                if spot.role == nil { StarButton(commute: commute, spot: spot) }
                clear("Go back to the usual destination") { commute.go(to: nil) }
            }
        }
        .padding(.trailing, 6)
        .overlay { Capsule().strokeBorder(palette.text, lineWidth: 3).allowsHitTesting(false) }
    }

    private var from: some View {
        HStack(spacing: 0) {
            Button { picking = .origin } label: {
                HStack(spacing: 6) {
                    Text(fromLine).font(.helvetica(17))
                    if commute.startPick == nil { Image(systemName: "chevron.down").font(.system(size: 13, weight: .bold)) }
                }
                .foregroundStyle(commute.startPick == nil ? palette.faint : palette.text)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(minHeight: 44)
                .contentShape(.rect)
            }
            .accessibilityHint("Picks another start")
            .accessibilityShowsLargeContentViewer { Text(fromLine) }
            if commute.startPick != nil { clear("Start from where you are") { commute.start(from: nil) } }
            Spacer(minLength: 8)
            Button { withAnimation { commute.swap() } } label: {
                Image(systemName: "arrow.up.arrow.down").font(.system(size: 18, weight: .bold)).frame(width: 48, height: 44).contentShape(.rect)
            }
            .accessibilityLabel("Swap start and destination")
            .accessibilityShowsLargeContentViewer { Label("Swap start and destination", systemImage: "arrow.up.arrow.down") }
        }
        .padding(.leading, 4)
    }

    /// "From Beacon", or "From Work, Grand Central": which Station it is matters most here.
    private var fromLine: String {
        guard let origin = commute.origin else { return "From …" }
        let words = commute.words(for: origin)
        if case .station = origin { return "From \(words.name)" }
        return "From \(words.name), \(words.detail)"
    }

    private func clear(_ name: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: "xmark").font(.system(size: 14, weight: .bold)).foregroundStyle(palette.faint).frame(width: 40, height: 44).contentShape(.rect)
        }
        .accessibilityLabel(name)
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
        .accessibilityShowsLargeContentViewer { Label(name, systemImage: symbol) }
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
        .accessibilityShowsLargeContentViewer { Text(name) }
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
            Beside {
                Text(day.day(from: commute.now)).font(.helvetica(18, bold: true)).accessibilityAddTraits(.isHeader)
                BesideSpacer(minLength: 8)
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
            if !isLargeType { LineBend(way: .arriving, color: palette.line("Harlem")) }
            LineRow(mark: StopMark(kind: .goNow), above: isLargeType ? .none : color, below: color) {
                Text(missing.title).font(.helvetica(26, bold: true)).padding(.top, 8).padding(.bottom, 6).accessibilityHint(isLargeType ? missing.hint : "")
            }
            LineRow(above: color, below: color) {
                VStack(alignment: .leading, spacing: 12) {
                    // The question and its button say it, and large it hides the departures.
                    if !isLargeType { Text(missing.hint).font(.helvetica(16)).foregroundStyle(palette.faint).padding(.bottom, 8) }
                    Button(commute.ends.origin == nil ? "Pick a station" : "Pick a destination") { picking = commute.ends.origin == nil ? .origin : .destination }.buttonStyle(WideButtonStyle())
                    if !commute.knowsHomeAndWork { Button("Set home and work") { showsPlaces = true }.buttonStyle(WideButtonStyle(kind: .second)) }
                }
                .padding(.bottom, 16)
            }
            LineBend(way: .leaving, color: palette.line("Harlem"))
        }
    }

    /// Each Station around you is a line of its own.
    private var departures: some View {
        ForEach(commute.departures) { stop in
            let color = LineTrack.line(palette.line(stop.ways[0].outlooks[0].option.legs[0].line))
            LineRow(mark: StopMark(kind: .goNow), above: .none, below: color) { StationHeading(stop: stop).padding(.top, 16) }
            ForEach(stop.ways) { way in
                LineRow(above: color, below: color) {
                    Text(way.title).font(.helvetica(15, bold: true)).accessibilityAddTraits(.isHeader).padding(.top, 14)
                }
                ForEach(way.outlooks) { outlook in
                    let isLast = way == stop.ways.last && outlook == way.outlooks.last
                    Button { boarding = outlook.option } label: { DepartureRow(outlook: outlook, plan: commute.plan(outlook), now: commute.now, above: color, below: isLast ? .none : color) }
                        .buttonStyle(.plain)
                        .accessibilityHint("Asks where you're getting off")
                }
            }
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
        Button { open(ride.option) } label: { NearbyPanel(commute: commute, ride: ride) }
            .buttonStyle(.plain)
            .accessibilityHint("Shows the journey")
    }

    /// The Station you get off at is where you're going, so the list behind is for there too.
    private func showBoarded() {
        guard let option = boarded else { return }
        boarded = nil
        commute.go(to: .station(option.legs[0].destination.id))
        viewing = option
    }

    /// Yours is the Journey under the sheet.
    private func open(_ option: Option) {
        if let close, option == commute.ride?.option { close() } else { viewing = option }
    }

    /// Tapping a Train to come makes it the large one, and tapping that opens its Journey. One that's
    /// too late to catch has no countdown to show, so its first tap opens its Journey.
    @ViewBuilder private func row(_ outlook: Outlook, as role: TrainRow.Role) -> some View {
        let option = outlook.option
        // The Ride knows the GPS delay too, so the row agrees with the Journey.
        let ride = commute.ride.flatMap { $0.option == option ? $0 : nil }
        let train = TrainRow(outlook: outlook, plan: ride.map { commute.plan($0) } ?? commute.plan(outlook), role: role, now: commute.now, isRiding: ride != nil, namesStart: commute.hasOtherStarts)
        switch role {
        case .selected:
            Button { open(option) } label: { train }
                .buttonStyle(.plain)
                .accessibilityAddTraits(.isSelected)
                .accessibilityHint(ride != nil ? "Shows your journey" : "Shows the journey")
        case .past:
            Button { open(option) } label: { train }.buttonStyle(.plain).accessibilityHint("Shows the journey")
        case .goNow, .later:
            Button { withAnimation { commute.select(option) } } label: { train }.buttonStyle(.plain).accessibilityHint("Makes this train the large one")
        }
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
