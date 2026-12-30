import CommuteCore
import SwiftUI

/// A Train from your Station, before you've said where to: when it leaves and where its line ends.
struct DepartureRow: View {
    let outlook: Outlook
    let plan: Plan
    let now: Date
    let above, below: LineTrack
    @Environment(\.palette) private var palette
    @Environment(\.dynamicTypeSize) private var typeSize

    private var leg: Option.Leg { outlook.option.legs[0] }
    private var isLate: Bool { !outlook.isCanceled && outlook.minutesLate > 0 }

    var body: some View {
        LineRow(mark: StopMark(kind: outlook.isCanceled ? .canceled : .minor), above: above, below: below) {
            VStack(alignment: .leading, spacing: 3) {
                let headsign = Text(leg.headsign).font(.helvetica(17))
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(outlook.departure.time)
                        .font(.helvetica(26, bold: true))
                        .strikethrough(outlook.isCanceled)
                        .foregroundStyle(outlook.isCanceled ? palette.faint : palette.text)
                        .layoutPriority(1)
                    if !typeSize.isAccessibilitySize { headsign }
                    Spacer(minLength: 0)
                    RowChevron(opens: true)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .besideStop()
                if typeSize.isAccessibilitySize { headsign }
                let words = Text(details)
                    .font(.helvetica(15, bold: isLate))
                    .foregroundStyle(outlook.isCanceled ? palette.hurry : isLate ? palette.warning : palette.faint)
                if typeSize.isAccessibilitySize, leg.lineName == nil {
                    leg.pictured(words, in: palette.line(leg.line)).font(.helvetica(15))
                } else {
                    Beside(alignment: .firstTextBaseline, spacing: 8) {
                        TrainTag(leg: leg, font: .helvetica(14, bold: true), isCanceled: outlook.isCanceled)
                        words
                    }
                }
            }
            .padding(.vertical, 10)
            .overlay(alignment: .bottom) { palette.text.opacity(0.15).frame(height: 1) }
        }
        .accessibilityElement(children: .combine)
    }

    /// "Tomorrow, leave 5:06, 4 min late, track 2".
    private var details: String {
        let day = outlook.departure.day(from: now)
        let leave = outlook.isCanceled ? nil : plan.leaveBy.map { $0 < now ? "leave now" : "leave \($0.time)" }
        let words = ([day == now.day(from: now) ? nil : day, leave].compactMap(\.self) + outlook.statusWords(leg: 0)).joined(separator: ", ")
        return words.prefix(1).uppercased() + words.dropFirst()
    }
}

/// A Station around you, and how far it is on foot.
struct StationHeading: View {
    let stop: StationDepartures
    @Environment(\.palette) private var palette

    var body: some View {
        let minutes = Int((stop.walk / 60).rounded(.up))
        VStack(alignment: .leading, spacing: 2) {
            Text(stop.station.name).font(.helvetica(22, bold: true)).besideStop()
            Text(stop.station.system.name + (minutes > 0 ? ", \(minutes) min walk" : ""))
                .font(.helvetica(15))
                .foregroundStyle(palette.faint)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

/// The Stations a Train still calls at, to choose where you're going.
struct GettingOffPicker: View {
    let ride: Ride
    /// Given which of the Train's calls it is.
    let pick: (Int) -> Void
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let leg = ride.option.legs[0], calls = Array(leg.calls.dropFirst()), color = LineTrack.line(palette.line(leg.line))
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: 0) {
                    LineRow(mark: StopMark(kind: .goNow), above: .none, below: color) {
                        Text(leg.name(at: ride.expected(leg.calls[0], leg: 0).departure.time)).font(.helvetica(15)).foregroundStyle(palette.faint).padding(.vertical, 14)
                    }
                    ForEach(calls.indices, id: \.self) { index in
                        let isLast = index == calls.count - 1
                        Button {
                            pick(index + 1)
                            dismiss()
                        } label: {
                            LineRow(mark: StopMark(kind: isLast ? .next : .minor), above: color, below: isLast ? .none : color) {
                                Beside(alignment: .firstTextBaseline, spacing: 12) {
                                    Text(calls[index].station.name).font(.helvetica(19, bold: true))
                                    BesideSpacer(minLength: 0)
                                    Text(ride.expected(calls[index], leg: 0).arrival.time).font(.helvetica(17))
                                }
                                .frame(minHeight: 48)
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("Shows the journey there")
                    }
                }
                .padding(.vertical, 8)
            }
            .foregroundStyle(palette.text)
            .background(palette.ground)
            .mapTitle("Where are you getting off?")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }
}
