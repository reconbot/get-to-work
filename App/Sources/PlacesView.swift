import CommuteCore
import CoreLocation
import SwiftUI

/// Where home and work are, drawn as the line between them, and how early to be on the platform.
struct PlacesView: View {
    let commute: Commute
    @State private var editing: Places.Kind? = AddressDemo.requested == nil ? nil : .home
    @State private var pickingStation: Places.Kind?
    @State private var picksWay = UserDefaults.standard.bool(forKey: "ways")
    /// Nil while they're being worked out.
    @State private var ways: [Way]?
    /// An address was just saved, so the Ways may have changed.
    @State private var hasNewAddress = false
    @State private var showsRoutine = UserDefaults.standard.bool(forKey: "routine-screen")
    @State private var showsDebug = UserDefaults.standard.bool(forKey: "debug")
    /// The Trains between home and work: the line's name, and where to change.
    @State private var usual: Option?
    @State private var hasLookedForUsual = false
    @Environment(\.palette) private var palette

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text("Home and work", tightenedBy: 1)
                    .font(.helvetica(34, bold: true))
                    .accessibilityAddTraits(.isHeader)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 20)
                line
                palette.text.opacity(0.15).frame(height: 2).padding(16)
                spare
                if commute.knowsHomeAndWork { routine }
                VStack(alignment: .leading, spacing: 8) {
                    Text("Addresses are kept on your iPhone and Watch. Apple Maps is asked for the walk.")
                        .font(.helvetica(14))
                        .foregroundStyle(palette.faint)
                    // App Review asks for this link inside the app, as well as on the App Store (guideline 5.1.1).
                    Link(destination: URL(string: "https://github.com/reconbot/get-to-work/blob/main/PRIVACY.md")!) {
                        Label("Privacy policy", systemImage: "hand.raised").font(.helvetica(16)).foregroundStyle(palette.text).frame(minHeight: 44)
                    }
                    Button("Debug", systemImage: "ladybug") { showsDebug = true }.font(.helvetica(16)).frame(minHeight: 44)
                }
                .padding(16)
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(palette.text)
        .background(palette.ground)
        // The title is on the screen, larger than a bar can draw it.
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .navigationDestination(isPresented: $showsRoutine) { RoutineView(commute: commute) }
        .navigationDestination(isPresented: $showsDebug) { DebugView(commute: commute) }
        // A sheet, not a push: a pushed screen's search field and keyboard outlived it (iOS 26).
        .sheet(item: $editing, onDismiss: addressClosed) { kind in
            AddressPicker(title: kind.name, remove: commute.places[kind] == nil ? nil : { commute.places[kind] = nil }) { save($0, as: kind) }
        }
        .sheet(item: $pickingStation) { kind in
            StationPicker(title: "\(kind.name) station", schedule: commute.schedule) { setStation($0, of: kind) }
        }
        // Captured, so that `body` reads it: a sheet's closure alone doesn't make it a dependency, and it
        // would keep showing the nil from before the Ways were found.
        .sheet(isPresented: $picksWay) { [ways] in
            WayPicker(ways: ways, current: commute.places.usualTrip, schedule: commute.schedule) { way in
                Debug.note("places", "way \(way.home.name) to \(way.work.name)")
                commute.places.take(way)
            } pickStation: { setStation($0, of: $1) }
        }
        .task(id: [commute.places.home?.station, commute.places.work?.station]) {
            usual = await usualOption()
            hasLookedForUsual = true
        }
        .task(id: [commute.places.home?.coordinate, commute.places.work?.coordinate]) { await findWays() }
    }

    /// Door to door. An end that isn't set has no Walk and no Station.
    private var line: some View {
        let home = commute.places.home, work = commute.places.work
        let rail: LineTrack = usual == nil ? .none : .line(palette.line(usual?.legs.first?.line ?? "Harlem"))
        return VStack(spacing: 0) {
            address(.home, above: .none, below: home == nil ? .none : .walk)
            if let home {
                walk(home)
                station(home, of: .home, above: .walk, below: rail)
            }
            if home != nil, work != nil { way(rail) }
            if let work {
                station(work, of: .work, above: rail, below: .walk)
                walk(work)
            }
            address(.work, above: work == nil ? .none : .walk, below: .none)
        }
    }

    private func address(_ kind: Places.Kind, above: LineTrack, below: LineTrack) -> some View {
        let place = commute.places[kind]
        return Button { editing = kind } label: {
            LineRow(mark: StopMark(kind: .place(kind)), above: above, below: below) {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(kind.name).font(.helvetica(20, bold: true))
                        Text(place?.address ?? "No address yet").font(.helvetica(15)).foregroundStyle(palette.faint).lineLimit(2)
                    }
                    Spacer(minLength: 0)
                    change(place == nil ? "Set" : "Change")
                }
                .padding(.vertical, 12)
            }
        }
        .accessibilityHint("Changes the address")
    }

    /// The Trains between the two Stations. Changing them changes both ends together.
    private func way(_ rail: LineTrack) -> some View {
        Button { picksWay = true } label: {
            LineRow(above: rail, below: rail) {
                HStack(spacing: 12) {
                    Text(usual.map { lineName($0.legs[0].line, system: $0.legs[0].system, change: $0.legs.dropFirst().first?.origin) }
                        ?? (hasLookedForUsual ? "No trains soon" : ""))
                        .font(.helvetica(15))
                        .foregroundStyle(palette.faint)
                    Spacer(minLength: 0)
                    change("Change")
                }
                .padding(.vertical, 20)
            }
        }
        .accessibilityHint("Changes the stations")
    }

    @ViewBuilder private func station(_ place: Place, of kind: Places.Kind, above: LineTrack, below: LineTrack) -> some View {
        // With one address there are no Ways to pick from, only its Station.
        let isAlone = commute.places.home == nil || commute.places.work == nil
        let row = LineRow(mark: StopMark(kind: .next), above: above, below: below) {
            HStack(spacing: 12) {
                Text(commute.station(place.station)).font(.helvetica(20, bold: true))
                Spacer(minLength: 0)
                if isAlone { change("Change") }
            }
            .frame(minHeight: 52)
        }
        if isAlone {
            Button { pickingStation = kind } label: { row }.accessibilityHint("Changes the \(kind.rawValue) station")
        } else {
            row.accessibilityElement(children: .combine)
        }
    }

    private func change(_ word: String) -> some View { Text(word).font(.helvetica(16, bold: true)).underline() }

    private func walk(_ place: Place) -> some View {
        LineRow(above: .walk, below: .walk) {
            Label(place.walk.line, systemImage: "figure.walk").font(.helvetica(15)).foregroundStyle(palette.faint).padding(.vertical, 14)
        }
    }

    private var spare: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(commute.places.minutesToSpare) min to spare").font(.helvetica(20, bold: true))
                Text("How long before the train leaves you want to reach the station").font(.helvetica(14)).foregroundStyle(palette.faint)
            }
            Spacer(minLength: 8)
            step("Less time to spare", "minus", by: -1)
            step("More time to spare", "plus", by: 1)
        }
        .padding(.horizontal, 16)
    }

    private var routine: some View {
        Button { showsRoutine = true } label: {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Reminders to leave").font(.helvetica(20, bold: true))
                    Text(commute.routine.summary).font(.helvetica(14)).foregroundStyle(palette.faint)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right").fontWeight(.bold)
            }
            .frame(minHeight: 48)
            .contentShape(.rect)
        }
        .padding(.horizontal, 16)
        .padding(.top, 20)
    }

    private func step(_ name: String, _ symbol: String, by minutes: Int) -> some View {
        let changed = commute.places.minutesToSpare + minutes, isAllowed = (0...20).contains(changed)
        return Button { commute.places.minutesToSpare = changed } label: { RoundLabel(symbol: symbol).opacity(isAllowed ? 1 : 0.4) }
            .disabled(!isAllowed)
            .accessibilityLabel(name)
            .accessibilityValue("\(commute.places.minutesToSpare) min")
    }

    /// Takes seconds with the subway near both ends, so not on the main actor.
    private func findWays() async {
        ways = nil
        guard let home = commute.places.home, let work = commute.places.work else { return ways = [] }
        let schedule = commute.schedule, now = commute.now, start = ContinuousClock.now
        let found = await Task.detached(priority: .userInitiated) { schedule.ways(from: home, to: work, at: now) }.value
        guard !Task.isCancelled else { return }
        ways = found
        Debug.note("places", "\(found.count) ways compared in \(Int((ContinuousClock.now - start) / .milliseconds(1))) ms")
        offerWays()
        // Opened a while after they're found, as a tap does. `-ways YES` opens before.
        guard UserDefaults.standard.string(forKey: "ways") == "found", (try? await Task.sleep(for: .seconds(1))) != nil else { return }
        picksWay = true
    }

    /// Offers the Ways when a new address brings any but the one it starts with.
    private func offerWays() {
        guard hasNewAddress, editing == nil, let ways else { return }
        hasNewAddress = false
        picksWay = ways.contains { $0.trip != commute.places.usualTrip }
    }

    private func addressClosed() {
        if AddressDemo.requested == .search { editing = .work }
        offerWays()
    }

    private func usualOption() async -> Option? {
        guard let trip = commute.places.home.flatMap({ home in commute.places.work.map { Trip(from: home.station, to: $0.station) } }) else { return nil }
        let schedule = commute.schedule, window = Schedule.listing(from: commute.now, for: trip)
        let options = await Task.detached(priority: .userInitiated) { schedule.options(for: trip, leaving: window) }.value
        return options.first { $0.legs.count == 1 } ?? options.first
    }

    private func setStation(_ id: Station.ID, of kind: Places.Kind) {
        guard let place = commute.places[kind], let station = commute.schedule.station(id) else { return }
        commute.places[kind] = Place(address: place.address, coordinate: place.coordinate, station: station)
    }

    private func save(_ address: AppleMaps.Address, as kind: Places.Kind) {
        guard let station = commute.schedule.suggestedStation(for: kind, near: address.coordinate) else { return }
        Debug.note("places", "\(kind.rawValue) set, station \(station.name)")
        commute.places[kind] = Place(address: address.label, coordinate: address.coordinate, station: station)
        hasNewAddress = true
    }
}

