import CommuteCore
import SwiftUI

/// Somewhere to go, or to start from: what you saved, or any Station. The iPhone hears what you pick.
struct WatchSpotPicker: View {
    let commute: Commute
    let isStart: Bool
    @State private var query = ""
    @State private var lines: [Station.ID: [String]] = [:]
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let stations = query.isEmpty ? commute.nearestStations : commute.schedule.stations(named: query)
        List {
            if query.isEmpty {
                Section {
                    if isStart {
                        row("Where I am now", "By your location", symbol: "location.fill") { choose(nil) }
                    } else if commute.destinationPick != nil {
                        row("Let the app decide", "By your reminders, and where you are", symbol: "arrow.uturn.backward") { choose(nil) }
                    }
                    ForEach(commute.places.saved, id: \.self) { spot($0) }
                }
            }
            Section(query.isEmpty ? "Stations near you" : "Stations") {
                // A Watch takes a while to draw all 600.
                ForEach(stations.prefix(30)) { spot(.station($0.id)) }
                if stations.isEmpty { Text(query.isEmpty ? "Search for one by name." : "No station with that name").foregroundStyle(palette.faint) }
            }
        }
        .searchable(text: $query, prompt: "Station")
        .navigationTitle(isStart ? "From" : "Where to?")
        .task { lines = commute.schedule.linesByStation() }
    }

    private func spot(_ spot: Spot) -> some View {
        let words = commute.words(for: spot)
        var detail = words.detail
        if case .station(let id) = spot, let station = commute.schedule.station(id) { detail = station.detail(lines: lines) }
        return row(words.name, detail, symbol: spot.symbol) { choose(spot) }
    }

    private func row(_ name: String, _ detail: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: symbol).font(.footnote).frame(width: 20)
                VStack(alignment: .leading, spacing: 0) {
                    Text(name).font(.system(.headline, weight: .bold)).lineLimit(2)
                    Text(detail).font(.footnote).foregroundStyle(palette.faint).lineLimit(2)
                }
            }
        }
    }

    private func choose(_ spot: Spot?) {
        if isStart { commute.start(from: spot) } else { commute.go(to: spot) }
        dismiss()
    }
}
