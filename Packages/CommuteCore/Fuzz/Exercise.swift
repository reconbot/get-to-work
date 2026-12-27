import Foundation

/// Asks for everything the screens, the widget and the alerts do. None of it may crash, whatever it was made from.
enum Exercise {
    static func all(_ state: CommuteState, _ forecasts: Forecasts = [:], textSize: Double = 13) {
        var state = state
        let now = state.now, schedule = state.schedule, realtime = state.realtime, places = state.places
        _ = (state.earlier, state.upcoming, state.due, state.recentSwitch, state.liveFeeds, state.hasOtherStarts, state.position(at: now), state.suggestedStart,
             state.plannableTimes, state.isPlanningTomorrow, state.destination, state.origin)
        _ = (schedule.end, schedule.covers(now), schedule.daysOld(at: now))
        if let search = state.search { state.found(search.options(in: schedule), for: search, at: now) }
        for outlook in (state.earlier + state.upcoming.prefix(4)) { show(outlook, places, at: now) }
        _ = state.upcoming.byDay
        for ride in [state.ride, state.nearby, state.upcoming.first.map { Ride(following: $0.option, realtime: realtime) }].compactMap(\.self) {
            show(ride, realtime, places, in: schedule, at: now, textSize: textSize)
        }
        let freshness = Freshness(asOf: realtime?.asOf, now: now)
        _ = (freshness.label, FeedCheck(at: now, newest: realtime?.asOf).stalled(at: now))
        if let trip = state.trip { _ = Umbrella(trip, forecasts: forecasts, from: now).map { [$0.asOf.time, $0.asOf.day(from: now)] } }

        let expected = state.expectedTrips(from: now, at: state.position(at: now).map { Fix(coordinate: $0, accuracy: 10, speed: 0, course: nil, time: now) }, followsMoves: false)
        widget(schedule, realtime, places, expected, at: now)
        for journey in state.routineJourneys {
            _ = (journey.id, journey.isCovered(by: state.choice))
            for outlook in [Outlook(journey.option, realtime: realtime)] { show(outlook, places, at: now) }
        }
        for started in [nil, state.routineJourneys.first] {
            for live in state.liveJourneys(started: started, position: state.position(at: now), at: now) {
                _ = (live.id, live.card.isNews(after: live.card), live.card.changesAt)
                keep(live.card)
            }
        }
        keep(Expectations(state.routineJourneys, expected, at: now))
        keep(places.kept); keep(state.ride); keep(state.choice); keep(state.picks?.shared(places))
    }

    static func widget(_ schedule: Schedule, _ realtime: Realtime?, _ places: Places, _ expected: [ExpectedTrip], at now: Date) {
        let timeline = NextTrainsTimeline(from: now, schedule: schedule, realtime: realtime, places: places, expectedTrips: expected,
                                          destinations: expected, choosingUntil: now.addingTimeInterval(120))
        precondition(!timeline.moments.isEmpty)
        for moment in timeline.moments.prefix(3) {
            if let countdown = moment.trains.countdown(at: moment.date) { _ = (countdown.date.time, countdown.minutes) }
        }
        _ = expected.trips(from: now)
    }

    static func show(_ outlook: Outlook, _ places: Places, at now: Date) {
        _ = (outlook.id, outlook.minutesLate, outlook.mayMissChange, outlook.hasLeft(at: now), outlook.option.mainLeg, outlook.option.duration)
        for leg in outlook.legs.indices { _ = (outlook.trainWords(leg: leg, namesEnd: true), outlook.trackWords(leg: leg), outlook.option.legs[leg].name) }
        let plan = Plan(outlook, places: places)
        _ = (plan.arrival.time, plan.leaveBy?.clock, plan.lastCall?.clock, plan.start?.leaving, plan.finish?.place.walk.line)
        _ = Countdown(to: outlook, places: places, at: now)
        _ = NextTrains([outlook], places: places, at: now)
        _ = (outlook.departure.day(from: now), outlook.departure.countdown(from: now))
    }

    static func show(_ ride: Ride, _ realtime: Realtime?, _ places: Places, in schedule: Schedule, at now: Date, textSize: Double = 13) {
        let plan = Plan(ride, realtime: realtime, places: places)
        show(Outlook(ride.option, realtime: realtime), places, at: now)
        var alerts = AlertPlan()
        // Before, during and after it, and at whatever time it is.
        for time in [now, ride.option.departure.addingTimeInterval(-1_200), ride.option.departure.addingTimeInterval(300), ride.arrival.addingTimeInterval(-30), ride.arrival.addingTimeInterval(60)] {
            for presence in [nil, Boarding.Presence.aboard, .elsewhere] {
                _ = NextStepWords(ride, realtime: realtime, places: places, presence: presence, at: time)
            }
            let position = ride.trainPosition(at: time, realtime: realtime, schedule: schedule)
            let stretch = ride.stretch(at: time, plan: plan, position: position?.coordinate)
            for stretch in [stretch, .whole] {
                let marks = ride.mapMarks(of: stretch, plan: plan, at: time, schedule: schedule, textSize: textSize)
                let fit = MapFit(marks, in: MapBox(left: 8, top: -18, right: 382, bottom: 500), clearOf: [MapBox(left: 0, top: -60, right: 68, bottom: -2), MapBox(left: 0, top: 474, right: 104, bottom: 506)], leastMetres: 600)
                precondition(fit.scale.isFinite && fit.left.isFinite && fit.top.isFinite, "MapKit stops the app for a map that's nowhere")
            }
            _ = (ride.stops(at: time), ride.stepsAhead(at: time), ride.stationMarks(at: time, metresPerPoint: 30, textSize: textSize), ride.fraction(at: time), ride.delay(at: time))
            _ = (ride.option.legs.indices.map(ride.walkMinutes), ride.needsFollowing(at: time), ride.feedInterval(at: time), ride.mayMissChange)
            for alert in alerts.update(ride, realtime: realtime, places: places, position: position?.coordinate, lastCall: 2, at: time).add { _ = (alert.id, ride.option.legs[alert.leg]) }
            if let timeline = FollowedTimeline(from: time, following: Following(ride: ride, presence: .aboard), realtime: realtime, places: places) { precondition(!timeline.dates.isEmpty) }
        }
        var moved = ride
        if let station = ride.option.legs.last?.calls.first?.station { moved.observe(station.coordinate, at: now) }
        keep(alerts); keep(moved)
    }

    /// Saving it, and reading it back at the next launch. A value that saves but doesn't read is lost, not a crash.
    static func keep(_ value: some Codable) {
        func read<Value: Codable>(_ value: Value) { _ = (try? JSONEncoder().encode(value)).flatMap { try? SavedJSON.read(Value.self, from: $0) } }
        read(value)
    }
}
