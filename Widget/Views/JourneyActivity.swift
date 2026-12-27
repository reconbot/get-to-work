import ActivityKit
import CommuteCore
import SwiftUI

/// The Journey's Live Activity. Everything about it can change, even which Journey it's for, so it has no fixed part.
struct JourneyActivity: ActivityAttributes {
    typealias ContentState = JourneyCard
}

extension JourneyCard {
    /// iOS draws a Live Activity again when it goes stale, which is set for when `step` has passed.
    func step(isStale: Bool) -> Step { isStale ? next ?? step : step }

    func content() -> ActivityContent<JourneyCard> { ActivityContent(state: self, staleDate: changesAt) }
}

extension JourneyCard.Step {
    var icon: String {
        switch symbol {
        case .walk: "figure.walk"
        case .train: "tram.fill"
        case .bus: "bus.fill"
        case .arrived: "checkmark"
        case .trouble: "exclamationmark.triangle.fill"
        }
    }

    var isCounted: Bool { symbol != .arrived && symbol != .trouble }
}

/// Counts down by itself with the app closed, which only iOS's own timers do. `shownAt` stops it there, for screenshots.
struct StepCountdown: View {
    let step: JourneyCard.Step
    var shownAt: Date?

    var body: some View {
        let now = shownAt ?? .now
        if step.isCounted {
            Text(timerInterval: min(now, step.date)...step.date, pauseTime: shownAt, countsDown: true).monospacedDigit()
        } else {
            Text(step.date.time)
        }
    }
}

/// On the Lock Screen, where iOS cuts off what's taller than 160 points.
struct JourneyLockScreen: View {
    let card: JourneyCard
    let isStale: Bool
    let palette: Palette
    var shownAt: Date?

    var body: some View {
        let step = card.step(isStale: isStale)
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(step.name).font(.sign(20)).lineLimit(1).minimumScaleFactor(0.7)
                Spacer(minLength: 0)
                // A timer takes all the width it's offered.
                StepCountdown(step: step, shownAt: shownAt).font(.sign(28)).multilineTextAlignment(.trailing).lineLimit(1).minimumScaleFactor(0.6).frame(width: 118, alignment: .trailing)
            }
            JourneyDetails(card: card, step: step, palette: palette)
        }
        .foregroundStyle(palette.text)
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// What's under the countdown, on the Lock Screen and in the open Dynamic Island.
struct JourneyDetails: View {
    let card: JourneyCard
    let step: JourneyCard.Step
    let palette: Palette

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(step.detail).font(.sign(14, bold: false)).lineLimit(1).minimumScaleFactor(0.7)
            VStack(spacing: 4) {
                ZStack {
                    Capsule().fill(palette.line(card.line)).frame(height: 10)
                    HStack {
                        ForEach(card.stops.indices, id: \.self) { index in
                            if index > 0 { Spacer(minLength: 0) }
                            Circle().fill(palette.stop).frame(width: 6, height: 6)
                        }
                    }
                    .padding(.horizontal, 2)
                }
                HStack(spacing: 6) {
                    ForEach(card.stops.indices, id: \.self) { index in
                        if index > 0 { Spacer(minLength: 0) }
                        Text("\(card.stops[index].name) \(card.stops[index].date.time)").lineLimit(1).minimumScaleFactor(0.7)
                    }
                }
                .font(.sign(13))
            }
            Text(card.news).font(.sign(12, bold: false)).foregroundStyle(card.isWarning ? palette.warning : palette.text.opacity(0.75)).lineLimit(1).minimumScaleFactor(0.7)
        }
    }
}

/// At the top of the Watch's Smart Stack, in about 150 by 70 points on the smallest.
struct JourneyWatchCard: View {
    let card: JourneyCard
    let isStale: Bool
    var shownAt: Date?

    var body: some View {
        let step = card.step(isStale: isStale), palette = Palette.dark
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 5) {
                Image(systemName: step.icon).font(.system(size: 12, weight: .bold)).foregroundStyle(palette.line(card.line))
                Text(step.name).font(.sign(13)).lineLimit(1).minimumScaleFactor(0.7)
            }
            StepCountdown(step: step, shownAt: shownAt).font(.sign(24)).lineLimit(1).minimumScaleFactor(0.6)
            Text(card.isWarning ? card.news : step.detail).font(.sign(12, bold: false)).lineLimit(1).minimumScaleFactor(0.7)
                .foregroundStyle(card.isWarning ? palette.warning : palette.text)
        }
        .foregroundStyle(palette.text)
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(palette.ground)
    }
}
