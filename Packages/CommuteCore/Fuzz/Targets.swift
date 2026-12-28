import Foundation

/// What libFuzzer calls. Each target is one way into the app, and `FUZZ_TARGET` picks it (scripts/fuzz.sh).
@_cdecl("LLVMFuzzerTestOneInput")
public func fuzz(_ start: UnsafePointer<UInt8>, _ count: Int) -> CInt {
    let bytes = [UInt8](UnsafeBufferPointer(start: start, count: count))
    Targets.current(bytes)
    return 0
}

enum Targets {
    nonisolated(unsafe) static let all: [String: ([UInt8]) -> Void] = [
        "realtime": realtime, "trains": trains, "schedule": schedule, "columns": columns, "gtfs": gtfs, "weather": weather, "saved": saved, "taps": taps, "crash-report": crashReport,
    ]
    nonisolated(unsafe) static let current = all[ProcessInfo.processInfo.environment["FUZZ_TARGET"] ?? ""]!

    // MARK: What there is to damage

    private static let fixtures = URL(fileURLWithPath: ProcessInfo.processInfo.environment["FUZZ_FIXTURES"]!)
    private static func read(_ folder: String, _ system: System) -> Schedule { try! Schedule(gtfs: fixtures.appendingPathComponent(folder), of: system) }
    static let railroad = read("gtfs", .metroNorth), subway = read("subway", .subway), lirr = read("lirr", .lirr), beeLine = read("bee-line", .beeLine), cityBus = read("city-bus", .cityBus)
    static let whole: Schedule = {
        var whole = try! Schedule(merging: [railroad, lirr, subway, beeLine, cityBus])
        whole.asOf = morning
        return whole
    }()
    private static let feed = try! Data(contentsOf: fixtures.appendingPathComponent("realtime.pb"))
    private static func time(_ day: Int, _ hour: Int, _ minute: Int) -> Date {
        Schedule.calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }
    static let morning = time(23, 6, 40), afternoon = time(23, 16, 5), evening = time(23, 17, 0)

    static let places: Places = {
        func place(_ role: Place.Role, _ station: Station.ID) -> Spot {
            let station = whole.station(station)!
            return .address(Place(role: role, address: "1 \(role.name) St", coordinate: Coordinate(latitude: station.coordinate.latitude + 0.004, longitude: station.coordinate.longitude), station: station))
        }
        var places = Places(saved: [place(.home, "74"), place(.work, "1"), .station("116")])
        places.rename(.station("116"), to: "The shore")
        return places
    }()
    private static let trips = [Trip(from: "74", to: "1"), Trip(from: "1", to: "116"), Trip(from: "74", to: "116"), Trip(from: "subway:418", to: "subway:631"), Trip(from: "subway:418", to: "74"), Trip(from: "bee-line:39", to: "bee-line:2"), Trip(from: "city-bus:1001", to: "city-bus:1005")]
    private static let options = trips.flatMap { trip in [morning, evening].flatMap { whole.options(for: trip, leaving: $0.addingTimeInterval(-3_600)...$0.addingTimeInterval(7_200)).prefix(2) } }

    private static func state(_ schedule: Schedule, _ realtime: Realtime?, _ places: Places = places, _ ride: Ride? = nil, at now: Date) -> CommuteState {
        CommuteState(schedule: schedule, realtime: realtime, places: places, ride: ride, at: now)
    }

    // MARK: From a server

    /// The first byte picks the Feed, and the rest is what the server sent.
    static func realtime(_ bytes: [UInt8]) {
        guard let first = bytes.first else { return }
        let feed = [LiveFeed.metroNorth, .lirr, .numbers, .beeLine][Int(first % 4)]
        guard let realtime = try? Realtime(feed: Data(bytes.dropFirst()), from: feed, in: whole) else { return }
        use(realtime)
    }

