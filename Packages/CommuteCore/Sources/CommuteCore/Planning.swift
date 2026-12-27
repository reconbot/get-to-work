import Foundation

extension Schedule {
    /// What a list starting at `start` covers: the rest of that day and all of the next. For a Trip that
    /// needs a longer search, or has a subway Train every few minutes, the next hours.
    public static func listing(from start: Date, for trip: Trip? = nil) -> ClosedRange<Date> {
        if trip?.needsConnections == true { return start...start.addingTimeInterval(searchedAhead) }
        return start...endOfDay(calendar.date(byAdding: .day, value: 1, to: start)!)
    }

    /// How far ahead a longer search looks.
    static let searchedAhead: TimeInterval = 10_800

    /// `listing`, and far enough back for a Train that's running late. Looking back takes a search too.
    static func listingWithLate(from now: Date, for trip: Trip) -> ClosedRange<Date> {
        now.addingTimeInterval(trip.needsConnections ? -1_800 : -Outlook.mostLate)...listing(from: now, for: trip).upperBound
    }

    /// The last minute it covers.
    public var end: Date {
        let day = days.upperBound
        return Self.endOfDay(Self.calendar.date(from: DateComponents(year: day / 10_000, month: day / 100 % 100, day: day % 100))!)
    }

    private static func endOfDay(_ date: Date) -> Date {
        calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: date))!.addingTimeInterval(-60)
    }
}

/// The Outlooks leaving on one calendar day, which is when you'd catch them, whatever day's
/// service they run in.
public struct OutlookDay: Sendable, Hashable, Identifiable {
    /// Midnight, in the railroad's time zone.
    public let start: Date
    public let outlooks: [Outlook]
    public var id: Date { start }
}

extension [Outlook] {
    public var byDay: [OutlookDay] {
        Dictionary(grouping: self) { Schedule.calendar.startOfDay(for: $0.departure) }
            .map { OutlookDay(start: $0.key, outlooks: $0.value) }
            .sorted { $0.start < $1.start }
    }
}

extension Places {
    /// The time to offer first when planning ahead: the next morning, or the next afternoon for
    /// the way home.
    public func suggestedStart(for trip: Trip?, after now: Date) -> Date {
        let hour = isWayHome(trip) ? 16 : 7
        return Schedule.calendar.nextDate(after: now, matching: DateComponents(hour: hour, minute: 0), matchingPolicy: .nextTime)!
    }

    /// Tomorrow's first look: to work in the morning on the usual Trip, whichever way it shows now or when
    /// it shows none, or any other Trip from the same hour.
    public func tomorrow(for trip: Trip?, after now: Date) -> (trip: Trip?, start: Date) {
        let calendar = Schedule.calendar
        let day = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now))!
        let start = calendar.date(bySettingHour: 7, minute: 0, second: 0, of: day)!
        return (trip == nil || isWayHome(trip) ? usualTrip : trip, start)
    }

    private func isWayHome(_ trip: Trip?) -> Bool { trip != nil && trip == usualTrip?.reversed }
}
