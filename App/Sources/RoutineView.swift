import CommuteCore
import SwiftUI

/// Where your Routine takes you, on which days and by when, and whether to remind you to leave.
struct RoutineView: View {
    @Bindable var commute: Commute
    @Environment(\.palette) private var palette

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text("Your schedule", tightenedBy: 1)
                    .font(.helvetica(34, bold: true))
                    .accessibilityAddTraits(.isHeader)
                    .padding(.bottom, 8)
                Text("The app shows the last train that gets you there in time, from where you are.")
                    .font(.helvetica(15))
                    .foregroundStyle(palette.faint)
                    .padding(.bottom, 12)
                reminders
                ForEach(commute.routineSpots, id: \.self) { visit($0) }
                if commute.places.saved.isEmpty {
                    palette.text.opacity(0.15).frame(height: 2).padding(.vertical, 12)
                    Text("Star a destination in the search to add it here.").font(.helvetica(15)).foregroundStyle(palette.faint)
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
        .foregroundStyle(palette.text)
        .tint(palette.line("Harlem"))
        .background(palette.ground)
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
    }

    private func days(_ spot: Spot) -> some View {
        let calendar = Calendar.current
        // From the first day of the week where you are.
        let order = (0..<7).map { (calendar.firstWeekday - 1 + $0) % 7 + 1 }
        return HStack(spacing: 4) {
            ForEach(order, id: \.self) { day in
                let isOn = commute.routine[spot].days.contains(day)
                Button { commute.routine[spot].days.formSymmetricDifference([day]) } label: {
                    Text(calendar.veryShortStandaloneWeekdaySymbols[day - 1])
                        .font(.helvetica(17, bold: true))
                        .foregroundStyle(isOn ? palette.ground : palette.text)
                        .frame(width: 44, height: 44)
                        .background(isOn ? palette.text : palette.chip, in: .circle)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(calendar.standaloneWeekdaySymbols[day - 1])
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
    }

    private var reminders: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(isOn: $commute.reminders.isOn) { Text("Remind me to leave").font(.helvetica(20, bold: true)) }
                .frame(minHeight: 44)
                .onChange(of: commute.reminders.isOn) { _, isOn in if isOn { commute.askToFollow() } }
            if commute.reminders.isOn {
                HStack {
                    Text("Remind me").font(.helvetica(17)).accessibilityHidden(true)
                    Spacer(minLength: 8)
                    Picker("Remind me", selection: $commute.reminders.minutesBefore) {
                        ForEach(ReminderSettings.choices, id: \.self) { Text($0 == 0 ? "When it's time" : "\($0) min before").tag($0) }
                    }
                    .tint(palette.text)
                }
                .frame(minHeight: 44)
                if commute.reminders.minutesBefore > 0 {
                    Toggle(isOn: $commute.reminders.repeats) { Text("Again when it's time").font(.helvetica(17)) }.frame(minHeight: 44)
                }
                if let problem = commute.reminderProblem {
                    settings(problem.fix, UIApplication.openSettingsURLString)
                } else if commute.alertsAreOff {
                    settings("Notifications are off, so no reminder can come. Turn them on in Settings.", UIApplication.openNotificationSettingsURLString)
                }
            }
            Text("Reminders follow where you are with the app closed. That stays on your iPhone. When the app can't tell where you are, it sends none.")
                .font(.helvetica(15))
                .foregroundStyle(palette.faint)
        }
    }

    @ViewBuilder private func settings(_ words: String, _ address: String) -> some View {
        if let url = URL(string: address) {
            Link(destination: url) {
                Text(words)
                    .font(.helvetica(15, bold: true))
                    .underline()
                    .multilineTextAlignment(.leading)
                    .foregroundStyle(palette.warning)
            }
        }
    }

    private func sentence(_ next: RoutineJourney) -> String {
        let train = next.option.legs[0], day = next.leaveBy.day(from: commute.now)
        if case .station = next.start { return "\(day): leave by \(next.leaveBy.time) for the \(train.departure.time) from \(train.origin.name)" }
        return "\(day): leave \(commute.words(for: next.start).name.asStart(next.start)) by \(next.leaveBy.time) for the \(train.departure.time)"
    }

    private func nothing(to spot: Spot) -> String {
        guard let position = commute.whereabouts?.coordinate else { return "Shows when to leave once the app knows where you are." }
        return commute.places.isAt(spot, position, in: commute.schedule) ? "You're there now." : "No train from where you are gets you there in time."
    }

    private func visit(_ spot: Spot) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            palette.text.opacity(0.15).frame(height: 2).padding(.vertical, 12)
            Toggle(isOn: $commute.routine[spot].isOn) {
                Text(spot.goingThere(named: commute.words(for: spot).name)).font(.helvetica(20, bold: true))
            }
            .frame(minHeight: 44)
            if commute.routine[spot].isOn {
                days(spot)
                DatePicker(spot.by, selection: $commute.routine[spot].time, displayedComponents: .hourAndMinute)
                    .font(.helvetica(17))
                    // The railroad's clock, wherever the phone is.
                    .environment(\.timeZone, Schedule.timeZone)
                if commute.routine[spot].isSkipped(on: commute.now) {
                    HStack {
                        Text("Skipped today").font(.helvetica(15)).foregroundStyle(palette.faint)
                        Spacer(minLength: 8)
                        Button { commute.routine[spot].unskip() } label: { Text("Undo").font(.helvetica(15)).underline().frame(minWidth: 44, minHeight: 44, alignment: .trailing).contentShape(.rect) }
                            .buttonStyle(.plain)
                    }
                }
                let next = commute.routineJourneys.first { $0.destination.isSame(as: spot) }
                Text(next.map(sentence) ?? nothing(to: spot)).font(.helvetica(15)).foregroundStyle(palette.faint)
            }
        }
    }
}