    /// A Feed about Trains that do run, with times, days and places that can't be.
    static func trains(_ bytes: [UInt8]) {
        var bytes = Bytes(bytes)
        func varint(_ value: UInt64) -> Data {
            var value = value, data = Data()
            while value > 127 { data.append(UInt8(value & 127 | 128)); value >>= 7 }
            return data + [UInt8(value)]
        }
        func field(_ number: UInt64, _ value: UInt64) -> Data { varint(number << 3) + varint(value) }
        func field(_ number: UInt64, _ value: Data) -> Data { varint(number << 3 | 2) + varint(UInt64(value.count)) + value }
        func float(_ number: UInt64, _ value: Double) -> Data { varint(number << 3 | 5) + withUnsafeBytes(of: Float(value).bitPattern.littleEndian) { Data($0) } }
        /// Usually `value`, or a few minutes from it.
        func time(_ value: Double) -> Int64 {
            let number = bytes.byte() % 8 == 0 ? bytes.number() : value
            return switch bytes.byte() % 8 {
            case 0: number.isNaN ? 0 : Int64(max(-9.2e18, min(9.2e18, number)))
            case 1: bytes.pick([.min, .max, 0, -1, 1 << 53, 1 << 62])
            case 2, 3: Int64(value) + Int64(bytes.byte()) * 30 - 1_800
            default: Int64(value)
            }
        }
        let feed = bytes.pick([LiveFeed.metroNorth, .lirr, .numbers, .beeLine])
        let mine = options.flatMap(\.legs).filter { $0.system == feed.system }
        var file = field(1, field(3, UInt64(bitPattern: time(bytes.pick([morning, afternoon, evening]).timeIntervalSince1970))))
        for leg in mine.prefix(1 + Int(bytes.byte()) % 6) {
            let id = feed == .lirr ? "GO103_26_\(leg.train)" : leg.train
            let trip = field(1, Data(id.utf8)) + field(3, Data((bytes.byte() % 8 == 0 ? bytes.string() : "20261223").utf8)) + field(4, bytes.byte() % 8 == 0 ? 3 : 0)
            var update = field(1, trip)
            for call in leg.calls where bytes.byte() % 8 > 0 {
                func event(_ date: Date) -> Data {
                    let delay = time(0)
                    return field(1, UInt64(bitPattern: delay)) + field(2, UInt64(bitPattern: feed == .metroNorth ? Int64(date.timeIntervalSince1970) &+ delay : time(date.timeIntervalSince1970)))
                }
                let station = call.station.id.split(separator: ":").last! + (feed.system == .subway ? "N" : "")
                let extra = field(1, Data((bytes.byte() % 4 == 0 ? bytes.string() : "").utf8)) + field(2, Data((bytes.byte() % 4 == 0 ? bytes.string() : "").utf8))
                update += field(2, field(2, event(call.arrival)) + field(3, event(call.departure)) + field(4, Data(station.utf8)) + field(1005, extra))
            }
            let near = leg.origin.coordinate
            let position = float(1, bytes.byte() % 4 == 0 ? bytes.number() : near.latitude) + float(2, bytes.byte() % 4 == 0 ? bytes.number() : near.longitude)
            file += field(2, field(1, Data(leg.train.utf8)) + field(3, update) + field(4, field(1, trip) + field(2, position)))
        }
        if let realtime = try? Realtime(feed: file, from: feed, in: whole) { use(realtime) }
    }

    static func use(_ realtime: Realtime, in schedule: Schedule = whole) {
        var feeds = LiveFeeds()
        feeds.received(realtime, from: .metroNorth)
        for (now, trip) in [(morning, trips[0]), (afternoon, trips[1]), (evening, trips[4])] {
            var state = CommuteState(schedule: schedule, places: places, ends: TripEnds(trip), at: now)
            state.received(realtime, at: now)
            if let option = state.upcoming.first?.option { state.follow(option, at: now) }
            Exercise.all(state)
            state.received(realtime, at: now.addingTimeInterval(1_200))
            Exercise.all(state)
        }
    }

    /// A packed Schedule with any bytes at all.
    static func schedule(_ bytes: [UInt8]) { if let schedule = try? Schedule(packed: Data(bytes)) { use(schedule) } }

    /// A packed Schedule that's whole but for a few values.
    static func columns(_ bytes: [UInt8]) {
        var bytes = Bytes(bytes)
        var packed = try! PropertyListDecoder().decode(Schedule.Packed.self, from: whole.packed())
        for _ in 0...(bytes.byte() % 4) { damage(&packed, &bytes) }
        guard let data = try? PropertyListEncoder().encode(packed), let schedule = try? Schedule(packed: data) else { return }
        use(schedule)
    }

