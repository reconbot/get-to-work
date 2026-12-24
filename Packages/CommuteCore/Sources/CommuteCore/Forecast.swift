import Foundation

/// The weather hour by hour around one Station, whoever it came from.
public struct Forecast: Sendable, Hashable, Codable {
    public struct Hour: Sendable, Hashable, Codable {
        public let start, end: Date
        /// From 0 to 1. Snow alone counts as 0: it doesn't call for an umbrella.
        public let rainChance: Double
        /// In Fahrenheit.
        public let temperature: Int?

        public init(start: Date, end: Date, rainChance: Double, temperature: Int?) {
            (self.start, self.end, self.rainChance, self.temperature) = (start, end, rainChance, temperature)
        }

        var isWet: Bool { rainChance >= 0.4 }
    }

    public let asOf: Date
    /// Soonest first.
    public let hours: [Hour]
    /// The last measurement nearby.
    public var report: Report?

    public init(asOf: Date, hours: [Hour], report: Report? = nil) {
        (self.asOf, self.hours, self.report) = (asOf, hours, report)
    }
}

/// What a weather station measured, as opposed to what was forecast.
public struct Report: Sendable, Hashable, Codable {
    public let time: Date
    public let isRaining: Bool

    public init(time: Date, isRaining: Bool) {
        (self.time, self.isRaining) = (time, isRaining)
    }

    /// Most weather stations report hourly, and a report can take 20 minutes to come out.
    public func isCurrent(at now: Date) -> Bool { abs(now.timeIntervalSince(time)) < 4_800 }
}

/// By Station, because a Station is public and your address isn't: only Stations are asked about.
public typealias Forecasts = [Station.ID: Forecast]

/// Whether to carry an umbrella: it's raining, or it will later in the day, at either end of the Trip.
public struct Umbrella: Sendable, Hashable {
    public enum Answer: Sendable, Hashable {
        /// Forecast for this hour. `until` is nil when it lasts the rest of the day.
        case rainNow(until: Date?)
        case rainLater(from: Date, until: Date?)
        case dry
    }

    /// Measured at either end within the last hour or so. False when it's dry or there's no report.
    public let isRaining: Bool
    /// What's forecast.
    public let answer: Answer
    /// As the rain starts, or now if it has.
    public let temperature: Int?
    /// The older of the forecasts behind it.
    public let asOf: Date

    public var isNeeded: Bool { isRaining || answer != .dry }

    /// For the rest of the day from `start`. Nil when the forecasts don't reach that far, or one is
    /// missing and the other is dry.
    public init?(_ trip: Trip, forecasts: Forecasts, from start: Date) {
        let calendar = Schedule.calendar
        let midnight = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: start))!
        let ends = Set([trip.origin, trip.destination])
        let days = ends.compactMap { forecasts[$0] }.compactMap { forecast -> (asOf: Date, hours: [Forecast.Hour])? in
            let hours = forecast.hours.filter { $0.end > start && $0.start < midnight }
            guard let first = hours.first, first.start <= start, hours[hours.count - 1].end >= midnight else { return nil }
            return (forecast.asOf, hours)
        }
        guard let asOf = days.map(\.asOf).min() else { return nil }
        self.asOf = asOf
        isRaining = ends.contains { end in forecasts[end]?.report.map { $0.isRaining && $0.isCurrent(at: start) } ?? false }

        let wet = days.flatMap(\.hours).filter(\.isWet).sorted { $0.start < $1.start }
        guard let first = wet.first else {
            guard isRaining || days.count == ends.count else { return nil }
            (answer, temperature) = (.dry, nil)
            return
        }
        // One spell, wherever it falls: rain that stops at home as it starts at work hasn't stopped for you.
        let end = wet.reduce(first.end) { $1.start <= $0 ? max($0, $1.end) : $0 }
        let until = end < midnight ? end : nil
        answer = first.start <= start ? .rainNow(until: until) : .rainLater(from: first.start, until: until)
        temperature = first.temperature
    }
}
