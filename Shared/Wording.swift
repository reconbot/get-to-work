import CommuteCore
import Foundation

extension Commute {
    /// "Home at 5:58 PM", counting the Walk at the end. A Station's name when it isn't home or work.
    func arrivalLine(_ ride: Ride) -> String {
        let plan = plan(ride), words = nextStep(ride)
        if words.needsAnotherTrain { return words.title }
        if let finish = plan.finish { return "\(finish.name) at \(plan.arrival.clock)" }
        let destination = ride.option.legs[ride.option.legs.count - 1].destination
        return "\(destination.name) at \(plan.arrival.clock)"
    }

    var originLine: String { "From \(ends.origin.map { station($0) } ?? "…")" }
    var destinationLine: String { "To \(ends.destination.map { station($0) } ?? "…")" }

    /// What to ask while an end of the Trip is missing.
    var missingEnd: (title: String, hint: String)? {
        if ends.origin == nil {
            return ("Where are you leaving from?", "With location on, the app uses the station nearest you. You can also pick one.")
        }
        if ends.destination == nil, places[.home] != nil { return ("Where to?", "You're home, with no reminder coming up. When you're going somewhere, pick one.") }
        if ends.destination == nil { return ("Which station is home?", "The app doesn't know yet, so pick one.") }
        return nil
    }

    func nextStep(_ ride: Ride) -> NextStepWords {
        NextStepWords(ride, realtime: realtime, places: places, presence: presence(on: ride), hasSetOff: hasSetOff(on: ride), at: now)
    }

    private var freshness: Freshness { Freshness(asOf: isPlannedOnly ? nil : realtime?.asOf, now: now) }
    /// For a debug report, which says so when it's live too.
    var freshnessLine: String {
        #if os(iOS)
        return schedule.covers(now) ? freshness.label : "Schedule out of date"
        #else
        return schedule.covers(now) ? freshness.label : "No trains from your iPhone yet"
        #endif
    }
    var freshnessNotice: String? { schedule.covers(now) ? freshness.notice : freshnessLine }

    /// The Realtime Feed says nothing about most of a later day, so "Live" would mislead.
    /// It says nothing at all about the city's buses.
    private var isPlannedOnly: Bool {
        let shown = upcoming + departures.flatMap(\.ways).flatMap(\.outlooks)
        return plannedStart != nil && !shown.contains(where: \.isLive) || !shown.isEmpty && !shown.contains(where: \.option.hasRealtime)
    }

    /// Set while you're online and the live data is old, which a dead spot doesn't explain.
    var feedWarning: String? {
        guard let stalledFeed, schedule.covers(now), !isPlannedOnly else { return nil }
        guard let minutes = stalledFeed.minutesOld else { return "No recent train data from the server. Delays and track changes may be missing." }
        return "Train data from the server is \(minutes) min old. Delays and tracks may have changed."
    }

    /// Set once the Schedule is old enough to be missing service changes.
    var scheduleWarning: String? {
        #if os(watchOS)
        // The few Trains it has say nothing about when the rest end.
        if let missing = isDemo ? missingBuses : pocket?.warning { return missing }
        #else
        if let missing = missingBuses { return missing }
        #endif
        guard schedule.covers(now), let days = schedule.daysOld(at: now) else { return nil }
        #if os(iOS)
        return "Schedule is \(days) days old and may miss recent changes. It updates when you're online."
        #else
        return "Schedule is \(days) days old. Open the app on your iPhone to update it."
        #endif
    }

    /// A bus company's times can end before the railroads', and lists without them would look whole.
    var missingBuses: String? {
        let day = Schedule.day(of: plannedStart ?? now)
        let ended = System.allCases.compactMap { system -> String? in
            guard system.isBus, let last = schedule.lastDay(of: system), last < day, schedule.days.contains(day) else { return nil }
            let near = [trip?.origin, trip?.destination].compactMap { $0.flatMap(schedule.station) }
            guard near.contains(where: { schedule.hasStop(of: system, near: $0.coordinate) }) else { return nil }
            return "\(system.name) times end \(name(ofDay: last)), so those buses aren't listed."
        }
        return ended.first
    }

