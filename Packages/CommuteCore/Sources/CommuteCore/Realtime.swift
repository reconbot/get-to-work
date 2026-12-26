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

    public init(asOf: Date, calls: [Key: Call], positions: [String: Coordinate] = [:]) {
        self.asOf = asOf
        self.calls = calls
        self.positions = positions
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

    public init(feed data: Data) throws {
        var asOf: Date?
        var calls: [Key: Call] = [:]
        var positions: [String: Coordinate] = [:]
        try Protobuf.forEach(in: data) { field, value in
            switch field {
            case 1:
                try Protobuf.forEach(in: value.bytes()) { field, value in
                    if field == 3 { asOf = Date(timeIntervalSince1970: Double(try value.integer())) }
                }
            case 2: try Self.entity(value.bytes(), into: &calls, &positions)
            default: break
            }
        }
        guard let asOf else { throw Protobuf.Malformed() }
        self.init(asOf: asOf, calls: calls, positions: positions)
    }

    private static func entity(_ data: Data, into calls: inout [Key: Call], _ positions: inout [String: Coordinate]) throws {
        // Metro-North puts the Train number in the entity's ID.
        var train = ""
        var updates: [Data] = []
        var position: Coordinate?
        try Protobuf.forEach(in: data) { field, value in
            switch field {
            case 1: train = try value.string()
            case 3: try Protobuf.forEach(in: value.bytes()) { field, value in
                if field == 2 { updates.append(try value.bytes()) }
            }
            case 4: try Protobuf.forEach(in: value.bytes()) { field, value in
                if field == 2 { position = try Self.position(value.bytes()) }
            }
            default: break
            }
        }
        if let position { positions[train] = position }
        for update in updates {
            var station = "", track = "", status = ""
            var arrival = Event(), departure = Event()
            try Protobuf.forEach(in: update) { field, value in
                switch field {
                case 2: arrival = try Event(value.bytes())
                case 3: departure = try Event(value.bytes())
                case 4: station = try value.string()
                case 1005:  // the MTA's railroad extension
                    try Protobuf.forEach(in: value.bytes()) { field, value in
                        if field == 1 { track = try value.string() }
                        if field == 2 { status = try value.string() }
                    }
                default: break
                }
            }
            guard let time = departure.time ?? arrival.time else { continue }
            let delay = departure.time == nil ? arrival.delay : departure.delay
            let key = Key(train: train, station: station, scheduled: Date(timeIntervalSince1970: time - delay))
            calls[key] = Call(arrivalDelay: arrival.time == nil ? delay : arrival.delay, departureDelay: delay,
                              track: track.isEmpty ? nil : track, hasDeparted: status == "Departed", isCanceled: status == "Canceled")
        }
    }

    private static func position(_ data: Data) throws -> Coordinate? {
        var latitude = 0.0, longitude = 0.0
        try Protobuf.forEach(in: data) { field, value in
            if field == 1 { latitude = Double(try value.float()) }
            if field == 2 { longitude = Double(try value.float()) }
        }
        return latitude == 0 || longitude == 0 ? nil : Coordinate(latitude: latitude, longitude: longitude)
    }

    private struct Event {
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
