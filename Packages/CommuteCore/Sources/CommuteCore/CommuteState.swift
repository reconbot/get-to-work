import Foundation

/// What the apps show, and every rule that changes it: the Trip, its Options around now, and the Ride
/// you're on. Tell it what happened and when, then read what to show. It does nothing else: the apps
/// compare it before and after, to save, alert and tell the other device.
///
/// `at time` is always the real time. `now` is the minute on screen, which can trail it.
public struct CommuteState: Sendable {
    /// Always on the device, so it's there with no connection.
    public private(set) var schedule: Schedule
    /// The last the Realtime Feed said, or nil once that's too old to act on.
    public private(set) var realtime: Realtime?
    /// Where the Trains are from and to, as far as it's known.
    public private(set) var ends: TripEnds
    public var trip: Trip? { ends.trip }
    public private(set) var places: Places
    public private(set) var now: Date

    public private(set) var ride: Ride? {
        didSet { if ride?.option != oldValue?.option { boarding = Boarding() } }
    }
    private var boarding: Boarding
    /// Whether you're on the Ride's Train, as far as this device can tell.
    public var presence: Boarding.Presence? { boarding.presence }
    /// Where `ride` came from, here or on the other device. It outlasts a Ride that ends by itself,
    /// so the other device can't bring that one back.
    public private(set) var choice: Choice?
    /// The Option you seem to be on, before you've chosen one. Following it makes it the Ride.
    public private(set) var nearby: Ride?
    private var nearbySeenAt = Date.distantPast
    private var lookedAt = Date.distantPast
    /// Every Train that may be running on the Trip, either way. Nil until a position needs it.
    private var running: [Outlook]?
    /// Options that take too long to find for the main actor. Run it elsewhere, then call `found`.
    public struct Search: Sendable, Equatable {
        public let trip: Trip
        /// Every Station to walk to or from, with the Trip's own among them.
        public let reach: Reaches
        public let window: ClosedRange<Date>
        /// Counts the Schedules received, so an answer from an older one is told apart.
        fileprivate let edition: Int

        /// Its answer does for `other` too, but perhaps for other times.
        public func isLike(_ other: Search) -> Bool {
            trip == other.trip && edition == other.edition && reach.isLike(other.reach)
        }

        public func options(in schedule: Schedule) -> [Option] {
            guard reach.hasChoice else { return schedule.options(for: trip, leaving: window) }
            // Its window is for when you set out.
            let setOut = window.lowerBound.addingTimeInterval(-reach.longestWalk)...window.upperBound
            return schedule.connections(from: reach.starts, to: reach.ends, leaving: setOut).filter { window.contains($0.departure) }
        }
    }

    /// The Search the list is waiting for, if any. Until it's done, the list shows what the last one found.
    public private(set) var search: Search?
    private var searched: (search: Search, options: [Option])?
    private var edition = 0
    /// Where you asked to go, or nil to leave that to where you are and the Usual Trip.
    public private(set) var destinationPick: Spot?
    /// Where you asked to start from, or nil for where you are.
    public private(set) var startPick: Spot?
    /// The next Journeys of your Routine. Each starts by itself, if the app is open when it's time.
    public private(set) var routineJourneys: [RoutineJourney] = []
    /// The one of those that decides where the list goes, while you've picked nothing.
    private(set) var expected: RoutineJourney?

    /// What you last picked, here or on the other device. It outlasts the pick.
    public internal(set) var picks: Picks?
    /// On the Watch, where the iPhone expects you to be going. It stands in while the Watch can't tell where you are.
    var told: [ExpectedTrip] = []
    private var shownTold: TripEnds?
    /// The Watch has only the Trains the iPhone gave it, which say nothing about the Stations around you. So the iPhone
    /// decides where you're going from, and the Watch takes its answer.
    let asksIPhone: Bool

