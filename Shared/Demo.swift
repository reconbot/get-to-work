import CommuteCore
import Foundation

/// `-demo <name>`: a fixed moment of the evening, for CI's screenshots.
enum Demo: String {
    case board, riding, nearby, change, subway, bus, cityBus = "city-bus", ahead, start, widget

    static var requested: Demo? { UserDefaults.standard.string(forKey: "demo").flatMap(Demo.init) }

    private static var isCanceled: Bool { UserDefaults.standard.bool(forKey: "canceled") || isSwitched }
    private static var isSwitched: Bool { UserDefaults.standard.bool(forKey: "switched") }

    /// Home for the evening, so there's nowhere to guess.
    private static var isAsking: Bool { UserDefaults.standard.bool(forKey: "asking") }

    private static let toWork = Trip(from: "27", to: Station.grandCentral)

    /// To the Financial District: a Train, then the subway.
    private static let bySubway = Trip(from: "27", to: "subway:229")

    /// To a street west of White Plains: a Train, then a bus.
    private static let byBus = Trip(from: Station.grandCentral, to: "bee-line:12")

    /// To York Avenue and 72nd: the subway, then a bus.
    private static let byCityBus = Trip(from: Station.grandCentral, to: "city-bus:402334")

    /// Public places in Tarrytown and Midtown, nobody's home or work.
    static func places(in schedule: Schedule) -> Places {
        func place(_ role: Place.Role, _ address: String, _ latitude: Double, _ longitude: Double, _ station: Station.ID, minutes: Double) -> Place {
            let station = schedule.station(station)!, here = Coordinate(latitude: latitude, longitude: longitude)
            var place = Place(role: role, address: address, coordinate: here, station: station)
            let corner = Coordinate(latitude: latitude, longitude: station.coordinate.longitude)
            place.walk = Walk(duration: minutes * 60, path: [here, corner, station.coordinate])
            return place
        }
        let others: [Spot] = isAsking ? [.station("74"), .station("subway:229")] : []
        return Places(saved: [.address(place(.home, "Warner Library", 41.0807, -73.8588, toWork.origin, minutes: 8)),
                              .address(place(.work, "Bryant Park", 40.7536, -73.9832, toWork.destination, minutes: 9))] + others)
    }

    /// A public place, and stations nobody lives at.
    func recents(in schedule: Schedule) -> Recents {
        let theater = Coordinate(latitude: 40.7805, longitude: -73.9812)
        let place = schedule.place(name: "Beacon Theatre", address: "2124 Broadway, New York", at: theater)
        return Recents([place.map(Recents.Item.passing), .station("74"), .station("subway:229")].compactMap(\.self))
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

    /// What the app starts with. The other launch arguments change one thing each: `-stale`, `-elsewhere`,
    /// `-later`, `-canceled`, and `-switched`, where the app has taken the next Train in its place.
    @MainActor func opening(in schedule: Schedule) -> (CommuteState, Forecasts, FeedCheck?) {
        let (now, ends, ride, realtime) = moment(in: schedule)
        let isStale = UserDefaults.standard.bool(forKey: "stale")
        var schedule = schedule
        schedule.asOf = now.addingTimeInterval(isStale ? -9 * 86_400 : -3_600)
        let presence: Boarding.Presence? = self == .riding && !Self.isCanceled ? (UserDefaults.standard.bool(forKey: "elsewhere") ? .elsewhere : .aboard) : nil
        var state = CommuteState(schedule: schedule, realtime: realtime, places: self == .start ? Places() : Self.places(in: schedule), ends: ends,
                                 ride: self == .nearby ? nil : ride, presence: presence, nearby: self == .nearby ? ride : nil, at: now)
        if Self.isSwitched, let ride, let realtime {
            state = CommuteState(schedule: schedule, places: state.places, ends: ends, at: now)
            state.follow(ride.option, at: now)
            state.received(realtime, at: now)
        }
        if self == .ahead { state.plan(from: state.suggestedStart, at: now) }
        return (state, forecasts(from: now), isStale ? FeedCheck(at: now, newest: realtime?.asOf) : nil)
    }

    @MainActor func moment(in schedule: Schedule) -> (Date, TripEnds, Ride?, Realtime?) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = Schedule.timeZone
        // A Wednesday, so the evening is a weekday's whenever this runs.
        let evening = calendar.nextDate(after: .now, matching: DateComponents(hour: 17, minute: 5, weekday: 4), matchingPolicy: .nextTime)!
        let home = Self.toWork.reversed
        switch self {
        case .board where Self.isAsking: return (evening, TripEnds(from: Self.toWork.origin, to: nil), nil, nil)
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
        // `opening` plans the next morning from here.
        case .ahead: return (evening, TripEnds(Self.toWork), nil, nil)
        case .subway: return (evening, TripEnds(Self.bySubway.reversed), nil, nil)
        case .bus: return (evening, TripEnds(Self.byBus), nil, nil)
        case .cityBus: return (evening, TripEnds(Self.byCityBus), nil, nil)
        case .change: return (evening, TripEnds(from: Self.toWork.origin, to: "116"), nil, nil)
        // A first launch, before it knows where you are.
        case .start: return (evening, Places().usualEnds, nil, nil)
        // WidgetGallery picks its own moments.
        case .widget: return (evening, TripEnds(home), nil, nil)
        // `opening` takes the Ride as only nearby.
        case .riding, .nearby:
            guard let option = schedule.options(for: home, leaving: evening...evening.addingTimeInterval(7_200))
                .first(where: { $0.legs[0].calls.count > 3 }) else { return (evening, TripEnds(home), nil, nil) }
            var ride = Ride(option)
            if Self.isCanceled {
                // Time still to choose another.
                let leg = option.legs[0], now = leg.departure.addingTimeInterval(-1_500)
                let key = Realtime.Key(train: leg.train, station: leg.origin.id, scheduled: leg.departure)
                return (now, TripEnds(home), ride, Realtime(asOf: now.addingTimeInterval(-20), calls: [key: .init(isCanceled: true)]))
            }
            // Four minutes late out of the first stop.
            let stop = option.legs[0].calls[1]
            let now = stop.departure.addingTimeInterval(240)
            // From where you are, so there's nothing to go by when that's somewhere else.
            if !UserDefaults.standard.bool(forKey: "elsewhere") { ride.observe(stop.station.coordinate, at: now) }
            return (now, TripEnds(home), ride, nil)
        }
    }
}
