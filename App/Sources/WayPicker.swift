import CommuteCore
import SwiftUI

/// The Ways between home and work, best first, or any other Station for either end.
struct WayPicker: View {
    /// Nil while they're still being worked out.
    let ways: [Way]?
    let current: Trip?
    let schedule: Schedule
    let pick: (Way) -> Void
    let pickStation: (Station.ID, Places.Kind) -> Void
    @State private var pickingStation: Places.Kind?
    @State private var hasPickedStation = false
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Group {
                    ForEach(ways ?? []) { way in
                        Button {
                            pick(way)
                            dismiss()
                        } label: { row(way) }
                        .accessibilityAddTraits(way.trip == current ? .isSelected : [])
                    }
                    Text(ways == nil ? "Comparing the ways between home and work…" : ways?.isEmpty == true
                        ? "No trains found between stations near home and work. Pick the stations yourself."
                        : "Door to door on a weekday morning. Miss a train, and you'd get in that much later on the next. This covers trains to work from 6 to 10 AM and home from 4 to 8 PM, all on time.")
                        .font(.helvetica(14))
                        .foregroundStyle(palette.faint)
                    // For a Station you drive to, or like better.
                    ForEach(Places.Kind.allCases) { kind in
                        Button { pickingStation = kind } label: {
                            Text("Another \(kind.rawValue) station").font(.helvetica(18, bold: true)).frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
                        }
                    }
                }
                .mapRows()
            }
            .mapList()
            .mapTitle("Ways to work")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
        // Closes after the picker over it has: two sheets can't close at once.
        .sheet(item: $pickingStation, onDismiss: { if hasPickedStation { dismiss() } }) { kind in
            StationPicker(title: "\(kind.name) station", schedule: schedule) {
                pickStation($0, kind)
                hasPickedStation = true
            }
        }
    }

    /// Few pairs of addresses have one, so `-riskiest` marks the last for CI's screenshots.
    private var riskiest: Way.ID? { (UserDefaults.standard.bool(forKey: "riskiest") ? ways?.last : ways?.riskiest)?.id }

    private func row(_ way: Way) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("\(way.home.name) to \(way.work.name)").font(.helvetica(18, bold: true))
                Text(lineName(way.line, system: way.home.system, change: way.change))
                Text("\(way.homeWalk.minutes) min walk, \(way.rideMinutes) min ride, \(way.workWalk.minutes) min walk").foregroundStyle(palette.faint)
                if let setback = way.setback { Text(setback.words) }
                if way.id == riskiest { WarningLabel(text: "Riskiest") }
                if way.trip == current { Label("Your way now", systemImage: "checkmark").font(.helvetica(15, bold: true)) }
            }
            .font(.helvetica(15))
            Spacer(minLength: 0)
            Text("\(way.minutes) min").font(.helvetica(20, bold: true)).fixedSize()
        }
        .padding(.vertical, 4)
    }
}
