import CommuteCore
import SwiftUI

struct StationPicker: View {
    let title: String
    let schedule: Schedule
    let pick: (Station.ID) -> Void
    @State private var search = ""
    @State private var lines: [Station.ID: [String]] = [:]
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss

    private var matches: [Station] {
        schedule.stations
            .filter { search.isEmpty || $0.name.localizedStandardContains(search) }
            .sorted { ($0.name, $0.id) < ($1.name, $1.id) }
    }

    var body: some View {
        NavigationStack {
            List(matches) { station in
                Button {
                    pick(station.id)
                    dismiss()
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(station.name).font(.helvetica(20, bold: true))
                        Text(detail(station)).font(.helvetica(14)).foregroundStyle(palette.faint)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                }
                .mapRows()
            }
            .mapList()
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Station")
            .mapTitle(title)
            .toolbar { Button("Cancel") { dismiss() } }
        }
        .task { lines = schedule.linesByStation() }
    }

    /// "Metro-North", or "Subway: 4, 5, 6", as several of its Stations share a name.
    private func detail(_ station: Station) -> String {
        guard station.system == .subway, let lines = lines[station.id] else { return station.system.name }
        return "\(station.system.name): \(lines.joined(separator: ", "))"
    }
}
