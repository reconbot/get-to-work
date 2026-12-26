import CommuteCore
import SwiftUI

/// A Train, or two with a change, as one stop on the list's line.
struct TrainRow: View {
    /// The large one is `selected`: yours, or the next Train until you tap another. A canceled one has no countdown.
    enum Role { case past, goNow(minutesLeft: Int), selected(Countdown?), later }

    let outlook: Outlook
    let plan: Plan
    let role: Role
    let now: Date
    let isRiding: Bool
    /// The list has Trains from several Stations.
    let namesStart: Bool
    @Environment(\.palette) private var palette

    private var option: Option { outlook.option }
    private var isPast: Bool { if case .past = role { true } else { false } }
    private var isLarge: Bool { if case .selected = role { true } else { false } }
    /// Nil an hour or more ahead, where the Train's own time is the large one.
    private var count: CountdownWords? {
        guard case .selected(let countdown?) = role, countdown.minutes != nil else { return nil }
        return CountdownWords(countdown)
    }

    var body: some View {
        let track = LineTrack.line(isPast ? palette.past : palette.line(option.legs[0].line))
        LineRow(mark: StopMark(kind: mark, line: option.legs[0].line), above: track, below: track) {
            words
        }
    }

    private var mark: StopMark.Kind {
        if isRiding { return .train }
        if outlook.isCanceled { return .canceled }
        return switch role {
        case .past: .past
        case .goNow: .goNow
        case .selected: .next
        case .later: .minor
        }
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: isLarge ? 4 : 2) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(outlook.departure.time, tightenedBy: isLarge && count == nil ? 2.5 : 0)
                    .font(.helvetica(!isLarge ? isPast ? 17 : 26 : count == nil ? 60 : 34, bold: true))
                    .strikethrough(outlook.isCanceled)
                    .foregroundStyle(isPast || outlook.isCanceled ? palette.faint : palette.text)
                    .besideStop()
                if case .goNow = role { Text("Go now").font(.helvetica(16, bold: true)).foregroundStyle(palette.hurry) }
                Spacer(minLength: 0)
                Text(ending)
                    .font(.helvetica(isLarge ? 19 : isPast ? 14 : 16, bold: !isPast))
                    .foregroundStyle(outlook.isCanceled ? palette.hurry : isPast ? palette.faint : palette.text)
                RowChevron(opens: isPast || isLarge)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            if !isPast { details }
        }
        .padding(.top, isPast ? 10 : isLarge ? 8 : 12)
        .padding(.bottom, isPast ? 10 : 12)
        // The large one is a card, and the rest are ruled off from each other.
        .background {
            if isLarge { RoundedRectangle(cornerRadius: 14).fill(palette.card).padding(.horizontal, -10) }
        }
        .overlay(alignment: .bottom) {
            if !isLarge { palette.text.opacity(0.15).frame(height: 1) }
        }
        .padding(.vertical, isLarge ? 8 : 0)
    }

    /// "home 6:32", or what became of the Train instead.
    private var ending: String {
        if outlook.isCanceled { return "Canceled" }
        if isPast {
            guard outlook.hasLeft(at: now) else { return "Leaves \(outlook.departure.countdown(from: now))" }
            let minutes = -outlook.departure.minutes(from: now)
            return minutes > 0 ? "Left \(minutes) min ago" : "Left"
        }
        return "\(plan.finish?.kind?.rawValue ?? "arrives") \(plan.arrival.time)"
    }

    @ViewBuilder private var details: some View {
        if outlook.isCanceled {
            small(option.legs[0].name)
        } else {
            if let count {
                large(count)
            } else if isLarge, let leaveBy = plan.leaveBy {
                Text("Leave by \(leaveBy.time)").font(.helvetica(20, bold: true))
            }
            if outlook.minutesLate != 0, let status = outlook.status {
                Text("\(status), scheduled \(option.departure.time)")
                    .font(.helvetica(isLarge ? 15 : 14, bold: true))
                    .foregroundStyle(outlook.minutesLate > 0 ? palette.warning : palette.text)
            }
            small(leaving)
            if option.legs[0].mayLeaveEarly {
                Text("May leave 5 min early").font(.helvetica(14, bold: true)).foregroundStyle(palette.hurry)
            }
            ForEach(Array(option.legs.enumerated().dropFirst()), id: \.offset) { index, leg in
                let wait = outlook.legs[index].departure.minutes(from: outlook.legs[index - 1].arrival)
                let change = leg.system == .subway ? "Change to the \(leg.line) at \(leg.origin.name)" : "Change at \(leg.origin.name)"
                Text(outlook.mayMissChange ? "You may miss the change at \(leg.origin.name)" : "\(change), \(wait) min")
                    .font(.helvetica(14, bold: outlook.mayMissChange))
                    .foregroundStyle(outlook.mayMissChange ? palette.hurry : palette.faint)
            }
        }
    }

    private func large(_ count: CountdownWords) -> some View {
        HStack(alignment: .lastTextBaseline, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(count.big, tightenedBy: 2.5).font(.helvetica(60, bold: true))
                if !count.unit.isEmpty { Text(count.unit).font(.helvetica(22, bold: true)) }
            }
            .layoutPriority(1)
            VStack(alignment: .leading, spacing: 2) {
                Text(count.headline).font(.helvetica(18, bold: true))
                if let leaveBy = plan.leaveBy { Text("Leave by \(leaveBy.time)").font(.helvetica(16)) }
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6)
    }

    /// "From Tarrytown, leave by 5:45, planned track 16". The large Train's leave-by time has a line of its own.
    private var leaving: String {
        let leg = option.legs[0]
        var parts = namesStart ? ["From \(leg.origin.name)"] : []
        if case .goNow(let minutes) = role {
            parts.append("\(minutes) min to spare")
        } else if !isLarge, let leaveBy = plan.leaveBy {
            parts.append("leave by \(leaveBy.time)")
        }
        if let track = outlook.trackWords(leg: 0) { parts.append(track) }
        // Every subway Train says its line: the next one here is often another's.
        if leg.system == .subway { parts.append(leg.name) } else if leg.isBus { parts.append("bus to \(leg.headsign)") } else if isLarge { parts.append("\(leg.headsign) train") }
        let line = parts.joined(separator: ", ")
        return line.prefix(1).uppercased() + line.dropFirst()
    }

    private func small(_ line: String) -> some View {
        Text(line).font(.helvetica(isLarge ? 15 : 14)).foregroundStyle(isLarge ? palette.text : palette.faint)
    }
}

/// Marks a row as something to tap: right when that opens the Journey, down when it makes the row larger.
struct RowChevron: View {
    let opens: Bool
    @Environment(\.palette) private var palette

    var body: some View {
        Image(systemName: opens ? "chevron.right" : "chevron.down")
            .font(.system(size: 14, weight: .bold))
            .foregroundStyle(palette.faint)
            .frame(width: 16)
            .accessibilityHidden(true)
    }
}
