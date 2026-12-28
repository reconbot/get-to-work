import SwiftUI

struct EndJourneyButton: View {
    let font: Font
    let end: () -> Void

    var body: some View {
        Button(action: end) { JourneyButtonLabel(kind: .end, font: font) }
            .buttonStyle(.plain)
            .accessibilityLabel("End journey")
    }
}

/// Go, which follows, and End, which take turns in one spot.
struct JourneyButtonLabel: View {
    enum Kind { case follow, end }
    let kind: Kind
    let font: Font
    @Environment(\.palette) private var palette

    var body: some View {
        Text(kind == .end ? "End" : "Go")
            .font(font)
            .foregroundStyle(kind == .end ? palette.hurry : palette.ground)
            .padding(.horizontal, 14)
            .frame(minHeight: 36)
            .background(kind == .end ? palette.chip : palette.text, in: .capsule)
            // A tap just outside the pill counts too.
            .padding(.vertical, 4)
            .contentShape(.rect)
            .fixedSize()
    }
}
