import CommuteCore
import Foundation
import WidgetKit

/// `CommuteState` for the apps: feeds it what happens, shows what it says, and does the rest, which is
/// fetching, saving, alerts, and telling the widget and the other device.
@MainActor @Observable
final class Commute {
    /// Not observed, because a fix changes it every second. What a view reads is copied out of it, in `show`.
    @ObservationIgnored private var state: CommuteState

    private(set) var schedule: Schedule
    private(set) var realtime: Realtime?
    private(set) var ends: TripEnds
    var trip: Trip? { ends.trip }
    private(set) var now: Date
    private(set) var ride: Ride?
    private var presence: Boarding.Presence?
    private(set) var nearby: Ride?
    private(set) var earlier: [Outlook] = []
    private(set) var upcoming: [Outlook] = []
    private(set) var selected: Option?
    private(set) var plannedStart: Date?
    private(set) var isPlanningTomorrow = false
    private(set) var suggestedStart = Date.distantFuture
    private(set) var plannableTimes = Date.distantPast...Date.distantFuture
    private var shownPlaces = Places()
    /// Home and work. Set on the iPhone, which sends them to the Watch.
    var places: Places {
        get { shownPlaces }
        set { change { $0.change(newValue, at: .now) } }
    }

    /// The last fetched for each Station, however old.
    private(set) var forecasts: Forecasts = [:]
    /// Why the last fetch of the Realtime Feed failed, or nil when it worked.
    private(set) var feedProblem: String?
    /// The last request for the Realtime Feed, or nil when that failed for want of a connection.
    private var feedCheck: FeedCheck?
    /// Set while the phone is online but the Realtime Feed has nothing recent.
    var stalledFeed: StalledFeed? { feedCheck?.stalled(at: now) }
    /// The same as `feedProblem`, for the forecast.
    private(set) var forecastProblem: String?

    private let isDemo: Bool
    private let store = FeedStore()
    private static let rideKey = "ride", choiceKey = "choice"
    private let link = WatchLink()
    #if os(iOS)
    /// When the widget was last told which end you're at.
    private var sightedAt = Date.distantPast
    /// You've turned this app's notifications off.
    private(set) var alertsAreOff = false
    private let alerts = AlertCenter()
    #endif
    private var isCheckingSchedule = false

    init(demo: Demo? = Demo.requested) {
        Debug.launched()
        isDemo = demo != nil
        var schedule = FeedStore.savedSchedule()
        if let demo {
            let (now, ends, ride, realtime) = demo.state(in: schedule)
            let isStale = UserDefaults.standard.bool(forKey: "stale")
            schedule.asOf = now.addingTimeInterval(isStale ? -9 * 86_400 : -3_600)
            if isStale { feedCheck = FeedCheck(at: now, newest: realtime?.asOf) }
            forecasts = demo.forecasts(from: now)
            let presence: Boarding.Presence? = demo == .riding ? (UserDefaults.standard.bool(forKey: "elsewhere") ? .elsewhere : .aboard) : nil
            state = CommuteState(schedule: schedule, realtime: realtime, places: demo == .start ? Places() : Demo.places(in: schedule), ends: ends,
                                 ride: demo == .nearby ? nil : ride, presence: presence, nearby: demo == .nearby ? ride : nil, at: now)
            if demo == .ahead { state.plan(from: state.suggestedStart, at: now) }
        } else {
            forecasts = ForecastStore.saved()
            state = CommuteState(schedule: schedule, realtime: store.savedRealtime(), places: AppGroup.places ?? Places(),
                                 ride: Self.saved(Ride.self, Self.rideKey), choice: Self.saved(Choice.self, Self.choiceKey), at: .now)
        }
        (self.schedule, ends, now) = (state.schedule, state.ends, state.now)
        show(state)
        guard !isDemo else { return }
        link.choiceArrived = { [weak self] in self?.received($0) }
        if let choice = state.choice { link.send(choice) }
        updateAlerts()
        shareWithWidget()
        #if os(iOS)
        // They may still be only in the app's own storage, from before there was a widget.
        if places != Places() { AppGroup.places = places }
        link.send(places)
        link.send(schedule, etag: FeedStore.scheduleETag)
        #else
        link.receive { [weak self] in self?.received($0) } schedule: { [weak self] in self?.reloadSchedule() }
        // The last run may have crashed before it could send its own.
        sendDebugReport()
        #endif
    }