    private static func damage(_ packed: inout Schedule.Packed, _ bytes: inout Bytes) {
        func column(_ data: inout Data) {
            guard !data.isEmpty else { data = Data([bytes.byte(), bytes.byte()]); return }
            let index = data.startIndex + bytes.index(data.count)
            switch bytes.byte() % 8 {
            case 0: data = Data()
            case 1: data = data.prefix(upTo: index)
            case 2: data += data
            case 3: for offset in index..<min(index + 4, data.endIndex) { data[offset] = 0xFF }
            default: data[index] = bytes.byte()
            }
        }
        func text(_ list: inout [String]) {
            if list.isEmpty || bytes.byte() % 4 == 0 { list = [] } else { list[bytes.index(list.count)] = bytes.string() }
        }
        switch bytes.byte() % 16 {
        case 0, 1:
            guard !packed.stations.isEmpty else { return }
            let index = bytes.index(packed.stations.count), old = packed.stations[index]
            switch bytes.byte() % 4 {
            case 0: packed.stations.remove(at: index)
            case 1: packed.stations.append(old)
            default: packed.stations[index] = Station(id: bytes.byte() % 2 == 0 ? old.id : bytes.string(), name: bytes.string(), coordinate: Coordinate(latitude: bytes.number(), longitude: bytes.number()))
            }
        case 2: text(&packed.lines)
        case 3: text(&packed.headsigns)
        case 4: text(&packed.numbers)
        case 5: text(&packed.tracks)
        case 6: if packed.paths.isEmpty || bytes.byte() % 8 == 0 { packed.paths = [] } else { column(&packed.paths[bytes.index(packed.paths.count)]) }
        case 7:
            guard !packed.services.isEmpty else { return }
            let number = bytes.number(), day = Int(exactly: number.rounded()) ?? bytes.pick([.min, .max, 0, 20_261_399, 20_270_230])
            packed.services[bytes.index(packed.services.count)].append(day)
        case 8, 9: column(&packed.trainColumns[bytes.index(packed.trainColumns.count)])
        case 10: column(&packed.starts)
        case 11: if bytes.byte() % 2 == 0 { column(&packed.firstStop) } else { column(&packed.orders) }
        case 12: column(&packed.stopColumns[bytes.index(packed.stopColumns.count)])
        case 13: column(&packed.times)
        case 14: if bytes.byte() % 2 == 0 { column(&packed.heldConnections) } else { column(&packed.changes) }
        default: if bytes.byte() % 2 == 0 { packed.aliases[bytes.string()] = bytes.string() } else { packed.asOf = Date(timeIntervalSince1970: bytes.number()) }
        }
    }

    static func use(_ schedule: Schedule) {
        for trip in [trips[1], trips[6]] {
            let state = CommuteState(schedule: schedule, places: places, ends: TripEnds(trip), at: evening)
            _ = try? state.pocketSchedule(with: state.usualTrains([], at: evening), warning: nil, at: evening)?.schedule()
        }
        _ = (schedule.linesByStation(), schedule.stations(named: "a"), schedule.trimmed(for: trips, from: morning, days: 7), try? schedule.packed())
        guard let realtime = try? Realtime(feed: feed) else { return }
        use(realtime, in: schedule)
        for system in [System.lirr, .subway, .beeLine] { _ = try? Realtime(feed: feed, of: system, in: schedule) }
        // The Ride and the Places are from before this Schedule.
        for option in options.prefix(3) {
            var state = state(schedule, realtime, places, Ride(option), at: option.departure)
            state.located(at: Fix(coordinate: option.legs[0].origin.coordinate, accuracy: 10, speed: 0, course: nil, time: option.departure), isFirst: true, at: option.departure)
            state.expect(routine.journeys(in: schedule, places: places, at: option.legs[0].origin.coordinate, from: morning, days: 2), at: option.departure)
            Exercise.all(state)
        }
    }

