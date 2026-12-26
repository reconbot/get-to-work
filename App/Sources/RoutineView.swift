import CommuteCore
import SwiftUI

/// Where your Routine takes you, on which days and by when, and when it would have you leave next.
struct RoutineView: View {
    @Bindable var commute: Commute
    @Environment(\.palette) private var palette

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text("Reminders to leave", tightenedBy: 1)
                    .font(.helvetica(34, bold: true))
                    .accessibilityAddTraits(.isHeader)
                    .padding(.bottom, 8)
                Text("For the last train that gets you there in time. Open the app in the hours before, and it goes by where you are. When it's time to go, your journey has already started.")
                    .font(.helvetica(15))
                    .foregroundStyle(palette.faint)
                    .padding(.bottom, 20)
                ForEach(commute.routineSpots, id: \.self) { visit($0) }
                if commute.places.saved.isEmpty {
                    palette.text.opacity(0.15).frame(height: 2).padding(.vertical, 12)
                    Text("Star a destination in the search to add it here.").font(.helvetica(15)).foregroundStyle(palette.faint)
                }
                if commute.alertsAreOff, !commute.routineJourneys.isEmpty, let settings = URL(string: UIApplication.openNotificationSettingsURLString) {
                    Link(destination: settings) {
                        Text("Notifications are off, so no reminder can come. Turn them on in Settings.")
                            .font(.helvetica(15, bold: true))
                            .underline()
                            .foregroundStyle(palette.warning)
                    }
                    .padding(.top, 20)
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

    private func from(_ spot: Spot) -> some View {
        let picked = commute.routine[spot].from
        let usual = commute.routine.start(to: spot, places: commute.places)
        return HStack {
            Text("From").font(.helvetica(17)).accessibilityHidden(true)
            Spacer(minLength: 8)
            Menu {
                Picker("From", selection: $commute.routine[spot].from) {
                    Text("Wherever I was before").tag(Spot?.none)
                    ForEach(commute.routineSpots.filter { !$0.isSame(as: spot) }, id: \.self) { Text(commute.words(for: $0).name).tag(Spot?.some($0)) }
                }
            } label: {
                Text((picked ?? usual).map { commute.words(for: $0).name } ?? "Depends on the day")
                    .font(.helvetica(17))
                    .foregroundStyle(palette.text)
                    .lineLimit(1)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 36)
                    .background(palette.chip, in: .capsule)
                    .frame(minHeight: 44)
            }
            .accessibilityLabel("From \((picked ?? usual).map { commute.words(for: $0).name } ?? "wherever you were before")")
        }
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
                from(spot)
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
                if let next = commute.routineJourneys.first(where: { $0.destination.isSame(as: spot) }) {
                    let train = next.option.legs[0]
                    Text("\(next.leaveBy.day(from: commute.now)): leave \(commute.words(for: next.start).name.asStart(next.start)) by \(next.leaveBy.time) for the \(train.departure.time)")
                        .font(.helvetica(15))
                        .foregroundStyle(palette.faint)
                }
            }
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
