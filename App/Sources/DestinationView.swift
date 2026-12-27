import CommuteCore
import SwiftUI

/// Somewhere you go: where it is, the Station for it, and your Reminders to leave.
struct DestinationView: View {
    @Bindable var commute: Commute
    let spot: Spot
    @State private var editing: Places.Kind? = AddressDemo.requested == nil ? nil : .home
    @State private var isPickingStation = false
    @State private var opened: Reminder.ID?
    @State private var removing: Spot?
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss

    /// Nil for a Station, or for home or work before you set it.
    private var place: Place? {
        switch spot {
        case .place(let kind): commute.places[kind]
        case .station: nil
        case .address(let place): place
        }
    }

    private var kind: Places.Kind? { if case .place(let kind) = spot { kind } else { nil } }
    private var name: String { commute.words(for: spot).name }

    var body: some View {
        SettingsPage(title: name) {
            whereItIs
            if commute.isSet(spot) { reminders }
            if kind == nil {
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
        }
        .toolbar {
            if commute.isSet(spot) {
                ToolbarItem(placement: .topBarTrailing) { Button("Add a reminder", systemImage: "plus", action: add).disabled(commute.reminderProblem != nil) }
            }
        }
        .confirmsRemoval(of: $removing, from: commute) { dismiss() }
        .navigationDestination(item: $opened) { ReminderView(commute: commute, spot: spot, id: $0) }
        // A sheet, not a push: a pushed screen's search field and keyboard outlived it (iOS 26).
        .sheet(item: $editing, onDismiss: { if AddressDemo.requested == .search { editing = .work } }) { kind in
            AddressPicker(title: kind.name, remove: commute.places[kind] == nil ? nil : { commute.places[kind] = nil }) { save($0, as: kind) }
        }
        .sheet(isPresented: $isPickingStation) {
            if let kind { StationPicker(title: "\(kind.name) station", schedule: commute.schedule) { setStation($0, of: kind) } }
        }
        .onAppear { if UserDefaults.standard.bool(forKey: "reminder") { opened = commute.routine.reminders(to: spot).first?.id } }
    }

    @ViewBuilder private var whereItIs: some View {
        if let kind {
            Button { editing = kind } label: {
                SettingsRow(place?.address ?? "No address yet", "Address") { change(place == nil ? "Set" : "Change") }
            }
            if let place {
                Button { isPickingStation = true } label: {
                    SettingsRow(commute.station(place.station), "Usual station") { change("Change") }
                }
                .accessibilityHint("Changes the \(kind.rawValue) station")
            }
        } else if let place {
            SettingsRow(place.address, "Address") {}
        } else {
            SettingsRow(commute.words(for: spot).detail, "Station") {}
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
            Text("Reminders are skipped when you're already at \(name).").font(.helvetica(15)).foregroundStyle(palette.faint)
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

    private func setStation(_ id: Station.ID, of kind: Places.Kind) {
        guard let place = commute.places[kind], let station = commute.schedule.station(id) else { return }
        commute.places[kind] = Place(address: place.address, coordinate: place.coordinate, station: station)
    }

    private func save(_ address: AppleMaps.Address, as kind: Places.Kind) {
        guard let station = commute.schedule.suggestedStation(for: kind, near: address.coordinate) else { return }
        Debug.note("places", "\(kind.rawValue) set, station \(station.name)")
        commute.places[kind] = Place(address: address.label, coordinate: address.coordinate, station: station)
    }
}

extension Spot {
    var symbol: String {
        switch self {
        case .place(let kind): kind.symbol
        case .station: "tram.fill"
        case .address: "mappin"
        }
    }
}
