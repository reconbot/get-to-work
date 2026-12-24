import SwiftUI

/// Ends the Ride once you confirm, because that also stops its Alerts.
struct EndJourneyButton: View {
    let font: Font
    let end: () -> Void
    @State private var asks = UserDefaults.standard.bool(forKey: "ending")

    var body: some View {
        Button { asks = true } label: { EndJourneyLabel(font: font) }
            .buttonStyle(.plain)
            .accessibilityLabel("End journey")
            .confirmationDialog("End this journey?", isPresented: $asks, titleVisibility: .visible) {
                Button("End journey", role: .destructive, action: end)
            } message: {
                Text("Its alerts stop too.")
            }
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
