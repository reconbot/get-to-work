import Foundation

/// The Realtime Feed at one moment: how each Train's calls differ from the Schedule.
public struct Realtime: Sendable, Equatable {
    /// The Feed's own timestamp.
    public let asOf: Date
    /// Older than this, it's too old to act on.
    static let lifetime: TimeInterval = 3_600
    private let calls: [Key: Call]
    /// Where each running Train is, by number.
    private let positions: [String: Coordinate]

    /// A call is found by Train number and scheduled time. The Feed's trip IDs aren't the Schedule's,
    /// but its times less its delays are the Schedule's to the second (checked 2026-12-23).
    public struct Key: Sendable, Hashable {
        let train: String
        let station: Station.ID
        let scheduled: Date

        public init(train: String, station: Station.ID, scheduled: Date) {
            self.train = train
            self.station = station
            self.scheduled = scheduled
        }
    }

    public struct Call: Sendable, Equatable {
        public let arrivalDelay: TimeInterval
        public let departureDelay: TimeInterval
        /// Missing until it's posted, which at Grand Central is shortly before departure.
        public let track: String?
        public let hasDeparted: Bool
        public let isCanceled: Bool

        public init(arrivalDelay: TimeInterval = 0, departureDelay: TimeInterval = 0, track: String? = nil,
                    hasDeparted: Bool = false, isCanceled: Bool = false) {
            self.arrivalDelay = arrivalDelay
            self.departureDelay = departureDelay
            self.track = track
            self.hasDeparted = hasDeparted
            self.isCanceled = isCanceled
        }
    }

    /// Beyond this either way, in seconds, it's a mistake in the Feed.
    static func isDelay(_ seconds: TimeInterval) -> Bool { abs(seconds) <= 86_400 }

    public init(asOf: Date, calls: [Key: Call], positions: [String: Coordinate] = [:]) {
        self.asOf = asOf
        self.calls = calls
        self.positions = positions
    }

    /// Several Feeds as one, which is as old as the oldest. Their Trains and Stations never share an ID.
    public init(merging feeds: [Realtime]) {
        self.init(asOf: feeds.map(\.asOf).min() ?? .distantPast, calls: feeds.reduce(into: [:]) { $0.merge($1.calls) { $1 } },
                  positions: feeds.reduce(into: [:]) { $0.merge($1.positions) { $1 } })
    }

    func call(_ call: Option.Call, of train: String) -> Call? {
        calls[Key(train: train, station: call.station.id, scheduled: call.departure)]
    }

    /// Nil for tomorrow's Train of the same number, whose calls the Feed doesn't have.
    func position(of leg: Option.Leg) -> Coordinate? {
        guard leg.calls.contains(where: { call($0, of: leg.train) != nil }) else { return nil }
        return positions[leg.train]
    }

    // MARK: The file: https://gtfs.org/documentation/realtime/proto/

    /// Metro-North's.
    public init(feed data: Data) throws {
        var calls: [Key: Call] = [:]
        var positions: [String: Coordinate] = [:]
        let asOf = try Self.read(data) { entity in
            // It puts the Train number in the entity's ID.
            if let position = entity.position { positions[entity.id] = position }
            for stop in entity.stops {
                guard let time = stop.departure.time ?? stop.arrival.time else { continue }
                let delay = stop.departure.time == nil ? stop.arrival.delay : stop.departure.delay
                let key = Key(train: entity.id, station: stop.station, scheduled: Date(timeIntervalSince1970: time - delay))
                let arrivalDelay = stop.arrival.time == nil ? delay : stop.arrival.delay
                guard Self.isDelay(delay), Self.isDelay(arrivalDelay) else { continue }
                calls[key] = Call(arrivalDelay: arrivalDelay, departureDelay: delay,
                                  track: stop.track.isEmpty ? nil : stop.track, hasDeparted: stop.status == "Departed", isCanceled: stop.status == "Canceled")
            }
        }
        self.init(asOf: asOf, calls: calls, positions: positions)
    }

    /// One Train in the file.
    struct Entity {
        var id = "", trip = "", day = 0, isCanceled = false
        var stops: [Stop] = []
        var position: Coordinate?

        struct Stop { var station = "", track = "", status = "", arrival = Event(), departure = Event() }
    }

    /// Returns when the file was made.
    static func read(_ data: Data, visit: (Entity) throws -> Void) throws -> Date {
        var asOf: Date?
        try Protobuf.forEach(in: data) { field, value in
            switch field {
            case 1:
                try Protobuf.forEach(in: value.bytes()) { field, value in
                    if field == 3 { asOf = Date(timeIntervalSince1970: Double(try value.integer())) }
                }
            case 2: try visit(Entity(value.bytes()))
            default: break
            }
        }
        guard let asOf, asOf.isSound else { throw Protobuf.Malformed() }
        return asOf
    }
}

