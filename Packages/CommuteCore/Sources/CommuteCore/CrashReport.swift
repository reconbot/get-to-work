import Foundation

/// MetricKit's account of a crash or hang, cut down to what fits in a pasted message.
public enum CrashReport {
    private static let maxFrames = 100

    /// `metricKit` is `MXDiagnosticPayload.jsonRepresentation()`. Frames are offsets into each
    /// binary, which scripts/symbolicate.sh turns into lines of code. Nil when it holds no diagnostics.
    public static func text(metricKit: Data) -> String? {
        guard let payload = try? JSONSerialization.jsonObject(with: metricKit) as? [String: Any] else { return nil }
        let suffix = "Diagnostics"
        let period = [payload["timeStampBegin"], payload["timeStampEnd"]].compactMap { $0 as? String }
        let sections = payload.keys.filter { $0.hasSuffix(suffix) }.sorted().flatMap { key in
            (payload[key] as? [[String: Any]] ?? []).map { diagnostic in
                let title = key.dropLast(suffix.count) + (period.count == 2 ? ", between \(period[0]) and \(period[1])" : "")
                return ([String(title)] + facts(diagnostic["diagnosticMetaData"]) + stack(diagnostic["callStackTree"])).joined(separator: "\n") + "\n"
            }
        }
        return sections.isEmpty ? nil : sections.joined(separator: "\n")
    }

    /// Everything Apple says, by its own names: which fields there are varies by iOS version.
    private static func facts(_ metadata: Any?, prefix: String = "") -> [String] {
        (metadata as? [String: Any] ?? [:]).sorted { $0.key < $1.key }.flatMap { key, value in
            value is [String: Any] ? facts(value, prefix: "\(prefix)\(key).") : ["\(prefix)\(key): \(value)"]
        }
    }

    private static func stack(_ tree: Any?) -> [String] {
        let threads = (tree as? [String: Any])?["callStacks"] as? [[String: Any]] ?? []
        guard let thread = threads.first(where: { $0["threadAttributed"] as? Bool == true }) ?? threads.first else { return [] }
        var frames: [String] = [], binaries: [String: String] = [:]
        var waiting = Array((thread["callStackRootFrames"] as? [[String: Any]] ?? []).reversed())
        while let frame = waiting.popLast() {
            let binary = frame["binaryName"] as? String ?? "unknown"
            let offset = (frame["offsetIntoBinaryTextSegment"] as? NSNumber)?.uint64Value ?? 0
            frames.append("\(frames.count) \(binary) + 0x\(String(offset, radix: 16))")
            if let id = frame["binaryUUID"] as? String { binaries[binary] = id }
            waiting += (frame["subFrames"] as? [[String: Any]] ?? []).reversed()
        }
        let dropped = frames.count - maxFrames
        return frames.prefix(maxFrames) + binaries.sorted { $0.key < $1.key }.map { "\($0.key) is \($0.value)" }
            + (dropped > 0 ? ["\(dropped) more frames"] : [])
    }
}
