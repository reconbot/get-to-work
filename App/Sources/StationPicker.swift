import CommuteCore
import SwiftUI

struct StationPicker: View {
    let title: String
    let stations: [Station]
    let pick: (Station.ID) -> Void
    @State private var search = ""
    @Environment(\.dismiss) private var dismiss

    private var matches: [Station] {
        stations
            .filter { search.isEmpty || $0.name.localizedStandardContains(search) }
            .sorted { $0.name < $1.name }
    }

    var body: some View {
        NavigationStack {
            List(matches) { station in
                Button {
                    pick(station.id)
                    dismiss()
                } label: {
                    Text(station.name).font(.helvetica(20, bold: true)).frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
                }
                .mapRows()
            }
            .mapList()
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Station")
            .mapTitle(title)
            .toolbar { Button("Cancel") { dismiss() } }
        }
    }
}