    private var tooLate: [Outlook] = []
    /// The last Options to have gone or be out of reach, then those you can still catch.
    public var earlier: [Outlook] { tooLate.filter { $0.option != nearby?.option }.suffix(2) }
    public private(set) var upcoming: [Outlook] = []
    /// While there's nowhere to go yet, the next Trains from the Stations around you.
    public private(set) var departures: [StationDepartures] = []
    /// The Option you made the large one in the list, or nil to leave that to the next Train.
    public private(set) var selected: Option?
    private var selectedAt = Date.distantPast
    /// The time you're planning from, or nil for now.
    public private(set) var plannedStart: Date?
    private var plannedAt = Date.distantPast
    /// The Trip shown before planning tomorrow turned it round, to go back to with now.
    private var tripBeforeTomorrow: TripEnds?

    /// Cleared by a swap or a Station pick, so a position fix doesn't undo it.
    private(set) var followsLocation = true
    /// When you last picked the Stations. For a while after, coming back doesn't replace them with the nearest.
    private(set) var pickedAt = Date.distantPast
    /// Until then a better fix may still change the Stand-in: the first can be a Station or two off.
    private var settlesUntil = Date.distantPast
    /// The last good position, for whether you're already on your way.
    private var lastFix: Fix?
    private var checkedAt = Date.distantPast

    /// Coming back later than this, you want the next Train again and not the plan, or the one you selected.
    static let planLifetime: TimeInterval = 3_600
    static let pickLifetime: TimeInterval = 3_600
    /// Outlasts a stop between Stations, or a tunnel.
    static let nearbyLifetime: TimeInterval = 300
    static let positionLifetime: TimeInterval = 600
    /// Long enough to look back at why your Train changed.
    static let newsLifetime: TimeInterval = 180
    /// Moving less than this, in metres, changes no Walk by much more than half a minute.
    private static let steps = 50.0
    /// In metres a second. Faster than this you're in something.
    static let walkingPace = 3.0

    /// `ends` are the usual ones unless given.
    public init(schedule: Schedule, realtime: Realtime? = nil, places: Places = Places(), ends: TripEnds? = nil, ride: Ride? = nil,
                presence: Boarding.Presence? = nil, choice: Choice? = nil, nearby: Ride? = nil, asksIPhone: Bool = false, at now: Date) {
        self.schedule = schedule
        self.asksIPhone = asksIPhone
        self.realtime = realtime
        self.places = places
        self.ends = ends ?? places.lastGuess(from: .unknown, at: now)
        self.ride = ride
        self.choice = choice
        self.nearby = nearby
        self.now = now
        boarding = Boarding(presence)
        if nearby != nil { nearbySeenAt = now }
        refresh(at: now)
    }

    // MARK: - Time and data

    public mutating func tick(to time: Date) {
        now = time
        endFinishedRide()
        switchRide(at: time)
        startDueJourney(at: time)
        guessAgain(at: time)
        refresh(at: time)
    }

    /// The Realtime Feeds that `liveFeeds` asks for, as one.
    public mutating func received(_ latest: Realtime, at time: Date) {
        realtime = latest
        ride?.update(from: latest)
        nearby?.update(from: latest)
        now = time
        switchRide(at: time)
        refresh(at: time)
    }

    public mutating func received(_ latest: Schedule, at time: Date) {
        schedule = latest
        edition += 1
        refresh(at: time)
    }

    /// You chose or ended a Ride on the other device. An older choice than the last changes nothing.
    public mutating func received(_ latest: Choice, at time: Date) {
        if latest.endsNews(of: choice) {
            choice?.newsEnds = latest.newsEnds
            now = time
        }
        guard latest.replaces(choice) else { return }
        choice = latest
        now = time
        nearby = nil
        ride = latest.ride
        endFinishedRide()
        if let ride { showTrip(of: ride.option, at: time) }
    }

    /// From the iPhone, whose Stand-in may be older than where the Watch is now.
    public mutating func received(_ latest: Places, at time: Date) {
        var latest = latest
        if !asksIPhone, let position = position(at: time) { latest.standIn(near: position, in: schedule, at: time) }
        change(latest, at: time)
    }

    public mutating func change(_ latest: Places, at time: Date) {
        let old = places
        places = latest
        // Only this device knows.
        places.here = old.here
        // A Stand-in that changes under a Trip you picked leaves it alone.
        let hasMoved = places.saved.map(places.station) != old.saved.map(old.station)
        if places.usualEnds != old.usualEnds, hasMoved || followsLocation && !hasPicks {
            (destinationPick, startPick) = (nil, nil)
            show(guess(at: time), at: time)
        }
    }

