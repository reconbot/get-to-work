import CommuteCore
import SwiftUI

/// A Ride on the wrist: the next step as one big number, then the Stations to come a turn of the crown
/// away. It's the one you're on, or a preview of another that you can follow from here.
struct WatchRideView: View {
    let commute: Commute
    let ride: Ride
    /// For CI's screenshots, which can't turn the crown.
    @State private var page = UserDefaults.standard.integer(forKey: "page")
    @Environment(\.palette) private var palette
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.dismiss) private var dismiss

    private var isFollowing: Bool { commute.ride?.option == ride.option }
    private var train: Option.Leg { ride.option.legs[currentLeg] }
    private var line: String { train.line }

    private var currentLeg: Int {
        switch ride.progress(at: commute.now) {
        case .waiting: 0
        case .riding(let leg, _, _): leg
        case .changing(_, let leg): leg
        case .arrived: ride.option.legs.count - 1
        }
    }

    private var getsOffNext: Bool {
        guard case .riding(_, _, let stopsLeft) = ride.progress(at: commute.now) else { return false }
        return stopsLeft == 1 && commute.presence(on: ride) != .elsewhere
    }

    var body: some View {
        TabView(selection: $page) {
            nextStepPage
                .containerBackground(for: .tabView) {
                    // Darker than the line, for white words over it.
                    if getsOffNext { ZStack { Color.line(line); Color.black.opacity(0.3) } } else { palette.ground }
                }
                .tag(0)
            ScrollView { stations }
                .containerBackground(palette.ground, for: .tabView)
                .tag(1)
        }
        .tabViewStyle(.verticalPage)
        .foregroundStyle(palette.text)
        .toolbar {
            if isFollowing {
                ToolbarItem(placement: .topBarLeading) {
                    Button { commute.endRide() } label: { Text("End").fontWeight(.bold).foregroundStyle(getsOffNext ? palette.text : palette.hurry) }
                        .accessibilityLabel("End journey")
                }
            }
        }
    }

    /// Large words need more than the screen, so there they scroll.
    @ViewBuilder private var nextStepPage: some View {
        if typeSize.isAccessibilitySize { ScrollView { nextStep } } else { nextStep.minimumScaleFactor(0.5) }
    }

    private var nextStep: some View {
        let words = commute.nextStep(ride)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 5) {
                // Once you're off the last one, there's nothing to look out for. The words below name it, and a
                // line of its own would push all this up under the back button.
                if ride.progress(at: commute.now) != .arrived { TrainTag(leg: train, font: .system(.footnote, weight: .bold), isPicture: true) }
                Text(words.title).font(.system(.headline, weight: .bold)).lines(1)
            }
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(words.big).font(.system(size: 70, weight: .bold)).monospacedDigit()
                if !words.unit.isEmpty { Text(words.unit).font(.system(.title3, weight: .bold)) }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            Text(words.detail).font(.footnote).lines(2)
            if isFollowing, let change = commute.recentSwitch {
                Button { commute.clearSwitch() } label: { Text(change.words).font(.footnote.bold()).lines(2) }
                    .buttonStyle(.plain)
                    .accessibilityHint("Clears this message")
                    .news(of: change, in: commute, isShown: page == 0)
            }
            Text(words.warning ?? words.delay)
                .font(.footnote)
                .foregroundStyle(getsOffNext ? palette.text : words.warning != nil || isLate ? palette.warning : palette.faint)
                // A second line would push the title up under the back button.
                .lines(isFollowing ? 2 : 1)
            // The other warnings are about the Train, and stand in for this.
            if words.warning != nil, commute.presence(on: ride) == .elsewhere {
                Text(words.delay).font(.footnote).foregroundStyle(isLate ? palette.warning : palette.faint).lines(2)
            }
            if !isFollowing {
                Button { follow() } label: { Text("Go").fontWeight(.bold).foregroundStyle(palette.ground).frame(maxWidth: .infinity, minHeight: 36).background(palette.text, in: .capsule) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Go with this \(train.noun)")
                    .padding(.top, 6)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .padding(.horizontal, 8)
    }

    /// The board turns into the Ride underneath.
    private func follow() {
        commute.follow(ride.option)
        dismiss()
    }

    private var isLate: Bool { (ride.delay(at: commute.now)?.seconds ?? 0) >= 60 }

    @ViewBuilder private var stations: some View {
        let plan = commute.plan(ride), stops = ride.stops(at: commute.now), ahead = stops.filter { !$0.isPassed }
        let isWalking = plan.finish != nil && commute.presence(on: ride) != .elsewhere
        VStack(spacing: 0) {
            if let warning = commute.feedWarning {
                Text(warning).font(.footnote).foregroundStyle(palette.warning).frame(maxWidth: .infinity, alignment: .leading).padding(8)
            }
            if case .riding = ride.progress(at: commute.now) {
                LineRow(mark: StopMark(kind: .train(train)), above: .line(palette.past), below: .line(palette.line(line))) {
                    Text(commute.nextStep(ride).delay).font(.footnote).foregroundStyle(isLate ? palette.warning : palette.faint).padding(.vertical, 8)
                }
            }
            ForEach(Array(ahead.enumerated()), id: \.element.id) { index, stop in
                row(stop, above: stop.id == stops.first?.id ? .none : stop.kind == .board ? .walk : .line(color(stop)),
                    below: index + 1 < ahead.count ? (ahead[index + 1].kind == .board ? .walk : .line(color(stop))) : isWalking ? .walk : .none)
            }
            if isWalking, let finish = plan.finish {
                LineRow(above: .walk, below: .walk) {
                    Text(finish.place.walk.line).font(.footnote).foregroundStyle(palette.faint).padding(.vertical, 8)
                }
                LineRow(mark: StopMark(kind: .place(finish.symbol)), above: .walk, below: .none) {
                    entry(finish.name, plan.arrival, isMain: true)
                }
            }
        }
    }

    private func color(_ stop: RideStop) -> Color { palette.line(ride.option.legs[stop.leg].line) }

    @ViewBuilder private func row(_ stop: RideStop, above: LineTrack, below: LineTrack) -> some View {
        if stop.kind == .board, stop.leg > 0 {
            LineRow(mark: StopMark(kind: .goNow), above: above, below: below) {
                let leg = ride.option.legs[stop.leg]
                entry("Change to the \(leg.lineName ?? leg.departure.time)", stop.time, isMain: true)
            }
        } else {
            LineRow(mark: StopMark(kind: stop.kind == .pass ? .minor : .next), above: above, below: below) {
                entry(stop.station.name, stop.time, isMain: stop.kind != .pass)
            }
        }
    }

    private func entry(_ name: String, _ time: Date, isMain: Bool) -> some View {
        Beside(alignment: .firstTextBaseline) {
            Text(name).lines(2)
            BesideSpacer(minLength: 4)
            Text(time.time).monospacedDigit().layoutPriority(1)
        }
        .font(isMain ? .system(.headline, weight: .bold) : .footnote)
        .padding(.vertical, isMain ? 8 : 5)
        .accessibilityElement(children: .combine)
    }
}
