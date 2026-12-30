import CommuteCore
import SwiftUI

/// One stop on the line, in as few words as a wrist has room for: when you leave and when you're there, then the Trains.
struct WatchTrainRow: View {
    enum Role: Equatable { case goNow(minutesLeft: Int), next, later }

    let outlook: Outlook
    let plan: Plan
    let role: Role
    /// Beside the time you're there, because the top of the list scrolls away.
    let destination: String?
    /// The list has Trains from several Stations.
    let namesStart: Bool
    @Environment(\.palette) private var palette
    @Environment(\.dynamicTypeSize) private var typeSize

    private var isNext: Bool { role == .next }

    var body: some View {
        let track = LineTrack.line(palette.line(outlook.option.legs[outlook.option.mainLeg].line))
        LineRow(mark: StopMark(kind: mark), above: track, below: track) {
            VStack(alignment: .leading, spacing: 1) {
                Beside(alignment: .firstTextBaseline, spacing: 6, stackedSpacing: 0) {
                    column(plan.leaveBy == nil ? outlook.option.legs[0].kind : "Leave", leaves).besideStop()
                    column(plan.finish?.name ?? destination ?? "Arrive", plan.arrival.time)
                }
                if outlook.isCanceled { Text("Canceled").font(.system(.footnote, weight: .bold)).foregroundStyle(palette.hurry) }
                if case .goNow(let minutes) = role {
                    Text(NextTrains.left(minutes)).font(.system(.footnote, weight: .bold)).foregroundStyle(palette.hurry)
                }
                ForEach(outlook.option.legs.indices, id: \.self) { train($0) }
                if !outlook.isCanceled { warnings }
            }
            .padding(.vertical, isNext ? 4 : 7)
        }
        .accessibilityElement(children: .combine)
    }

    /// A time under its name: two bare times don't say what you'd be choosing.
    private func column(_ name: String, _ time: String) -> some View {
        let isLarge = typeSize.isAccessibilitySize
        let label = Text(name).font(.system(.caption2, weight: .bold)).foregroundStyle(palette.faint)
        let clock = Text(time)
            .font(.system(isNext && !isLarge ? .title2 : .headline, weight: .bold))
            .strikethrough(outlook.isCanceled)
            .foregroundStyle(outlook.isCanceled ? palette.faint : palette.text)
        return Group {
            if isLarge { NameAndTime { label; clock } } else { VStack(alignment: .leading, spacing: 0) { label; clock } }
        }
        .lines(1, shrinkingTo: 0.6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var mark: StopMark.Kind {
        if outlook.isCanceled { return .canceled }
        return switch role {
        case .goNow: .goNow
        case .next: .next
        case .later: .minor
        }
    }

    private var leaves: String {
        if case .goNow = role { return "Now" }
        return (plan.leaveBy ?? outlook.departure).time
    }

    private func train(_ index: Int) -> some View {
        let isLate = !outlook.isCanceled && outlook.minutesLate(leg: index) > 0
        let tag = TrainTag(leg: outlook.option.legs[index], font: .system(.footnote, weight: .bold), isCanceled: outlook.isCanceled)
        let words = Text(outlook.trainWords(leg: index, namesStart: namesStart))
            .font(.system(.footnote, weight: isLate ? .bold : .regular))
            .foregroundStyle(isLate ? palette.warning : isNext ? palette.text : palette.faint)
        // Beside the tag, a stop's name would wrap at every word.
        return ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 5) { tag; words.lineLimit(1) }
            VStack(alignment: .leading, spacing: 2) { tag; words }
        }
    }

    @ViewBuilder private var warnings: some View {
        let legs = outlook.option.legs
        if legs[0].mayLeaveEarly { Text("May leave 5 min early").font(.footnote).foregroundStyle(palette.hurry) }
        if outlook.mayMissChange {
            Text(legs.count == 2 ? "You may miss the change at \(legs[1].origin.name)" : "You may miss a change").font(.footnote).foregroundStyle(palette.hurry)
        }
    }
}
