import CommuteCore
import SwiftUI

/// What your Routine has next: "Beacon Theatre by 7:30, leave by 6:48". Tap it for its Trains, or skip it.
struct DueLine: View {
    let commute: Commute
    @Environment(\.palette) private var palette

    var body: some View {
        if let due = commute.due {
            let isShown = commute.destination?.isSame(as: due.destination) == true
            HStack(spacing: 0) {
                if isShown {
                    words("Be there", due)
                } else {
                    Button { withAnimation { commute.go(to: due.destination) } } label: { words(commute.words(for: due.destination).name, due).contentShape(.rect) }
                        .accessibilityHint("Shows its trains")
                }
                Button { withAnimation { commute.skip(due) } } label: {
                    Text("Skip").font(.helvetica(15)).underline().padding(.horizontal, 12).frame(minHeight: 48).contentShape(.rect)
                }
                .layoutPriority(1)
                .accessibilityHint("Skips it and its reminder")
            }
            .padding(.leading, 14)
            .background(palette.card, in: .rect(cornerRadius: 12))
            .padding(.bottom, 4)
            // Larger, it would push the Trains it's about off the screen.
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        }
    }

    private func words(_ name: String, _ due: RoutineJourney) -> some View {
        Text("\(name) by \(due.by.time), leave by \(due.leaveBy.time)")
            .font(.helvetica(16, bold: true))
            .lines(2, shrinkingTo: 0.8)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
    }
}
