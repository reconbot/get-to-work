import Foundation

/// A log of what the app did, on the device only, for its owner to copy into a bug report. Each
/// note is on disk before `note` returns, so the last one before a crash is kept.
public final class DebugLog: @unchecked Sendable {
    private let file: URL
    private let limit: Int
    // Guards the file: MapKit and WatchConnectivity call back on threads of their own.
    private let lock = NSLock()

    /// `limit` is in bytes. Past it, the older half goes.
    public init(file: URL, limit: Int = 200_000) {
        self.file = file
        self.limit = limit
    }

    public func note(_ kind: String, _ text: String, at time: Date = .now) {
        let stamp = time.formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true))
        let line = Data("\(stamp) \(kind): \(text.split(whereSeparator: \.isNewline).joined(separator: " "))\n".utf8)
        lock.withLock {
            guard let handle = try? FileHandle(forWritingTo: file) else {
                try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? line.write(to: file)
                return
            }
            defer { try? handle.close() }
            guard let size = try? handle.seekToEnd() else { return }
            try? handle.write(contentsOf: line)
            if Int(size) + line.count > limit { try? Data(lastLines(limit / 2).utf8).write(to: file, options: .atomic) }
        }
    }

    public var text: String { tail(.max) }

    /// The newest whole lines that fit in `bytes`.
    public func tail(_ bytes: Int) -> String { lock.withLock { lastLines(bytes) } }

    public func clear() { lock.withLock { try? FileManager.default.removeItem(at: file) } }

    private func lastLines(_ bytes: Int) -> String {
        guard let data = try? Data(contentsOf: file) else { return "" }
        guard data.count > bytes else { return String(decoding: data, as: UTF8.self) }
        // From the first line that starts inside the tail.
        guard let newline = data[(data.count - bytes - 1)...].firstIndex(of: UInt8(ascii: "\n")) else { return "" }
        return String(decoding: data[(newline + 1)...], as: UTF8.self)
    }
}
