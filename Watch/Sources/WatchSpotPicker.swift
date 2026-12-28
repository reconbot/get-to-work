import CommuteCore
import SwiftUI

/// Somewhere to go, or to start from: what you saved, or any Station. The iPhone hears what you pick.
struct WatchSpotPicker: View {
    let commute: Commute
    let isStart: Bool
    @State private var query = ""
    @State private var found: [FoundStation]?
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss

    var body: some View {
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
                ForEach(found ?? []) { found in
                    row(found.station.name, found.station.detail(lines: [found.id: found.lines]), symbol: Spot.station(found.id).symbol) { choose(.station(found.id)) }
                }
                if found?.isEmpty != false { Text(problem).foregroundStyle(palette.faint) }
            }
        }
        .searchable(text: $query, prompt: "Station")
        .navigationTitle(isStart ? "From" : "Where to?")
        .task(id: query) {
            // The iPhone finds them, so not at every letter.
            if !query.isEmpty { try? await Task.sleep(for: .milliseconds(300)) }
            guard !Task.isCancelled else { return }
            let latest = await commute.find(query)
            if !Task.isCancelled { found = latest }
        }
    }

    private var problem: String {
        if found == nil { return "Asking your iPhone" }
        if commute.isOutOfReach { return "Your iPhone finds stations when it's nearby." }
        return query.isEmpty ? "Search for one by name." : "No station with that name"
    }

    private func spot(_ spot: Spot) -> some View {
        let words = commute.words(for: spot)
        return row(words.name, words.detail, symbol: spot.symbol) { choose(spot) }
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
