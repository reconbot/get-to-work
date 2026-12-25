import CommuteCore
import SwiftUI

extension Date {
    /// "5:48 PM", in the railroad's time zone wherever the phone is.
    var clock: String {
        var style = Date.FormatStyle(date: .omitted, time: .shortened)
        style.timeZone = Schedule.timeZone
        return formatted(style)
    }

    /// "Tomorrow, Dec 24", or "Friday, Dec 25" further off.
    func day(from now: Date) -> String {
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
    func minutes(from now: Date) -> Int {
        Int((timeIntervalSince1970 / 60).rounded(.down) - (now.timeIntervalSince1970 / 60).rounded(.down))
    }

    func countdown(from now: Date) -> String {
        switch minutes(from: now) {
        case ..<0: "Departed"
        case 0: "now"
        case let minutes where minutes < 60: "in \(minutes) min"
        case let minutes where minutes < 1_440: "in \(minutes / 60) hr \(minutes % 60) min"
        case let minutes: "in \(minutes / 1_440) d \(minutes % 1_440 / 60) hr"
        }
    }
}

extension Commute {
    /// "Home at 5:58 PM", counting the Walk at the end. A Station's name when it isn't home or work.
    func arrivalLine(_ ride: Ride) -> String {
        let journey = journey(ride)
        if let finish = journey.finish { return "\(finish.kind.name) at \(journey.arrival.clock)" }
        let destination = ride.option.legs[ride.option.legs.count - 1].destination
        return "\(destination.name) at \(journey.arrival.clock)"
    }

    var originLine: String { "From \(ends.origin.map { station($0) } ?? "…")" }
    var destinationLine: String { "To \(ends.destination.map { station($0) } ?? "…")" }

    /// What to ask while an end of the Trip is missing.
    var missingEnd: (title: String, hint: String)? {
        #if os(iOS)
        let pick = "pick one"
        #else
        let pick = "pick one in the iPhone app"
        #endif
        if ends.origin == nil {
            return ("Where are you leaving from?", "With location on, the app uses the station nearest you. You can also \(pick).")
        }
        if ends.destination == nil { return ("Which station is home?", "The app doesn't know yet, so \(pick).") }
        return nil
    }

    func nextStep(_ ride: Ride) -> NextStepWords {
        NextStepWords(ride, journey: journey(ride), realtime: realtime, presence: presence(on: ride), at: now)
    }

    /// What to do now.
    func progressLine(_ ride: Ride) -> String {
        let journey = journey(ride)
        switch journey.stage(at: now) {
        case .beforeLeaving:
            if let start = journey.start, let leaveBy = journey.leaveBy {
                return "Leave \(start.kind.rawValue) by \(leaveBy.clock), \(leaveBy.countdown(from: now))"
            }
        case .walkingToTrain:
            return "Walk to \(ride.option.legs[0].origin.name). \(waitingLine(Outlook(ride.option, realtime: realtime)))"
        case .walkingFromTrain:
            if presence(on: ride) != .elsewhere, let finish = journey.finish { return "\(finish.place.walk.line) to \(finish.kind.rawValue)" }
        case .onTrain, .arrived: break
        }
        return trainLine(ride)
    }

    private func trainLine(_ ride: Ride) -> String {
        switch ride.progress(at: now) {
        case .waiting: waitingLine(Outlook(ride.option, realtime: realtime))
        case .riding(_, let next, _) where presence(on: ride) == .elsewhere: "You're not on this train. Its next stop is \(next.name)"
        case .riding(_, let next, let stopsLeft):
            stopsLeft == 1 ? "Get off at the next stop, \(next.name)" : "\(stopsLeft) stops left, next is \(next.name)"
        case .changing(let station, let leg):
            "Change at \(station.name) to the \(ride.option.legs[leg].departure.clock) to \(ride.option.legs[leg].headsign)"
        case .arrived: "Arrived"
        }
    }

