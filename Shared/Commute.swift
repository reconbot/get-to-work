import CommuteCore
import Foundation
import WidgetKit

/// What both apps show: the Trip, its Options around now, and the Ride you're on.
@MainActor @Observable
final class Commute {
    /// Always on the device, so it's there with no connection.
    private(set) var schedule: Schedule
    /// The last the Realtime Feed said, or nil once that's too old to act on.
    private(set) var realtime: Realtime?
    /// The last fetched for each Station, however old.
    private(set) var forecasts: Forecasts = [:]
    /// Where the Trains are from and to, as far as it's known.
    private(set) var ends = TripEnds(from: nil, to: Station.grandCentral)
    var trip: Trip? { ends.trip }
    /// Home and work. Set on the iPhone, which sends them to the Watch.
    var places = Places() { didSet { placesChanged(from: oldValue) } }
    private(set) var now: Date
    private(set) var ride: Ride? {
        didSet {
            if ride?.option != oldValue?.option { boarding = Boarding() }
            save()
            updateAlerts()
            shareWithWidget()
        }
    }
    /// Whether you're on the Ride's Train, as far as this device can tell.
    private var boarding = Boarding() { didSet { if boarding.presence != oldValue.presence { shareWithWidget() } } }
    /// Where `ride` came from, here or on the other device. It outlasts a Ride that ends by itself,
    /// so the other device can't bring that one back.
    private var choice: Choice?
    /// The Option you seem to be on, before you've chosen one. Following it makes it the Ride.
    private(set) var nearby: Ride?
    private var nearbySeenAt = Date.distantPast
    private var lookedAt = Date.distantPast
    /// Every Train that may be running on the Trip, either way. Nil until a position needs it.
    private var running: [Outlook]?
    private var tooLate: [Outlook] = []
    /// The last Options to have gone or be out of reach, then those you can still catch.
    var earlier: [Outlook] { tooLate.filter { $0.option != nearby?.option }.suffix(2) }
    private(set) var upcoming: [Outlook] = []
    /// The Option you made the large one in the list, or nil to leave that to the next Train.
    private(set) var selected: Option?
    private var selectedAt = Date.distantPast
    /// The time you're planning from, or nil for now.
    private(set) var plannedStart: Date?
    private var plannedAt = Date.distantPast
    /// The Trip shown before planning tomorrow turned it round, to go back to with now.
    private var tripBeforeTomorrow: Trip?

    /// Why the last fetch of the Realtime Feed failed, or nil when it worked.
    private(set) var feedProblem: String?
    /// The last request for the Realtime Feed, or nil when that failed for want of a connection.
    private var feedCheck: FeedCheck?
    /// Set while the phone is online but the Realtime Feed has nothing recent.
    var stalledFeed: StalledFeed? { feedCheck?.stalled(at: now) }
    /// The same as `feedProblem`, for the forecast.
    private(set) var forecastProblem: String?

