import CommuteCore
import SwiftUI

/// The next Trains as stops on a line, or in their place the Ride you're on. They're the ones the iPhone last gave,
/// so it goes on working out of its reach.
struct WatchBoardView: View {
    let commute: Commute
    /// The Train you're looking at without following it.
    @State private var viewing: Option?
    @State private var picking = UserDefaults.standard.bool(forKey: "search") ? Picking.destination : nil
    @State private var showsDebug = UserDefaults.standard.bool(forKey: "debug")
    @Environment(\.palette) private var palette
    @Environment(\.dynamicTypeSize) private var typeSize

    private enum Picking: Identifiable {
        case destination, start
        var id: Self { self }
    }

    var body: some View {
        NavigationStack {
            Group {
                if let ride = commute.ride { WatchRideView(commute: commute, ride: ride) } else { board }
            }
            .navigationDestination(item: $viewing) { WatchRideView(commute: commute, ride: commute.preview($0)) }
        }
        // A Train followed on the iPhone takes over from one you're only looking at.
        .onChange(of: commute.ride?.option) { _, new in if new != nil { viewing = nil } }
        .onAppear { if UserDefaults.standard.bool(forKey: "preview") { viewing = commute.upcoming.first?.option } }
    }

    private var board: some View {
        ScrollViewReader { scroll in
            // For CI's screenshots, which can't turn the crown.
            list.task(id: commute.upcoming.first?.id) { if UserDefaults.standard.bool(forKey: "rows"), let next = commute.upcoming.first { scroll.scrollTo(next.id, anchor: .top) } }
        }
    }

    private var list: some View {
        ScrollView {
            VStack(spacing: 0) {
                ForEach([commute.feedWarning, commute.scheduleWarning].compactMap(\.self), id: \.self) { warning in
                    Text(warning).font(.footnote).foregroundStyle(palette.warning).frame(maxWidth: .infinity, alignment: .leading).padding(8)
                }
                if let nearby = commute.nearby {
                    nearbyPanel(nearby)
                }
                trains
                VStack(spacing: 8) {
                    if let toldAt = commute.toldAt {
                        let isToday = Schedule.calendar.isDate(toldAt, inSameDayAs: commute.now)
                        Text("Reminders from your iPhone \(isToday ? "at \(toldAt.time)" : "on \(toldAt.day(from: commute.now))").")
                            .font(.caption2).foregroundStyle(palette.faint).multilineTextAlignment(.center)
                    }
                    Text(commute.scheduleLine).font(.caption2).foregroundStyle(palette.faint).multilineTextAlignment(.center)
                    Button("Debug", systemImage: "ladybug") { showsDebug = true }.buttonStyle(.bordered)
                }
                .padding(.vertical, 12)
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(palette.text)
        .sheet(item: $picking) { which in NavigationStack { WatchSpotPicker(commute: commute, isStart: which == .start) } }
        .sheet(isPresented: $showsDebug) { NavigationStack { WatchDebugView(commute: commute) } }
    }

    @ViewBuilder private var trains: some View {
        let color = palette.line(commute.upcoming.first.map { $0.option.legs[$0.option.mainLeg].line } ?? "Harlem")
        let next = NextTrains(commute.upcoming, places: commute.places, at: commute.now)
        let start = commute.earlier.isEmpty ? color : palette.past
        // At the accessibility sizes these keep to an ordinary one, so that the next Train isn't pushed off the screen.
        header(start).dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        if let due = commute.due { LineRow(above: .line(start), below: .line(start)) { dueCard(due) } }
        if commute.umbrella?.isNeeded ?? (commute.forecastGap != nil) {
            LineRow(above: .line(start), below: .line(start)) { umbrella.padding(.vertical, 6) }.dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        }
        if let missing = commute.missingEnd { ask(missing, color) }
        // You may only get to this once you're on board.
        if !commute.earlier.isEmpty { earlierRow.dynamicTypeSize(...DynamicTypeSize.xxxLarge) }
        if let notice = commute.pocketNotice {
            LineRow(above: .line(color), below: .line(color)) { Text(notice).font(.footnote).foregroundStyle(palette.faint).padding(.vertical, 8) }
        } else if commute.isSearching, commute.upcoming.isEmpty {
            LineRow(above: .line(color), below: .line(color)) { Text("Looking for trains").font(.footnote).foregroundStyle(palette.faint).padding(.vertical, 8) }
        }
        let destination = commute.destination.map { commute.words(for: $0).name }
        ForEach(Array(commute.upcoming.prefix(12)).byDay) { day in
            // Today goes without saying.
            if day.start > commute.now {
                LineRow(above: .line(color), below: .line(color)) {
                    Text(day.start.day(from: commute.now)).font(.system(.footnote, weight: .bold)).padding(.vertical, 8).accessibilityAddTraits(.isHeader)
                }
            }
            ForEach(day.outlooks) { outlook in
                Button { viewing = outlook.option } label: {
                    WatchTrainRow(outlook: outlook, plan: commute.plan(outlook), role: role(of: outlook, in: next), destination: destination, namesStart: commute.hasOtherStarts)
                }
                .id(outlook.id)
                .accessibilityHint("Shows the journey")
            }
        }
    }

    /// Where to, with each saved destination a stop to tap, or where from.
    @ViewBuilder private func ask(_ missing: (title: String, hint: String), _ color: Color) -> some View {
        let isStart = commute.ends.origin == nil
        let saved = isStart ? [] : commute.places.saved.filter { commute.origin?.isSame(as: $0) != true }
        if saved.isEmpty {
            LineRow(mark: StopMark(kind: .goNow), above: .line(color), below: .line(color)) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(missing.title).font(.system(.headline, weight: .bold)).besideStop()
                    Text(missing.hint).font(.footnote).foregroundStyle(palette.faint)
                }
                .padding(.vertical, 8)
            }
            .accessibilityElement(children: .combine)
        }
        ForEach(saved, id: \.self) { spot in
            stop(commute.words(for: spot).name, color, mark: .minor) { commute.go(to: spot) }
        }
        stop(isStart ? "Pick a station" : "Another station", color, mark: nil) { picking = isStart ? .start : .destination }
    }

