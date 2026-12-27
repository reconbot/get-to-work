import Foundation

extension Date {
    /// "5:48", in the railroad's time zone. AM and PM would crowd a widget, and FormatStyle without
    /// them writes "05:48", which reads as morning.
    public var time: String {
        let is24Hour = [.zeroToTwentyThree, .oneToTwentyFour].contains(Locale.current.hourCycle)
        let calendar = Calendar(identifier: .gregorian)
        return formatted(is24Hour
            ? Date.VerbatimFormatStyle(format: "\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits)",
                                       timeZone: Schedule.timeZone, calendar: calendar)
            : Date.VerbatimFormatStyle(format: "\(hour: .defaultDigits(clock: .twelveHour, hourCycle: .oneBased)):\(minute: .twoDigits)",
                                       timeZone: Schedule.timeZone, calendar: calendar))
    }

    /// "5:48 PM", in the railroad's time zone wherever the phone is.
    public var clock: String {
        var style = Date.FormatStyle(date: .omitted, time: .shortened)
        style.timeZone = Schedule.timeZone
        return formatted(style)
    }

    /// "Tomorrow, Dec 24", or "Friday, Dec 25" further off.
    public func day(from now: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = Schedule.timeZone
        var style = Date.FormatStyle().month(.abbreviated).day()
        style.timeZone = Schedule.timeZone
        var weekday = Date.FormatStyle().weekday(.wide)
        weekday.timeZone = Schedule.timeZone
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: self)).day
        let name = switch days {
        case 0: "Today"
        case 1: "Tomorrow"
        default: formatted(weekday)
        }
        return "\(name), \(formatted(style))"
    }

    /// Whole minutes from `now`, both as a clock shows them.
    public func minutes(from now: Date) -> Int {
        Int(bounded: (timeIntervalSince1970 / 60).rounded(.down) - (now.timeIntervalSince1970 / 60).rounded(.down))
    }

    public func countdown(from now: Date) -> String {
        switch minutes(from: now) {
        case ..<0: "Departed"
        case 0: "now"
        case let minutes where minutes < 60: "in \(minutes) min"
        case let minutes where minutes < 1_440: "in \(minutes / 60) hr \(minutes % 60) min"
        case let minutes: "in \(minutes / 1_440) d \(minutes % 1_440 / 60) hr"
        }
    }
}
