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
                ForEach(commute.places.saved.filter { !$0.isSame(as: spot) }, id: \.self) { place($0, "Only if I'm at \(commute.words(for: $0).name)") }
            } header: {
                SettingsHeading("Remind me")
            } footer: {
                Text("The time to leave is worked out from where you are. Reminders are skipped when you're already at \(name), and none come when the app can't tell where you are.")
                    .font(.helvetica(15))
                    .foregroundStyle(palette.faint)
            }

            Section {
                ReminderProblem(commute: commute)
                if commute.reminderProblem == nil {
                    Text(commute.next(reminder.wrappedValue)).font(.helvetica(16, bold: true)).frame(minHeight: 44)
                }
                ReminderSkips(commute: commute, id: id)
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
        guard case .address(let place) = spot, let name = place.shortName else { return "Be there by" }
        return name == "home" ? "Be home by" : "Be at work by"
    }

    private func place(_ place: Spot?, _ words: String) -> some View {
        let isPicked = switch (reminder.wrappedValue.onlyAt, place) {
        case (let only?, let place?): only.isSame(as: place)
        case (let only, let place): only == nil && place == nil
        }
        return Button { reminder.wrappedValue.onlyAt = place } label: {
            SettingsRow(words) { SettingsCheckmark(isOn: isPicked) }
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
                        // A week of circles fills the width, so they can't grow.
                        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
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

/// The days you skip a Reminder, each by its date and with a way to take it back, and a button to skip the next.
struct ReminderSkips: View {
    let commute: Commute
    let id: Reminder.ID
    @Environment(\.palette) private var palette

    var body: some View {
        if let reminder = commute.routine[id] {
            VStack(alignment: .leading, spacing: 0) {
                // You'd delete one that comes once, or turn it off.
                if reminder.repeats != .once, let next = reminder.next(after: commute.now) {
                    button("Skip next alarm") { set(true, on: next) }.accessibilityHint("Skips \(commute.dayInSentence(next))")
                }
                ForEach(reminder.skips(after: commute.now), id: \.self) { day in
                    let words = commute.dayInSentence(day)
                    Beside(spacing: 13) {
                        Text("Skipped \(words)").font(.helvetica(15)).foregroundStyle(palette.faint).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                        button("Don't skip") { set(false, on: day) }.accessibilityLabel("Don't skip \(words)")
                    }
                }
            }
        }
    }

    private func button(_ words: String, action: @escaping () -> Void) -> some View {
        Button { withAnimation { action() } } label: {
            Text(words).font(.helvetica(15, bold: true)).underline().frame(minHeight: 44).contentShape(.rect)
        }
    }

    private func set(_ isSkipped: Bool, on day: Date) { commute.routine[id]?.setSkipped(isSkipped, on: day) }
}

extension Commute {
    /// "tomorrow, Dec 24", or "Friday, Dec 25".
    func dayInSentence(_ date: Date) -> String {
        let day = date.day(from: now)
        return Schedule.calendar.dateComponents([.day], from: Schedule.calendar.startOfDay(for: now), to: date).day! < 2 ? day.lowercasedFirst : day
    }

    /// "Tomorrow: leave work by 4:42 for the 4:54", or why there's nothing to say.
    func next(_ reminder: Reminder) -> String {
        guard let position = whereabouts?.coordinate else { return "Shows when to leave once the app knows where you are" }
        if places.isAt(reminder.spot, position, in: schedule) { return "You're there now" }
        if let only = reminder.onlyAt, !places.isAt(only, position, in: schedule) { return "You're not at \(words(for: only).name) now" }
        guard let next = routineJourneys.first(where: { $0.reminderID == reminder.id }) else {
            return reminder.next(after: now) == nil ? "Nothing else this week" : "No train from here gets you there in time this week"
        }
        let train = next.option.legs[0], day = next.leaveBy.day(from: now)
        return switch next.start {
        case .station: "\(day): leave by \(next.leaveBy.time) for the \(train.departure.time) from \(train.origin.name)"
        case .address(let place): "\(day): leave \(place.shortName ?? words(for: next.start).name) by \(next.leaveBy.time) for the \(train.departure.time)"
        }
    }
}

private extension String {
    var lowercasedFirst: String { prefix(1).lowercased() + dropFirst() }
}