    private func name(ofDay day: Int) -> String {
        var parts = DateComponents(year: day / 10_000, month: day / 100 % 100, day: day % 100, hour: 12)
        parts.timeZone = Schedule.timeZone
        var style = Date.FormatStyle().month(.abbreviated).day()
        style.timeZone = Schedule.timeZone
        return (Calendar(identifier: .gregorian).date(from: parts) ?? now).formatted(style)
    }

    var scheduleLine: String {
        #if os(watchOS)
        if !isDemo {
            let from = pocket.map { "Times from your iPhone \(Schedule.calendar.isDate($0.madeAt, inSameDayAs: now) ? "at \($0.madeAt.time)" : "on \($0.madeAt.day(from: now))"). " } ?? ""
            return from + "Train and city bus data from the MTA, Bee-Line data from Westchester County. Forecast from the National Weather Service."
        }
        #endif
        let day = name(ofDay: schedule.days.upperBound)
        return schedule.covers(now)
            ? "Train and city bus data from the MTA, Bee-Line data from Westchester County. Schedule runs to \(day). Forecast from the National Weather Service."
            : "This schedule ended \(day). Install a newer build."
    }
}

#if os(watchOS)
extension Commute {
    /// Why the list has no Trains, or runs out of them.
    var pocketNotice: String? {
        guard !isDemo, trip != nil || pocket == nil else { return nil }
        guard let pocket, isAnswered else { return isOutOfReach ? "Your iPhone has the times for this trip. They show up when it's nearby." : "Asking your iPhone for times" }
        guard upcoming.isEmpty, !isSearching else { return nil }
        return isOutOfReach ? "That's all your iPhone sent at \(pocket.madeAt.time). More show up when it's nearby." : "Nothing leaves in the next few hours."
    }
}
#endif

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
    func words(for ride: Ride, realtime: Realtime?, places: Places) -> (title: String, body: String) {
        let train = ride.option.legs[leg]
        let name = train.name(at: train.departure.clock)
        switch kind {
        case .leave(_, isCanceled: true):
            return ("Your train is canceled", "The \(name) isn't running. Open the app for the next one.")
        case .leave(let start, isCanceled: false):
            return (start.map { "Leave \($0) now" } ?? "Leave now", ["Your train leaves \(train.origin.name) at \(Outlook(ride.option, realtime: realtime).departure.clock).",
                Plan(ride, realtime: realtime, places: places).lastCall.map { "Leave by \($0.clock) at the latest." }].compactMap(\.self).joined(separator: " "))
        case .lastCall(let start):
            let plan = Plan(ride, realtime: realtime, places: places)
            return Self.lastCall(from: start, until: plan.lastCall ?? at, departure: plan.departure, station: train.origin.name)
        case .track(let track, let isChange):
            return (isChange ? "Track changed to \(track)" : "Track \(track)", "For the \(name).")
        case .nextStop:
            let arrival = ride.expected(train.calls[train.calls.count - 1], leg: leg).arrival.clock
            guard leg + 1 < ride.option.legs.count else { return ("\(train.destination.name) is next", "Get off at \(arrival).") }
            let next = ride.option.legs[leg + 1]
            let onward = next.name(at: next.departure.clock)
            return ("\(train.destination.name) is next", next.walk == nil
                ? "Change there at \(arrival) to the \(onward)." : "Get off at \(arrival) and walk to \(next.origin.name) for the \(onward).")
        case .switched(let change):
            let leaveBy = leg == 0 ? Plan(ride, realtime: realtime, places: places).leaveBy : nil
            let then = leaveBy.map { $0 > .now ? "Leave by \($0.clock)." : "Go now." } ?? "It leaves \(train.origin.name)."
            return ("Take the \(name)", "\(change.words). \(then)")
        }
    }
}

private extension JourneyAlert {
    static func lastCall(from start: String?, until lastCall: Date, departure: Date, station: String) -> (title: String, body: String) {
        ("Last call to leave\(start.map { " \($0)" } ?? "")", "After \(lastCall.clock) you'd miss the \(departure.clock) from \(station).")
    }
}

extension NextTrains {
    /// How long until the Last call, for a Train you'd catch only by leaving now.
    static func left(_ minutes: Int) -> String { minutes < 1 ? "Last call" : "\(minutes) min left" }
}

