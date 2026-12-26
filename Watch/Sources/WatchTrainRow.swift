import CommuteCore
import SwiftUI

/// A Train as one stop on the line, in as few words as a wrist has room for.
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
        let track = LineTrack.line(palette.line(outlook.option.legs[0].line))
        LineRow(mark: StopMark(kind: mark), above: track, below: track) {
            VStack(alignment: .leading, spacing: 1) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(outlook.departure.time)
                        .font(.system(isNext ? .largeTitle : .title3, weight: .bold))
                        .strikethrough(outlook.isCanceled)
                        .foregroundStyle(outlook.isCanceled ? palette.faint : palette.text)
                        .besideStop()
                    if case .goNow = role { Text("Go now").font(.system(.footnote, weight: .bold)).foregroundStyle(palette.hurry) }
                    Spacer(minLength: 0)
                    if outlook.isCanceled {
                        Text("Canceled").font(.system(.footnote, weight: .bold)).foregroundStyle(palette.hurry)
                    } else if role == .later {
                        Text(arrival).font(.footnote)
                    }
                }
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                if !outlook.isCanceled { details }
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

    /// "4 train": the next one here is often another line's.
    private var subway: String? {
        let leg = outlook.option.legs[0]
        return leg.system == .subway ? "\(leg.line) train" : nil
    }

    /// "home 6:32".
    private var arrival: String { "\(plan.finish?.kind?.rawValue ?? "arrives") \(plan.arrival.time)" }

    @ViewBuilder private var details: some View {
        let leaveBy = plan.leaveBy.map { "Leave by \($0.time)" }
        if isNext, let leaveBy { Text(leaveBy).font(.system(.headline, weight: .bold)) }
        if outlook.minutesLate != 0, let status = outlook.status {
            Text("\(status), was \(outlook.option.departure.time)")
                .font(.system(.footnote, weight: .bold))
                .foregroundStyle(outlook.minutesLate > 0 ? palette.warning : palette.text)
        }
        if namesStart { small(["From \(outlook.option.legs[0].origin.name)"]) }
        switch role {
        case .goNow(let minutes): small(["\(minutes) min to spare", arrival])
        case .next: small([outlook.option.legs[0].isBus ? "Bus" : subway ?? outlook.trackLine, arrival])
        case .later: small([subway, leaveBy])
        }
        if outlook.option.legs[0].mayLeaveEarly {
            Text("May leave 5 min early").font(.footnote).foregroundStyle(palette.hurry)
        }
        if outlook.option.legs.count > 1 {
            let station = outlook.option.legs.dropFirst().map(\.origin.name).joined(separator: ", then ")
            Text(outlook.mayMissChange ? "You may miss the change at \(station)" : "Change at \(station)")
                .font(.footnote)
                .foregroundStyle(outlook.mayMissChange ? palette.hurry : palette.faint)
        }
    }

    @ViewBuilder private func small(_ parts: [String?]) -> some View {
        let line = parts.compactMap(\.self).joined(separator: ", ")
        if !line.isEmpty { Text(line).font(.footnote).foregroundStyle(isNext ? palette.text : palette.faint) }
    }
}
