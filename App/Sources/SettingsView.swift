import CommuteCore
import SwiftUI

/// Where you go, with your Reminders to leave for it, and how the app works for you.
struct SettingsView: View {
    @Bindable var commute: Commute
    @State private var opened: Spot?
    @State private var isAdding = false
    @State private var adding: Place.Role?
    @State private var removing: Spot?
    @State private var showsDebug = UserDefaults.standard.bool(forKey: "debug")
    @Environment(\.palette) private var palette
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        SettingsPage(title: "Settings") {
            Section {
                ForEach(commute.places.saved, id: \.self, content: row)
                    .onDelete { $0.first.map { remove(commute.places.saved[$0]) } }
                ForEach(Place.Role.allCases.filter { commute.places[$0] == nil }) { role in
                    Button { adding = role } label: {
                        SettingsRow("Add \(role.rawValue)", "Where the app takes you to be going when no reminder is near", symbol: role.symbol) {}
                    }
                }
            } header: { SettingsHeading("Saved destinations") }

            Section {
                SettingsRow("\(commute.places.minutesToSpare) min to spare", "How long before the train leaves you want to reach the station") {
                    step("Less time to spare", "minus", by: -1)
                    step("More time to spare", "plus", by: 1)
                }
                remindingAhead
                    .disabled(commute.reminderProblem != nil)
                    .opacity(commute.reminderProblem == nil ? 1 : 0.4)
                SettingsRow("Last call", "A tap if you haven't left and are about to miss your train") {
                    Picker("Last call", selection: $commute.notifying.lastCallMinutes) {
                        ForEach(ReminderSettings.lastCallChoices, id: \.self) { Text($0 == 0 ? "Off" : "\($0) min before").tag($0) }
                    }
                    .labelsHidden()
                    .tint(palette.text)
                }
                LeaveExampleRow(example: LeaveExample(commute.notifying, minutesToSpare: commute.places.minutesToSpare), wantsWarning: commute.notifying.lastCallMinutes > 0).id("leave")
            } header: { SettingsHeading("When to leave") }

            Section {
                notifying
                    .disabled(commute.reminderProblem != nil)
                    .opacity(commute.reminderProblem == nil ? 1 : 0.4)
                if commute.reminderProblem == nil, commute.alertsAreOff, let url = URL(string: UIApplication.openNotificationSettingsURLString) {
                    SettingsWarning("Notifications are off, so no reminder can come. Turn them on in Settings.") { UIApplication.shared.open(url) }
                }
            } header: { SettingsHeading("Reminders to leave") }

            Section {
                SettingsRow("Background location", "For reminders, and to keep track of your train with the screen off. Where you are stays on your iPhone.") {
                    Toggle("Background location", isOn: $commute.usesBackgroundLocation)
                        .labelsHidden()
                        .onChange(of: commute.usesBackgroundLocation) { _, isOn in if isOn { _ = commute.allowReminders() } }
                }
                // The switch says it itself.
                if commute.reminderProblem != .turnedOff { ReminderProblem(commute: commute) }
            } header: { SettingsHeading("Location") }

            Section { ContactSetting() } header: { SettingsHeading("Contacts") }

            Section {
                // App Review asks for this link inside the app, as well as on the App Store (guideline 5.1.1).
                Link(destination: URL(string: "https://github.com/reconbot/get-to-work/blob/main/PRIVACY.md")!) {
                    SettingsRow("Privacy policy", "Addresses are kept on your iPhone and Watch. Apple Maps is asked for the walk.", symbol: "hand.raised") { SettingsChevron() }
                }
                Button { showsDebug = true } label: { SettingsRow("Debug", symbol: "ladybug") { SettingsChevron() } }.id("end")
            } header: { SettingsHeading("About") }
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { Button("Add a destination", systemImage: "plus") { isAdding = true } }
        }
        .confirmsRemoval(of: $removing, from: commute)
        .navigationDestination(item: $opened) { DestinationView(commute: commute, spot: $0) }
        .navigationDestination(isPresented: $showsDebug) { DebugView(commute: commute) }
        .onAppear {
            if AddressDemo.requested != nil || UserDefaults.standard.bool(forKey: "home") { opened = commute.places[.home].map(Spot.address) }
        }
        .sheet(item: $adding) { role in AddressPicker(title: role.name) { opened = commute.set($0, as: role).map(Spot.address) } }
        .sheet(isPresented: $isAdding) {
            SpotPicker(commute: commute, isStart: false, remembers: false) { spot in
                guard let spot else { return }
                if !commute.places.isSaved(spot) { commute.places.toggleSaved(spot) }
                opened = spot
            }
        }
    }

    private func remove(_ spot: Spot) {
        if commute.routine.reminders(to: spot).isEmpty { commute.remove(spot) } else { removing = spot }
    }

    /// One row, so that a swipe deletes the destination and not a Reminder or a skip.
    private func row(_ spot: Spot) -> some View {
        let words = commute.words(for: spot), reminders = commute.routine.reminders(to: spot).filter(\.isOn), isOff = commute.reminderProblem != nil
        return VStack(alignment: .leading, spacing: 8) {
            Button { opened = spot } label: { SettingsRow(words.name, detail(spot), symbol: spot.symbol) { SettingsChevron() } }
            ForEach(reminders) { reminder in
                VStack(alignment: .leading, spacing: 0) {
                    Label(commute.sentence(reminder), systemImage: isOff ? "bell.slash.fill" : "bell.fill")
                        .font(.helvetica(15, bold: true))
                        .foregroundStyle(isOff ? palette.faint : palette.text)
                        .fixedSize(horizontal: false, vertical: true)
                    if !isOff { ReminderSkips(commute: commute, id: reminder.id) }
                }
                // Under the name, past the symbol.
                .padding(.leading, typeSize.isAccessibilitySize ? 0 : 51)
            }
        }
    }

    /// The address, not a Station: the app picks one for each trip.
    private func detail(_ spot: Spot) -> String? {
        switch spot {
        case .station: commute.words(for: spot).detail
        case .address(let place): place.name == nil ? nil : place.address
        }
    }

    @ViewBuilder private var notifying: some View {
        SettingsRow("Sound") { Toggle("Sound", isOn: $commute.notifying.hasSound).labelsHidden() }
        SettingsRow("Time Sensitive", "Reminders come through a Focus.") { Toggle("Time Sensitive", isOn: $commute.notifying.isTimeSensitive).labelsHidden() }
    }

    @ViewBuilder private var remindingAhead: some View {
        SettingsRow("Notify me", "For your reminders, counted from when to leave") {
            Picker("Notify me", selection: $commute.notifying.minutesBefore) {
                ForEach(ReminderSettings.choices, id: \.self) { Text($0 == 0 ? "When it's time" : "\($0) min before").tag($0) }
            }
            .labelsHidden()
            .tint(palette.text)
        }
        if commute.notifying.minutesBefore > 0 {
            SettingsRow("Again when it's time") { Toggle("Again when it's time", isOn: $commute.notifying.repeats).labelsHidden() }
        }
    }

    private func step(_ name: String, _ symbol: String, by minutes: Int) -> some View {
        let changed = commute.places.minutesToSpare + minutes, isAllowed = (0...20).contains(changed)
        return Button { commute.places.minutesToSpare = changed } label: { RoundLabel(symbol: symbol).opacity(isAllowed ? 1 : 0.4) }
            .disabled(!isAllowed)
            .accessibilityLabel(name)
            .accessibilityValue("\(commute.places.minutesToSpare) min")
    }
}