extension Notice {
    var words: (title: String, body: String) {
        let option = journey.option, train = option.legs[0]
        if isLastCall, let lastCall = journey.lastCall {
            let start: String? = if case .address(let place) = journey.start { place.shortName } else { nil }
            return JourneyAlert.lastCall(from: start, until: lastCall, departure: train.departure, station: train.origin.name)
        }
        let there = switch journey.destination {
        case .station: "at \(option.legs[option.legs.count - 1].destination.name)"
        case .address(let place): place.shortName == "home" ? "home" : "at \(place.shortName ?? place.name ?? place.address)"
        }
        let leave = if case .address(let place) = journey.start, let name = place.shortName { "Leave \(name)" } else { "Leave" }
        return (minutesBefore == 0 ? "\(leave) now" : "\(leave) in \(minutesBefore) min", "Your train leaves \(train.origin.name) at \(train.departure.clock). You'd be \(there) at \(journey.arrival.clock).")
    }
}

extension Reminder {
    /// "Weekdays by 6:00 PM", "Tue and Thu by 6:00 PM", or "Dec 31 by 1:00 AM".
    var when: String {
        let names = Calendar.current.shortStandaloneWeekdaySymbols
        let day = switch repeats {
        case .once: date.formatted(Date.FormatStyle(timeZone: Schedule.timeZone).month(.abbreviated).day())
        case .daily: "Every day"
        case .weekly where days.count == 7: "Every day"
        case .weekly where days == [2, 3, 4, 5, 6]: "Weekdays"
        case .weekly where days == [1, 7]: "Weekends"
        case .weekly where days.isEmpty: "No days"
        case .weekly: days.sorted().map { names[$0 - 1] }.formatted(.list(type: .and))
        }
        return "\(day) by \(time.clock)"
    }
}

extension Switch {
    /// Why, as a sentence with no full stop.
    var words: String {
        switch reason {
        case .canceled: "The \(departure.clock) is canceled"
        case .missed: "You can't make the \(departure.clock)"
        case .missedChange: "Your train gets in too late for the \(departure.clock)"
        }
    }
}

extension Place {
    var symbol: String {
        switch role {
        case .home: "house.fill"
        case .work: "briefcase.fill"
        case nil: "mappin"
        }
    }
}

extension Spot {
    /// Home or work.
    var role: Place.Role? { if case .address(let place) = self { place.role } else { nil } }

    var symbol: String {
        switch self {
        case .station(let id): System(of: id).isBus ? "bus.fill" : "tram.fill"
        case .address(let place): place.symbol
        }
    }
}

extension Station {
    /// "Metro-North", "Subway: 4, 5, 6" or "Bee-Line: 6 bus, 25 bus", as several of its Stations share a name.
    func detail(lines: [ID: [String]]) -> String {
        guard !system.isRailroad, let lines = lines[id] else { return system.name }
        return "\(system.name): \(lines.joined(separator: ", "))"
    }
}

extension Departures {
    /// "To Grand Central", or "To Southeast, Wassaic and more".
    var title: String { "To \(headsigns.prefix(2).joined(separator: ", "))\(headsigns.count > 2 ? " and more" : "")" }
}

extension Plan.End {
    var symbol: String { isHere ? "location.fill" : place.symbol }
}

extension Commute {
    /// "Home" and "Tarrytown", "Bryant Park" and "Grand Central", or "Beacon" and "Metro-North".
    func words(for spot: Spot) -> (name: String, detail: String) {
        switch spot {
        case .station(let id): places.ownName(of: id).map { ($0, station(id)) } ?? (station(id), System(of: id).name)
        case .address(let place): (place.name ?? place.address, station(place.station))
        }
    }
}

/// "Harlem line", "Babylon Branch", "4 train" or "6 bus", then where you'd change: ", change at Stamford".
func lineName(_ line: String, system: System, change: Station?) -> String {
    let name = switch system {
    case .metroNorth: "\(line) line"
    case .lirr, .beeLine, .cityBus: line
    case .subway: "\(line) train"
    }
    return name + (change.map { ", change at \($0.name)" } ?? "")
}
