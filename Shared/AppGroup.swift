import CommuteCore
import Foundation

/// Where the iPhone app keeps what the widget reads too: the Feeds, and home and work. On the Watch,
/// or in a build signed without the App Group, it's the app's own storage, and a widget there falls
/// back to the build's Schedule and asks you to open the app.
enum AppGroup {
    /// Also in project.yml, and registered with Apple (docs/install.md).
    private static let id = "group.net.rbrtr.gettowork"
    /// Nil without the entitlement, where the group's UserDefaults would lose what's written to them.
    private static let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: id)

    static var defaults: UserDefaults { container.flatMap { _ in UserDefaults(suiteName: id) } ?? .standard }
    static let support = folder("Library/Application Support") ?? .applicationSupportDirectory
    static let caches = folder("Library/Caches") ?? .cachesDirectory
    /// False when signing dropped the App Group, which is otherwise invisible: the widget just never learns your Places.
    static var isShared: Bool { container != nil }

    /// What the widget did, for the app's debug report. The widget writes it, and the app reads and clears it.
    static let widgetLog = DebugLog(file: support.appending(path: "widget.log"), limit: 50_000)

    private static func folder(_ path: String) -> URL? {
        guard let folder = container?.appending(path: path) else { return nil }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    private static let placesKey = "places", expectedKey = "expected-trips", expectedAtKey = "expected-trips-at", followingKey = "following"
    private static let destinationsKey = "destinations", pickKey = "widget-pick", choosingKey = "choosing-until", tappedKey = "tapped-at"

    static var places: Places? {
        get {
            // The app's own is where they were before there was a widget.
            (defaults.data(forKey: placesKey) ?? UserDefaults.standard.data(forKey: placesKey))
                .flatMap { try? JSONDecoder().decode(Places.self, from: $0) }
        }
        set { defaults.set(try? JSONEncoder().encode(newValue), forKey: placesKey) }
    }

    /// Where the app takes you to be going, now and next. Empty until it has run, and once they've run out.
    static var expectedTrips: [ExpectedTrip] {
        get {
            guard let at = defaults.object(forKey: expectedAtKey) as? Date, at.timeIntervalSinceNow > -ExpectedTrip.length else { return [] }
            return defaults.data(forKey: expectedKey).flatMap { try? JSONDecoder().decode([ExpectedTrip].self, from: $0) } ?? []
        }
        set {
            defaults.set(try? JSONEncoder().encode(newValue), forKey: expectedKey)
            defaults.set(Date.now, forKey: expectedAtKey)
        }
    }

    /// What the widget offers when it asks where to.
    static var destinations: [ExpectedTrip] {
        get { defaults.data(forKey: destinationsKey).flatMap { try? JSONDecoder().decode([ExpectedTrip].self, from: $0) } ?? ExpectedTrip.destinations(places ?? Places()) }
        set { defaults.set(try? JSONEncoder().encode(newValue), forKey: destinationsKey) }
    }

    /// What you picked on the widget, unless you picked something else in the app since.
    static var widgetPick: Picks? {
        get { defaults.data(forKey: pickKey).flatMap { try? JSONDecoder().decode(Picks.self, from: $0) } }
        set { defaults.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: pickKey) }
    }

    /// The widget offers your destinations until then, though it has Trains to show.
    static var choosingUntil: Date {
        get { defaults.object(forKey: choosingKey) as? Date ?? .distantPast }
        set { defaults.set(newValue, forKey: choosingKey) }
    }

    /// When you last tapped something on the widget.
    static var tappedAt: Date {
        get { defaults.object(forKey: tappedKey) as? Date ?? .distantPast }
        set { defaults.set(newValue, forKey: tappedKey) }
    }

    static var following: Following? {
        get { defaults.data(forKey: followingKey).flatMap { try? JSONDecoder().decode(Following.self, from: $0) } }
        set { defaults.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: followingKey) }
    }
}
