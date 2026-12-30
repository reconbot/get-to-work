import CommuteCore
import SwiftUI

/// Picks the day and time to plan from.
struct StartPicker: View {
    @State var start: Date
    let range: ClosedRange<Date>
    let choose: (Date?) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.palette) private var palette
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        NavigationStack {
            ScrollView {
                DatePicker("Leave after", selection: $start, in: range)
                    .datePickerStyle(.graphical)
                    // The railroad's clock, wherever the phone is.
                    .environment(\.timeZone, Schedule.timeZone)
                    .padding(.horizontal)
            }
            .background(palette.ground)
            .mapTitle("Leave after")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Now") { finish(nil) }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Show trains") { finish(start) }
                }
            }
        }
        .tint(palette.line("Harlem"))
        .presentationDetents(typeSize.isAccessibilitySize ? [.large] : [.medium, .large])
        .presentationBackground(palette.ground)
    }

    private func finish(_ start: Date?) {
        choose(start)
        dismiss()
    }
}