    private func stop(_ name: String, _ color: Color, mark: StopMark.Kind?, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            LineRow(mark: mark.map { StopMark(kind: $0) }, above: .line(color), below: .line(color)) {
                Text(name)
                    .font(.system(.headline, weight: .bold))
                    .lines(2)
                    .padding(.horizontal, 12)
                    .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
                    .background(palette.chip, in: .rect(cornerRadius: 12))
                    .padding(.vertical, 3)
            }
        }
    }

    /// What your Routine has next. Tapping it shows its Trains, on the iPhone too.
    private func dueCard(_ due: RoutineJourney) -> some View {
        let isShown = commute.destination?.isSame(as: due.destination) == true, name = isShown ? "Be there" : commute.words(for: due.destination).name
        return VStack(alignment: .leading, spacing: 6) {
            Button { commute.go(to: due.destination) } label: {
                VStack(alignment: .leading, spacing: 0) {
                    Text("\(name) by \(due.by.time)").font(.system(.footnote, weight: .bold)).lines(2)
                    Text("Leave by \(due.leaveBy.time)").font(.footnote).foregroundStyle(palette.faint)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
                .accessibilityElement(children: .combine)
            }
            // Disabling it would dim it.
            .allowsHitTesting(!isShown)
            .accessibilityHint(isShown ? "" : "Shows its trains")
            Button { withAnimation { commute.skip(due) } } label: {
                Text("Skip").font(.system(.footnote, weight: .bold)).frame(maxWidth: .infinity, minHeight: 36).background(palette.chip, in: .capsule)
            }
            .accessibilityHint("Skips it and its reminder")
        }
        .padding(.vertical, 6)
    }

    private var isLargeType: Bool { typeSize.isAccessibilitySize }

    @ViewBuilder private var umbrella: some View {
        if let umbrella = commute.umbrella {
            VStack(alignment: .leading, spacing: 3) {
                Label(isLargeType ? umbrella.brief : umbrella.title, systemImage: "umbrella.fill")
                    .font(.system(.footnote, weight: .bold))
                    .foregroundStyle(palette.ground)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(palette.text, in: .rect(cornerRadius: 8))
                if !isLargeType { Text(umbrella.brief).font(.footnote) }
                if let age = commute.forecastAge { Text(age).font(.caption2).foregroundStyle(palette.faint) }
            }
            .lineLimit(1)
            .minimumScaleFactor(isLargeType ? 0.6 : 0.7)
            .accessibilityElement(children: .combine)
        } else if let gap = commute.forecastGap {
            Text(gap).font(.caption2).foregroundStyle(palette.faint)
        }
    }

    private func role(of outlook: Outlook, in next: NextTrains) -> WatchTrainRow.Role {
        if outlook == next.goNow?.outlook { return .goNow(minutesLeft: next.minutesLeft) }
        return outlook == next.next?.outlook ? .next : .later
    }

    /// The line comes in from the edge beside where you're going, which you can tap to change.
    private func header(_ color: Color) -> some View {
        HStack(spacing: 4) {
            Button { picking = .destination } label: {
                VStack(alignment: .leading, spacing: 0) {
                    (Text(destinationName) + Text("\u{A0}") + Text(Image(systemName: "chevron.down")).font(.footnote))
                        .font(.system(.headline, weight: .bold))
                        .lineLimit(isLargeType ? 1 : 2)
                        .minimumScaleFactor(isLargeType ? 0.7 : 1)
                    if commute.trip != nil, let notice = commute.freshnessNotice { Text(notice).font(.footnote).foregroundStyle(palette.faint) }
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(.rect)
            }
            .accessibilityHint("Changes where you're going")
            if commute.trip != nil {
                Button { commute.swap() } label: {
                    Image(systemName: "arrow.up.arrow.down").font(.system(.footnote, weight: .bold)).frame(width: 38, height: 38).background(palette.chip, in: .circle)
                }
                .accessibilityLabel("Swap direction")
            }
        }
        .padding(.leading, LineRowMetrics.centre + 14 + LineRowMetrics.spacing)
        .padding(.trailing, LineRowMetrics.trailing)
        .background(alignment: .bottomLeading) { LineBend(way: .arriving, color: color) }
    }

    private var destinationName: String { commute.destination.map { "To \(commute.words(for: $0).name)" } ?? "Where to?" }

    /// Side by side, so the next Train stays in sight.
    private var earlierRow: some View {
        LineRow(mark: StopMark(kind: .past), above: .line(palette.past), below: .line(palette.past)) {
            HStack(spacing: 6) {
                if !isLargeType { Text("Earlier").font(.footnote).accessibilityHidden(true) }
                ForEach(commute.earlier) { outlook in
                    Button { viewing = outlook.option } label: {
                        Text(outlook.departure.time)
                            .font(.system(.footnote, weight: .bold))
                            .strikethrough(outlook.isCanceled)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .frame(maxWidth: .infinity, minHeight: 36)
                            .background(palette.chip, in: .capsule)
                    }
                    .accessibilityLabel("\(outlook.departure.time), \(outlook.isCanceled ? "canceled" : outlook.hasLeft(at: commute.now) ? "left" : "too late to catch")")
                    .accessibilityHint("Shows the journey")
                }
            }
            .foregroundStyle(palette.faint)
            .padding(.vertical, 4)
        }
    }

    private func nearbyPanel(_ ride: Ride) -> some View {
        Button { commute.follow(ride.option) } label: {
            VStack(alignment: .leading, spacing: 2) {
                Label("Nearby: the \(ride.option.departure.time)", systemImage: "location.fill").font(.system(.footnote, weight: .bold))
                Text(commute.arrivalLine(ride)).font(.system(.title3, weight: .bold)).lines(2, shrinkingTo: 0.7)
                Text(commute.nextStep(ride).delay).font(.footnote).foregroundStyle(palette.faint)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .background(palette.card, in: .rect(cornerRadius: 14))
            .contentShape(.rect)
            .accessibilityElement(children: .combine)
        }
        .accessibilityHint("Goes with this train")
        .padding(.bottom, 8)
    }
}
