import CommuteCore
import SwiftUI

/// One Reminder: how often it comes, when you want to be there, and where you have to be.
struct ReminderView: View {
    @Bindable var commute: Commute
    let spot: Spot
    let id: Reminder.ID
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss

    /// It's still on screen for a moment after you delete it.
    private var reminder: Binding<Reminder> {
        Binding { commute.routine[id] ?? Reminder(to: spot, id: id) } set: { if commute.routine[id] != nil { commute.routine[id] = $0 } }
    }

    private var name: String { commute.words(for: spot).name }

    var body: some View {
        SettingsPage(title: "Reminder") {
            Section {
                Picker("Repeats", selection: reminder.repeats) {
                    ForEach(Reminder.Repeats.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
                }
                .pickerStyle(.segmented)
                .listRowSeparator(.hidden)
                switch reminder.wrappedValue.repeats {
                case .once:
                    SettingsRow("Day") {
                        DatePicker("Day", selection: reminder.date, in: Schedule.calendar.startOfDay(for: commute.now)..., displayedComponents: .date).labelsHidden()
                    }
                case .daily: EmptyView()
                case .weekly: days
                }
                SettingsRow(by) { DatePicker(by, selection: reminder.time, displayedComponents: .hourAndMinute).labelsHidden() }
            } header: { SettingsHeading("Repeats") }

            Section {
                place(nil, "Wherever I am")
                ForEach(commute.destinations.filter(isElsewhere), id: \.self) { place($0, "Only if I'm at \(commute.words(for: $0).name)") }
            } header: {
                SettingsHeading("Remind me")
            } footer: {
                Text("The time to leave is worked out from where you are. Reminders are skipped when you're already at \(name), or when the app can't tell where you are.")
                    .font(.helvetica(15))
                    .foregroundStyle(palette.faint)
            }

            Section {
                ReminderProblem(commute: commute)
                if commute.reminderProblem == nil {
                    Text(commute.next(reminder.wrappedValue)).font(.helvetica(16, bold: true)).frame(minHeight: 44)
                }
                if reminder.wrappedValue.isSkipped(on: commute.now) {
                    Button("Don't skip today") { reminder.wrappedValue.unskip() }.buttonStyle(WideButtonStyle(kind: .second))
                }
                Button("Delete reminder", role: .destructive) {
                    commute.routine[id] = nil
                    dismiss()
                }
                .buttonStyle(DeleteButtonStyle())
            }
        }
        // The railroad's clock, wherever the phone is.
        .environment(\.timeZone, Schedule.timeZone)
    }

    private var by: String {
        switch spot {
        case .place(.home): "Be home by"
        case .place(.work): "Be at work by"
        default: "Be there by"
        }
    }

    /// Being there already is when it's skipped, and home or work has to be set.
    private func isElsewhere(_ other: Spot) -> Bool {
        commute.isSet(other) && !other.isSame(as: spot)
    }

    private func place(_ place: Spot?, _ words: String) -> some View {
        let isPicked = reminder.wrappedValue.onlyAt == place
        return Button { reminder.wrappedValue.onlyAt = place } label: {
            SettingsRow(words) { if isPicked { Image(systemName: "checkmark").fontWeight(.bold).accessibilityHidden(true) } }
        }
        .accessibilityAddTraits(isPicked ? .isSelected : [])
    }

    private var days: some View {
        let calendar = Calendar.current
        // From the first day of the week where you are.
        let order = (0..<7).map { (calendar.firstWeekday - 1 + $0) % 7 + 1 }
        return HStack(spacing: 4) {
            ForEach(order, id: \.self) { day in
                let isOn = reminder.wrappedValue.days.contains(day)
                Button { reminder.wrappedValue.days.formSymmetricDifference([day]) } label: {
                    Text(calendar.veryShortStandaloneWeekdaySymbols[day - 1])
                        .font(.helvetica(17, bold: true))
                        .foregroundStyle(isOn ? palette.ground : palette.text)
                        .frame(width: 44, height: 44)
                        .background(isOn ? palette.text : palette.chip, in: .circle)
                        .frame(maxWidth: .infinity)
                }
                .accessibilityLabel(calendar.standaloneWeekdaySymbols[day - 1])
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
        .padding(.vertical, 8)
    }
}

extension Commute {
    /// "Tomorrow: leave work by 4:42 for the 4:54", or why there's nothing to say.
    func next(_ reminder: Reminder) -> String {
        if reminder.isSkipped(on: now) { return "Skipped today" }
        guard let position = whereabouts?.coordinate else { return "Shows when to leave once the app knows where you are" }
        if places.isAt(reminder.spot, position, in: schedule) { return "You're there now" }
        if let only = reminder.onlyAt, !places.isAt(only, position, in: schedule) { return "You're not at \(words(for: only).name) now" }
        guard let next = routineJourneys.first(where: { $0.reminderID == reminder.id }) else { return "No train from here gets you there in time this week" }
        let train = next.option.legs[0], day = next.leaveBy.day(from: now)
        return switch next.start {
        case .place(let kind): "\(day): leave \(kind.rawValue) by \(next.leaveBy.time) for the \(train.departure.time)"
        case .station: "\(day): leave by \(next.leaveBy.time) for the \(train.departure.time) from \(train.origin.name)"
        case .address: "\(day): leave \(words(for: next.start).name) by \(next.leaveBy.time) for the \(train.departure.time)"
        }
    }
}
