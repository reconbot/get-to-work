import CommuteCore
import SwiftUI

/// One stop on the list's line: when you leave and when you're there, then the Trains that take you.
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
    @Environment(\.dynamicTypeSize) private var typeSize

    private var option: Option { outlook.option }
    private var isPast: Bool { if case .past = role { true } else { false } }
    private var isLarge: Bool { if case .selected = role { true } else { false } }
    /// The one you look out for gives the row its color.
    private var line: String { option.legs[option.mainLeg].line }
    private var leaves: (name: String, time: String) {
        switch role {
        case .goNow: ("Leave", "Now")
        case .selected(let countdown?) where plan.leaveBy != nil:
            switch countdown.goal {
            case .leaving: ("Leave", plan.leaveBy?.time ?? "Now")
            case .goingNow: ("Leave", "Now")
            // Too late to walk it.
            case .train: (option.legs[0].kind, outlook.departure.time)
            }
        default: (plan.leaveBy == nil ? option.legs[0].kind : "Leave", (plan.leaveBy ?? outlook.departure).time)
        }
    }

    /// Nil an hour or more ahead, where the time of day says enough.
    private var count: CountdownWords? {
        guard case .selected(let countdown?) = role, countdown.minutes != nil else { return nil }
        return CountdownWords(countdown)
    }

    var body: some View {
        let track = LineTrack.line(isPast ? palette.past : palette.line(line))
        LineRow(mark: StopMark(kind: mark), above: track, below: track) {
            words
        }
    }

    private var mark: StopMark.Kind {
        if isRiding { return .train(option.legs[option.mainLeg]) }
        if outlook.isCanceled { return .canceled }
        return switch role {
        case .past: .past
        case .goNow: .goNow
        case .selected: .next
        case .later: .minor
        }
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: isLarge ? 4 : 3) {
            if isPast { past } else if typeSize.isAccessibilitySize { largeType } else {
                if isLarge { columns } else { times }
                details
            }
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

    /// At the accessibility sizes: when to leave, how long you have and when you're there, a line each.
    @ViewBuilder private var largeType: some View {
        if outlook.isCanceled, !isLarge {
            // It's not one to catch, so its times would only be in the way.
            (Text(outlook.departure.time).strikethrough() + Text(" canceled"))
                .font(.helvetica(15, bold: true)).foregroundStyle(palette.hurry).besideStop()
        } else {
            HStack {
                if isLarge { timeLine(leaves.name, leaves.time) } else { pair }
                Spacer(minLength: 0)
                RowChevron(opens: isLarge)
            }
            .besideStop()
            if isLarge {
                if let left { Text(left).font(.helvetica(26, bold: true)).foregroundStyle(palette.hurry) }
                timeLine(finish, plan.arrival.time)
                if outlook.isCanceled { Text("Canceled").font(.helvetica(20, bold: true)).foregroundStyle(palette.hurry) }
            } else { hurry }
            notes
        }
    }

    private func timeLine(_ name: String, _ time: String) -> some View {
        NameAndTime {
            Text(name).font(.helvetica(15, bold: true))
            Text(time).font(.helvetica(26, bold: true)).strikethrough(outlook.isCanceled)
        }
        .foregroundStyle(outlook.isCanceled ? palette.faint : palette.text)
    }

    /// "16 min left" to leave, or "in 5 min" for a Train it's too late to walk to.
    private var left: String? {
        guard case .selected(let countdown?) = role, let minutes = countdown.minutes else { return nil }
        guard countdown.goal == .train else { return NextTrains.left(minutes) }
        return minutes > 0 ? "in \(minutes) min" : "Leaving"
    }

    /// "4:54 train", and what became of it.
    private var past: some View {
        let leg = option.legs[0], time = outlook.departure.time
        return Beside(alignment: .firstTextBaseline, spacing: 12) {
            Text(leg.lineName.map { "\($0) \(time)" } ?? "\(time) \(leg.isBus ? "bus" : "train")")
                .strikethrough(outlook.isCanceled)
                .besideStop()
            BesideSpacer(minLength: 0)
            Text(outcome).foregroundStyle(outlook.isCanceled ? palette.hurry : palette.faint)
            if !typeSize.isAccessibilitySize { RowChevron(opens: true) }
        }
        .font(.helvetica(15))
        .foregroundStyle(palette.faint)
        .lineLimit(1)
        .minimumScaleFactor(0.6)
    }

    private var outcome: String {
        if outlook.isCanceled { return "Canceled" }
        if isRiding { return "Your \(option.legs[0].noun)" }
        guard outlook.hasLeft(at: now) else { return "Leaves \(outlook.departure.countdown(from: now))" }
        let minutes = -outlook.departure.minutes(from: now)
        return minutes > 0 ? "Left \(minutes) min ago" : "Left"
    }

    /// "5:48 → 6:51".
    private var times: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            pair.besideStop()
            Spacer(minLength: 0)
            hurry
            RowChevron(opens: false)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6)
    }

    private var pair: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(leaves.time).accessibilityLabel("\(leaves.name) \(leaves.time)")
            Image(systemName: "arrow.right").font(.system(size: 15, weight: .bold)).foregroundStyle(palette.faint).accessibilityHidden(true)
            Text(plan.arrival.time).accessibilityLabel("\(finish) \(plan.arrival.time)")
        }
        .font(.helvetica(26, bold: true))
        .strikethrough(outlook.isCanceled)
        .foregroundStyle(outlook.isCanceled ? palette.faint : palette.text)
        .lineLimit(1)
        .minimumScaleFactor(0.6)
    }

    /// Why this isn't just another Train.
    @ViewBuilder private var hurry: some View {
        if outlook.isCanceled {
            Text("Canceled").font(.helvetica(16, bold: true)).foregroundStyle(palette.hurry)
        } else if case .goNow(let minutes) = role {
            Text(NextTrains.left(minutes)).font(.helvetica(14, bold: true)).foregroundStyle(palette.hurry)
        }
    }

    private var finish: String { plan.finish?.name ?? "Arrives" }

    /// The same two times, each under its name.
    private var columns: some View {
        HStack(spacing: 12) {
            column(leaves.name, leaves.time).besideStop()
            column(finish, plan.arrival.time)
            RowChevron(opens: true)
        }
    }

    private func column(_ name: String, _ time: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(name).font(.helvetica(15, bold: true))
            Text(time, tightenedBy: 1.5)
                .font(.helvetica(38, bold: true))
                .strikethrough(outlook.isCanceled)
                .foregroundStyle(outlook.isCanceled ? palette.faint : palette.text)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var details: some View {
        if outlook.isCanceled {
            if isLarge { Text("Canceled").font(.helvetica(20, bold: true)).foregroundStyle(palette.hurry) }
        } else if let count {
            large(count)
        }
        notes
    }

    /// The Trains, and what to know about them.
    @ViewBuilder private var notes: some View {
        if isRiding { Text("Your \(option.legs[option.mainLeg].noun)").font(.helvetica(15, bold: true)) }
        ForEach(option.legs.indices, id: \.self) { train($0) }
        if !outlook.isCanceled {
            if option.legs[0].mayLeaveEarly { alert("May leave 5 min early") }
            if outlook.mayMissChange {
                alert(option.legs.count == 2 ? "You may miss the change at \(option.legs[1].origin.name)" : "You may miss a change")
            }
        }
    }

    private func train(_ index: Int) -> some View {
        let leg = option.legs[index], isLate = !outlook.isCanceled && outlook.minutesLate(leg: index) > 0
        // A subway Station or a bus stop is worth naming before the first Train too: there may be several near you.
        let namesStart = namesStart || isLarge && leg.lineName != nil
        // Only the picture when it's large, unless the line has a name to look for.
        let isPicture = typeSize.isAccessibilitySize && leg.lineName == nil
        let layout = typeSize.isAccessibilitySize && !isPicture
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
        return layout {
            TrainTag(leg: leg, font: .helvetica(isLarge ? 15 : 14, bold: true), isCanceled: outlook.isCanceled, isPicture: isPicture)
            Text(outlook.trainWords(leg: index, namesStart: namesStart, namesEnd: isLarge))
                .font(.helvetica(isLarge ? 16 : 15, bold: isLate))
                .foregroundStyle(isLate ? palette.warning : isLarge ? palette.text : palette.faint)
                .multilineTextAlignment(.leading)
        }
    }

    private func alert(_ words: String) -> some View {
        Text(words).font(.helvetica(14, bold: true)).foregroundStyle(palette.hurry)
    }

    private func large(_ count: CountdownWords) -> some View {
        HStack(alignment: .lastTextBaseline, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(count.big, tightenedBy: 2.5).font(.helvetica(60, bold: true))
                if !count.unit.isEmpty { Text(count.unit).font(.helvetica(22, bold: true)) }
            }
            .layoutPriority(1)
            Text(count.headline).font(.helvetica(18, bold: true))
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6)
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
