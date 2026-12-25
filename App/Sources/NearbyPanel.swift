import CommuteCore
import SwiftUI

/// The Train you seem to be on, on its own stretch of line at the top of the list.
struct NearbyPanel: View {
    let commute: Commute
    let ride: Ride
    @Environment(\.palette) private var palette

    var body: some View {
        let journey = commute.journey(ride)
        let last = ride.option.legs[ride.option.legs.count - 1].destination
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Label("Nearby: your train, the \(ride.option.departure.time)", systemImage: "location.fill").font(.helvetica(15, bold: true))
                Spacer(minLength: 8)
                RowChevron(opens: true)
            }
            HStack(alignment: .firstTextBaseline) {
                Text("\(journey.finish?.kind.name ?? "Arrives") \(journey.arrival.time)", tightenedBy: 1.5)
                    .font(.helvetica(42, bold: true))
                Spacer(minLength: 8)
                if journey.finish != nil { Text("\(last.name) \(journey.trainArrival.time)").font(.helvetica(16, bold: true)) }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            Text(commute.delayLine(ride)).font(.helvetica(14)).foregroundStyle(palette.faint)
            RideStrip(stops: ride.stops(at: commute.now), lines: ride.option.legs.map(\.line))
                .frame(height: 56)
                .padding(.horizontal, -16)
                .accessibilityHidden(true)
            Text(commute.progressLine(ride)).font(.helvetica(15))
        }
        .foregroundStyle(palette.text)
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.card)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

/// A Ride running left to right: the last stops passed, the Train, and all those to come.
private struct RideStrip: View {
    let stops: [RideStop]
    /// By leg.
    let lines: [String]
    @Environment(\.palette) private var palette

    private static let train: CGFloat = 80, first: CGFloat = 118

    var body: some View {
        GeometryReader { space in
            let ahead = stops.filter { !$0.isPassed }
            let y: CGFloat = 36, end = space.size.width - 44
            let gap = ahead.count > 1 ? (end - Self.first) / CGFloat(ahead.count - 1) : 0
            let place = { (index: Int) in ahead.count > 1 ? Self.first + CGFloat(index) * gap : end }
            ZStack {
                stretch(from: -10, to: Self.train, y: y).stroke(palette.past, lineWidth: 14)
                ForEach(Array(ahead.enumerated()), id: \.element.id) { index, stop in
                    stretch(from: index == 0 ? Self.train : place(index - 1), to: place(index), y: y)
                        .stroke(palette.line(lines[stop.leg]), lineWidth: 14)
                }
                Path { path in
                    path.move(to: CGPoint(x: end, y: y))
                    path.addLine(to: CGPoint(x: end + 60, y: y - 60))
                }
                .stroke(palette.line(lines[lines.count - 1]), lineWidth: 14)
                ForEach(0..<min(2, stops.count - ahead.count), id: \.self) { index in
                    StopMark(kind: .past).position(x: 42 - CGFloat(index) * 30, y: y)
                }
                ForEach(Array(ahead.enumerated()), id: \.element.id) { index, stop in
                    StopMark(kind: stop.kind == .pass ? .minor : index == ahead.count - 1 ? .next : .goNow)
                        .scaleEffect(stop.kind == .pass && gap < 14 ? 0.6 : 1)
                        .position(x: place(index), y: y)
                }
                StopMark(kind: .train, line: lines[ahead.first?.leg ?? lines.count - 1]).position(x: Self.train, y: y)
            }
        }
        .clipped()
    }

    private func stretch(from start: CGFloat, to end: CGFloat, y: CGFloat) -> Path {
        Path { path in
            path.move(to: CGPoint(x: start, y: y))
            path.addLine(to: CGPoint(x: end, y: y))
        }
    }
}
