import CommuteCore
import SwiftUI

/// The Ride as a line: where the Train is, the stops still to come, and the Walk at the end.
struct WatchRideView: View {
    let commute: Commute
    let ride: Ride
    @Environment(\.palette) private var palette

    private var journey: Journey { commute.journey(ride) }

    var body: some View {
        let steps = ride.stepsAhead(at: commute.now)
        let hasLeft = ride.stops(at: commute.now).contains { $0.isPassed }
        let behind: LineTrack = hasLeft ? .line(palette.past) : .none
        VStack(spacing: 0) {
            LineRow(above: behind, below: behind) {
                HStack(spacing: 4) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("\(destination) at").font(.headline)
                        Text(journey.arrival.time).font(.system(.largeTitle, weight: .bold))
                    }
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .accessibilityElement(children: .combine)
                    Spacer(minLength: 0)
                    EndJourneyButton(font: .system(.footnote, weight: .bold)) { commute.endRide() }
                }
            }
            LineRow(mark: StopMark(kind: .train, line: line(steps.first)), above: behind, below: before(steps.first)) {
                VStack(alignment: .leading, spacing: 1) {
                    if let doing { Text(doing).font(.system(.headline, weight: .bold)).besideStop() }
                    Text(commute.delayLine(ride)).font(.footnote).foregroundStyle(isTrouble ? palette.warning : palette.faint)
                }
                .padding(.vertical, 8)
            }
            ForEach(Array(steps.enumerated()), id: \.element.id) { index, step in
                row(step, above: before(step), below: index + 1 < steps.count ? before(steps[index + 1]) : walk)
            }
            if let finish = journey.finish {
                LineRow(above: .walk, below: .walk) {
                    Text(finish.place.walk.line).font(.footnote).foregroundStyle(palette.faint).padding(.vertical, 8)
                }
                LineRow(mark: StopMark(kind: .place(finish.kind)), above: .walk, below: .none) {
                    entry(finish.kind.name, journey.arrival, isMain: true)
                }
            }
        }
    }

    /// "Home at", or a Station's name when it isn't home or work.
    private var destination: String {
        journey.finish?.kind.name ?? ride.option.legs[ride.option.legs.count - 1].destination.name
    }

    /// What to do now, unless that's only to sit there while the stops below go by.
    private var doing: String? {
        guard case .riding(_, _, let stopsLeft) = ride.progress(at: commute.now) else { return commute.progressLine(ride) }
        return stopsLeft == 1 ? "Get off next" : nil
    }

    private var isTrouble: Bool {
        let outlook = Outlook(ride.option, realtime: commute.realtime)
        return outlook.isCanceled || ride.mayMissChange || (ride.delay(at: commute.now)?.seconds ?? 0) >= 60
    }

    private var walk: LineTrack { journey.finish == nil ? .none : .walk }

    private func line(_ step: RideStep?) -> String {
        let leg = switch step {
        case .stop(let stop): stop.leg
        case .more(_, let leg): leg
        case nil: ride.option.legs.count - 1
        }
        return ride.option.legs[leg].line
    }

    /// What brings you to a step: its Train, or your own feet to where you board.
    private func before(_ step: RideStep?) -> LineTrack {
        switch step {
        case .stop(let stop) where stop.kind == .board: stop.leg == 0 && journey.start == nil ? .none : .walk
        case nil: walk
        default: .line(palette.line(line(step)))
        }
    }

    @ViewBuilder private func row(_ step: RideStep, above: LineTrack, below: LineTrack) -> some View {
        switch step {
        case .more(let count, _):
            LineRow(mark: StopMark(kind: .minor), above: above, below: below) {
                Text("\(count) more stops").font(.footnote).foregroundStyle(palette.faint).padding(.vertical, 4)
            }
        case .stop(let stop) where stop.kind == .board && stop.leg > 0:
            LineRow(mark: StopMark(kind: .goNow), above: above, below: below) {
                entry("Change to the \(ride.option.legs[stop.leg].departure.time)", stop.time, isMain: true)
            }
        case .stop(let stop):
            LineRow(mark: StopMark(kind: stop.kind == .pass ? .minor : .next), above: above, below: below) {
                entry(stop.station.name, stop.time, isMain: stop.kind != .pass)
            }
        }
    }

    private func entry(_ name: String, _ time: Date, isMain: Bool) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(name).lineLimit(2)
            Spacer(minLength: 4)
            Text(time.time).monospacedDigit().layoutPriority(1)
        }
        .font(isMain ? .system(.headline, weight: .bold) : .footnote)
        .padding(.vertical, isMain ? 8 : 4)
        .accessibilityElement(children: .combine)
    }
}
