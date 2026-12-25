import CommuteCore
import CoreLocation
import Foundation

/// What the Debug screens show and the debug report holds. Nothing here leaves the device until its
/// owner copies it, and no address or position goes in: the report is pasted into chats and issues.
enum Debug {
    static let log = DebugLog(file: file("debug.log"))

    static func note(_ kind: String, _ text: String) { log.note(kind, text) }

    static func note(_ kind: String, _ problem: String, _ error: any Error) { note(kind, "\(problem): \(describe(error))") }

    /// The domain and code are what a search for the error needs; the sentence alone often says nothing.
    static func describe(_ error: any Error) -> String {
        let error = error as NSError
        return "\(error.localizedDescription) (\(error.domain) \(error.code))"
    }

    static func file(_ name: String) -> URL {
        // A demo starts with nothing, whatever ran on that simulator before.
        let folder = Demo.requested == nil ? URL.applicationSupportDirectory : .temporaryDirectory.appending(path: demoFolder)
        return folder.appending(path: name)
    }

    private static let demoFolder = UUID().uuidString

    // MARK: - How the last run ended

    private static let onScreenKey = "debugOnScreen"

    /// Call once, at launch.
    static func launched() {
        note("app", "launched \(version), \(system)")
        if UserDefaults.standard.bool(forKey: onScreenKey) {
            note("app", "the last run ended while on screen: a crash, or stopped by Xcode or iOS")
        }
        UserDefaults.standard.set(false, forKey: onScreenKey)
    }

    static func phase(_ name: String, isOnScreen: Bool) {
        note("app", name)
        guard Demo.requested == nil else { return }
        UserDefaults.standard.set(isOnScreen, forKey: onScreenKey)
    }

    // MARK: - The report

    static var version: String {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] as? String ?? "?") (\(info?["CFBundleVersion"] as? String ?? "?"))"
    }

    static var system: String {
        var name = utsname()
        uname(&name)
        let model = withUnsafeBytes(of: &name.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        let version = ProcessInfo.processInfo.operatingSystemVersionString.replacingOccurrences(of: "Version ", with: "")
        #if os(iOS)
        return "\(model), iOS \(version)"
        #else
        return "\(model), watchOS \(version)"
        #endif
    }

    /// One device's part of the report. Short enough to paste, and for WatchConnectivity to carry.
    @MainActor static func report(_ commute: Commute, title: String) -> String {
        let facts = commute.debugFacts.map { "\($0.name): \($0.value)" }.joined(separator: "\n")
        return "## \(title), \(Date.now.formatted(.iso8601))\n\(facts)\n\n\(log.tail(30_000))"
    }
}

struct DebugFact: Identifiable {
    let name: String
    let value: String
    var id: String { name }
}

extension Commute {
    var debugFacts: [DebugFact] {
        var facts = [
            DebugFact(name: "Version", value: Debug.version),
            DebugFact(name: "Device", value: Debug.system),
            DebugFact(name: "Source", value: FeedStore().feeds.source),
            DebugFact(name: "Realtime Feed", value: (feedProblem ?? freshnessLine) + (stalledFeed == nil ? "" : ", stalled")),
            DebugFact(name: "Schedule", value: "\(schedule.days.lowerBound) to \(schedule.days.upperBound), as of \(schedule.asOf?.formatted(.iso8601) ?? "unknown")"),
            DebugFact(name: "Forecast", value: forecastProblem ?? umbrella.map { "As of \($0.asOf.formatted(.iso8601))" } ?? "None for this day"),
            DebugFact(name: "Location", value: Whereabouts.permission),
            DebugFact(name: "Trip", value: "\(originLine) \(destinationLine)"),
            DebugFact(name: "Nearby", value: nearby.map { "Train \($0.option.legs.map(\.train).joined(separator: ", ")), \(delayLine($0))" } ?? "None"),
            DebugFact(name: "Ride", value: ride.map { "Train \($0.option.legs.map(\.train).joined(separator: ", ")), \(delayLine($0))" } ?? "None"),
        ]
        #if os(iOS)
        facts.append(DebugFact(name: "Background location", value: RideFollower.mayBeRunning ? "On, or left on" : "Off"))
        facts.append(DebugFact(name: "Alerts", value: alertsAreOff ? "Off in Settings" : "Allowed, or not asked yet"))
        #endif
        for kind in Places.Kind.allCases {
            facts.append(DebugFact(name: kind.name, value: places[kind].map { "\(station($0.station)), \($0.walk.line)" } ?? "Not set"))
        }
        if places.home == nil { facts.append(DebugFact(name: "Stand-in for home", value: places.standIn.map { station($0) } ?? "None yet")) }
        facts.append(DebugFact(name: WatchLink.otherDevice, value: WatchLink.state))
        #if os(iOS)
        let mayLocate = CLLocationManager().isAuthorizedForWidgetUpdates ? "location allowed" : "location not allowed"
        facts.append(DebugFact(name: "Widget", value: AppGroup.isShared ? "Shares this app's data, \(mayLocate)" : "No App Group in this build"))
        #endif
        return facts
    }
}
