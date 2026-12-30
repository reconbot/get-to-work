import CommuteCore
import Contacts
import ContactsUI
import SwiftUI

/// Finds the addresses of contacts by what you typed, once you've said that it may. Of what it reads,
/// only the address you pick goes any further: to Apple Maps, and into your Trip with its contact's name.
@MainActor @Observable final class ContactSearch {
    private(set) var found: [ContactAddress] = []
    private(set) var problem: String?
    private(set) var status = CNContactStore.authorizationStatus(for: .contacts)
    /// `-contact-search YES`: what CI photographs.
    private var isWanted = UserDefaults.standard.bool(forKey: ContactSearch.key)

    private static let key = "contact-search"

    private var isAllowed: Bool { status == .authorized || status == .limited }
    var isOn: Bool { isWanted && isAllowed }
    /// iOS has said no, and asks only once.
    var isRefused: Bool { isWanted && (status == .denied || status == .restricted) }
    /// Whether a search says that it could look here too. After a no, only the app's settings do.
    var isOffered: Bool { status == .notDetermined }
    /// You chose which contacts the app may see, so there may be others to add.
    var isLimited: Bool { isOn && status == .limited }

    func turnOn() async {
        do { try await Self.ask() } catch { Debug.note("contacts", "not allowed", error) }
        status = CNContactStore.authorizationStatus(for: .contacts)
        want(true)
        Debug.note("contacts", isOn ? "search on" : "search refused")
    }

    func turnOff() {
        want(false)
        (found, problem) = ([], nil)
    }

    private func want(_ isWanted: Bool) {
        self.isWanted = isWanted
        UserDefaults.standard.set(isWanted, forKey: Self.key)
    }

    func search(_ words: String) async {
        problem = nil
        let words = words.trimmingCharacters(in: .whitespaces)
        guard isOn, words.count > 1 else { return found = [] }
        let answers = await look(for: .name(words))
        guard !Task.isCancelled else { return }
        found = answers.best(for: words)
    }

    /// The contacts you just let the app see.
    func added(_ identifiers: [String], for words: String) async {
        let answers = await look(for: .identifiers(identifiers))
        problem = answers.isEmpty ? "There's no address for that contact." : nil
        found = (answers + found).best(for: words)
    }

    private func look(for wanted: Wanted) async -> [ContactAddress] {
        do { return try await Self.addresses(of: wanted) } catch {
            Debug.note("contacts", "search failed", error)
            return []
        }
    }

    // Off the main thread, as Apple asks: https://developer.apple.com/documentation/contacts/cncontactstore

    private enum Wanted: Sendable { case name(String), identifiers([String]) }

    private nonisolated static func ask() async throws { _ = try await CNContactStore().requestAccess(for: .contacts) }

    private nonisolated static func addresses(of wanted: Wanted) async throws -> [ContactAddress] {
        let predicate = switch wanted {
        case .name(let name): CNContact.predicateForContacts(matchingName: name)
        case .identifiers(let identifiers): CNContact.predicateForContacts(withIdentifiers: identifiers)
        }
        let keys: [any CNKeyDescriptor] = [CNContactFormatter.descriptorForRequiredKeys(for: .fullName),
                                           CNContactOrganizationNameKey as NSString, CNContactPostalAddressesKey as NSString]
        return try CNContactStore().unifiedContacts(matching: predicate, keysToFetch: keys).flatMap { contact in
            let name = CNContactFormatter.string(from: contact, style: .fullName) ?? contact.organizationName
            return contact.postalAddresses.compactMap { address in
                ContactAddress(contact: name, label: address.label.map { CNLabeledValue<CNPostalAddress>.localizedString(forLabel: $0) } ?? "",
                               address: CNPostalAddressFormatter.string(from: address.value, style: .mailingAddress))
            }
        }
    }
}

/// The contacts for what you typed, in a search's results.
struct ContactResults: View {
    let contacts: ContactSearch
    let query: String
    /// The one Apple Maps is being asked about.
    let finding: ContactAddress?
    let pick: (ContactAddress) -> Void
    @Environment(\.palette) private var palette

    var body: some View {
        if contacts.isLimited || !contacts.found.isEmpty {
            Section {
                ForEach(contacts.found, id: \.self) { contact in
                    Button { pick(contact) } label: {
                        SymbolRow(name: contact.contact, detail: contact.detail, symbol: "person.fill") { if contact == finding { ProgressView() } }
                    }
                    .buttonStyle(.plain)
                }
                if contacts.isLimited {
                    // Apple draws it, and shows contacts here that the app can't see until you tap one. It's nothing when none match.
                    ContactAccessButton(queryString: query) { added in Task { await contacts.added(added, for: query) } }
                        .foregroundStyle(palette.text)
                        .tint(palette.text)
                }
                if let problem = contacts.problem { Text(problem).font(.helvetica(15)).foregroundStyle(palette.faint) }
            } header: {
                // With none of its own the button can be empty too, and it doesn't say.
                if !contacts.found.isEmpty { Text("Contacts").font(.helvetica(14, bold: true)).foregroundStyle(palette.faint) }
            }
        }
    }
}

/// Turns the search of contacts on from the search itself. iOS asks, and says what the app does with them.
struct ContactOffer: View {
    let contacts: ContactSearch
    let query: String

    var body: some View {
        if contacts.isOffered {
            Button {
                Task {
                    await contacts.turnOn()
                    await contacts.search(query)
                }
            } label: {
                SymbolRow(name: "Search your contacts too", detail: "They never leave your devices.", symbol: "person.fill") {}
            }
            .buttonStyle(.plain)
        }
    }
}

private struct SymbolRow<End: View>: View {
    let name: String, detail: String, symbol: String
    @ViewBuilder let end: End
    @Environment(\.palette) private var palette
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        HStack(spacing: 13) {
            if !typeSize.isAccessibilitySize { Image(systemName: symbol).font(.system(size: 14, weight: .bold)).frame(width: 36, height: 36).background(palette.chip, in: .circle) }
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.helvetica(19, bold: true))
                Text(detail).font(.helvetica(14)).foregroundStyle(palette.faint)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            end
        }
        .frame(minHeight: 44)
        .contentShape(.rect)
    }
}

/// The switch for it in the app's settings.
struct ContactSetting: View {
    @State private var contacts = ContactSearch()

    var body: some View {
        SettingsRow("Search your contacts", "Type a name when you search, and pick one of their addresses. Your contacts never leave your devices and are never shared. Apple Maps gets only what you type and the address you pick.") {
            Toggle("Search your contacts", isOn: Binding { contacts.isOn } set: { isOn in
                if isOn { Task { await contacts.turnOn() } } else { contacts.turnOff() }
            })
            .labelsHidden()
        }
        if contacts.isRefused {
            SettingsWarning("The app isn't allowed to see your contacts. Allow it in Settings.") {
                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            }
        }
    }
}
