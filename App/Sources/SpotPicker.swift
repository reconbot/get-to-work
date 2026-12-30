import CommuteCore
import MapKit
import SwiftUI

/// Finds somewhere to go, or to start from: what you saved, any Station, a contact, or a place or address from Apple Maps.
struct SpotPicker: View {
    let commute: Commute
    let isStart: Bool
    /// Whether an address you pick is one of your recent ones from then on.
    var remembers = true
    /// Nil is where you are, for a start.
    let pick: (Spot?) -> Void
    /// `-query <words>`: what CI photographs.
    @State private var query = UserDefaults.standard.string(forKey: "query") ?? ""
    @State private var isSearching = true
    @State private var found: [Found] = []
    /// The recent places, by Place ID. Nil is one that Apple Maps couldn't find.
    @State private var recalled: [String: Found?] = [:]
    @State private var finder = AddressFinder()
    @State private var problem: String?
    @State private var contacts = ContactSearch()
    /// The contact's address you tapped, until Apple Maps has found it.
    @State private var chosen: ContactAddress?
    @State private var lines: [Station.ID: [String]] = [:]
    @Environment(\.palette) private var palette
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.dismiss) private var dismiss

    /// More than this pushes the places and addresses off the screen.
    private static let mostStations = 5

    private struct Found: Hashable {
        let place: Place, placeID: String?

        init(_ place: Place, placeID: String? = nil) { (self.place, self.placeID) = (place, placeID) }

        @MainActor init?(_ address: AppleMaps.Address, in schedule: Schedule) {
            guard let place = schedule.place(name: address.name, address: address.shortDetail, at: address.coordinate) else { return nil }
            self.init(place, placeID: address.placeID)
        }
    }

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
                        prompt: isStart ? "Leaving from" : contacts.isOn ? "Station, address or contact" : "Station, place or address")
            .autocorrectionDisabled()
            .mapTitle(isStart ? "From" : "Where to?")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .task { lines = commute.schedule.linesByStation() }
        .task(id: query) { await search() }
        .task(id: query) { await contacts.search(query) }
        // Ends when this screen closes, so that nothing is picked after Cancel.
        .task(id: chosen) { await useChosen() }
        .onChange(of: query) { chosen = nil }
        .task { await recall() }
    }

    // MARK: Before you type

    @ViewBuilder private var suggestions: some View {
        if isStart {
            row("Where I am now", "By your location", symbol: "location.fill") { choose(nil) }
        }
        let mine = commute.places.saved
        if !mine.isEmpty {
            Section { ForEach(mine, id: \.self) { spot($0) } } header: { heading("Your destinations") }
        }
        let recent = commute.recents.items.filter { isShown($0) }
        if !recent.isEmpty {
            Section { ForEach(recent, id: \.self) { self.recent($0) } } header: {
                HStack {
                    heading("Recent")
                    Spacer()
                    Button("Clear") { withAnimation { commute.forgetRecents() } }
                        .font(.helvetica(14, bold: true)).foregroundStyle(palette.text).buttonStyle(.plain)
                        .accessibilityLabel("Clear recent")
                }
            } footer: {
                if recent.contains(where: { if case .station = $0 { false } else { true } }) { AppleMapsCredit() }
            }
        }
        Section { ForEach(commute.schedule.stations(named: "")) { spot(.station($0.id)) } } header: { heading("Stations") }
    }

    /// Not what's under "Your destinations" already, or can't be found any more.
    private func isShown(_ item: Recents.Item) -> Bool {
        switch item {
        case .station(let id): commute.schedule.station(id) != nil && !commute.places.isSaved(.station(id))
        case .passing(let place): !commute.places.isSaved(.address(place))
        case .place(let id):
            switch recalled[id] {
            case .some(let found?): !commute.places.isSaved(.address(found.place))
            case .some(nil): false
            case nil: true
            }
        }
    }

    @ViewBuilder private func recent(_ item: Recents.Item) -> some View {
        switch item {
        case .station(let id): spot(.station(id))
        case .passing(let place): address(Found(place))
        case .place(let id):
            if let found = recalled[id] ?? nil {
                address(found)
            } else {
                // Its room, so that nothing moves under your finger when it comes.
                ProgressView().frame(maxWidth: .infinity, minHeight: MiniMap.size.height).accessibilityLabel("Finding a recent place")
            }
        }
    }

    /// Looks the recent places up again, newest first.
    private func recall() async {
        for case .place(let id) in commute.recents.items where recalled[id] == nil {
            do {
                recalled[id] = .some(try await AppleMaps.address(withID: id).flatMap { Found($0, in: commute.schedule) })
            } catch {
                guard !Task.isCancelled else { return }
                Debug.note("maps", "can't look up a recent place", error)
                recalled[id] = .some(nil)
            }
        }
    }

    // MARK: What you typed

    @ViewBuilder private var results: some View {
        let stations = commute.schedule.stations(named: query)
        if !stations.isEmpty {
            Section { ForEach(stations.prefix(found.isEmpty && contacts.found.isEmpty ? stations.count : Self.mostStations)) { spot(.station($0.id)) } } header: { heading("Stations") }
        }
        ContactResults(contacts: contacts, query: query, finding: chosen) { chosen = $0 }
        if !found.isEmpty {
            Section { ForEach(found, id: \.self) { address($0) } } header: { heading("Places and addresses") } footer: {
                AppleMapsCredit()
            }
        }
        if let problem { Text(problem).font(.helvetica(15)).foregroundStyle(palette.faint) }
        ContactOffer(contacts: contacts, query: query)
    }

    /// Apple's terms (Attachment 6, 2.4) ask for its map wherever its answers are shown:
    /// https://developer.apple.com/support/terms/apple-developer-program-license-agreement/
    private func address(_ found: Found) -> some View {
        let place = found.place, isLarge = typeSize.isAccessibilitySize
        return HStack(spacing: 8) {
            Button {
                choose(found)
            } label: {
                Beside(spacing: 12, stackedSpacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(place.name ?? place.address).font(.helvetica(19, bold: true))
                        Text(place.address).font(.helvetica(14)).foregroundStyle(palette.faint)
                        Text("Near \(commute.station(place.station))").font(.helvetica(14)).foregroundStyle(palette.faint)
                    }
                    .lines(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    MiniMap(coordinate: place.coordinate)
                }
                .contentShape(.rect)
            }
            if !isLarge { StarButton(commute: commute, spot: .address(place)) }
        }
        // Beside the map, where it takes no room from the words.
        .overlay(alignment: .bottomTrailing) { if isLarge { StarButton(commute: commute, spot: .address(place)) } }
        .buttonStyle(.plain)
    }

    private func spot(_ spot: Spot) -> some View {
        let words = commute.words(for: spot), hasStar = spot.role == nil, isLarge = typeSize.isAccessibilitySize
        return HStack(spacing: 8) {
            row(words.name, detail(spot) ?? words.detail, symbol: spot.symbol, leavesCorner: hasStar && isLarge) { choose(spot) }
            if hasStar, !isLarge { StarButton(commute: commute, spot: spot) }
        }
        // Below the name, which needs the whole width.
        .overlay(alignment: .bottomTrailing) { if hasStar, isLarge { StarButton(commute: commute, spot: spot) } }
        .buttonStyle(.plain)
    }

    /// Several Stations share a name, so the subway's say their lines.
    private func detail(_ spot: Spot) -> String? {
        guard case .station(let id) = spot else { return nil }
        return commute.schedule.station(id)?.detail(lines: lines)
    }

    private func row(_ name: String, _ detail: String, symbol: String, leavesCorner: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 13) {
                if !typeSize.isAccessibilitySize {
                    Image(systemName: symbol).font(.system(size: 14, weight: .bold)).frame(width: 36, height: 36).background(palette.chip, in: .circle)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(name).font(.helvetica(19, bold: true))
                    Text(detail).font(.helvetica(14)).foregroundStyle(palette.faint).padding(.trailing, leavesCorner ? 52 : 0)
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

    private func choose(_ found: Found) {
        if remembers { commute.remember(found.placeID.map(Recents.Item.place) ?? .passing(found.place)) }
        choose(.address(found.place))
    }

    /// One match is your contact's address, and goes by their name. With more, or none, the search shows what there is.
    private func useChosen() async {
        guard let contact = chosen else { return }
        problem = nil
        defer { if !Task.isCancelled { chosen = nil } }
        do {
            let answers = try await AppleMaps.search(contact.address)
            guard !Task.isCancelled else { return }
            Debug.note("maps", "contact's address found \(answers.count)")
            guard let address = answers.first, answers.count == 1 else { return query = contact.address }
            if let place = commute.schedule.place(name: contact.contact, address: address.label.replacingOccurrences(of: ", United States", with: ""), at: address.coordinate) {
                choose(Found(place, placeID: address.placeID))
            } else {
                problem = "No station is near that address."
            }
        } catch {
            guard !Task.isCancelled else { return }
            if (error as? MKError)?.code == .placemarkNotFound { return query = contact.address }
            Debug.note("maps", "contact's address failed", error)
            problem = "Finding a contact's address needs a connection."
        }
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
            found = answers.compactMap { Found($0, in: commute.schedule) }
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
    @State private var removing: Spot?
    @Environment(\.palette) private var palette

    var body: some View {
        let isSaved = commute.places.isSaved(spot)
        Button { if commute.routine.reminders(to: spot).isEmpty { commute.places.toggleSaved(spot) } else { removing = spot } } label: {
            Image(systemName: isSaved ? "star.fill" : "star")
                .font(.system(size: 18, weight: .bold))
                .foregroundStyle(palette.text)
                .frame(width: 44, height: 44)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isSaved ? "Remove from your destinations" : "Save as a destination")
        .accessibilityAddTraits(isSaved ? .isSelected : [])
        .confirmsRemoval(of: $removing, from: commute)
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
    static let size = CGSize(width: 96, height: 80)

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