    // MARK: - Where you are

    /// The last good position, while it still says where you are.
    public func position(at time: Date) -> Coordinate? {
        lastFix.flatMap { time.timeIntervalSince($0.time) < Self.positionLifetime ? $0.coordinate : nil }
    }

    /// You're out of the door and heading for the Ride's first Train. False when your position doesn't say.
    public func hasSetOff(at time: Date) -> Bool {
        guard let ride, let position = position(at: time), case .waiting = ride.progress(at: time),
              let start = Plan(ride, realtime: realtime, places: places).start else { return false }
        return start.isBehind(position, headingFor: ride.option.legs[0].origin, by: Plan.End.outOfTheDoor)
    }

    /// The app came back to the screen: you may have reached the other end since.
    public mutating func returned(at time: Date) {
        followsLocation = true
        if ride == nil, position(at: time) == nil { places.here = nil }
        if plannedStart != nil, time.timeIntervalSince(plannedAt) > Self.planLifetime { plan(from: nil, at: time) }
        if time.timeIntervalSince(selectedAt) > Self.planLifetime { selected = nil }
        if hasPicks, time.timeIntervalSince(pickedAt) > Self.pickLifetime { pick(nil, from: nil, at: time) }
    }

    /// `isFirst` marks the first fix since the app came to the screen, which picks the Trip's direction.
    public mutating func located(at fix: Fix, isFirst: Bool, at time: Date) {
        guard fix.coordinate.isSound else { return }
        if fix.accuracy <= 100 {
            let wasLost = position(at: time) == nil
            lastFix = fix
            // On your way, a Train that looked out of reach may not be.
            let isElsewhere = noteWhereYouAre(fix)
            if wasLost || isElsewhere { refresh(at: time) }
        }
        if let ride {
            observe(fix, on: ride)
            // Fixes come every second, and what's next takes a search.
            if time.timeIntervalSince(checkedAt) >= 15 { switchRide(at: time) }
            return
        }
        if isFirst {
            startDueJourney(at: time)
            if ride != nil { return }
        }
        // Fixes come every second, and a Train doesn't change that fast.
        guard plannedStart == nil, isFirst || fix.time.timeIntervalSince(lookedAt) >= 5 else { return }
        lookedAt = fix.time
        if isFirst { settlesUntil = places[.home] == nil ? fix.time.addingTimeInterval(30) : fix.time }
        if findNearby(fix, at: time) {
            settlesUntil = .distantPast
        } else if fix.time <= settlesUntil || trip == nil, followsLocation || hasPicks, nearby == nil {
            start(near: fix.coordinate, at: time)
            if fix.accuracy <= 200 { settlesUntil = .distantPast }
        }
    }

    /// For the Walk from there. On a Journey it stays where you set out, or the Leave-by time would run ahead of
    /// you. In a car or on a Train there's no Walk to time. True when it's news.
    private mutating func noteWhereYouAre(_ fix: Fix) -> Bool {
        guard ride == nil else { return false }
        let here = isMoving ? nil : fix.coordinate
        if let here, let last = places.here, last.metres(to: here) < Self.steps { return false }
        guard here != places.here else { return false }
        places.here = here
        return true
    }

    /// Finds whether you're on the Ride's Train, and by GPS how late it is. Not from where you are when
    /// that's somewhere else: standing at a Station it has left would count as running later and later.
    private mutating func observe(_ fix: Fix, on ride: Ride) {
        boarding.update(fix, on: ride, realtime: realtime, in: schedule)
        if boarding.measuresDelay(fix, of: ride) { self.ride?.observe(fix.coordinate, at: fix.time) }
    }

    private mutating func start(near location: Coordinate, at time: Date) {
        guard !asksIPhone else { return }
        expected = expectedJourney(at: time)
        if hasPicks || expected != nil { return showPicks(at: time) }
        if let trip, time.timeIntervalSince(pickedAt) < Self.pickLifetime {
            return show(TripEnds(trip.starting(near: location, in: schedule)), at: time)
        }
        places.standIn(near: location, in: schedule, at: now)
        show(guess(at: time), at: time)
    }

