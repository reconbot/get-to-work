import CommuteCore
import MapKit
import SwiftUI

/// Finds somewhere to go, or to start from: what you saved, any Station, or a place or address from Apple Maps.
struct SpotPicker: View {
    let commute: Commute
    let isStart: Bool
    /// Nil is where you are, for a start.
    let pick: (Spot?) -> Void
    /// `-query <words>`: what CI photographs.
    @State private var query = UserDefaults.standard.string(forKey: "query") ?? ""
    @State private var isSearching = true
    @State private var found: [Place] = []
    @State private var finder = AddressFinder()
    @State private var problem: String?
    @State private var lines: [Station.ID: [String]] = [:]
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss

    /// More than this pushes the places and addresses off the screen.
    private static let mostStations = 5

    var body: some View {
        NavigationStack {
            List {
                Group {
                    if query.isEmpty { suggestions } else { results }
                }
                .mapRows()
            }
            .mapList()
            .searchable(text: $query, isPresented: $isSearching, placement: .navigationBarDrawer(displayMode: .always),
                        prompt: isStart ? "Leaving from" : "Station, place or address")
            .autocorrectionDisabled()
            .mapTitle(isStart ? "From" : "Where to?")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .task { lines = commute.schedule.linesByStation() }
        .task(id: query) { await search() }
    }

    // MARK: Before you type

    @ViewBuilder private var suggestions: some View {
        if isStart {
            row("Where I am now", "By your location", symbol: "location.fill") { choose(nil) }
        }
        let set = Places.Kind.allCases.filter { commute.places[$0] != nil }.map(Spot.place)
        let mine = set + commute.places.saved
        if !mine.isEmpty {
            Section { ForEach(mine, id: \.self) { spot($0) } } header: { heading("Your destinations") }
        }
        let recent = commute.recentStations.map(Spot.station).filter { !mine.contains($0) }
        if !recent.isEmpty {
            Section { ForEach(recent, id: \.self) { spot($0) } } header: { heading("Recent") }
        }
        Section { ForEach(commute.schedule.stations(named: "")) { spot(.station($0.id)) } } header: { heading("Stations") }
    }

    // MARK: What you typed

    @ViewBuilder private var results: some View {
        let stations = commute.schedule.stations(named: query)
        if !stations.isEmpty {
            Section { ForEach(stations.prefix(found.isEmpty ? stations.count : Self.mostStations)) { spot(.station($0.id)) } } header: { heading("Stations") }
        }
        if !found.isEmpty {
            Section { ForEach(found, id: \.self) { address($0) } } header: { heading("Places and addresses") } footer: {
                AppleMapsCredit()
            }
        }
        if let problem { Text(problem).font(.helvetica(15)).foregroundStyle(palette.faint) }
    }

    /// Apple's terms (Attachment 6, 2.4) ask for its map wherever its answers are shown:
    /// https://developer.apple.com/support/terms/apple-developer-program-license-agreement/
    private func address(_ place: Place) -> some View {
        HStack(spacing: 8) {
            Button { choose(.address(place)) } label: {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(place.name ?? place.address).font(.helvetica(19, bold: true))
                        Text(place.address).font(.helvetica(14)).foregroundStyle(palette.faint)
                        Text("Near \(commute.station(place.station))").font(.helvetica(14)).foregroundStyle(palette.faint)
                    }
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    MiniMap(coordinate: place.coordinate)
                }
                .contentShape(.rect)
            }
            StarButton(commute: commute, spot: .address(place))
        }
        .buttonStyle(.plain)
    }

    private func spot(_ spot: Spot) -> some View {
        HStack(spacing: 8) {
            let words = commute.words(for: spot)
            row(words.name, detail(spot) ?? words.detail, symbol: symbol(spot)) { choose(spot) }
            if case .place = spot {} else { StarButton(commute: commute, spot: spot) }
        }
        .buttonStyle(.plain)
    }

    /// Several Stations share a name, so the subway's say their lines.
    private func detail(_ spot: Spot) -> String? {
        guard case .station(let id) = spot else { return nil }
        return commute.schedule.station(id)?.detail(lines: lines)
    }

    private func symbol(_ spot: Spot) -> String {
        switch spot {
        case .place(let kind): kind.symbol
        case .station: "tram.fill"
        case .address: "mappin"
        }
    }

    private func row(_ name: String, _ detail: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 13) {
                Image(systemName: symbol).font(.system(size: 14, weight: .bold)).frame(width: 36, height: 36).background(palette.chip, in: .circle)
                VStack(alignment: .leading, spacing: 2) {
                    Text(name).font(.helvetica(19, bold: true))
                    Text(detail).font(.helvetica(14)).foregroundStyle(palette.faint)
                }
                Spacer(minLength: 0)
            }
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    private func heading(_ words: String) -> some View {
        Text(words).font(.helvetica(14, bold: true)).foregroundStyle(palette.faint)
    }

    private func choose(_ spot: Spot?) {
        pick(spot)
        dismiss()
    }

    private func search() async {
        problem = nil
        guard query.count > 2 else { found = []; return }
        // Apple limits how often an app may search, so wait for a pause in the typing.
        try? await Task.sleep(for: .milliseconds(400))
        guard !Task.isCancelled else { return }
        do {
            let answers = try await finder.addresses(for: query)
            guard !Task.isCancelled else { return }
            found = answers.compactMap { commute.schedule.place(name: $0.name, address: $0.shortDetail, at: $0.coordinate) }
            Debug.note("maps", "destination search found \(answers.count), \(found.count) near a station")
        } catch {
            guard !Task.isCancelled else { return }
            found = []
            // How Apple Maps says it found nothing.
            if (error as? MKError)?.code == .placemarkNotFound { return }
            Debug.note("maps", "destination search failed", error)
            problem = "Places and addresses need a connection. Stations work without one."
        }
    }
}