    /// Cleared by a swap or a Station pick, so a position fix doesn't undo it.
    private var followsLocation = true
    /// When you last picked the Stations. For a while after, coming back doesn't replace them with the nearest.
    private var pickedAt = Date.distantPast
    /// Until then a better fix may still change the Stand-in: the first can be a Station or two off.
    private var settlesUntil = Date.distantPast
    private let isDemo: Bool
    private let store = FeedStore()
    private static let realtimeLifetime: TimeInterval = 3_600
    /// Coming back later than this, you want the next Train again and not the plan, or the one you selected.
    private static let planLifetime: TimeInterval = 3_600
    private static let pickLifetime: TimeInterval = 3_600
    /// Outlasts a stop between Stations, or a tunnel.
    private static let nearbyLifetime: TimeInterval = 300
    private static let rideKey = "ride", choiceKey = "choice"
    private let link = WatchLink()
    /// The last good position, for whether you're already on your way.
    private var lastFix: Fix?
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
        schedule = FeedStore.savedSchedule()
        now = .now
        isDemo = demo != nil
        if let demo {
            (now, ends, ride, realtime) = demo.state(in: schedule)
            let isStale = UserDefaults.standard.bool(forKey: "stale")
            schedule.asOf = now.addingTimeInterval(isStale ? -9 * 86_400 : -3_600)
            if isStale { feedCheck = FeedCheck(at: now, newest: realtime?.asOf) }
            places = demo == .start ? Places() : Demo.places(in: schedule)
            forecasts = demo.forecasts(from: now)
            if demo == .ahead { plannedStart = suggestedStart }
            if demo == .nearby { (nearby, nearbySeenAt, ride) = (ride, now, nil) }
            if demo == .riding { boarding = Boarding(UserDefaults.standard.bool(forKey: "elsewhere") ? .elsewhere : .aboard) }
        } else {
            ride = UserDefaults.standard.data(forKey: Self.rideKey).flatMap { try? JSONDecoder().decode(Ride.self, from: $0) }
            choice = UserDefaults.standard.data(forKey: Self.choiceKey).flatMap { try? JSONDecoder().decode(Choice.self, from: $0) }
            realtime = store.savedRealtime()
            forecasts = ForecastStore.saved()
            places = AppGroup.places ?? Places()
            ends = places.usualEnds
        }
        refresh()
        guard !isDemo else { return }
        link.choiceArrived = { [weak self] in self?.received($0) }
        if let choice { link.send(choice) }
        #if os(iOS)
        link.send(places)
        link.send(schedule, etag: FeedStore.scheduleETag)
        #else
        link.receive { [weak self] in self?.received($0) } schedule: { [weak self] in self?.reloadSchedule() }
        // The last run may have crashed before it could send its own.
        sendDebugReport()
        #endif
    }

    /// Runs while the app is on screen.
    func keepTime() async {
        guard !isDemo else { return }
        while !Task.isCancelled {
            now = .now
            endFinishedRide()
            refresh()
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
                if latest.asOf >= realtime?.asOf ?? .distantPast {
                    realtime = latest
                    ride?.update(from: latest)
                    nearby?.update(from: latest)
                    now = .now
                    refresh()
                }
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
    private func reloadSchedule() {
        schedule = FeedStore.savedSchedule()
        refresh()
    }

    func sendDebugReport() {
        guard !isDemo else { return }
        link.send(report: Debug.report(self, title: "Get to Work on Watch"))
    }
    #endif

    func journey(_ outlook: Outlook) -> Journey { Journey(outlook, places: places) }
    func journey(_ ride: Ride) -> Journey { Journey(ride, realtime: realtime, places: places) }

    private func placesChanged(from old: Places) {
        guard !isDemo, places != old else { return }
        AppGroup.places = places
        #if os(iOS)
        link.send(places)
        #endif
        updateAlerts()
        // A Stand-in that changes under a Trip you picked leaves it alone.
        let hasMoved = places.home?.station != old.home?.station || places.work?.station != old.work?.station
        if places.usualEnds != old.usualEnds, hasMoved || followsLocation { show(places.usualEnds(startingNear: position, in: schedule)) }
    }

    /// The last good position, while it still says where you are.
    private var position: Coordinate? {
        lastFix.flatMap { Date.now.timeIntervalSince($0.time) < 600 ? $0.coordinate : nil }
    }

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
            schedule = latest
            refresh()
            link.send(schedule, etag: FeedStore.scheduleETag)
        } catch {
            if !Task.isCancelled { Debug.note("feed", "schedule failed", error) }
        }
    }
    #endif

    /// The app came back to the screen: you may have reached the other end since.
    func returned() {
        followsLocation = true
        #if os(watchOS)
        if !isDemo, !schedule.covers(.now.addingTimeInterval(86_400)) { reloadSchedule() }
        #endif
        if plannedStart != nil, Date.now.timeIntervalSince(plannedAt) > Self.planLifetime { plan(from: nil) }
        if Date.now.timeIntervalSince(selectedAt) > Self.planLifetime { selected = nil }
    }

    /// Follows nothing: that's `board`.
    func select(_ option: Option) {
        selected = option
        selectedAt = .now
    }

    /// `isFirst` marks the first fix since the app came to the screen, which picks the Trip's direction.
    func located(at fix: Fix, isFirst: Bool) {
        guard !isDemo else { return }
        if fix.accuracy <= 100 {
            let wasLost = position == nil
            lastFix = fix
            // On your way, a Train that looked out of reach may not be.
            if wasLost { refresh() }
        }
        if ride != nil {
            follow(fix)
            return
        }
        #if os(iOS)
        // Not on a Ride, where the way you're going is still the one to show past half way.
        if isFirst || fix.time.timeIntervalSince(sightedAt) >= 60, let sighting = places.sighting(near: fix.coordinate, at: fix.time, in: schedule) {
            sightedAt = fix.time
            let hasTurned = AppGroup.sighting?.end != sighting.end
            AppGroup.sighting = sighting
            // iOS doesn't count these against the widget's daily runs while the app is on screen.
            if isFirst || hasTurned { WidgetCenter.shared.reloadAllTimelines() }
        }
        #endif
        // Fixes come every second, and a Train doesn't change that fast.
        guard plannedStart == nil, isFirst || fix.time.timeIntervalSince(lookedAt) >= 5 else { return }
        lookedAt = fix.time
        if isFirst { settlesUntil = places.home == nil ? fix.time.addingTimeInterval(30) : fix.time }
        if findNearby(fix) {
            settlesUntil = .distantPast
        } else if fix.time <= settlesUntil || trip == nil, followsLocation, nearby == nil {
            start(near: fix.coordinate)
            if fix.accuracy <= 200 { settlesUntil = .distantPast }
        }
    }

    /// Finds whether you're on the Ride's Train, and by GPS how late it is. Not from where you are when
    /// that's somewhere else: standing at a Station it has left would count as running later and later.
    private func follow(_ fix: Fix) {
        guard let ride else { return }
        var latest = boarding
        latest.update(fix, on: ride, realtime: realtime, in: schedule)
        if latest.presence != boarding.presence { Debug.note("location", "train you follow: \(latest.presence?.rawValue ?? "can't tell")") }
        // Fixes come every second, and each change redraws what's on screen.
        if latest != boarding { boarding = latest }
        if boarding.measuresDelay(fix, of: ride) { self.ride?.observe(fix.coordinate, at: fix.time) }
    }

    /// Nil when nothing says either way.
    func presence(on ride: Ride) -> Boarding.Presence? {
        if ride.option == self.ride?.option { return boarding.presence }
        return ride.option == nearby?.option ? .aboard : nil
    }

    private func start(near location: Coordinate) {
        if let trip, places.home != nil || Date.now.timeIntervalSince(pickedAt) < Self.pickLifetime {
            return show(TripEnds(trip.starting(near: location, in: schedule)))
        }
        places.standIn(near: location, in: schedule, at: now)
        show(places.usualEnds(startingNear: location, in: schedule))
    }

    private func findNearby(_ fix: Fix) -> Bool {
        guard let trip else { return false }
        let candidates = running ?? [trip, trip.reversed].flatMap {
            schedule.options(for: $0, leaving: now.addingTimeInterval(-10_800)...now)
        }.map { Outlook($0, realtime: realtime) }
        running = candidates
        guard let option = candidates.nearby(to: fix, realtime: realtime, in: schedule) else { return false }
        if option.legs[0].origin.id != trip.origin {
            // Past half way the nearer Station is the one you're going to, so the Train knows better.
            guard followsLocation else { return false }
            show(TripEnds(trip.reversed))
        }
        if nearby?.option != option {
            Debug.note("location", "nearby train \(option.legs.map(\.train).joined(separator: ", "))")
            nearby = started(option)
        }
        nearby?.observe(fix.coordinate, at: fix.time)
        nearbySeenAt = fix.time
        return true
    }

    /// Lists the Trains from `start` on, or from now.
    func plan(from start: Date?) {
        plannedStart = start
        plannedAt = .now
        if start == nil, let trip = tripBeforeTomorrow {
            tripBeforeTomorrow = nil
            show(TripEnds(trip))
        }
        refresh()
    }

    /// Tomorrow morning's Trains, to work even if tonight's list is the way home.
    func planTomorrow() {
        let tomorrow = places.tomorrow(for: trip, after: now)
        if let morning = tomorrow.trip, morning != trip {
            tripBeforeTomorrow = trip
            show(TripEnds(morning))
        }
        plan(from: min(tomorrow.start, plannableTimes.upperBound))
    }

    var isPlanningTomorrow: Bool { plannedStart == places.tomorrow(for: trip, after: now).start }

    var suggestedStart: Date { min(places.suggestedStart(for: trip, after: now), plannableTimes.upperBound) }
    var plannableTimes: ClosedRange<Date> { now...max(now, schedule.end) }

    /// Too far off for the Realtime Feed to say much about.
    func isAhead(_ option: Option) -> Bool { option.departure.timeIntervalSince(now) > 10_800 }

    func swap() { choose(ends.reversed) }

    func choose(_ ends: TripEnds) {
        followsLocation = false
        pickedAt = .now
        tripBeforeTomorrow = nil
        show(ends)
        if let trip { places.standIn(from: trip) }
    }

    func board(_ option: Option) {
        let isAboard = nearby?.option == option
        ride = preview(option)
        if isAboard { boarding = Boarding(.aboard) }
        nearby = nil
        chose()
        #if os(iOS)
        Task { await keepScheduleCurrent() }
        #endif
    }

    /// The Ride that following an Option would start. Following nothing: that's `board`.
    func preview(_ option: Option) -> Ride {
        nearby.flatMap { $0.option == option ? $0 : nil } ?? started(option)
    }

    private func started(_ option: Option) -> Ride {
        var ride = Ride(option)
        if let realtime { ride.update(from: realtime) }
        return ride
    }

    func endRide() {
        ride = nil
        chose()
    }

    private func endFinishedRide() {
        if let ride, now > journey(ride).arrival.addingTimeInterval(1_800) { self.ride = nil }
    }

    private func chose() {
        guard !isDemo else { return }
        let choice = Choice(ride, at: .now)
        keep(choice)
        link.send(choice)
    }

    private func keep(_ choice: Choice) {
        self.choice = choice
        UserDefaults.standard.set(try? JSONEncoder().encode(choice), forKey: Self.choiceKey)
    }

    /// You chose or ended a Ride on the other device.
    private func received(_ choice: Choice) {
        guard choice.replaces(self.choice) else { return }
        Debug.note("link", choice.ride == nil ? "\(WatchLink.otherDevice) ended the ride" : "\(WatchLink.otherDevice) chose a ride")
        keep(choice)
        now = .now
        nearby = nil
        ride = choice.ride
        endFinishedRide()
        if let legs = ride?.option.legs { show(TripEnds(from: legs[0].origin.id, to: legs[legs.count - 1].destination.id)) }
    }

    #if os(watchOS)
    /// The iPhone's Stand-in may be older than where the Watch is now.
    private func received(_ latest: Places) {
        var latest = latest
        if let position { latest.standIn(near: position, in: schedule, at: .now) }
        places = latest
    }
    #endif

    func station(_ id: Station.ID) -> String { schedule.station(id)?.name ?? "Unknown station" }

    private func show(_ ends: TripEnds) {
        guard ends != self.ends else { return }
        self.ends = ends
        nearby = nil
        refresh()
    }

    private func refresh() {
        if let start = plannedStart, start <= now { (plannedStart, tripBeforeTomorrow) = (nil, nil) }
        running = nil
        if let nearby, now.timeIntervalSince(nearbySeenAt) > Self.nearbyLifetime || now > nearby.arrival { self.nearby = nil }
        let listing = Schedule.listing(from: plannedStart ?? now)
        // Two hours back, so a Train running that late is still coming.
        let first = plannedStart ?? now.addingTimeInterval(-7_200)
        let options = trip.map { schedule.options(for: $0, leaving: first...listing.upperBound) } ?? []
        if let asOf = realtime?.asOf, now.timeIntervalSince(asOf) > Self.realtimeLifetime { realtime = nil }
        let outlooks = options.map { Outlook($0, realtime: realtime) }
        let isTooLate = { [self] (outlook: Outlook) in
            if outlook.hasLeft(at: now) { return true }
            // One you picked stays, as you may know better.
            guard plannedStart == nil, outlook.option != selected, outlook.option != ride?.option else { return false }
            return outlook.isOutOfReach(from: position, places: places, at: now)
        }
        tooLate = outlooks.filter(isTooLate)
        upcoming = outlooks.filter { !isTooLate($0) }
        if let selected, !upcoming.contains(where: { $0.option == selected }) { self.selected = nil }
    }

    /// Tells the widget only what it would show differently, because a new delay can come every second.
    private func shareWithWidget() {
        #if os(iOS)
        guard !isDemo else { return }
        let old = AppGroup.following, minutes = { (ride: Ride) in ride.arrival.time }
        guard old?.ride.option != ride?.option || old?.presence != boarding.presence || old.map({ minutes($0.ride) }) != ride.map(minutes) else { return }
        AppGroup.following = ride.map { Following(ride: $0, presence: boarding.presence) }
        WidgetCenter.shared.reloadAllTimelines()
        #endif
    }

    private func updateAlerts() {
        #if os(iOS)
        guard !isDemo else { return }
        alerts.update(ride, realtime: realtime, places: places, position: position)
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
