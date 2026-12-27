import ActivityKit
import CommuteCore
import SwiftUI
import WidgetKit

struct JourneyActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: JourneyActivity.self) { context in
            JourneyActivityView(card: context.state, isStale: context.isStale)
        } dynamicIsland: { context in
            let card = context.state, step = card.step(isStale: context.isStale), color = Palette.dark.line(card.line)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Text(step.name).font(.sign(17)).lineLimit(2).minimumScaleFactor(0.7).padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    StepCountdown(step: step).font(.sign(24)).multilineTextAlignment(.trailing).lineLimit(1).minimumScaleFactor(0.6).padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    JourneyDetails(card: card, step: step, palette: .dark).padding(.horizontal, 4)
                }
            } compactLeading: {
                Image(systemName: step.icon).foregroundStyle(color)
            } compactTrailing: {
                // A timer takes all the width it's offered, which would push the island's edges out.
                StepCountdown(step: step).multilineTextAlignment(.trailing).lineLimit(1).minimumScaleFactor(0.6).frame(maxWidth: 48)
            } minimal: {
                Image(systemName: step.icon).foregroundStyle(color)
            }
            .keylineTint(color)
        }
        // The Watch's Smart Stack, and CarPlay.
        .supplementalActivityFamilies([.small])
    }
}

private struct JourneyActivityView: View {
    let card: JourneyCard
    let isStale: Bool
    @Environment(\.activityFamily) private var family
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        if family == .small {
            JourneyWatchCard(card: card, isStale: isStale)
        } else {
            let palette = scheme == .dark ? Palette.dark : .light
            JourneyLockScreen(card: card, isStale: isStale, palette: palette)
                .activityBackgroundTint(palette.ground)
                .activitySystemActionForegroundColor(palette.text)
        }
    }
}