/// Saves a destination, or takes it off again.
struct StarButton: View {
    let commute: Commute
    let spot: Spot
    @Environment(\.palette) private var palette

    var body: some View {
        let isSaved = commute.places.isSaved(spot)
        Button { commute.places.toggleSaved(spot) } label: {
            Image(systemName: isSaved ? "star.fill" : "star")
                .font(.system(size: 18, weight: .bold))
                .foregroundStyle(palette.text)
                .frame(width: 44, height: 44)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isSaved ? "Remove from your destinations" : "Save as a destination")
        .accessibilityAddTraits(isSaved ? .isSelected : [])
    }
}

/// A still map this small comes without Apple's own mark.
struct AppleMapsCredit: View {
    @Environment(\.palette) private var palette

    var body: some View { Text("Places and maps from Apple Maps").font(.helvetica(12)).foregroundStyle(palette.faint) }
}

/// A still of Apple's map with a pin in the middle. A live map for every row would be slow to scroll.
struct MiniMap: View {
    let coordinate: Coordinate
    @State private var image: UIImage?
    @Environment(\.colorScheme) private var scheme
    @Environment(\.palette) private var palette

    private struct Wanted: Equatable { let coordinate: Coordinate, isDark: Bool }
    private static let size = CGSize(width: 96, height: 80)

    var body: some View {
        ZStack {
            palette.chip
            if let image { Image(uiImage: image) }
            // Its point is on the place.
            Image(systemName: "mappin").font(.system(size: 24, weight: .bold)).foregroundStyle(palette.hurry).offset(y: -12)
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .clipShape(.rect(cornerRadius: 8))
        .accessibilityHidden(true)
        .task(id: Wanted(coordinate: coordinate, isDark: scheme == .dark)) {
            image = await AppleMaps.picture(around: coordinate, size: Self.size, isDark: scheme == .dark)
        }
    }
}