    private func waitingLine(_ outlook: Outlook) -> String {
        let leaves = "Leaves \(outlook.option.legs[0].origin.name) \(outlook.departure.countdown(from: now))"
        guard case .posted(let track) = outlook.legs[0].track else { return leaves }
        return "\(leaves), track \(track)"
    }

    /// How far to trust the arrival, and what it's based on.
    func delayLine(_ ride: Ride) -> String {
        if Outlook(ride.option, realtime: realtime).isCanceled { return "This train is canceled" }
        if ride.mayMissChange { return "Running late: you may miss your change" }
        guard let delay = ride.delay(at: now) else { return "Scheduled time" }
        let minutes = Int((delay.seconds / 60).rounded())
        let when = "\(delay.source == .position ? "by GPS at" : "as of") \(delay.measuredAt.clock)"
        return switch minutes {
        case ..<(-1): "About \(-minutes) min early, \(when)"
        case 2...: "About \(minutes) min late, \(when)"
        default: "On time, \(when)"
        }
    }

    private var freshness: Freshness { Freshness(asOf: isPlannedOnly ? nil : realtime?.asOf, now: now) }
    /// For a debug report, which says so when it's live too.
    var freshnessLine: String { schedule.covers(now) ? freshness.label : "Timetable out of date" }
    var freshnessNotice: String? { schedule.covers(now) ? freshness.notice : freshnessLine }

    /// The Realtime Feed says nothing about most of a later day, so "Live" would mislead.
    private var isPlannedOnly: Bool { plannedStart != nil && !upcoming.contains(where: \.isLive) }

    /// Set while you're online and the live data is old, which a dead spot doesn't explain.
    var feedWarning: String? {
        guard let stalledFeed, schedule.covers(now), !isPlannedOnly else { return nil }
        guard let minutes = stalledFeed.minutesOld else { return "No recent train data from the server. Delays and track changes may be missing." }
        return "Train data from the server is \(minutes) min old. Delays and tracks may have changed."
    }

    /// Set once the Schedule is old enough to be missing service changes.
    var scheduleWarning: String? {
        guard schedule.covers(now), let days = schedule.daysOld(at: now) else { return nil }
        #if os(iOS)
        return "Timetable is \(days) days old and may miss recent changes. It updates when you're online."
        #else
        return "Timetable is \(days) days old. Open the app on your iPhone to update it."
        #endif
    }

    var scheduleLine: String {
        let end = schedule.days.upperBound
        var parts = DateComponents(year: end / 10_000, month: end / 100 % 100, day: end % 100, hour: 12)
        parts.timeZone = Schedule.timeZone
        var style = Date.FormatStyle().month(.abbreviated).day()
        style.timeZone = Schedule.timeZone
        let day = (Calendar(identifier: .gregorian).date(from: parts) ?? now).formatted(style)
        return schedule.covers(now)
            ? "Train data from the MTA. Timetable runs to \(day). Forecast from the National Weather Service."
            : "This timetable ended \(day). Install a newer build."
    }
}

extension Commute {
    /// "Forecast from 3:10 PM", once it's old enough to matter: it's reissued about hourly.
    var forecastAge: String? {
        guard let asOf = umbrella?.asOf, now.timeIntervalSince(asOf) > 7_200 else { return nil }
        let isToday = asOf.day(from: now) == now.day(from: now)
        return "Forecast from \(isToday ? asOf.clock : asOf.day(from: now))"
    }

    /// Why there's no answer about rain, or nil while the first forecast is still on its way.
    var forecastGap: String? {
        guard let trip, umbrella == nil else { return nil }
        let held = [trip.origin, trip.destination].compactMap { forecasts[$0] }
        guard held.count == 2 else { return forecastProblem == nil ? nil : "No forecast yet. It needs a connection." }
        return held.contains { $0.hours.last.map { $0.end <= now } ?? true }
            ? "The saved forecast has run out. It updates when you're online."
            : "No forecast that far ahead yet"
    }
}

extension Umbrella {
    var title: String { "Take an umbrella" }

