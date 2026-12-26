import CommuteCore
import SwiftUI

/// One stop on the line, in as few words as a wrist has room for: when you leave and when you're there, then the Trains.
struct WatchTrainRow: View {
    enum Role: Equatable { case goNow(minutesLeft: Int), next, later }

    let outlook: Outlook
    let plan: Plan
    let role: Role
    /// The list has Trains from several Stations.
    let namesStart: Bool
    @Environment(\.palette) private var palette

    private var isNext: Bool { role == .next }

    var body: some View {
        let track = LineTrack.line(palette.line(outlook.option.legs[outlook.option.mainLeg].line))
        LineRow(mark: StopMark(kind: mark), above: track, below: track) {
            VStack(alignment: .leading, spacing: 1) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(leaves).accessibilityLabel("\(plan.leaveBy == nil ? "Train" : "Leave") \(leaves)")
                        Image(systemName: "arrow.right").font(.system(.footnote, weight: .bold)).foregroundStyle(palette.faint).accessibilityHidden(true)
                        Text(plan.arrival.time).accessibilityLabel("\(plan.finish?.name ?? "Arrives") \(plan.arrival.time)")
                    }
                    .font(.system(isNext ? .title2 : .headline, weight: .bold))
                    .strikethrough(outlook.isCanceled)
                    .foregroundStyle(outlook.isCanceled ? palette.faint : palette.text)
                    .besideStop()
                    Spacer(minLength: 0)
                    if outlook.isCanceled {
                        Text("Canceled").font(.system(.footnote, weight: .bold)).foregroundStyle(palette.hurry)
                    }
                }
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                if case .goNow(let minutes) = role {
                    Text("\(minutes) min to spare").font(.system(.footnote, weight: .bold)).foregroundStyle(palette.hurry)
                }
                ForEach(outlook.option.legs.indices, id: \.self) { train($0) }
                if !outlook.isCanceled { warnings }
            }
            .padding(.vertical, isNext ? 4 : 7)
        }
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
        return HStack(alignment: .firstTextBaseline, spacing: 5) {
            Circle().fill(palette.line(outlook.option.legs[index].line)).frame(width: 7, height: 7).accessibilityHidden(true)
            Text(outlook.trainWords(leg: index, namesStart: namesStart))
                .font(.system(.footnote, weight: isLate ? .bold : .regular))
                .foregroundStyle(isLate ? palette.warning : isNext ? palette.text : palette.faint)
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