private extension MoveWatcher.Access {
    /// What to change in Settings.
    var fix: String {
        switch self {
        case .ready: ""
        case .notAlways: "No reminder can come yet. In Settings, set Location to Always, so the app knows where you are when it's closed."
        case .approximate: "No reminder can come yet. In Settings, turn on Precise Location."
        case .noBackgroundRefresh: "No reminder can come yet. In Settings, turn on Background App Refresh, so iOS can wake the app when you move."
        }
    }
}

private extension Spot {
    func goingThere(named name: String) -> String {
        switch self {
        case .place(.home): "Go home"
        case .place(.work): "Go to work"
        default: "Go to \(name)"
        }
    }

    var by: String {
        switch self {
        case .place(.home): "Home by"
        case .place(.work): "At work by"
        default: "There by"
        }
    }
}

private extension String {
    /// "home" and "work" aren't names inside a sentence.
    func asStart(_ spot: Spot) -> String { if case .place = spot { lowercased() } else { self } }
}

extension Commute {
    /// Work first, as the day goes.
    var routineSpots: [Spot] { [Places.Kind.work, .home].filter { places[$0] != nil }.map(Spot.place) + places.saved }

    /// "Mon to Fri, work by 8:30 AM, home by 6:00 PM", with no days when they differ.
    var routineSummary: String {
        let visits = routineSpots.map { routine[$0] }.filter { $0.isOn && !$0.days.isEmpty }.sorted { $0.arriveBy < $1.arriveBy }
        guard let first = visits.first else { return "Off" }
        let names = Calendar.current.shortStandaloneWeekdaySymbols, days = first.days
        let when = days == [2, 3, 4, 5, 6] ? "\(names[1]) to \(names[5])" : days.count == 7 ? "Every day" : days.sorted().map { names[$0 - 1] }.joined(separator: ", ")
        let times = visits.map { "\(words(for: $0.spot).name.asStart($0.spot)) by \($0.time.clock)" }
        let line = ((visits.allSatisfy { $0.days == days } ? [when] : []) + times).joined(separator: ", ")
        return line.prefix(1).uppercased() + line.dropFirst()
    }
}