    private mutating func findNearby(_ fix: Fix, at time: Date) -> Bool {
        // For the others it would take a long search, and in a tunnel there's no position to go by.
        guard let trip, !trip.needsConnections else { return false }
        let candidates = running ?? [trip, trip.reversed].flatMap {
            schedule.options(for: $0, leaving: now.addingTimeInterval(-10_800)...now)
        }.map { Outlook($0, realtime: realtime) }
        running = candidates
        guard let option = candidates.nearby(to: fix, realtime: realtime, in: schedule) else { return false }
        if option.legs[0].origin.id != trip.origin {
            // Past half way the nearer Station is the one you're going to, so the Train knows better.
            guard followsLocation, !hasPicks else { return false }
            show(TripEnds(trip.reversed), at: time)
        }
        if nearby?.option != option { nearby = Ride(following: option, realtime: realtime) }
        nearby?.observe(fix.coordinate, at: fix.time)
        nearbySeenAt = fix.time
        return true
    }

    // MARK: - What you do

    /// Follows nothing: that's `follow`.
    public mutating func select(_ option: Option, at time: Date) {
        selected = option
        selectedAt = time
    }

    /// Lists the Trains from `start` on, or from now.
    public mutating func plan(from start: Date?, at time: Date) {
        plannedStart = start
        plannedAt = time
        if start == nil, let trip = tripBeforeTomorrow {
            tripBeforeTomorrow = nil
            show(trip, at: time)
        }
        refresh(at: time)
    }

    /// Tomorrow morning's Trains, to work even if tonight's list is the way home.
    public mutating func planTomorrow(at time: Date) {
        let tomorrow = places.tomorrow(for: trip, after: now)
        if !hasPicks, let morning = tomorrow.trip, morning != trip {
            tripBeforeTomorrow = ends
            show(TripEnds(morning), at: time)
        }
        plan(from: min(tomorrow.start, plannableTimes.upperBound), at: time)
    }

    public var isPlanningTomorrow: Bool { plannedStart == places.tomorrow(for: trip, after: now).start }
    public var suggestedStart: Date { min(places.suggestedStart(for: trip, after: now), plannableTimes.upperBound) }
    public var plannableTimes: ClosedRange<Date> { now...max(now, schedule.end) }

    /// Lists the Trains to somewhere you picked, or with nil to where the app would guess. Starts no Journey.
    public mutating func go(to spot: Spot?, at time: Date) {
        // Going to where you'd start turns the Trip round.
        let turns = spot.map(places.station) != nil && spot.map(places.station) == startPick.map(places.station)
        go(to: spot, from: turns ? destination : startPick, at: time)
    }

    /// Starts from somewhere you picked, or with nil from where you are.
    public mutating func start(from spot: Spot?, at time: Date) {
        let turns = spot.map(places.station) != nil && spot.map(places.station) == ends.destination
        go(to: turns ? origin : destinationPick ?? (spot == nil ? nil : destination), from: spot, at: time)
    }

    public mutating func swap(at time: Date) {
        guard hasPicks else { return choose(ends.reversed, at: time) }
        go(to: origin, from: destination, at: time)
    }

    private mutating func go(to destination: Spot?, from start: Spot?, at time: Date) {
        pick(destination, from: start, at: time)
        picks = Picks(destination: destination, start: start, ends: nil, madeAt: time)
    }

    mutating func pick(_ destination: Spot?, from start: Spot?, at time: Date) {
        (destinationPick, startPick) = (destination, start)
        pickedAt = time
        tripBeforeTomorrow = nil
        followsLocation = !hasPicks
        showPicks(at: time)
        if !hasPicks { pickedAt = .distantPast } else if let trip { places.standIn(from: trip) }
    }

    /// What your Routine still has today, or else home or work.
    private func guess(at time: Date) -> TripEnds {
        // With a position both devices come to the same answer.
        if asksIPhone || position(at: time) == nil, let told = told.current(at: time)?.ends { return told }
        return guess(at: time, expecting: expected, from: position(at: time)) { startingStation(to: $0, at: time) }
    }