extension Commute {
    func remove(_ spot: Spot) { if places.isSaved(spot) { places.toggleSaved(spot) } }

    /// Saves it as home or work, or gives that another address.
    func set(_ address: AppleMaps.Address, as role: Place.Role) -> Place? {
        guard let station = schedule.suggestedStation(isWork: role == .work, near: address.coordinate) else { return nil }
        Debug.note("places", "\(role.rawValue) set, station \(station.name)")
        let old = places[role], new = Place(name: old?.name, role: role, address: address.label, coordinate: address.coordinate, station: station)
        if let old { replace(old, with: new) } else { places.set(new) }
        return new
    }

    /// Its Reminders go along with it.
    func replace(_ old: Place, with new: Place) {
        routine.replace(.address(old), with: .address(new))
        places.replace(.address(old), with: .address(new))
    }

    /// "Weekdays by 6:00 PM, if you're at Work".
    func sentence(_ reminder: Reminder) -> String {
        reminder.when + (reminder.onlyAt.map { ", if you're at \(words(for: $0).name)" } ?? "")
    }
}

extension View {
    /// Its Reminders would go too, and nothing brings those back.
    func confirmsRemoval(of spot: Binding<Spot?>, from commute: Commute, then done: @escaping () -> Void = {}) -> some View {
        let isAsking = Binding { spot.wrappedValue != nil } set: { if !$0 { spot.wrappedValue = nil } }
        return confirmationDialog("Its reminders go too.", isPresented: isAsking, titleVisibility: .visible, presenting: spot.wrappedValue) { spot in
            Button("Remove \(commute.words(for: spot).name)", role: .destructive) {
                commute.remove(spot)
                done()
            }
        }
    }
}

/// Why no Reminder can come, and the way to change that. Nothing when they can.
struct ReminderProblem: View {
    let commute: Commute

    var body: some View {
        if let problem = commute.reminderProblem {
            SettingsWarning(words(problem)) {
                // Only the first time can iOS ask. After a no, Settings is the way.
                if problem == .noBackgroundRefresh || problem == .approximate || !commute.allowReminders(), let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            }
        }
    }

    private func words(_ problem: MoveWatcher.Problem) -> String {
        switch problem {
        case .turnedOff: "Reminders need background location, to know where you're leaving from. Turn it on."
        case .notAlways: "Reminders need location set to Always, to know where you're leaving from when the app is closed. Allow it."
        case .approximate: "Reminders need your precise location. Turn on Precise Location in Settings."
        case .noBackgroundRefresh: "Reminders need Background App Refresh, so iOS can wake the app when you move. Turn it on in Settings."
        }
    }
}