extension Realtime.Entity {
    fileprivate init(_ data: Data) throws {
        var entity = Self()
        try Protobuf.forEach(in: data) { field, value in
            switch field {
            case 1: entity.id = try value.string()
            case 3: try Protobuf.forEach(in: value.bytes()) { field, value in
                if field == 1 { try entity.readTrip(value.bytes()) }
                if field == 2 { entity.stops.append(try Stop(value.bytes())) }
            }
            case 4: try Protobuf.forEach(in: value.bytes()) { field, value in
                if field == 1 { try entity.readTrip(value.bytes()) }
                if field == 2 { entity.position = try Self.position(value.bytes()) }
            }
            default: break
            }
        }
        self = entity
    }

    private mutating func readTrip(_ data: Data) throws {
        var entity = self
        try Protobuf.forEach(in: data) { field, value in
            switch field {
            case 1: entity.trip = try value.string()
            case 3: entity.day = Int(try value.string()) ?? 0
            case 4: entity.isCanceled = try value.integer() == 3
            default: break
            }
        }
        self = entity
    }

    private static func position(_ data: Data) throws -> Coordinate? {
        var latitude = 0.0, longitude = 0.0
        try Protobuf.forEach(in: data) { field, value in
            if field == 1 { latitude = Double(try value.float()) }
            if field == 2 { longitude = Double(try value.float()) }
        }
        let position = Coordinate(latitude: latitude, longitude: longitude)
        return latitude == 0 || longitude == 0 || !position.isSound ? nil : position
    }

    struct Event {
        var delay: TimeInterval = 0
        var time: TimeInterval?

        init() {}
        init(_ data: Data) throws {
            try Protobuf.forEach(in: data) { field, value in
                // A negative delay is an int32 sign-extended to 64 bits.
                if field == 1 { delay = Double(Int64(bitPattern: try value.integer())) }
                if field == 2 { time = Double(Int64(bitPattern: try value.integer())) }
            }
        }
    }
}

extension Realtime.Entity.Stop {
    fileprivate init(_ data: Data) throws {
        var stop = Self()
        try Protobuf.forEach(in: data) { field, value in
            switch field {
            case 2: stop.arrival = try Realtime.Entity.Event(value.bytes())
            case 3: stop.departure = try Realtime.Entity.Event(value.bytes())
            case 4: stop.station = try value.string()
            case 1005:  // the MTA's railroad extension
                try Protobuf.forEach(in: value.bytes()) { field, value in
                    if field == 1 { stop.track = try value.string() }
                    if field == 2 { stop.status = try value.string() }
                }
            default: break
            }
        }
        self = stop
    }
}

/// Just enough of https://protobuf.dev/programming-guides/encoding/ to read one Feed.
enum Protobuf {
    struct Malformed: Error {}

    enum Value {
        case varint(UInt64), fixed(Data), length(Data)

        func integer() throws -> UInt64 {
            guard case .varint(let value) = self else { throw Malformed() }
            return value
        }

        func bytes() throws -> Data {
            guard case .length(let data) = self else { throw Malformed() }
            return data
        }

        func float() throws -> Float {
            guard case .fixed(let data) = self, data.count == 4 else { throw Malformed() }
            return Float(bitPattern: data.reversed().reduce(0) { $0 << 8 | UInt32($1) })
        }

        func string() throws -> String { String(decoding: try bytes(), as: UTF8.self) }
    }

    static func forEach(in data: Data, _ visit: (UInt64, Value) throws -> Void) throws {
        var position = data.startIndex

        func varint() throws -> UInt64 {
            var result: UInt64 = 0
            for shift in stride(from: UInt64(0), to: 64, by: 7) {
                guard position < data.endIndex else { throw Malformed() }
                let byte = data[position]
                position += 1
                result |= UInt64(byte & 0x7F) << shift
                if byte < 0x80 { return result }
            }
            throw Malformed()
        }

        func take(_ count: UInt64) throws -> Data {
            guard count <= UInt64(data.endIndex - position) else { throw Malformed() }
            defer { position += Int(count) }
            return data[position..<position + Int(count)]
        }

        while position < data.endIndex {
            let tag = try varint()
            switch tag & 7 {
            case 0: try visit(tag >> 3, .varint(varint()))
            case 1: try visit(tag >> 3, .fixed(take(8)))
            case 2: try visit(tag >> 3, .length(take(varint())))
            case 5: try visit(tag >> 3, .fixed(take(4)))
            default: throw Malformed()
            }
        }
    }
}