    /// `start` finds the Station to leave from for one, which takes a search.
    func guess(at time: Date, expecting expected: RoutineJourney?, from position: Coordinate?, start: (Station.ID) -> Station.ID?) -> TripEnds {
        if let expected {
            let destination = places.station(for: expected.destination)
            let origin = start(destination) ?? places.station(for: expected.start)
            if origin != destination { return TripEnds(from: origin, to: destination) }
        }
        let whereabouts = places.whereabouts(at: position, in: schedule)
        var last = places.lastGuess(from: whereabouts, at: time)
        if whereabouts == .elsewhere, let home = last.destination, let origin = start(home) { last.origin = origin }
        return last
    }

    /// Time alone can change the guess. It leaves a list you've done something with alone.
    private mutating func guessAgain(at time: Date) {
        let latest = expectedJourney(at: time), latestTold = told.current(at: time)?.ends
        guard latest != expected || latestTold != shownTold else { return }
        (expected, shownTold) = (latest, latestTold)
        guard followsLocation, !hasPicks, plannedStart == nil, selected == nil, ride == nil, nearby == nil else { return }
        showPicks(at: time)
    }

    private mutating func showPicks(at time: Date) {
        let guess = guess(at: time)
        let destination = destinationPick.map(places.station) ?? guess.destination
        var origin = startPick.map(places.station)
        if origin == nil {
            origin = destinationPick == nil ? guess.origin : destination.flatMap { startingStation(to: $0, at: time) }
                ?? [guess.origin, guess.destination].compactMap(\.self).first { $0 != destination }
        }
        keepPicked()
        show(TripEnds(from: origin, to: destination), at: time)
        // The same Stations can stand for another address, with another Walk.
        refresh(at: time)
    }

    /// The addresses you picked, and those your Ride is still from or to.
    private mutating func keepPicked() {
        let picks = (hasPicks ? [destinationPick, startPick] : [expected?.destination, expected?.start]).compactMap(\.self)
        let addresses = picks.compactMap { if case .address(let place) = $0 { place } else { nil } }
        let stations = Set(picks.map(places.station))
        let ridden = [ride?.option.legs.first?.origin, ride?.option.legs.last?.destination].compactMap(\.self)
        places.picked = addresses + places.picked.filter { old in
            ridden.contains { old.using($0) != nil } && !stations.contains(old.station) && !addresses.contains { $0.isSameAddress(as: old) }
        }
        places.pickedStations = Set(picks.compactMap { if case .station(let id) = $0 { id } else { nil } })
            .union(places.pickedStations.intersection(ridden.map(\.id)))
    }

    /// Apple Maps has timed the Walk to an address you picked.
    public mutating func measured(_ walk: Walk, to place: Place, at time: Date) {
        guard let index = places.picked.firstIndex(of: place) else { return }
        places.picked[index].walk = walk
        let timed = Spot.address(places.picked[index])
        if destinationPick == .address(place) { destinationPick = timed }
        if startPick == .address(place) { startPick = timed }
        refresh(at: time)
    }

    /// You swapped the Stations, or picked both.
    public mutating func choose(_ ends: TripEnds, at time: Date) {
        (destinationPick, startPick) = (nil, nil)
        followsLocation = false
        pickedAt = time
        tripBeforeTomorrow = nil
        keepPicked()
        show(ends, at: time)
        if let trip { places.standIn(from: trip) }
        picks = Picks(destination: nil, start: nil, ends: ends, madeAt: time)
    }

    public mutating func expect(_ journeys: [RoutineJourney], at time: Date) {
        routineJourneys = journeys
        startDueJourney(at: time)
        guessAgain(at: time)
    }

    /// You're not going this time.
    public mutating func skip(_ journey: RoutineJourney, at time: Date) {
        if let destinationPick, destinationPick.isSame(as: journey.destination) { go(to: nil, from: nil, at: time) }
        expect(routineJourneys.filter { $0.id != journey.id }, at: time)
    }

    private mutating func startDueJourney(at time: Date) {
        guard let journey = dueJourney(at: time) else { return }
        expected = journey
        showTrip(of: journey.option, at: time)
        follow(journey.option, at: time)
    }