/// How the settings above it fit together, for one Train.
struct LeaveExampleRow: View {
    let example: LeaveExample
    let wantsWarning: Bool
    @ScaledMetric(relativeTo: .body) private var timeWidth = 44.0
    @Environment(\.palette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("For the \(example.train.time), a \(LeaveExample.walk) min walk away").font(.helvetica(15, bold: true))
            if let notice = example.notice { line(notice, "Reminder") }
            line(example.leaveBy, "Time to leave")
            if let warning = example.warning { line(warning, "Last call, if you haven't left") }
            line(example.lastCall, "The last minute you can leave")
            if wantsWarning, example.warning == nil {
                Text("No last call, because it would come no later than the time to leave. Pick more min to spare, or fewer before the last call.")
                    .font(.helvetica(15)).foregroundStyle(palette.warning)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 4)
    }

    private func line(_ time: Date, _ words: String) -> some View {
        Beside(alignment: .firstTextBaseline, spacing: 10) {
            Text(time.time).font(.helvetica(15, bold: true)).monospacedDigit().frame(width: timeWidth, alignment: .leading)
            Text(words).font(.helvetica(15)).foregroundStyle(palette.faint).fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - What the settings screens are made of

/// A List, for swiping to delete, as in Apple's own apps.
struct SettingsPage<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content
    @Environment(\.palette) private var palette

    var body: some View {
        ScrollViewReader { reader in
            list
                // `-settings-end YES` or `-settings-leave YES`: what CI photographs.
                .task {
                    let anchor = ["end", "leave"].first { UserDefaults.standard.bool(forKey: "settings-\($0)") }
                    guard let anchor, (try? await Task.sleep(for: .seconds(1))) != nil else { return }
                    reader.scrollTo(anchor, anchor: .bottom)
                }
        }
    }

    private var list: some View {
        List {
            Group {
                Text(title, tightenedBy: 1).font(.helvetica(34, bold: true)).accessibilityAddTraits(.isHeader).listRowSeparator(.hidden)
                content
            }
            .mapRows()
        }
        .mapList()
        .buttonStyle(.plain)
        // In the list's own tint a switch that's on is white on white at night.
        .toggleStyle(SwitchToggleStyle(tint: palette.line("Harlem")))
        // The title is on the screen, larger than a bar can draw it.
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
    }
}

struct SettingsHeading: View {
    let words: String
    @Environment(\.palette) private var palette

    init(_ words: String) { self.words = words }

    var body: some View {
        Text(words).font(.helvetica(15, bold: true)).foregroundStyle(palette.faint)
    }
}

struct SettingsRow<Control: View, More: View>: View {
    let name: String
    let detail: String?
    let symbol: String?
    let control: Control
    let more: More
    @Environment(\.palette) private var palette
    @Environment(\.dynamicTypeSize) private var typeSize

    init(_ name: String, _ detail: String? = nil, symbol: String? = nil, @ViewBuilder control: () -> Control, @ViewBuilder more: () -> More = { EmptyView() }) {
        (self.name, self.detail, self.symbol, self.control, self.more) = (name, detail, symbol, control(), more())
    }

    var body: some View {
        // A switch or a picker goes under the words when they're large. A mark stays at the end of them.
        let layout = typeSize.isAccessibilitySize && !(Control.self is any SettingsMark.Type)
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(spacing: 13))
        return layout {
            if let symbol, !typeSize.isAccessibilitySize {
                Image(systemName: symbol).font(.system(size: 15, weight: .bold)).frame(width: 38, height: 38).background(palette.chip, in: .circle).accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(name).font(.helvetica(19, bold: true))
                if let detail { Text(detail).font(.helvetica(15)).foregroundStyle(palette.faint) }
                more
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            // Two buttons stay side by side.
            if typeSize.isAccessibilitySize { HStack(spacing: 13) { control } } else { control }
        }
        .frame(minHeight: 44)
        .contentShape(.rect)
    }
}

/// A control that's only a small picture, so it never needs a line of its own.
protocol SettingsMark: View {}

struct SettingsChevron: SettingsMark {
    var body: some View { Image(systemName: "chevron.right").fontWeight(.bold).accessibilityHidden(true) }
}

struct SettingsCheckmark: SettingsMark {
    let isOn: Bool
    var body: some View { if isOn { Image(systemName: "checkmark").fontWeight(.bold).accessibilityHidden(true) } }
}

struct SettingsWarning: View {
    let words: String
    let fix: () -> Void
    @Environment(\.palette) private var palette

    init(_ words: String, fix: @escaping () -> Void) { (self.words, self.fix) = (words, fix) }

    var body: some View {
        Button(action: fix) {
            Text(words).font(.helvetica(15, bold: true)).underline().multilineTextAlignment(.leading).foregroundStyle(palette.warning)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(.rect)
        }
    }
}
