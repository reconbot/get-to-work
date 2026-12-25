import SwiftUI

struct EndJourneyButton: View {
    let font: Font
    let end: () -> Void

    var body: some View {
        Button(action: end) { EndJourneyLabel(font: font) }
            .buttonStyle(.plain)
            .accessibilityLabel("End journey")
    }
}

struct EndJourneyLabel: View {
    let font: Font
    @Environment(\.palette) private var palette

    var body: some View {
        Text("End")
            .font(font)
            .foregroundStyle(palette.hurry)
            .padding(.horizontal, 14)
            .frame(minHeight: 36)
            .background(palette.chip, in: .capsule)
            // A tap just outside the pill counts too.
            .padding(.vertical, 4)
            .contentShape(.rect)
            .fixedSize()
    }
}