    public mutating func follow(_ option: Option, at time: Date) {
        let isAboard = nearby?.option == option
        ride = Ride(following: option, nearby: nearby, realtime: realtime)
        if isAboard { boarding = Boarding(.aboard) }
        nearby = nil
        choice = Choice(ride, at: time)
    }

    public mutating func endRide(at time: Date) {
        ride = nil
        choice = Choice(nil, at: time)
    }

    // MARK: -

    private mutating func endFinishedRide() {
        if let ride, now > Plan(ride, realtime: realtime, places: places).arrival.addingTimeInterval(1_800) { self.ride = nil }
    }

    /// Puts the next Train you can make in place of one you can't.
    private mutating func switchRide(at time: Date) {
        checkedAt = time
        guard let ride, let choice, let (new, change) = switched(ride, chosenAt: choice.madeAt, at: time) else { return }
        let presence = change.leg > 0 && change.reason != .missed ? presence : nil
        self.ride = new
        boarding = Boarding(presence)
        self.choice = Choice(new, at: time, switched: change)
    }

    /// The Ride took another's place, until you've read so or you're on the Train that's new.
    public var recentSwitch: Switch? {
        guard let ride, let change = choice?.switched, choice?.ride?.option == ride.option else { return nil }
        if let ends = choice?.newsEnds, now >= ends { return nil }
        return now < ride.expected(ride.option.legs[change.leg].calls[0], leg: change.leg).departure ? change : nil
    }

    /// `recentSwitch` is on screen. Seeing it again doesn't keep it for longer.
    public mutating func sawSwitch(at time: Date) {
        guard recentSwitch != nil, choice?.newsEnds == nil else { return }
        choice?.newsEnds = time.addingTimeInterval(Self.newsLifetime)
    }

    public mutating func clearSwitch(at time: Date) {
        guard recentSwitch != nil else { return }
        choice?.newsEnds = time
        now = time
    }

    var isMoving: Bool { lastFix?.speed ?? 0 > Self.walkingPace }

    /// What you picked gives way to a Trip that's another.
    private mutating func showTrip(of option: Option, at time: Date) {
        let ends = TripEnds(from: option.legs[0].origin.id, to: option.legs[option.legs.count - 1].destination.id)
        // It's already one of those for the Trip on screen.
        if trip.map({ reach(of: $0, at: time) })?.covers(option) == true { return }
        if ends != self.ends { (destinationPick, startPick) = (nil, nil) }
        keepPicked()
        show(ends, at: time)
    }

    private mutating func show(_ ends: TripEnds, at time: Date) {
        guard ends != self.ends else { return }
        self.ends = ends
        nearby = nil
        refresh(at: time)
    }

    /// The Trip the iPhone shows. The list is drawn again by what brought it.
    mutating func adopt(_ ends: TripEnds) {
        guard ends != self.ends else { return }
        self.ends = ends
        nearby = nil
    }

    func search(_ trip: Trip, _ reach: Reaches, from start: Date, to end: Date) -> Search {
        Search(trip: trip, reach: reach, window: start...end, edition: edition)
    }

    private mutating func refresh(at time: Date) {
        if let start = plannedStart, start <= now { (plannedStart, tripBeforeTomorrow) = (nil, nil) }
        running = nil
        if let nearby, now.timeIntervalSince(nearbySeenAt) > Self.nearbyLifetime || now > nearby.arrival { self.nearby = nil }
        var listed: [Option] = []
        search = nil
        if let trip {
            listed = options(for: trip, at: time)
        }
        if let asOf = realtime?.asOf, now.timeIntervalSince(asOf) > Realtime.lifetime { realtime = nil }
        let position = position(at: time)
        tooLate = []
        upcoming = []
        for outlook in listed.map({ Outlook($0, realtime: realtime) }) {
            if isTooLate(outlook, from: position) { tooLate.append(outlook) } else { upcoming.append(outlook) }
        }
        departures = departures(from: position)
        if let selected, !upcoming.contains(where: { $0.option == selected }) { self.selected = nil }
    }

