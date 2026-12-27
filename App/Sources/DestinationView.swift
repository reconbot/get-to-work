import CommuteCore
import SwiftUI

/// Somewhere you go: where it is, the Station for it, and your Reminders to leave.
struct DestinationView: View {
    @Bindable var commute: Commute
    /// Another when you change its address.
    @State private var spot: Spot
    @State private var name: String
    @FocusState private var isNaming: Bool
    @State private var editing: Place.Role? = AddressDemo.requested == nil ? nil : .home
    @State private var isPickingStation = false
    @State private var opened: Reminder.ID?
    @State private var removing: Spot?
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss

    init(commute: Commute, spot: Spot) {
        self.commute = commute
        _spot = State(initialValue: spot)
        _name = State(initialValue: commute.words(for: spot).name)
    }

    /// Nil for a Station.
    private var place: Place? { if case .address(let place) = commute.places.current(spot) { place } else { nil } }
    private var savedName: String { commute.words(for: commute.places.current(spot)).name }

    var body: some View {
        SettingsPage(title: savedName) {
            naming
            whereItIs
            reminders
            Button("Remove destination", role: .destructive) {
                if commute.routine.reminders(to: spot).isEmpty {
                    commute.remove(spot)
                    dismiss()
                } else {
                    removing = spot
                }
            }
            .buttonStyle(DeleteButtonStyle())
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { Button("Add a reminder", systemImage: "plus", action: add).disabled(commute.reminderProblem != nil) }
        }
        .confirmsRemoval(of: $removing, from: commute) { dismiss() }
        .navigationDestination(item: $opened) { ReminderView(commute: commute, spot: spot, id: $0) }
        // A sheet, not a push: a pushed screen's search field and keyboard outlived it (iOS 26).
        .sheet(item: $editing, onDismiss: { if AddressDemo.requested == .search { editing = .work } }) { role in
            AddressPicker(title: role.name) { address in
                guard let new = commute.set(address, as: role), role == place?.role else { return }
                spot = .address(new)
            }
        }
        .sheet(isPresented: $isPickingStation) {
            if let place { StationPicker(title: "\(savedName) station", schedule: commute.schedule) { setStation($0, of: place) } }
        }
        .onChange(of: isNaming) { if !isNaming { rename() } }
        .onDisappear(perform: rename)
        .onAppear { if UserDefaults.standard.bool(forKey: "reminder") { opened = commute.routine.reminders(to: spot).first?.id } }
    }

    private var naming: some View {
        VStack(alignment: .leading, spacing: 3) {
            TextField("Name", text: $name)
                .font(.helvetica(19, bold: true))
                .focused($isNaming)
                .submitLabel(.done)
                .accessibilityLabel("Name")
            Text("Name").font(.helvetica(15)).foregroundStyle(palette.faint).accessibilityHidden(true)
        }
        .frame(minHeight: 44)
        .contentShape(.rect)
        .onTapGesture { isNaming = true }
    }

    @ViewBuilder private var whereItIs: some View {
        if let place, let role = place.role {
            Button { editing = role } label: { SettingsRow(place.address, "Address") { change("Change") } }
            Button { isPickingStation = true } label: { SettingsRow(commute.station(place.station), "Usual station") { change("Change") } }
                .accessibilityHint("Changes the \(role.rawValue) station")
        } else if let place {
            SettingsRow(place.address, "Address") {}
        } else if case .station(let id) = spot {
            SettingsRow(commute.station(id), "\(System(of: id).name) station") {}
        }
    }

    private var reminders: some View {
        let reminders = commute.routine.reminders(to: spot), isOff = commute.reminderProblem != nil
        return Section {
            ReminderProblem(commute: commute)
            Group {
                ForEach(reminders) { reminder in
                    HStack(spacing: 13) {
                        Button { opened = reminder.id } label: { row(reminder) }
                        Toggle(reminder.when, isOn: isOn(reminder)).labelsHidden()
                    }
                }
                .onDelete { for index in $0 { commute.routine[reminders[index].id] = nil } }
                if reminders.isEmpty { Text("No reminders yet. Tap + to add one.").font(.helvetica(17)).frame(minHeight: 44) }
            }
            .disabled(isOff)
            .opacity(isOff ? 0.4 : 1)
        } header: {
            SettingsHeading("Reminders to leave")
        } footer: {
            Text("Reminders are skipped when you're already at \(savedName).").font(.helvetica(15)).foregroundStyle(palette.faint)
        }
    }

    private func row(_ reminder: Reminder) -> some View {
        SettingsRow(reminder.when, reminder.onlyAt.map { "Only if you're at \(commute.words(for: $0).name)" } ?? "Wherever you are") {
            SettingsChevron()
        } more: {
            if reminder.isOn, commute.reminderProblem == nil { Text(commute.next(reminder)).font(.helvetica(15)) }
        }
    }

    private func change(_ word: String) -> some View { Text(word).font(.helvetica(16, bold: true)).underline() }

    private func isOn(_ reminder: Reminder) -> Binding<Bool> {
        Binding { commute.routine[reminder.id]?.isOn ?? false } set: { commute.routine[reminder.id]?.isOn = $0 }
    }

    private func add() {
        let reminder = Reminder(to: spot)
        commute.routine[reminder.id] = reminder
        opened = reminder.id
    }

    /// Nothing in it goes back to the name it had without yours.
    private func rename() {
        guard name != savedName else { return }
        commute.places.rename(spot, to: name)
        name = savedName
    }

    private func setStation(_ id: Station.ID, of place: Place) {
        guard let station = commute.schedule.station(id) else { return }
        let new = Place(name: place.name, role: place.role, address: place.address, coordinate: place.coordinate, station: station)
        commute.replace(place, with: new)
        spot = .address(new)
    }
}

extension Place.Role {
    var symbol: String { self == .home ? "house.fill" : "briefcase.fill" }
}

extension Spot {
    /// Home or work.
    var role: Place.Role? { if case .address(let place) = self { place.role } else { nil } }

    var symbol: String {
        switch self {
        case .station: "tram.fill"
        case .address(let place): place.symbol
        }
    }
}