    /// "Raining now, until about 7:00, 52°". Only a measurement says "raining": a forecast says "likely".
    var detail: String {
        let when = switch (isRaining, answer) {
        case (true, .rainNow(let until?)): "Raining now, until about \(until.time)"
        case (true, .rainNow(nil)): "Raining now, for the rest of the day"
        case (true, .rainLater(let from, _)): "Raining now, and again from \(from.time)"
        case (true, .dry): "Raining now, dry later"
        case (false, .rainNow(let until?)): "Rain likely until \(until.time)"
        case (false, .rainNow(nil)): "Rain likely for the rest of the day"
        case (false, .rainLater(let from, let until?)): "Rain likely from \(from.time) to \(until.time)"
        case (false, .rainLater(let from, nil)): "Rain likely from \(from.time) on"
        case (false, .dry): "Dry for the rest of the day"
        }
        return [when, temperature.map { "\($0)°" }].compactMap(\.self).joined(separator: ", ")
    }

    /// For a wrist.
    var brief: String {
        if isRaining { return "Raining now" }
        return switch answer {
        case .rainNow(let until?): "Rain likely to \(until.time)"
        case .rainNow(nil): "Rain likely all day"
        case .rainLater(let from, _): "Rain from \(from.time)"
        case .dry: "Dry today"
        }
    }
}

extension JourneyAlert {
    func words(for ride: Ride, realtime: Realtime?) -> (title: String, body: String) {
        let train = ride.option.legs[leg]
        let name = "\(train.departure.clock) to \(train.headsign)"
        switch kind {
        case .leave(_, isCanceled: true):
            return ("Your train is canceled", "The \(name) isn't running. Open the app for the next one.")
        case .leave(let start, isCanceled: false):
            return ("Leave \(start.rawValue) now", "Your train leaves \(train.origin.name) at \(Outlook(ride.option, realtime: realtime).departure.clock).")
        case .track(let track, let isChange):
            return (isChange ? "Track changed to \(track)" : "Track \(track)", "For the \(name).")
        case .nextStop:
            let arrival = ride.expected(train.calls[train.calls.count - 1], leg: leg).arrival.clock
            guard leg + 1 < ride.option.legs.count else { return ("\(train.destination.name) is next", "Get off at \(arrival).") }
            let next = ride.option.legs[leg + 1]
            return ("\(train.destination.name) is next", "Change there at \(arrival) to the \(next.departure.clock) to \(next.headsign).")
        }
    }
}

extension Places.Kind {
    var name: String { self == .home ? "Home" : "Work" }
    var symbol: String { self == .home ? "house.fill" : "briefcase.fill" }
}

/// "Harlem line", or "Harlem line, change at Stamford".
func lineName(_ line: String, change: Station?) -> String {
    "\(line) line" + (change.map { ", change at \($0.name)" } ?? "")
}

extension Walk {
    /// "8 min walk", or "About 9 min walk" when it's only a guess.
    var line: String { "\(isMeasured ? "" : "About ")\(minutes) min walk" }
}

extension Outlook {
    /// "4 min late", or nil when the Realtime Feed has nothing to say about it.
    var status: String? {
        if isCanceled { return "Canceled" }
        guard isLive else { return nil }
        return switch minutesLate {
        case 0: "On time"
        case ..<0: "\(-minutesLate) min early"
        default: "\(minutesLate) min late"
        }
    }

    var statusColor: Color {
        if isCanceled { return .red }
        return minutesLate > 0 ? .orange : .green
    }

    var trackLine: String? {
        if option.legs[0].isBus { return nil }
        return switch legs[0].track {
        case .posted(let track): "Track \(track)"
        case .planned(let track): "Planned track \(track)"
        case nil: nil
        }
    }

    var hasPostedTrack: Bool { if case .posted = legs[0].track { true } else { false } }
}