    /// At the Station you'd start from and the others around you, while there's no destination.
    private func departures(from position: Coordinate?) -> [StationDepartures] {
        guard ends.destination == nil, let origin = ends.origin else { return [] }
        let reaches = StationDepartures.worthListing(schedule.reach(around: origin, places: places, position: position, isPicked: startPick?.isStation == true).reaches)
        let options = schedule.departures(from: reaches.map(\.station), after: plannedStart ?? now, lookingBack: plannedStart == nil ? Outlook.mostLate : 0)
        return zip(reaches, options).compactMap { reach, options in
            guard let station = schedule.station(reach.station) else { return nil }
            let outlooks = options.map { Outlook($0, realtime: realtime) }.filter { !isTooLate($0, from: position) }
            let ways = Departures.byDirection(outlooks, most: reach.station == origin ? 3 : 2)
            return ways.isEmpty ? nil : StationDepartures(station: station, walk: reach.walk, ways: ways)
        }
    }

    /// The Trip's own Trains are there at once, for days ahead. What other Stations nearby offer for the next
    /// hours joins them when a Search has found it. A Trip that needs connections has only the Search.
    private mutating func options(for trip: Trip, at time: Date) -> [Option] {
        let reach = reach(of: trip, at: time)
        let own = trip.needsConnections ? [] : schedule.options(for: trip, leaving: plannedStart.map { Schedule.listing(from: $0, for: trip) } ?? Schedule.listingWithLate(from: now, for: trip))
        guard trip.needsConnections || reach.hasChoice else { return own }
        let window = (plannedStart ?? now.addingTimeInterval(-1_800))...(plannedStart ?? now).addingTimeInterval(Schedule.searchedAhead)
        // It covers an hour more than the list, so it's repeated hourly rather than every minute.
        let wanted = search(trip, reach, from: window.lowerBound, to: window.upperBound.addingTimeInterval(3_600))
        let last = searched?.search
        if last?.isLike(wanted) != true || last?.window.contains(window.lowerBound) != true || last?.window.contains(window.upperBound) != true { search = wanted }
        guard let searched, searched.search.trip == trip, searched.search.reach.ends == reach.ends else { return own }
        let found = searched.options.filter { window.contains($0.departure) }
        guard !trip.needsConnections else { return found }
        return (own + searched.search.reach.betterThan(own, among: found, realtime: realtime)).sorted { ($0.departure, $0.arrival) < ($1.departure, $1.arrival) }
    }

    /// Passes over the answer to a Search it's no longer waiting for.
    public mutating func found(_ options: [Option], for done: Search, at time: Date) {
        guard let search, done.isLike(search) else { return }
        searched = (done, options)
        refresh(at: time)
    }

    /// The Realtime Feeds with the Trains on screen, and the ones you follow.
    public var liveFeeds: Set<LiveFeed> {
        let options = [ride, nearby].compactMap { $0?.option } + earlier.map(\.option) + upcoming.prefix(8).map(\.option)
            + departures.flatMap(\.ways).flatMap(\.outlooks).map(\.option)
        return LiveFeed.covering(options)
    }

    private func isTooLate(_ outlook: Outlook, from position: Coordinate?) -> Bool {
        if outlook.hasLeft(at: now) { return true }
        // One you picked stays, as you may know better.
        guard plannedStart == nil, outlook.option != selected, outlook.option != ride?.option else { return false }
        if outlook.isOutOfReach(from: position, places: places, at: now) { return true }
        // Of several Stations around you, the nearest may not be the one it leaves from.
        guard let position, let walk = searched?.search.reach.from.map({ _ in Walk.estimated(from: position, to: outlook.option.legs[0].origin.coordinate) }) else { return false }
        return outlook.option.legs[0].origin.id != trip?.origin && outlook.departure.timeIntervalSince(now) < walk.duration
    }

    /// Not every Train listed leaves from the Trip's own Station, so each has to say where from.
    public var hasOtherStarts: Bool { upcoming.contains { $0.option.legs[0].origin.id != trip?.origin } }
}

extension Ride {
    /// The Ride that following `option` would start. It takes over what `nearby` has measured of the same Option.
    public init(following option: Option, nearby: Ride? = nil, realtime: Realtime?) {
        if let nearby, nearby.option == option {
            self = nearby
        } else {
            self.init(option)
            if let realtime { update(from: realtime) }
        }
    }
}
