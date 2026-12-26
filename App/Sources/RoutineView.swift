import CommuteCore
import SwiftUI

/// The days and times of your Routine, and when it would have you leave next.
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
                Text("For the last train that gets you there in time. If you open the app when it's time to go, your journey has already started.")
                    .font(.helvetica(15))
                    .foregroundStyle(palette.faint)
                    .padding(.bottom, 20)
                days
                direction(.work)
                direction(.home)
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

    private var days: some View {
        let calendar = Calendar.current
        // From the first day of the week where you are.
        let order = (0..<7).map { (calendar.firstWeekday - 1 + $0) % 7 + 1 }
        return HStack(spacing: 4) {
            ForEach(order, id: \.self) { day in
                let isOn = commute.routine.days.contains(day)
                Button { commute.routine.days.formSymmetricDifference([day]) } label: {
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

    private func direction(_ kind: Places.Kind) -> some View {
        let isOn = commute.routine.isOn(to: kind)
        return VStack(alignment: .leading, spacing: 8) {
            palette.text.opacity(0.15).frame(height: 2).padding(.vertical, 12)
            Toggle(isOn: kind == .work ? $commute.routine.goesToWork : $commute.routine.goesHome) {
                Text(kind == .home ? "Go home" : "Go to work").font(.helvetica(20, bold: true))
            }
            .frame(minHeight: 44)
            if isOn {
                DatePicker(kind == .work ? "At work by" : "Home by", selection: $commute.routine[arrivingAt: kind], displayedComponents: .hourAndMinute)
                    .font(.helvetica(17))
                    // The railroad's clock, wherever the phone is.
                    .environment(\.timeZone, Schedule.timeZone)
                if let next = commute.routineJourneys.first(where: { $0.destination == kind }) {
                    Text("\(next.leaveBy.day(from: commute.now)): leave by \(next.leaveBy.time) for the \(next.option.legs[0].departure.time)")
                        .font(.helvetica(15))
                        .foregroundStyle(palette.faint)
                }
            }
        }
    }
}

extension Routine {
    /// "Mon to Fri, at work by 8:30 AM, home by 6:00 PM".
    var summary: String {
        let times = [goesToWork ? "at work by \(self[arrivingAt: .work].clock)" : nil, goesHome ? "home by \(self[arrivingAt: .home].clock)" : nil].compactMap(\.self)
        guard !times.isEmpty, !days.isEmpty else { return "Off" }
        let names = Calendar.current.shortStandaloneWeekdaySymbols
        let when = days == [2, 3, 4, 5, 6] ? "\(names[1]) to \(names[5])" : days.count == 7 ? "Every day" : days.sorted().map { names[$0 - 1] }.joined(separator: ", ")
        return ([when] + times).joined(separator: ", ")
    }
}