    private static func saved<Value: Decodable>(_ type: Value.Type, _ key: String) -> Value? {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(type, from: $0) }
    }

    /// The one way anything in `state` changes: shows the difference, and acts on it.
    private func change(_ event: (inout CommuteState) -> Void) {
        let old = state
        event(&state)
        show(state)
        guard !isDemo else { return }
        let hasNewRide = state.ride != old.ride, hasNewPlaces = state.places != old.places, hasNewChoice = state.choice != old.choice
        if hasNewChoice { UserDefaults.standard.set(try? JSONEncoder().encode(state.choice), forKey: Self.choiceKey) }
        if hasNewRide { save() }
        if hasNewPlaces {
            AppGroup.places = places
            #if os(iOS)
            link.send(places)
            #endif
        }
        if hasNewRide || hasNewPlaces || hasNewChoice { updateAlerts() }
        if hasNewRide || state.presence != old.presence { shareWithWidget() }
    }

    /// Sets only what differs, so a view redraws only for what it reads. `schedule` can't be compared, and
    /// is set where it's replaced.
    private func show(_ state: CommuteState) {
        func set<Value: Equatable>(_ shown: ReferenceWritableKeyPath<Commute, Value>, _ value: Value) {
            if self[keyPath: shown] != value { self[keyPath: shown] = value }
        }
        set(\.realtime, state.realtime)
        set(\.ends, state.ends)
        set(\.now, state.now)
        set(\.ride, state.ride)
        set(\.presence, state.presence)
        set(\.nearby, state.nearby)
        set(\.earlier, state.earlier)
        set(\.upcoming, state.upcoming)
        set(\.selected, state.selected)
        set(\.plannedStart, state.plannedStart)
        set(\.isPlanningTomorrow, state.isPlanningTomorrow)
        set(\.suggestedStart, state.suggestedStart)
        set(\.plannableTimes, state.plannableTimes)
        set(\.shownPlaces, state.places)
    }

    private func replaceSchedule(with latest: Schedule) {
        schedule = latest
        change { $0.received(latest, at: .now) }
    }

    /// Runs while the app is on screen.
    func keepTime() async {
        guard !isDemo else { return }
        while !Task.isCancelled {
            change { $0.tick(to: .now) }
            try? await Task.sleep(for: .seconds(60 - now.timeIntervalSince1970.truncatingRemainder(dividingBy: 60)))
        }
    }

    /// Runs while the app is on screen, or following a Ride behind the Lock Screen. The Feed changes
    /// about twice a minute.
    func keepLive(isOnScreen: Bool = true) async {
        guard !isDemo else { return }
        /// This is a second request, made because the first failed though the phone is online.
        var isRetry = false
        while !Task.isCancelled {
            do {
                let latest = try await store.realtime()
                fetched(problem: nil)
                change { $0.received(latest, at: .now) }
                // A Track is news even when the Ride stays the same.
                if ride != nil, realtime?.asOf == latest.asOf { updateAlerts() }
                checked(FeedCheck(at: .now, newest: max(latest.asOf, realtime?.asOf ?? .distantPast)))
            } catch {
                // A failure is a dead spot as often as not: the last copy stands, with its age.
                if !Task.isCancelled { fetched(problem: Debug.describe(error)) }
                let check = FeedCheck(at: .now, newest: realtime?.asOf), isAnswer = FeedStore.isAnswer(error)
                var isOnline = isAnswer
                if !isAnswer, check.stalled(at: .now) != nil { isOnline = await FeedStore.isOnline(despite: error) }
                if isOnline, !isAnswer, !isRetry {
                    // The signal may have only just come back, as when leaving a tunnel, so ask again before blaming the server.
                    isRetry = true
                    continue
                }
                if !Task.isCancelled { checked(isOnline ? check : nil) }
            }
            isRetry = false
            try? await Task.sleep(for: .seconds(isOnScreen ? 30 : ride?.feedInterval(at: .now) ?? 30))
        }
    }

    /// Runs while the app is on screen, for the Trip shown.
    func keepForecast() async {
        guard !isDemo else { return }
        while !Task.isCancelled {
            await refreshForecast()
            try? await Task.sleep(for: .seconds(600))
        }
    }

    func refreshForecast() async {
        guard !isDemo else { return }
        let (latest, problem) = await ForecastStore.refresh([ends.origin, ends.destination].compactMap { $0.flatMap(schedule.station) })
        guard !Task.isCancelled else { return }
        forecasts = latest
        let words = problem.map(Debug.describe)
        guard words != forecastProblem else { return }
        forecastProblem = words
        Debug.note("forecast", words.map { "failed: \($0)" } ?? "works again")
    }

    /// For the rest of today, or of the day you're planning.
    var umbrella: Umbrella? { trip.flatMap { Umbrella($0, forecasts: forecasts, from: plannedStart ?? now) } }

    /// Notes only a change, not every fetch.
    private func fetched(problem: String?) {
        guard problem != feedProblem else { return }
        feedProblem = problem
        Debug.note("feed", problem.map { "realtime failed: \($0)" } ?? "realtime works again")
    }

    private func checked(_ check: FeedCheck?) {
        let wasStalled = stalledFeed != nil
        feedCheck = check
        guard wasStalled != (stalledFeed != nil) else { return }
        Debug.note("feed", stalledFeed.map { "realtime stalled, \($0.minutesOld.map { "\($0) min old" } ?? "no recent data")" } ?? "realtime no longer stalled")
    }

    #if os(watchOS)
    /// Takes one the iPhone sent, or goes back to the build's own when that runs out.
    private func reloadSchedule() { replaceSchedule(with: FeedStore.savedSchedule()) }

    func sendDebugReport() {
        guard !isDemo else { return }
        link.send(report: Debug.report(self, title: "Get to Work on Watch"))
    }
    #endif

    func journey(_ outlook: Outlook) -> Journey { Journey(outlook, places: places) }
    func journey(_ ride: Ride) -> Journey { Journey(ride, realtime: realtime, places: places) }

    #if os(iOS)
    /// Swaps each guessed Walk for Apple Maps' own. It's kept, so this needs a connection only once.
    func measureWalks() async {
        guard !isDemo else { return }
        for kind in Places.Kind.allCases {
            guard let place = places[kind], !place.walk.isMeasured, let station = schedule.station(place.station) else { continue }
            do {
                let walk = try await AppleMaps.walk(from: place.coordinate, to: station.coordinate)
                Debug.note("maps", "\(kind.rawValue) is a \(walk.minutes) min walk")
                // The Place may have changed while that ran.
                if places[kind] == place { places[kind]?.walk = walk }
            } catch {
                if !Task.isCancelled { Debug.note("maps", "can't measure the \(kind.rawValue) walk", error) }
            }
        }
    }

    func keepScheduleCurrent() async {
        guard !isDemo, !isCheckingSchedule else { return }
        isCheckingSchedule = true
        defer { isCheckingSchedule = false }
        do {
            guard let latest = try await store.newSchedule(replacing: schedule) else { return }
            Debug.note("feed", "schedule checked, to \(latest.days.upperBound)")
            replaceSchedule(with: latest)
            link.send(schedule, etag: FeedStore.scheduleETag)
        } catch {
            if !Task.isCancelled { Debug.note("feed", "schedule failed", error) }
        }
    }
    #endif

    /// The app came back to the screen: you may have reached the other end since.
    func returned() {
        #if os(watchOS)
        if !isDemo, !schedule.covers(.now.addingTimeInterval(86_400)) { reloadSchedule() }
        #endif
        change { $0.returned(at: .now) }
    }

    /// Follows nothing: that's `board`.
    func select(_ option: Option) {
        change { $0.select(option, at: .now) }
    }

    /// `isFirst` marks the first fix since the app came to the screen, which picks the Trip's direction.
    func located(at fix: Fix, isFirst: Bool) {
        guard !isDemo else { return }
        #if os(iOS)
        // Not on a Ride, where the way you're going is still the one to show past half way.
        if ride == nil { sight(fix, isFirst: isFirst) }
        #endif
        let old = state
        change { $0.located(at: fix, isFirst: isFirst, at: .now) }
        if presence != old.presence { Debug.note("location", "train you follow: \(presence?.rawValue ?? "can't tell")") }
        if let nearby, nearby.option != old.nearby?.option {
            Debug.note("location", "nearby train \(nearby.option.legs.map(\.train).joined(separator: ", "))")
        }
    }

    #if os(iOS)
    /// Tells the widget which end of the Usual Trip you're at.
    private func sight(_ fix: Fix, isFirst: Bool) {
        guard isFirst || fix.time.timeIntervalSince(sightedAt) >= 60, let sighting = places.sighting(near: fix.coordinate, at: fix.time, in: schedule) else { return }
        sightedAt = fix.time
        let hasTurned = AppGroup.sighting?.end != sighting.end
        AppGroup.sighting = sighting
        // iOS doesn't count these against the widget's daily runs while the app is on screen.
        if isFirst || hasTurned { WidgetCenter.shared.reloadAllTimelines() }
    }
    #endif

    /// Nil when nothing says either way.
    func presence(on ride: Ride) -> Boarding.Presence? {
        if ride.option == self.ride?.option { return presence }
        return ride.option == nearby?.option ? .aboard : nil
    }

    /// Lists the Trains from `start` on, or from now.
    func plan(from start: Date?) {
        change { $0.plan(from: start, at: .now) }
    }

    /// Tomorrow morning's Trains, to work even if tonight's list is the way home.
    func planTomorrow() {
        change { $0.planTomorrow(at: .now) }
    }

    /// Too far off for the Realtime Feed to say much about.
    func isAhead(_ option: Option) -> Bool { option.departure.timeIntervalSince(now) > 10_800 }

    func swap() { choose(ends.reversed) }

    func choose(_ ends: TripEnds) {
        change { $0.choose(ends, at: .now) }
    }

    func board(_ option: Option) {
        change { $0.board(option, at: .now) }
        sendChoice()
        #if os(iOS)
        Task { await keepScheduleCurrent() }
        #endif
    }

    /// The Ride that following an Option would start. Following nothing: that's `board`.
    func preview(_ option: Option) -> Ride { Ride(following: option, nearby: nearby, realtime: realtime) }

    func endRide() {
        change { $0.endRide(at: .now) }
        sendChoice()
    }

    private func sendChoice() {
        guard !isDemo, let choice = state.choice else { return }
        link.send(choice)
    }

    private func received(_ choice: Choice) {
        guard choice.replaces(state.choice) else { return }
        Debug.note("link", choice.ride == nil ? "\(WatchLink.otherDevice) ended the ride" : "\(WatchLink.otherDevice) chose a ride")
        change { $0.received(choice, at: .now) }
    }

    #if os(watchOS)
    private func received(_ latest: Places) { change { $0.received(latest, at: .now) } }
    #endif

    func station(_ id: Station.ID) -> String { schedule.station(id)?.name ?? "Unknown station" }

    /// Tells the widget only what it would show differently, because a new delay can come every second.
    private func shareWithWidget() {
        #if os(iOS)
        guard !isDemo else { return }
        let old = AppGroup.following, minutes = { (ride: Ride) in ride.arrival.time }
        guard old?.ride.option != ride?.option || old?.presence != presence || old.map({ minutes($0.ride) }) != ride.map(minutes) else { return }
        AppGroup.following = ride.map { Following(ride: $0, presence: presence) }
        WidgetCenter.shared.reloadAllTimelines()
        #endif
    }

    private func updateAlerts() {
        #if os(iOS)
        guard !isDemo else { return }
        alerts.update(ride, realtime: realtime, places: places, position: state.position(at: .now))
        #endif
    }

    #if os(iOS)
    /// Runs when the app comes to the screen and when you choose a Train, which is when it asks.
    func prepareAlerts() async {
        guard !isDemo else { return }
        alertsAreOff = !(await alerts.prepare())
    }
    #endif

    private func save() {
        guard !isDemo else { return }
        UserDefaults.standard.set(ride.flatMap { try? JSONEncoder().encode($0) }, forKey: Self.rideKey)
    }
}

/// `-demo <name>`: a fixed moment of the evening, for CI's screenshots.
enum Demo: String {
    case board, riding, nearby, change, ahead, start, widget

    static var requested: Demo? { UserDefaults.standard.string(forKey: "demo").flatMap(Demo.init) }

    private static let toWork = Trip(from: "27", to: Station.grandCentral)

    /// Public places in Tarrytown and Midtown, nobody's home or work.
    static func places(in schedule: Schedule) -> Places {
        func place(_ address: String, _ latitude: Double, _ longitude: Double, _ station: Station.ID, minutes: Double) -> Place {
            let station = schedule.station(station)!, here = Coordinate(latitude: latitude, longitude: longitude)
            var place = Place(address: address, coordinate: here, station: station)
            let corner = Coordinate(latitude: latitude, longitude: station.coordinate.longitude)
            place.walk = Walk(duration: minutes * 60, path: [here, corner, station.coordinate])
            return place
        }
        return Places(home: place("Warner Library", 41.0807, -73.8588, toWork.origin, minutes: 8),
                      work: place("Bryant Park", 40.7536, -73.9832, toWork.destination, minutes: 9))
    }

    /// Rain from 4 to 7 PM every day, except on a dry one for `change` and none known at a first launch.
    func forecasts(from now: Date) -> Forecasts {
        guard self != .start else { return [:] }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = Schedule.timeZone
        let midnight = calendar.startOfDay(for: now)
        let hours = (0..<72).map { hour in
            let start = midnight.addingTimeInterval(Double(hour) * 3_600)
            let isWet = self != .change && (16..<19).contains(hour % 24)
            return Forecast.Hour(start: start, end: start.addingTimeInterval(3_600), rainChance: isWet ? 0.8 : 0.1, temperature: 52)
        }
        // Saved this morning, for the shot with old data.
        let age: TimeInterval = UserDefaults.standard.bool(forKey: "stale") ? 32_400 : 600
        let forecast = Forecast(asOf: now.addingTimeInterval(-age), hours: hours,
                                report: self == .nearby || self == .riding ? Report(time: now.addingTimeInterval(-900), isRaining: true) : nil)
        return [Self.toWork.origin: forecast, Self.toWork.destination: forecast, "116": forecast]
    }

    @MainActor func state(in schedule: Schedule) -> (Date, TripEnds, Ride?, Realtime?) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = Schedule.timeZone
        // A Wednesday, so the evening is a weekday's whenever this runs.
        let evening = calendar.nextDate(after: .now, matching: DateComponents(hour: 17, minute: 5, weekday: 4), matchingPolicy: .nextTime)!
        let home = Self.toWork.reversed
        switch self {
        case .board:
            // The next Train late from a posted track, and the one after it canceled.
            let next = schedule.options(for: home, leaving: evening...evening.addingTimeInterval(7_200)).prefix(3).map(\.legs[0])
            var calls: [Realtime.Key: Realtime.Call] = [:]
            for (leg, call) in zip(next, [Realtime.Call(arrivalDelay: 240, departureDelay: 240, track: "106"), .init(isCanceled: true), .init()]) {
                calls[Realtime.Key(train: leg.train, station: leg.origin.id, scheduled: leg.departure)] = call
            }
            // Early enough to still catch the first by going now, unless `-later` is a few minutes.
            let later = UserDefaults.standard.double(forKey: "later") * 60
            let now = next.first?.departure.addingTimeInterval(later - 360) ?? evening
            let age: TimeInterval = UserDefaults.standard.bool(forKey: "stale") ? 720 : 20
            return (now, TripEnds(home), nil, Realtime(asOf: now.addingTimeInterval(-age), calls: calls))
        // Commute plans the next morning from here.
        case .ahead: return (evening, TripEnds(Self.toWork), nil, nil)
        case .change: return (evening, TripEnds(from: Self.toWork.origin, to: "116"), nil, nil)
        // A first launch, before it knows where you are.
        case .start: return (evening, Places().usualEnds, nil, nil)
        // WidgetGallery picks its own moments.
        case .widget: return (evening, TripEnds(home), nil, nil)
        // Commute takes the Ride as only nearby.
        case .riding, .nearby:
            guard let option = schedule.options(for: home, leaving: evening...evening.addingTimeInterval(7_200))
                .first(where: { $0.legs[0].calls.count > 3 }) else { return (evening, TripEnds(home), nil, nil) }
            var ride = Ride(option)
            // Four minutes late out of the first stop.
            let stop = option.legs[0].calls[1]
            let now = stop.departure.addingTimeInterval(240)
            // From where you are, so there's nothing to go by when that's somewhere else.
            if !UserDefaults.standard.bool(forKey: "elsewhere") { ride.observe(stop.station.coordinate, at: now) }
            return (now, TripEnds(home), ride, nil)
        }
    }
}