    /// A line or a value changed in one of the Schedules' own files, which only `pack-schedule` reads.
    static func gtfs(_ bytes: [UInt8]) {
        var bytes = Bytes(bytes)
        let system = bytes.pick([System.metroNorth, .lirr, .subway, .beeLine, .cityBus])
        let folder = fixtures.appendingPathComponent(system == .metroNorth ? "gtfs" : system.rawValue)
        var files = Dictionary(uniqueKeysWithValues: try! FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).map { ($0.lastPathComponent, try! String(contentsOf: $0, encoding: .utf8)) })
        for _ in 0...(bytes.byte() % 4) {
            let name = bytes.pick(files.keys.sorted())
            var lines = files[name]!.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            let line = bytes.index(lines.count)
            switch bytes.byte() % 6 {
            case 0: lines.remove(at: line)
            case 1: lines.append(lines[line])
            default:
                var fields = lines[line].components(separatedBy: ",")
                let field = bytes.index(fields.count), number = bytes.number()
                fields[field] = bytes.byte() % 2 == 0 ? bytes.string() : bytes.pick(["\(number)", number.isFinite ? "\(Int(max(-9e18, min(9e18, number))))" : "", "24:00:00", "65535:65535:65535", "99999999", "0"])
                lines[line] = fields.joined(separator: ",")
            }
            files[name] = lines.joined(separator: "\n")
        }
        guard let schedule = try? Schedule(system, files: { name in
            guard let text = files[name] else { throw CocoaError(.fileNoSuchFile) }
            return Data(text.utf8)
        }), let packed = try? schedule.packed() else { return }
        _ = try? Schedule(merging: [schedule, lirr])
        if let read = try? Schedule(packed: packed) { use(read) }
    }

    static func weather(_ bytes: [UInt8]) {
        var bytes = Bytes(bytes)
        let start = ISO8601DateFormatter().string(from: morning.addingTimeInterval(-2_400))
        let hours = (0..<30).map { hour in
            let time = { (offset: Int) in ISO8601DateFormatter().string(from: morning.addingTimeInterval(Double(offset) * 3_600 - 2_400)) }
            return #"{"startTime":"\#(time(hour))","endTime":"\#(time(hour + 1))","temperature":38,"probabilityOfPrecipitation":{"value":\#(hour * 3)},"shortForecast":"Rain And Snow Likely"}"#
        }
        let answers = [
            #"{"properties":{"generatedAt":"\#(start)","periods":[\#(hours.joined(separator: ","))]}}"#,
            #"{"properties":{"forecastHourly":"https://api.weather.gov/a","observationStations":"https://api.weather.gov/b"}}"#,
            #"{"features":[{"properties":{"stationIdentifier":"KNYC","distance":{"value":1000}}},{"properties":{"stationIdentifier":"KLGA","distance":{"value":9000}}}]}"#,
            #"{"features":[{"properties":{"timestamp":"\#(start)","textDescription":"Rain","presentWeather":[{"weather":"rain","inVicinity":false}]}}]}"#,
        ]
        // Once in a while the wrong one, or bytes that aren't JSON.
        let kind = bytes.index(4), data = bytes.byte() == 0 ? Data(bytes.remainder()) : try! JSON(reading: Data(answers[kind].utf8)).damaged(&bytes).data
        if let sources = try? NationalWeather.sources(from: data) { _ = (NationalWeather.request(sources.forecastHourly), NationalWeather.request(sources.observationStations)) }
        for reporter in (try? NationalWeather.reporters(from: data)) ?? [] { _ = NationalWeather.reports(by: reporter) }
        let report = try? NationalWeather.report(from: data)
        _ = report?.isCurrent(at: morning)
        guard var forecast = try? NationalWeather.forecast(from: data) else { return }
        forecast.report = report ?? Report(time: morning, isRaining: true)
        Exercise.keep(forecast)
        for hour in 0..<30 {
            for forecasts in [["74": forecast], ["74": forecast, "1": forecast]] { _ = Umbrella(trips[0], forecasts: forecasts, from: morning.addingTimeInterval(Double(hour) * 3_600)) }
        }
    }

    // MARK: Saved on the device, or from the other one

    private static let routine: Routine = {
        var routine = Routine()
        for spot in places.saved {
            var reminder = Reminder(to: spot, id: UUID(uuidString: "00000000-0000-0000-0000-00000000000\(routine.reminders.count)")!)
            if routine.reminders.count == 1 { (reminder.repeats, reminder.date) = (.once, morning) }
            if routine.reminders.count == 2 { reminder.onlyAt = places.saved[1] }
            reminder.setSkipped(true, on: evening.addingTimeInterval(172_800))
            routine[reminder.id] = reminder
        }
        return routine
    }()
    private static let journeys = routine.journeys(in: whole, places: places, at: places[.home]!.coordinate, from: morning.addingTimeInterval(-3_600), days: 2)

    nonisolated(unsafe) private static let kinds: [(JSON, (Data) -> Void)] = {
        func decode<Value: Decodable>(_ type: Value.Type, _ use: @escaping (Value) -> Void) -> (Data) -> Void { { if let value = try? SavedJSON.read(type, from: $0) { use(value) } } }
        let realtime = try! Realtime(feed: feed)
        var rides = options.map { Ride($0) }
        for index in rides.indices { rides[index].update(from: realtime) }
        rides[0].observe(rides[0].option.legs[0].origin.coordinate, at: rides[0].option.departure.addingTimeInterval(60))

        func use(_ change: (inout CommuteState, Date) -> Void) {
            for now in [morning, afternoon, evening] {
                var state = state(whole, realtime, at: now)
                change(&state, now)
                state.tick(to: now.addingTimeInterval(60))
                state.located(at: Fix(coordinate: places[.home]!.coordinate, accuracy: 10, speed: 0, course: nil, time: now.addingTimeInterval(70)), isFirst: true, at: now.addingTimeInterval(70))
                Exercise.all(state)
                state.swap(at: now)
                Exercise.all(state)
            }
        }
        let pocket = try! CommuteState(schedule: whole, places: places, ends: TripEnds(trips[1]), at: evening).pocketSchedule(with: .empty, warning: "", at: evening)!
        let expected = state(whole, nil, at: morning).expectedTrips(from: morning, at: nil, followsMoves: true)
        var alerts = AlertPlan()
        _ = alerts.update(rides[0], realtime: realtime, places: places, position: nil, lastCall: 2, at: morning)
        let switched = Switch(reason: .missed, departure: evening, headsign: "Wassaic", leg: 0)
        let useRide: (Ride) -> Void = { ride in
            use { state, now in state = Self.state(whole, realtime, places, ride, at: now) }
            Exercise.show(ride, realtime, places, in: whole, at: ride.option.departure)
        }

        var kinds: [(JSON, (Data) -> Void)] = rides.map { (JSON($0), decode(Ride.self, useRide)) }
        kinds += rides.map { ride in
            var choice = Choice(ride, at: evening, switched: switched)
            choice.newsEnds = evening.addingTimeInterval(180)
            return (JSON(choice), decode(Choice.self) { choice in use { $0.received(choice, at: $1); $0.sawSwitch(at: $1); _ = $0.recentSwitch } })
        }
        kinds += [
            (JSON(Following(ride: rides[2], presence: .aboard)), decode(Following.self) { following in
                for now in [morning, evening, following.ride.option.departure] { _ = FollowedTimeline(from: now, following: following, realtime: realtime, places: places) }
                useRide(following.ride)
            }),
            (JSON(places), decode(Places.self) { places in
                use { state, now in state = Self.state(whole, realtime, places, rides[0], at: now) }
                use { $0.received(places, at: $1) }
            }),
            (JSON(Picks(destination: places.saved[0], start: places.saved[2], ends: nil, madeAt: morning)), decode(Picks.self) { picks in use { $0.received(picks, at: $1) } }),
            (JSON(Picks(destination: nil, start: nil, ends: TripEnds(trips[2]), madeAt: morning)), decode(Picks.self) { picks in use { $0.received(picks, at: $1) } }),
            (JSON(Recents([.station("1"), .place("I1")])), decode(Recents.self) { recents in
                var recents = recents
                recents.add(.station("1"))
            }),
            (JSON(Expectations(journeys, expected, at: morning)), decode(Expectations.self) { told in
                use { $0.received(told, without: [Skip(journeys[0], at: morning)], at: $1) }
                for now in [morning, evening] { Exercise.widget(whole, realtime, places, told.trips, at: now) }
                for journey in told.journeys { for settings in [ReminderSettings()] { _ = settings.notices(of: [journey], at: morning).map(\.components) } }
            }),
            (JSON(pocket), decode(PocketSchedule.self) { pocket in
                guard let trains = try? pocket.schedule() else { return }
                use { state, now in
                    state = CommuteState(schedule: .empty, places: places, ride: rides[0], asksIPhone: true, at: now)
                    state.received(pocket, trains, at: now)
                    state.met([Station(id: "74", name: "", coordinate: places[.home]!.coordinate)], at: now)
                }
            }),
            (JSON(PocketRequest(picks: Picks(destination: places.saved[0], start: nil, ends: nil, madeAt: morning), fix: Fix(coordinate: places[.home]!.coordinate, accuracy: 10, speed: 1, course: 2, time: morning))), decode(PocketRequest.self) { request in
                use { state, now in
                    if let picks = request.picks { state.received(picks, at: now) }
                    if let fix = request.fix { state.located(at: fix, isFirst: true, at: now) }
                }
            }),
            (JSON(StationRequest(words: "a", near: places[.home]!.coordinate)), decode(StationRequest.self) { _ = whole.answer($0, lines: [:]) }),
            (JSON(whole.answer(StationRequest(words: "a", near: nil), lines: whole.linesByStation())), decode([FoundStation].self) { found in use { $0.met(found.map(\.station), at: $1) } }),
            (JSON([Skip(journeys[0], at: morning)]), decode([Skip].self) { skips in
                var routine = routine
                for skip in skips { routine[skip.reminderID]?.setSkipped(true, on: skip.day) }
                _ = skips.adding(Skip(journeys[0], at: evening))
                use { $0.received(Expectations(journeys, expected, at: morning), without: skips, at: $1) }
            }),
            (JSON(routine), decode(Routine.self) { saved in
                var saved = saved
                saved.adopt(places)
                saved.removePast(at: morning)
                for reminder in saved.reminders {
                    // `Reminder.when` looks these up among the names of the week's days.
                    _ = reminder.days.map { Schedule.calendar.shortStandaloneWeekdaySymbols[$0 - 1] }
                    _ = (reminder.time.clock, reminder.next(after: morning)?.day(from: morning), reminder.skips(after: morning))
                }
                let journeys = saved.journeys(in: whole, places: places, at: places[.home]!.coordinate, from: morning, days: 2)
                use { $0.expect(journeys, at: $1) }
                saved.keepOnly(savedIn: places)
                Exercise.keep(saved)
            }),
            (JSON(ReminderSettings()), decode(ReminderSettings.self) { settings in _ = settings.notices(of: journeys, at: morning).map { ($0.id, $0.at, $0.components) } }),
            (JSON([WristCall(at: morning, title: "Last call", body: "")]), decode([WristCall].self) { calls in for call in calls { precondition(call.wait(from: morning).map { $0 > 0 } ?? true) } }),
            (JSON(alerts), decode(AlertPlan.self) { alerts in
                var alerts = alerts
                _ = alerts.ahead(of: morning)
                for alert in alerts.update(rides[0], realtime: realtime, places: places, position: nil, lastCall: 2, at: morning).add { _ = rides[0].option.legs[alert.leg] }
                // `AlertCenter` hands over what iOS refused before with the Ride it's for.
                for alert in alerts.ahead(of: morning) where rides[0].option.legs.indices.contains(alert.leg) { _ = alert.id }
            }),
            (JSON({ var mark = LocationMark(); mark.started(at: morning); return mark }()), decode(LocationMark.self) { mark in
                var mark = mark
                _ = mark.wait(at: morning)
                mark.stopped(at: morning, isOnScreen: true)
            }),
            (JSON(["74": Forecast(asOf: morning, hours: (0..<30).map { Forecast.Hour(start: morning.addingTimeInterval(Double($0 - 1) * 3_600), end: morning.addingTimeInterval(Double($0) * 3_600), rainChance: 0.5, temperature: 40) }, report: Report(time: morning, isRaining: true))]),
             decode(Forecasts.self) { forecasts in Exercise.all(state(whole, realtime, at: morning), forecasts) }),
        ]
        return kinds
    }()

    static func saved(_ bytes: [UInt8]) {
        var bytes = Bytes(bytes)
        let (json, use) = bytes.pick(kinds)
        use(json.damaged(&bytes).data)
    }

    static func crashReport(_ bytes: [UInt8]) {
        var bytes = Bytes(bytes)
        let frame = #"{"binaryName":"GetToWork","binaryUUID":"A","offsetIntoBinaryTextSegment":4096,"subFrames":[{"binaryName":"UIKit","offsetIntoBinaryTextSegment":1}]}"#
        let report = #"{"timeStampBegin":"a","timeStampEnd":"b","crashDiagnostics":[{"diagnosticMetaData":{"signal":5,"more":{"a":1}},"callStackTree":{"callStacks":[{"threadAttributed":true,"callStackRootFrames":[\#(frame)]}]}}]}"#
        _ = CrashReport.text(metricKit: bytes.byte() < 32 ? Data(bytes.remainder()) : try! JSON(reading: Data(report.utf8)).damaged(&bytes).data)
    }

    // MARK: What you do, and where you are

    /// Every event there is, in any order, at any time and place.
    static func taps(_ bytes: [UInt8]) {
        var bytes = Bytes(bytes)
        let realtime = try! Realtime(feed: feed)
        var now = bytes.pick([morning, afternoon, evening])
        var state = state(whole, nil, bytes.byte() % 4 == 0 ? Places() : places, at: now)
        func coordinate() -> Coordinate {
            let near = bytes.pick(whole.stations).coordinate
            switch bytes.byte() % 8 {
            case 0: return Coordinate(latitude: bytes.number(), longitude: bytes.number())
            case 1: return Coordinate(latitude: near.latitude + Double(bytes.byte()) / 5_000, longitude: near.longitude)
            default: return near
            }
        }
        func spot() -> Spot? {
            switch bytes.byte() % 6 {
            case 0: return nil
            case 1: return .station(bytes.string())
            case 2: return whole.place(name: bytes.string(), address: bytes.string(), at: coordinate()).map(Spot.address)
            case 3: return bytes.pick(places.saved)
            default: return .station(bytes.pick(whole.stations).id)
            }
        }
        /// Usually a little later, as time goes, and now and then whatever the phone's clock was set to, which iOS keeps after 1970.
        func later() -> Date { bytes.byte() % 32 == 0 ? Date(timeIntervalSince1970: max(0, min(4_102_444_800, bytes.number()))) : now.addingTimeInterval(Double(bytes.byte()) * 20) }

        for _ in 0..<12 where !bytes.isEmpty {
            now = later()
            switch bytes.byte() % 20 {
            case 0: state.tick(to: now)
            case 1: state.received(realtime, at: now)
            case 2, 3:
                let fix = Fix(coordinate: coordinate(), accuracy: bytes.byte() % 8 == 0 ? bytes.number() : 10, speed: bytes.byte() % 8 == 0 ? bytes.number() : Double(bytes.byte() % 40),
                              course: bytes.byte() % 8 == 0 ? bytes.number() : nil, time: bytes.byte() % 16 == 0 ? later() : now)
                state.located(at: fix, isFirst: bytes.byte() % 2 == 0, at: now)
            case 4: state.returned(at: now)
            case 5: state.go(to: spot(), at: now)
            case 6: state.start(from: spot(), at: now)
            case 7: state.swap(at: now)
            case 8: if let outlook = state.upcoming.prefix(5).last { state.follow(outlook.option, at: now) }
            case 9: if let outlook = state.upcoming.last { state.select(outlook.option, at: now) }
            case 10: state.endRide(at: now)
            case 11: state.plan(from: later(), at: now)
            case 12: state.planTomorrow(at: now)
            case 13: state.plan(from: nil, at: now)
            case 14:
                var changed = state.places
                if let spot = spot() { changed.toggleSaved(spot); changed.rename(spot, to: bytes.string()) }
                changed.minutesToSpare = Int(bytes.byte() % 21)
                state.change(changed, at: now)
            case 15: if let search = state.search { state.found(search.options(in: whole), for: search, at: now) }
            case 16: state.expect(routine.journeys(in: whole, places: state.places, at: coordinate(), from: now, days: 1), at: now)
            case 17: if let journey = state.routineJourneys.first { state.skip(journey, at: now) }
            case 18: if let place = state.places.picked.first { state.measured(Walk(duration: bytes.number(), path: [coordinate(), coordinate()]), to: place, at: now) }
            default:
                _ = whole.stations(named: bytes.string())
                var reminder = routine.reminders[0]
                reminder.time = later()
                reminder.date = later()
                _ = (reminder.next(after: now), reminder.skips(after: now), reminder.time)
            }
        }
        Exercise.all(state, textSize: bytes.byte() % 8 == 0 ? bytes.number() : 13)
    }
}