/// `-address <name>`: what CI photographs, both broken in 0.2.0. `contacts` opens the picker over an
/// open search field. `search` closes Home while searching, then searches for Work.
private enum AddressDemo: String {
    case contacts, search

    static var requested: AddressDemo? { UserDefaults.standard.string(forKey: "address").flatMap(AddressDemo.init) }
}

/// An address by search, from Contacts, or from where you are.
struct AddressPicker: View {
    let title: String
    /// Nil when there's no address to remove.
    var remove: (() -> Void)?
    let pick: (AppleMaps.Address) -> Void
    @State private var query = ""
    @State private var results: [AppleMaps.Address] = []
    @State private var problem: String?
    @State private var isLocating = false
    @State private var isSearching = false
    @State private var contacts = ContactAddresses()
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Group {
                    Button { Task { await useCurrentLocation() } } label: {
                        way(isLocating ? "Finding you…" : "Use where I am now", "location.fill")
                    }
                    .disabled(isLocating)
                    Button(action: chooseContact) { way("Choose from Contacts", "person.fill") }
                    if let remove {
                        Button(role: .destructive) {
                            remove()
                            dismiss()
                        } label: { way("Remove \(title.lowercased())", "xmark").foregroundStyle(palette.hurry) }
                    }
                    if let problem { Text(problem).font(.helvetica(15, bold: true)).foregroundStyle(palette.hurry) }
                    ForEach(results) { address in
                        Button {
                            pick(address)
                            dismiss()
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(address.name).font(.helvetica(18, bold: true))
                                Text(address.detail).font(.helvetica(14)).foregroundStyle(palette.faint)
                            }
                        }
                    }
                }
                .mapRows()
            }
            .mapList()
            .searchable(text: $query, isPresented: $isSearching, placement: .navigationBarDrawer(displayMode: .always), prompt: "Address")
            .mapTitle(title)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
        .task(id: query) { await search() }
        .task {
            guard let demo = AddressDemo.requested else { return }
            isSearching = true
            try? await Task.sleep(for: .seconds(1))
            switch demo {
            case .contacts: chooseContact()
            case .search: if title == Places.Kind.home.name { dismiss() }
            }
        }
    }

    private func way(_ name: String, _ symbol: String) -> some View {
        HStack(spacing: 14) {
            Image(systemName: symbol).font(.system(size: 14, weight: .bold)).frame(width: 36, height: 36).background(palette.chip, in: .circle)
            Text(name).font(.helvetica(18, bold: true))
        }
        .frame(minHeight: 44)
    }

    private func chooseContact() { contacts.pick { address in Task { await use(address) } } }

    /// One match is the address you chose. Otherwise the search shows what it found, or that it found nothing.
    private func use(_ contactAddress: String) async {
        let found = try? await AppleMaps.search(contactAddress)
        Debug.note("maps", "contact's address found \(found?.count ?? 0)")
        guard let match = found?.first, found?.count == 1 else { return query = contactAddress }
        // This screen can't close while the contact picker is still sliding away.
        try? await Task.sleep(for: .milliseconds(600))
        pick(match)
        dismiss()
    }

    private func search() async {
        problem = nil
        guard query.count > 2 else { results = []; return }
        // Apple limits how often an app may search, so wait for a pause in the typing.
        try? await Task.sleep(for: .milliseconds(400))
        guard !Task.isCancelled else { return }
        do {
            let found = try await AppleMaps.search(query)
            guard !Task.isCancelled else { return }
            Debug.note("maps", "search found \(found.count)")
            results = found
        } catch {
            guard !Task.isCancelled else { return }
            Debug.note("maps", "search failed", error)
            results = []
            problem = "No address found. Check the spelling and your connection."
        }
    }

    private func useCurrentLocation() async {
        isLocating = true
        defer { isLocating = false }
        problem = nil
        guard let here = await Whereabouts.current() else {
            problem = "Can't tell where you are. Allow location in Settings, or search instead."
            return
        }
        var address = AppleMaps.Address(name: "Saved location", detail: "", coordinate: here)
        do { address = try await AppleMaps.address(at: here) } catch { Debug.note("maps", "can't name where you are", error) }
        pick(address)
        dismiss()
    }
}
