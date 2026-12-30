import CommuteCore
import Foundation
import WidgetKit
#if os(iOS)
import UIKit
#endif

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
    /// Why the app changed your Train, while that's still news.
    private(set) var recentSwitch: Switch?
    private var presence: Boarding.Presence?
    private(set) var nearby: Ride?
    private(set) var earlier: [Outlook] = []
    private(set) var upcoming: [Outlook] = []
    private(set) var departures: [StationDepartures] = []
    /// Each Train has to say which Station it leaves from.
    private(set) var hasOtherStarts = false
    private(set) var selected: Option?
    private(set) var plannedStart: Date?
    private(set) var isPlanningTomorrow = false
    private(set) var suggestedStart = Date.distantFuture
    private(set) var plannableTimes = Date.distantPast...Date.distantFuture
    private var shownPlaces = Places()
    /// Where you go. Set on the iPhone, which sends it to the Watch.
    var places: Places {
        get { shownPlaces }
        set { change { $0.change(newValue, at: .now) } }
    }

    /// Where you asked to go and to start from. Nil leaves it to the app.
    private(set) var destinationPick: Spot?
    private(set) var startPick: Spot?
    /// What your Routine has next, while it's near enough to mention.
    private(set) var due: RoutineJourney?
    private(set) var recents = Recents()
    #if os(iOS)
    var routine = Routine() {
        didSet {
            guard routine != oldValue, !isDemo else { return }
            UserDefaults.standard.set(try? JSONEncoder().encode(routine), forKey: Self.routineKey)
            checkReminders()
            planRoutine()
        }
    }
    /// The coming week's, soonest first.
    private(set) var routineJourneys: [RoutineJourney] = []
    private var routineSearch: Task<Void, Never>?
    private var plannedAt = Date.distantPast
    /// Where you last were, for when to leave. Never saved.
    private(set) var whereabouts: Fix?
    /// How Reminders notify you.
    var notifying = ReminderSettings() {
        didSet {
            guard notifying != oldValue, !isDemo else { return }
            UserDefaults.standard.set(try? JSONEncoder().encode(notifying), forKey: Self.notifyingKey)
            remindOfRoutine()
            updateAlerts()
        }
    }
    /// Whether the app may use your location while it's closed or off screen. What you allow in Settings limits it too.
    var usesBackgroundLocation = UserDefaults.standard.object(forKey: Commute.backgroundKey) as? Bool ?? true {
        didSet {
            guard usesBackgroundLocation != oldValue, !isDemo else { return }
            UserDefaults.standard.set(usesBackgroundLocation, forKey: Self.backgroundKey)
            checkReminders()
        }
    }
    /// What keeps every Reminder from coming, or nil when nothing does.
    private(set) var reminderProblem: MoveWatcher.Problem?
    private let mover = MoveWatcher()
    /// Until the first word of where you are, the reminders iOS has from the last run stand.
    private var hasLooked = false
    private var extraTime = UIBackgroundTaskIdentifier.invalid
    #endif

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

    /// Fixed at a moment: what you tap still shows, but nothing is fetched, saved or sent, and `live` does nothing.
    let isDemo: Bool
    private let store = FeedStore()
    private var feeds = LiveFeeds()
    /// The Search that's running.
    private var search: CommuteState.Search?
    /// The list has nothing to show yet, for want of a Search.
    private(set) var isSearching = false
    private static let skipsKey = "skips", skippedAtKey = "skipped-at", expectationsKey = "expectations"
    private static let rideKey = "ride", choiceKey = "choice", routineKey = "routine", recentsKey = "recents", oldRecentsKey = "recent-stations", notifyingKey = "notifying", backgroundKey = "background-location"
    private let link = WatchLink()
    #if os(iOS)
    /// What the widget goes by. A change to any of it has to be worked out again.
    private struct Expecting: Equatable {
        let journeys: [RoutineJourney], places: Places, position: Coordinate?, picks: [Spot?], ends: TripEnds, ride: Option?, followsMoves: Bool
    }
    private var expecting: Expecting?
    private var expectedAt = Date.distantPast
    private let launchedAt = Date.now
    /// The Trips in the widget's Schedule.
    private var widgetTrips: [Trip] = []
    /// You've turned this app's notifications off.
    private(set) var alertsAreOff = false
    /// The Watch keeps these besides the Trip on screen.
    private var usualTrains = CommuteState.UsualTrains.empty
    private var usualTrainsAt = Date.distantPast
    private var watchAskedAt = Date.distantPast
    private var usualSearch: Task<Void, Never>?
    private var linesByStation: [Station.ID: [String]]?
    private let alerts = AlertCenter()
    private let liveActivities = LiveActivities()
    #endif
    private var isCheckingSchedule = false
    #if os(watchOS)
    /// The iPhone may not have heard of these yet.
    private var skips = Commute.saved([Skip].self, Commute.skipsKey) ?? []
    /// When the iPhone last worked out where you'd be going, for this copy of it.
    private(set) var toldAt: Date?
    /// The Trains the iPhone gave, which `schedule` is made from.
    private(set) var pocket: PocketSchedule?
    /// The last question got no answer.
    private(set) var isOutOfReach = false
    private var isAsking = false
    private var lastFix: Fix?
    #endif

    init(demo: Demo? = Demo.requested) {
        Debug.launched()
        isDemo = demo != nil
        if let demo {
            #if os(iOS)
            let schedule = FeedStore.savedSchedule()
            #else
            let schedule = FeedStore.demoSchedule()
            #endif
            (state, forecasts, feedCheck) = demo.opening(in: schedule)
        } else {
            forecasts = ForecastStore.saved()
            let started = ContinuousClock.now
            #if os(iOS)
            let schedule = FeedStore.savedSchedule(), asksIPhone = false
            #else
            let saved = FeedStore.savedPocket(), kept = saved.flatMap { try? $0.schedule() }
            if kept != nil { pocket = saved }
            let schedule = kept ?? Schedule.empty, asksIPhone = true
            #endif
            state = CommuteState(schedule: schedule, places: AppGroup.places ?? Places(),
                                 ride: Self.saved(Ride.self, Self.rideKey), choice: Self.saved(Choice.self, Self.choiceKey), asksIPhone: asksIPhone, at: .now)
            Debug.note("feed", "schedule read and trains listed in \(Int((ContinuousClock.now - started) / .milliseconds(1))) ms")
        }
        (self.schedule, ends, now) = (state.schedule, state.ends, state.now)
        // Up to 0.18, only Stations.
        recents = demo?.recents(in: state.schedule) ?? Self.saved(Recents.self, Self.recentsKey)
            ?? Recents((UserDefaults.standard.stringArray(forKey: Self.oldRecentsKey) ?? []).map(Recents.Item.station))
        show(state)
        guard !isDemo else {
            #if os(watchOS)
            if UserDefaults.standard.bool(forKey: "due"), let home = places[.home], let work = places[.work] {
                var routine = Routine()
                var reminder = Reminder(to: .address(home))
                reminder.arriveBy = 19 * 60 + 30
                routine[reminder.id] = reminder
                change { $0.expect(routine.journeys(in: schedule, places: places, at: work.coordinate, from: now, days: 1), at: now) }
            }
            #endif
            #if os(iOS)
            if demo == .board {
                for place in [places[.home], places[.work]].compactMap(\.self) {
                    var reminder = Reminder(to: .address(place))
                    if place.role == .home { reminder.onlyAt = places[.work].map(Spot.address) }
                    if place.role == .work { reminder.setSkipped(true, on: now.addingTimeInterval(86_400)) }
                    routine[reminder.id] = reminder
                }
                notifying.minutesBefore = 10
                if UserDefaults.standard.bool(forKey: "no-background") { (usesBackgroundLocation, reminderProblem) = (false, .turnedOff) }
                whereabouts = places[.work].map { Fix(coordinate: $0.coordinate, accuracy: 10, speed: 0, course: nil, time: now) }
                planRoutine()
            }
            #endif
            return
        }
        readSavedFeeds()
        link.choiceArrived = { [weak self] in self?.received($0) }
        link.picksArrived = { [weak self] in self?.received($0) }
        if let choice = state.choice { link.send(choice) }
        shareWithWidget()
        #if os(iOS)
        // They may still be only in the app's own storage, from before there was a widget.
        if places != Places() { AppGroup.places = places }
        link.send(places)
        link.pocketWanted = { [weak self] in await self?.pocket(for: $0) }
        link.stationsWanted = { [weak self] in await self?.stations(for: $0) ?? [] }
        if var saved = Self.saved(Routine.self, Self.routineKey) {
            saved.adopt(places)
            saved.removePast(at: .now)
            routine = saved
        }
        if let saved = Self.saved(ReminderSettings.self, Self.notifyingKey) { notifying = saved }
        // After those, which say whether to warn you of the Last call.
        updateAlerts()
        link.skipsArrived = { [weak self] in self?.received($0) }
        mover.moved = { [weak self] in self?.moved(to: $0) }
        mover.accessChanged = { [weak self] in self?.checkReminders() }
        takeWidgetPick()
        // iOS may have started the app only for this.
        checkReminders()
        tellWidget()
        #else
        // The last copy, until the iPhone's own arrives.
        if let expectations = Self.saved(Expectations.self, Self.expectationsKey) { received(expectations) }
        link.expectationsArrived = { [weak self] in self?.received($0) }
        link.wristCallArrived = { WristAlerts.shared.schedule($0) }
        link.pocketArrived = { [weak self] in self?.received($0) }
        link.reached = { [weak self] in Task { await self?.cameInReach() } }
        link.receive { [weak self] in self?.received($0) }
        // The last run may have crashed before it could send its own.
        sendDebugReport()
        #endif
    }

    private static func saved<Value: Decodable>(_ type: Value.Type, _ key: String) -> Value? {
        UserDefaults.standard.data(forKey: key).flatMap { try? SavedJSON.read(type, from: $0) }
    }

    /// The one way anything in `state` changes: shows the difference, and acts on it.
    private func change(isFromOther: Bool = false, _ event: (inout CommuteState) -> Void) {
        let old = state
        event(&state)
        show(state)
        guard !isDemo else { return }
        let hasNewRide = state.ride != old.ride, hasNewPlaces = state.places.kept != old.places.kept, hasNewChoice = state.choice != old.choice
        if hasNewChoice { UserDefaults.standard.set(try? JSONEncoder().encode(state.choice), forKey: Self.choiceKey) }
        if hasNewChoice, let choice = state.choice {
            if choice.madeAt != old.choice?.madeAt, let change = choice.switched { Debug.note("follow", "\(change.reason.rawValue): \(old.ride?.option.id ?? "none") to \(choice.ride?.option.id ?? "none")") }
            if !isFromOther { link.send(choice) }
        }
        if !isFromOther, let picks = state.picks, picks != old.picks { link.send(picks.shared(state.places)) }
        if hasNewRide { save() }
        if hasNewPlaces {
            AppGroup.places = places
            #if os(iOS)
            link.send(places)
            routine.keepOnly(savedIn: places)
            planRoutine()
            #endif
        }
        let hasNewStart = state.hasSetOff(at: .now) != old.hasSetOff(at: .now)
        if hasNewRide || hasNewChoice || hasNewStart || state.places != old.places { updateAlerts() }
        #if os(iOS)
        if hasNewChoice { remindOfRoutine() }
        #endif
        if hasNewRide || hasNewStart || state.presence != old.presence { shareWithWidget() }
        #if os(iOS)
        updateLiveActivities()
        tellWidget()
        #endif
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
        set(\.recentSwitch, state.recentSwitch)
        set(\.presence, state.presence)
        set(\.nearby, state.nearby)
        set(\.earlier, state.earlier)
        set(\.upcoming, state.upcoming)
        set(\.departures, state.departures)
        set(\.hasOtherStarts, state.hasOtherStarts)
        set(\.selected, state.selected)
        set(\.plannedStart, state.plannedStart)
        set(\.isPlanningTomorrow, state.isPlanningTomorrow)
        set(\.suggestedStart, state.suggestedStart)
        set(\.plannableTimes, state.plannableTimes)
        set(\.shownPlaces, state.places)
        set(\.isSearching, state.search != nil)
        set(\.destinationPick, state.destinationPick)
        set(\.startPick, state.startPick)
        set(\.due, state.due)
        runSearch()
    }

    private func runSearch() {
        guard let wanted = state.search, wanted != search else { return }
        // Asked for again every minute until it's done, for a window a minute later.
        if let search, search.isLike(wanted), abs(search.window.lowerBound.timeIntervalSince(wanted.window.lowerBound)) < 600 { return }
        search = wanted
        let schedule = schedule
        Task {
            let started = ContinuousClock.now
            let options = await Task.detached(priority: .userInitiated) { wanted.options(in: schedule) }.value
            Debug.note("feed", "\(options.count) trips found in \(Int((ContinuousClock.now - started) / .milliseconds(1))) ms")
            if search == wanted { search = nil }
            change { $0.found(options, for: wanted, at: .now) }
        }
    }

    #if os(iOS)
    private func replaceSchedule(with latest: Schedule) {
        schedule = latest
        linesByStation = nil
        change { $0.received(latest, at: .now) }
    }
    #endif

    /// Runs while the app is on screen.
    func keepTime() async {
        while !Task.isCancelled {
            #if os(iOS)
            takeWidgetPick()
            #endif
            change { $0.tick(to: .now) }
            try? await Task.sleep(for: .seconds(60 - now.timeIntervalSince1970.truncatingRemainder(dividingBy: 60)))
        }
    }

    /// Runs while the app is on screen, or following a Ride behind the Lock Screen. The Feed changes
    /// about twice a minute.
    func keepLive(isOnScreen: Bool = true) async {
        /// This is a second request, made because the first failed though the phone is online.
        var isRetry = false
        while !Task.isCancelled {
            let wanted = state.liveFeeds
            var latest = feeds, problem: (any Error)?
            do { try await store.refresh(&latest, wanted, in: schedule) } catch { problem = error }
            // The others came in even when one failed.
            feeds = latest
            takeFeeds(wanted)
            if let error = problem {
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
            } else {
                fetched(problem: nil)
                checked(FeedCheck(at: .now, newest: feeds.merged(wanted)?.asOf))
            }
            isRetry = false
            let next = Date.now.addingTimeInterval(isOnScreen ? 30 : ride?.feedInterval(at: .now) ?? 30)
            // Another Trip may need another Feed, and shouldn't wait for it.
            while !Task.isCancelled, Date.now < next, state.liveFeeds.isSubset(of: wanted) {
                try? await Task.sleep(for: .seconds(isOnScreen ? 1 : next.timeIntervalSinceNow))
            }
        }
    }

    private func readSavedFeeds() {
        feeds = store.saved(state.liveFeeds, in: schedule)
        takeFeeds(state.liveFeeds)
    }

    private func takeFeeds(_ wanted: Set<LiveFeed>) {
        guard let latest = feeds.merged(wanted) else { return }
        change { $0.received(latest, at: .now) }
        // A Track is news even when the Ride stays the same.
        if ride != nil { updateAlerts() }
    }

    /// Runs while the app is on screen, for the Trip shown.
    func keepForecast() async {
        while !Task.isCancelled {
            await refreshForecast()
            try? await Task.sleep(for: .seconds(600))
        }
    }

    func refreshForecast() async {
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
    // MARK: Asking the iPhone

    /// Older than this, the iPhone may know better.
    private static let pocketLifetime: TimeInterval = 300

    /// Runs while the app is on screen, and again when what you're after changes.
    func keepPocket() async {
        while !Task.isCancelled {
            if needsPocket { await askForTrains() }
            try? await Task.sleep(for: .seconds(needsPocket ? 20 : 60))
        }
    }

    private var needsPocket: Bool {
        guard let pocket, abs(pocket.madeAt.timeIntervalSinceNow) < Self.pocketLifetime else { return true }
        // It has the Trains that could take the place of the Ride's.
        return !state.isAnswered(by: pocket) || state.choice.map { $0.ride != nil && $0.madeAt > pocket.madeAt } ?? false
    }

    /// The Trains on hand are for what's on screen, however old they are.
    var isAnswered: Bool { pocket.map { pocket in trip.map(pocket.trips.contains) ?? true } ?? false }

    private func cameInReach() async { if isOutOfReach || needsPocket { await askForTrains() } }

    private func askForTrains() async {
        guard !isDemo, !isAsking else { return }
        isAsking = true
        defer { isAsking = false }
        do {
            let answer = try await link.ask(PocketRequest(picks: state.picks?.shared(places), fix: lastFix))
            if isOutOfReach { isOutOfReach = false }
            if let answer { received(answer) } else { Debug.note("link", "the iPhone has no trains to give") }
        } catch {
            if !isOutOfReach { Debug.note("link", "can't ask the iPhone", error) }
            isOutOfReach = true
        }
    }

    private func received(_ latest: PocketSchedule) {
        guard latest.madeAt > pocket?.madeAt ?? .distantPast else { return }
        do {
            let trains = try latest.schedule()
            (pocket, schedule) = (latest, trains)
            change(isFromOther: true) { $0.received(latest, trains, at: .now) }
            FeedStore.save(latest)
            // Live times are matched to the Trains it had.
            readSavedFeeds()
            Debug.note("link", "the iPhone gave trains for \(latest.trips.count) trips")
        } catch {
            Debug.note("link", "can't read the iPhone's trains", error)
        }
    }

    /// By name, or the nearest without any. Out of the iPhone's reach, only those of the Trains it gave.
    func find(_ words: String) async -> [FoundStation] {
        let request = StationRequest(words: words, near: position)
        guard !isDemo, let found = try? await link.ask(request) else { return schedule.answer(request, lines: schedule.linesByStation()) }
        change(isFromOther: true) { $0.met(found.map(\.station), at: .now) }
        schedule = state.schedule
        return found
    }

    func sendDebugReport() {
        guard !isDemo else { return }
        link.send(report: Debug.report(self, title: "Get to Work on Watch"))
    }
    #endif

    func plan(_ outlook: Outlook) -> Plan { Plan(outlook, places: places) }
    func plan(_ ride: Ride) -> Plan { Plan(ride, realtime: realtime, places: places) }

    #if os(iOS)
    /// Swaps each guessed Walk for Apple Maps' own. It's kept, so this needs a connection only once.
    func measureWalks() async {
        for case .address(let place) in places.saved where !place.walk.isMeasured {
            guard let station = schedule.station(place.station) else { continue }
            do {
                var measured = place
                measured.walk = try await AppleMaps.walk(from: place.coordinate, to: station.coordinate)
                Debug.note("maps", "\(place.role?.rawValue ?? "a saved destination") is a \(measured.walk.minutes) min walk")
                // It may have changed while that ran.
                if places.saved.contains(.address(place)) { places.replace(.address(place), with: .address(measured)) }
            } catch {
                if !Task.isCancelled { Debug.note("maps", "can't measure the walk to \(place.role?.rawValue ?? "a saved destination")", error) }
            }
        }
        for place in places.picked where !place.walk.isMeasured {
            guard let station = schedule.station(place.station) else { continue }
            do {
                let walk = try await AppleMaps.walk(from: place.coordinate, to: station.coordinate)
                Debug.note("maps", "the address you picked is a \(walk.minutes) min walk")
                change { $0.measured(walk, to: place, at: .now) }
            } catch {
                if !Task.isCancelled { Debug.note("maps", "can't measure the walk to the address you picked", error) }
            }
        }
    }

    // MARK: The Watch's questions

    /// What the list shows, as the Watch shares the Trip on it, and where you usually go.
    private func pocket(for request: PocketRequest) async -> PocketSchedule? {
        let time = UIApplication.shared.beginBackgroundTask(withName: "trains for the Watch")
        defer { UIApplication.shared.endBackgroundTask(time) }
        // With the app off screen, looking at the Watch is what coming back to it is here.
        let isBack = UIApplication.shared.applicationState != .active && watchAskedAt.timeIntervalSinceNow < -600
        watchAskedAt = .now
        takeWidgetPick()
        change(isFromOther: true) { state in
            if isBack { state.returned(at: .now) }
            if let picks = request.picks { state.received(picks, at: .now) }
            state.tick(to: .now)
        }
        if let fix = request.fix, state.position(at: .now) == nil { located(at: fix, isFirst: isBack) }
        let pocket = await makePocket()
        if usualTrainsAt.timeIntervalSinceNow < -900 { findUsualTrains() }
        return pocket
    }

    private func makePocket() async -> PocketSchedule? {
        let state = state, usual = usualTrains, warning = missingBuses
        return await Task.detached(priority: .userInitiated) {
            do { return try state.pocketSchedule(with: usual, warning: warning, at: .now) } catch {
                Debug.note("link", "can't pack the Watch's trains", error)
                return nil
            }
        }.value
    }

    /// Sends them too, for when the iPhone is out of reach.
    private func findUsualTrains() {
        guard link.hasWatch else { return }
        usualTrainsAt = .now
        usualSearch?.cancel()
        let state = state, expected = AppGroup.expectedTrips
        usualSearch = Task {
            let time = UIApplication.shared.beginBackgroundTask(withName: "usual trains for the Watch")
            defer { UIApplication.shared.endBackgroundTask(time) }
            let found = await Task.detached(priority: .utility) { state.usualTrains(expected, at: .now) }.value
            guard !Task.isCancelled else { return }
            usualTrains = found
            if let pocket = await makePocket(), !Task.isCancelled { link.send(pocket) }
        }
    }

    private func stations(for request: StationRequest) async -> [FoundStation] {
        let schedule = schedule, request = StationRequest(words: request.words, near: request.position ?? position), known = linesByStation
        let (lines, found) = await Task.detached(priority: .userInitiated) {
            let lines = known ?? schedule.linesByStation()
            return (lines, schedule.answer(request, lines: lines))
        }.value
        linesByStation = lines
        return found
    }

    func keepScheduleCurrent() async {
        guard !isCheckingSchedule else { return }
        isCheckingSchedule = true
        defer { isCheckingSchedule = false }
        do {
            guard let latest = try await store.newSchedule(replacing: schedule) else { return }
            Debug.note("feed", "schedule checked, to \(latest.days.upperBound)")
            replaceSchedule(with: latest)
            shareScheduleWithWidget(isNew: true)
            planRoutine()
        } catch {
            if !Task.isCancelled { Debug.note("feed", "schedule failed", error) }
        }
    }
    #endif

    #if os(iOS)
    /// Finds the coming week's Journeys from where you are and hands their reminders to iOS, which sends them with
    /// the app closed. Runs when you've moved, and daily or so in the background, so there's always a week of them.
    @discardableResult
    func planRoutine() -> Task<Void, Never> {
        routineSearch?.cancel()
        let routine = routine, schedule = schedule, places = places, start = isDemo ? now : .now
        guard let position = whereabouts?.coordinate else { return Task {} }
        let search = Task {
            // Several changes in a row, as when setting a time, need only the last.
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            // The next days first: with many Stations to choose from the week takes a while, and in the background iOS may not wait.
            for days in [2, 7] {
                let found = await Task.detached(priority: .utility) { routine.journeys(in: schedule, places: places, at: position, from: start, days: days) }.value
                guard !Task.isCancelled else { return }
                routineJourneys = found
                guard !isDemo else {
                    // Only for its own shot, as it can change where the list goes.
                    if UserDefaults.standard.bool(forKey: "due") { change { $0.expect(found, at: start) } }
                    continue
                }
                Debug.note("routine", "\(found.count) journeys in \(days) days")
                change { $0.expect(found, at: .now) }
                remindOfRoutine()
            }
        }
        routineSearch = search
        return search
    }

    #if DEBUG
    /// For DemoStage, which has CI's picture taken after.
    func finishSearching() async {
        await routineSearch?.value
        while isSearching { try? await Task.sleep(for: .milliseconds(50)) }
    }
    #endif

    /// None unless the app would know if you moved.
    private func remindOfRoutine() {
        guard !isDemo else { return }
        guard hasLooked || !followsMoves else { return }
        alerts.remind(of: followsMoves ? notifying.notices(of: routineJourneys.filter { !$0.isCovered(by: state.choice) }, at: .now) : [], as: notifying)
        tellWrist()
    }

    /// The Watch keeps the last run's until this one knows of any.
    private func tellWrist() {
        guard ride != nil || hasLooked || !followsMoves || link.hasSentWristCall else { return }
        link.send(alerts.wristCall)
    }

    /// One could come, so it's time to ask for notifications.
    var wantsNotices: Bool { hasReminders && reminderProblem == nil }
    private var hasReminders: Bool { routine.reminders.contains(where: \.isOn) }
    /// The app would know if you moved while it's closed.
    private var followsMoves: Bool { hasReminders && usesBackgroundLocation && mover.problem == nil }

    /// Turns on what Reminders need. False when only Settings can.
    func allowReminders() -> Bool {
        usesBackgroundLocation = true
        return isDemo || mover.problem == nil || mover.ask()
    }

    /// You may have changed something in Settings.
    func checkReminders() {
        guard !isDemo else { return }
        let problem = usesBackgroundLocation ? mover.problem : .turnedOff
        if problem != reminderProblem { reminderProblem = problem }
        mover.isWanted = hasReminders && usesBackgroundLocation
        remindOfRoutine()
    }

    /// iOS keeps the app running only a few seconds for this.
    private func moved(to fix: Fix?) {
        hasLooked = true
        takeWidgetPick()
        guard let fix else {
            forgetWhereabouts()
            return remindOfRoutine()
        }
        guard let plan = planRoutine(from: fix, isFirst: true), extraTime == .invalid else { return }
        extraTime = UIApplication.shared.beginBackgroundTask(withName: "reminders to leave") { [weak self] in self?.endExtraTime() }
        Task {
            await plan.value
            endExtraTime()
        }
    }

    private func forgetWhereabouts() {
        whereabouts = nil
        routineSearch?.cancel()
        routineJourneys = []
        change { $0.expect([], at: .now) }
    }

    private func endExtraTime() {
        UIApplication.shared.endBackgroundTask(extraTime)
        extraTime = .invalid
    }

    /// For a background refresh, which can come days after you last moved.
    func renewReminders() async {
        guard followsMoves else { return }
        plannedAt = .distantPast
        mover.check()
        for _ in 0..<20 where plannedAt == .distantPast { try? await Task.sleep(for: .milliseconds(500)) }
        await routineSearch?.value
    }

    /// You're not going this time, so there's no reminder either.
    func skip(_ journey: RoutineJourney) {
        routineJourneys.removeAll { $0.id == journey.id }
        change { $0.skip(journey, at: isDemo ? now : .now) }
        routine[journey.reminderID]?.setSkipped(true, on: journey.by)
    }

    /// When to leave depends on where you are. It takes a search, so not again for the same spot.
    @discardableResult
    private func planRoutine(from fix: Fix, isFirst: Bool) -> Task<Void, Never>? {
        guard !isDemo, fix.accuracy <= 500 else { return nil }
        let isSame = whereabouts.map { $0.coordinate.metres(to: fix.coordinate) < 200 } ?? false, age = Date.now.timeIntervalSince(plannedAt)
        hasLooked = true
        // Still there, which the widget goes by for a while.
        if isSame, let old = whereabouts { whereabouts = Fix(coordinate: old.coordinate, accuracy: fix.accuracy, speed: 0, course: nil, time: fix.time) }
        // Fixes come every second, and on a Train they're all somewhere else.
        guard whereabouts == nil || (isSame ? age > 21_600 : isFirst || age > 300) else { return nil }
        whereabouts = fix
        plannedAt = .now
        return planRoutine()
    }
    #endif

    /// The app came back to the screen: you may have reached the other end since.
    func returned() {
        #if os(iOS)
        takeWidgetPick()
        checkReminders()
        // Nothing has said since whether you've moved.
        if !isDemo, !followsMoves, let whereabouts, whereabouts.time.timeIntervalSinceNow < -600 { forgetWhereabouts() }
        #endif
        change { $0.returned(at: .now) }
    }

    /// Follows nothing: that's `follow`.
    func select(_ option: Option) {
        change { $0.select(option, at: .now) }
    }

    /// `isFirst` marks the first fix since the app came to the screen, which picks the Trip's direction.
    func located(at fix: Fix, isFirst: Bool) {
        #if os(iOS)
        planRoutine(from: fix, isFirst: isFirst)
        #else
        lastFix = fix
        #endif
        let old = state
        change { $0.located(at: fix, isFirst: isFirst, at: .now) }
        if presence != old.presence { Debug.note("location", "train you follow: \(presence?.rawValue ?? "can't tell")") }
        if let nearby, nearby.option != old.nearby?.option {
            Debug.note("location", "nearby train \(nearby.option.legs.map(\.train).joined(separator: ", "))")
        }
    }

    #if os(iOS)
    /// You may have picked a destination on the widget while the app was closed. The newest pick wins.
    private func takeWidgetPick() {
        guard !isDemo, let pick = AppGroup.widgetPick, pick.madeAt > state.picks?.madeAt ?? .distantPast else { return }
        Debug.note("widget", "a destination picked on the widget")
        change { $0.received(pick, at: .now) }
    }

    /// Works out where you'd be going from now on, and has the widget draw again when that's news.
    private func tellWidget() {
        // You've picked again since, here or on the Watch. Otherwise it stays, for when iOS starts the app again.
        if !isDemo, let pick = AppGroup.widgetPick, pick.madeAt < state.picks?.madeAt ?? .distantPast { AppGroup.widgetPick = nil }
        // A run that hasn't heard where you are knows less than what the last one worked out.
        guard !isDemo, hasLooked || Date.now.timeIntervalSince(launchedAt) > 60 else { return }
        // Fixes come every second, and 200 m changes no answer.
        let here = whereabouts?.coordinate, last = expecting?.position
        let position = here.flatMap { here in last.flatMap { $0.metres(to: here) < 200 ? $0 : nil } ?? here }
        let latest = Expecting(journeys: state.routineJourneys, places: state.places.kept, position: position, picks: [state.destinationPick, state.startPick],
                               ends: state.ends, ride: state.ride?.option, followsMoves: followsMoves)
        // With the same to go by, time alone brings more of them.
        guard latest != expecting || Date.now.timeIntervalSince(expectedAt) > 900 else { return }
        (expecting, expectedAt) = (latest, .now)
        var fix = whereabouts
        // The widget shows the Ride until you arrive, so what's next is from there.
        if let ride = state.ride, let end = ride.option.legs.last?.destination {
            fix = Fix(coordinate: plan(ride).finish?.place.coordinate ?? end.coordinate, accuracy: 10, speed: 0, course: nil, time: .now)
        }
        let trips = state.expectedTrips(from: .now, at: fix, followsMoves: followsMoves)
        link.send(Expectations(state.routineJourneys, trips, at: .now))
        let destinations = state.destinations(from: fix?.coordinate)
        guard trips != AppGroup.expectedTrips || destinations != AppGroup.destinations else {
            if usualTrainsAt.timeIntervalSinceNow < -3_600 { findUsualTrains() }
            return shareScheduleWithWidget()
        }
        AppGroup.expectedTrips = trips
        AppGroup.destinations = destinations
        shareScheduleWithWidget()
        findUsualTrains()
        // iOS doesn't count these against the widget's daily runs while the app is on screen.
        WidgetCenter.shared.reloadAllTimelines()
    }
    #endif

    /// Not observed: a view that reads it draws again each minute anyway.
    var position: Coordinate? { state.position(at: .now) }

    /// You're out of the door for this Ride, going by where you are.
    func hasSetOff(on ride: Ride) -> Bool { ride.option == self.ride?.option && state.hasSetOff(at: isDemo ? now : .now) }

    /// Moves a demo's fixed clock on.
    func skip(to time: Date) { if isDemo { change { $0.tick(to: time) } } }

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

    func swap() { change { $0.swap(at: .now) } }

    /// Lists the Trains there, or with nil to where the app would guess.
    func go(to spot: Spot?) {
        change { $0.go(to: spot, at: isDemo ? now : .now) }
        remember(spot)
    }

    /// Lists them from there, or with nil from where you are.
    func start(from spot: Spot?) {
        change { $0.start(from: spot, at: isDemo ? now : .now) }
        remember(spot)
    }

    /// An address needs what only the search for it knows, so `SpotPicker` remembers those.
    private func remember(_ spot: Spot?) {
        if case .station(let id) = spot { remember(.station(id)) }
    }

    func remember(_ item: Recents.Item) {
        recents.add(item)
        saveRecents()
    }

    func forgetRecents() {
        recents = Recents()
        saveRecents()
    }

    private func saveRecents() {
        guard !isDemo else { return }
        UserDefaults.standard.set(try? JSONEncoder().encode(recents), forKey: Self.recentsKey)
        UserDefaults.standard.removeObject(forKey: Self.oldRecentsKey)
    }

    /// What the Trip on screen is to and from.
    var destination: Spot? { ends.destination.map(places.spot) }
    var origin: Spot? { ends.origin.map(places.spot) }

    func follow(_ option: Option) {
        change { $0.follow(option, at: .now) }
        #if os(iOS)
        if !isDemo { Task { await keepScheduleCurrent() } }
        #endif
    }

    /// When the next Train there leaves after `leg`. Nil across Systems, which would take a long search.
    func departure(after leg: Option.Leg, to end: Station) -> Date? {
        let trip = Trip(from: leg.origin.id, to: end.id)
        guard !trip.needsConnections else { return nil }
        return schedule.options(for: trip, leaving: leg.departure.addingTimeInterval(60)...leg.departure.addingTimeInterval(7_200))
            .map { Outlook($0, realtime: realtime) }.first { !$0.isCanceled }?.departure
    }

    /// The Ride that following an Option would start. Following nothing: that's `follow`.
    func preview(_ option: Option) -> Ride { Ride(following: option, nearby: nearby, realtime: realtime) }

    /// Both ends are set, so there's somewhere to go.
    var knowsHomeAndWork: Bool { places[.home] != nil && places[.work] != nil && places.usualTrip != nil }

    func endRide() {
        change { $0.endRide(at: .now) }
    }

    /// The words for `recentSwitch` are on screen.
    func sawSwitch() { change { $0.sawSwitch(at: isDemo ? now : .now) } }
    func clearSwitch() { change { $0.clearSwitch(at: isDemo ? now : .now) } }

    private func received(_ choice: Choice) {
        if choice.endsNews(of: state.choice) { return change(isFromOther: true) { $0.received(choice, at: .now) } }
        guard choice.replaces(state.choice) else { return }
        Debug.note("link", choice.ride == nil ? "\(WatchLink.otherDevice) ended the ride" : "\(WatchLink.otherDevice) chose a ride")
        change(isFromOther: true) { $0.received(choice, at: .now) }
    }

    private func received(_ picks: Picks) { change(isFromOther: true) { $0.received(picks, at: .now) } }

    #if os(watchOS)
    private func received(_ latest: Places) { change(isFromOther: true) { $0.received(latest, at: .now) } }

    private func received(_ latest: Expectations) {
        toldAt = latest.madeAt
        UserDefaults.standard.set(try? JSONEncoder().encode(latest), forKey: Self.expectationsKey)
        change { $0.received(latest, without: skips, at: .now) }
    }

    /// You're not going this time. The iPhone drops the reminder when it hears.
    func skip(_ journey: RoutineJourney) {
        change { $0.skip(journey, at: isDemo ? now : .now) }
        guard !isDemo else { return }
        skips = skips.adding(Skip(journey, at: .now))
        UserDefaults.standard.set(try? JSONEncoder().encode(skips), forKey: Self.skipsKey)
        link.send(skips)
    }
    #else
    /// The Watch sends the same ones until it has others.
    private func received(_ skips: [Skip]) {
        let last = UserDefaults.standard.object(forKey: Self.skippedAtKey) as? Date ?? .distantPast
        let new = skips.filter { $0.madeAt > last }
        guard let newest = new.map(\.madeAt).max() else { return }
        UserDefaults.standard.set(newest, forKey: Self.skippedAtKey)
        Debug.note("link", "the Watch skipped \(new.count) journeys")
        for skip in new {
            if let journey = routineJourneys.first(where: { $0.id == skip.journeyID }) { self.skip(journey) }
            routine[skip.reminderID]?.setSkipped(true, on: skip.day)
            // The app may have been started only for this, and not know yet where you are.
            alerts.drop(skip.journeyID)
            tellWrist()
        }
    }
    #endif

    func station(_ id: Station.ID) -> String { schedule.station(id)?.name ?? "Unknown station" }

    #if os(iOS)
    /// At each launch too, as it holds only the coming week.
    private func shareScheduleWithWidget(isNew: Bool = false) {
        let expected = AppGroup.expectedTrips.trips(from: .now)
        let trips = expected + Set(AppGroup.destinations.compactMap(\.trip)).subtracting(expected)
        // Those it has already are no reason to pack it again.
        guard !trips.isEmpty, isNew || !widgetTrips.contains(trips) else { return }
        widgetTrips = trips
        let schedule = schedule
        Task.detached(priority: .utility) {
            do {
                try FeedStore.saveForWidget(schedule, trips)
                WidgetCenter.shared.reloadAllTimelines()
            } catch {
                Debug.note("feed", "can't save the widget's schedule", error)
            }
        }
    }
    #endif

    /// Tells the widget only what it would show differently, because a new delay can come every second.
    private func shareWithWidget() {
        #if os(iOS)
        let hasSetOff = state.hasSetOff(at: .now)
        let old = AppGroup.following, minutes = { (ride: Ride) in ride.arrival.time }
        guard old?.ride.option != ride?.option || old?.presence != presence || old?.hasSetOff ?? false != hasSetOff || old.map({ minutes($0.ride) }) != ride.map(minutes) else { return }
        AppGroup.following = ride.map { Following(ride: $0, presence: presence, hasSetOff: hasSetOff) }
        WidgetCenter.shared.reloadAllTimelines()
        #endif
    }

    private func updateAlerts() {
        #if os(iOS)
        alerts.update(ride, switched: recentSwitch, realtime: realtime, places: places, position: state.position(at: .now), settings: notifying)
        tellWrist()
        #endif
    }

    #if os(iOS)
    /// None ahead unless the app would know if you moved, as with Reminders.
    private func updateLiveActivities() {
        var state = state
        if !followsMoves { state.expect([], at: .now) }
        let wanted = state.liveJourneys(started: followsMoves ? liveActivities.started : nil, position: whereabouts?.coordinate, at: .now)
        liveActivities.update(to: wanted, knowsRoutine: hasLooked || !followsMoves)
    }

    /// Runs when the app comes to the screen and when you choose a Train, which is when it asks.
    func prepareAlerts() async {
        alertsAreOff = !(await alerts.prepare(forReminders: wantsNotices))
    }
    #endif

    private func save() {
        UserDefaults.standard.set(ride.flatMap { try? JSONEncoder().encode($0) }, forKey: Self.rideKey)
    }
}
