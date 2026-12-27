import Foundation

/// JSON that can hold what `JSONSerialization` won't write, such as a number too big for a `Double`.
indirect enum JSON {
    case null, bool(Bool), number(String), string(String), list([JSON]), object([(String, JSON)])

    init(reading data: Data) throws { self.init(value: try JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed)) }

    init(_ value: some Encodable) { try! self.init(reading: JSONEncoder().encode(value)) }

    private init(value: Any) {
        switch value {
        case let value as [String: Any]: self = .object(value.sorted { $0.key < $1.key }.map { ($0.key, JSON(value: $0.value)) })
        case let value as [Any]: self = .list(value.map(JSON.init(value:)))
        case let value as String: self = .string(value)
        case let value as NSNumber: self = "\(type(of: value))".contains("Bool") ? .bool(value.boolValue) : .number("\(value)")
        default: self = .null
        }
    }

    var text: String {
        switch self {
        case .null: "null"
        case .bool(let value): "\(value)"
        case .number(let value): value
        case .string(let value): Self.quoted(value)
        case .list(let items): "[\(items.map(\.text).joined(separator: ","))]"
        case .object(let fields): "{\(fields.map { "\(Self.quoted($0.0)):\($0.1.text)" }.joined(separator: ","))}"
        }
    }

    var data: Data { Data(text.utf8) }

    private static func quoted(_ text: String) -> String {
        "\"" + text.unicodeScalars.map { $0.value < 32 || $0 == "\"" || $0 == "\\" ? "\\u" + String(format: "%04x", $0.value) : String($0) }.joined() + "\""
    }

    /// Changes a few things in it, each somewhere the bytes say.
    func damaged(_ bytes: inout Bytes) -> JSON {
        var damaged = self
        for _ in 0...(bytes.byte() % 4) { damaged = damaged.damagedOnce(&bytes) }
        return damaged
    }

    private func damagedOnce(_ bytes: inout Bytes) -> JSON {
        switch self {
        case .list(var items) where !items.isEmpty && bytes.byte() > 25:
            let index = bytes.index(items.count)
            switch bytes.byte() % 16 {
            case 0: items.remove(at: index)
            case 1: items.append(items[index])
            case 2: items.swapAt(0, index)
            default: items[index] = items[index].damagedOnce(&bytes)
            }
            return .list(items)
        case .object(var fields) where !fields.isEmpty && bytes.byte() > 15:
            let index = bytes.index(fields.count)
            if bytes.byte() % 24 == 0 { fields.remove(at: index) } else { fields[index].1 = fields[index].1.damagedOnce(&bytes) }
            return .object(fields)
        default: return hostile(&bytes)
        }
    }

    /// Mostly of the same type, or the decoder refuses it and nothing further is tested.
    private func hostile(_ bytes: inout Bytes) -> JSON {
        switch self {
        case .number where bytes.byte() % 16 > 0:
            let number = bytes.number()
            if number.isFinite, number == number.rounded(), abs(number) < 1e18 { return .number("\(Int64(number))") }
            return .number(number.isFinite ? "\(number)" : bytes.pick(["1e999", "-1e999", "9223372036854775807", "-9223372036854775808", "18446744073709551616"]))
        case .string where bytes.byte() % 16 > 0: return .string(bytes.string())
        case .bool(let value) where bytes.byte() % 16 > 0: return .bool(!value)
        case .list where bytes.byte() % 4 > 0: return .list([])
        default: return bytes.pick([.null, .bool(true), .number("0"), .string(""), .list([]), .object([]), .list([.null]), (0..<600).reduce(.null) { deep, _ in .list([deep]) }])
        }
    }
}
