import CommuteCore
import CoreLocation
import SwiftUI

/// `-address <name>`: what CI photographs, both broken in 0.2.0. `contacts` opens the picker over an
/// open search field. `search` closes Home while searching, then searches for Work.
enum AddressDemo: String {
    case contacts, search

    static var requested: AddressDemo? { UserDefaults.standard.string(forKey: "address").flatMap(AddressDemo.init) }
}

/// An address by search, from Contacts, or from where you are.
struct AddressPicker: View {
    let title: String
    /// Nil when there's no address to remove.
    var remove: (() -> Void)?
    let pick: (AppleMaps.Address) -> Void
    /// `-query <words>`: what CI photographs.
    @State private var query = UserDefaults.standard.string(forKey: "query") ?? ""
    @State private var results: [AppleMaps.Address] = []
    @State private var finder = AddressFinder()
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
                            HStack(spacing: 12) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(address.name).font(.helvetica(18, bold: true))
                                    Text(address.shortDetail).font(.helvetica(14)).foregroundStyle(palette.faint)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                MiniMap(coordinate: address.coordinate)
                            }
                            .contentShape(.rect)
                        }
                    }
                    if !results.isEmpty { AppleMapsCredit() }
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
            let found = try await finder.addresses(for: query)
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
