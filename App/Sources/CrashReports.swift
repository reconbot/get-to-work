import CommuteCore
import MetricKit
import UIKit

/// iOS's own crash and hang reports, kept for the debug report. MetricKit hands one over on the
/// launch after the crash (https://developer.apple.com/documentation/metrickit/mxmetricmanager).
/// Its replacement, MetricManager, needs iOS 27. The Watch has neither: TestFlight has its crashes.
final class CrashReports: NSObject, MXMetricManagerSubscriber, Sendable {
    static let shared = CrashReports()

    private static let folder = Debug.file("crashes")
    private static let clearedKey = "crashesClearedAt"
    private static let maxKept = 10

    /// Apple's JSON, newest first. It has every thread, where the debug report has one.
    static var saved: [URL] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    static func text(_ file: URL) -> String {
        (try? Data(contentsOf: file)).flatMap(CrashReport.text) ?? "Can't read \(file.lastPathComponent)"
    }

    func start() {
        guard Demo.requested == nil else { return }
        MXMetricManager.shared.add(self)
        save(MXMetricManager.shared.pastDiagnosticPayloads)
        // iOS ending the app for its memory leaves no crash report, so this may be the only sign.
        NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: nil) { _ in
            Debug.note("app", "memory warning")
        }
    }

    static func clear() {
        // MetricKit's past reports can't be deleted and come back at each launch, so `save` skips these.
        UserDefaults.standard.set(Date.now, forKey: clearedKey)
        try? FileManager.default.removeItem(at: folder)
    }

    func didReceive(_ payloads: [MXDiagnosticPayload]) { save(payloads) }

    private func save(_ payloads: [MXDiagnosticPayload]) {
        let cleared = UserDefaults.standard.object(forKey: Self.clearedKey) as? Date ?? .distantPast
        for payload in payloads where payload.timeStampEnd > cleared {
            let json = payload.jsonRepresentation()
            guard CrashReport.text(metricKit: json) != nil else { continue }
            // Two reports can end at once, and the same one can come twice.
            let name = "\(Int(bounded: payload.timeStampEnd.timeIntervalSince1970))-\(json.count).json"
            let file = Self.folder.appending(path: name)
            guard !FileManager.default.fileExists(atPath: file.path) else { continue }
            do {
                try FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
                try json.write(to: file, options: .atomic)
                Debug.note("app", "iOS reported a crash or hang: \(name)")
            } catch {
                Debug.note("app", "can't save a crash report", error)
            }
        }
        for old in Self.saved.dropFirst(Self.maxKept) { try? FileManager.default.removeItem(at: old) }
    }
}
