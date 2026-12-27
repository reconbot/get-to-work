import AppIntents
import CommuteCore
import WidgetKit

/// Shows the Trains to one of the destinations the widget offers. Runs in the widget, so the app needn't be open.
struct PickDestination: AppIntent {
    static let title: LocalizedStringResource = "Pick a destination"
    /// Only for the widget's buttons: Shortcuts would ask for an `id`.
    static let isDiscoverable = false

    @Parameter(title: "Destination") var id: String

    init() {}
    init(_ destination: ExpectedTrip) { id = destination.id }

    func perform() async throws -> some IntentResult {
        guard let spot = AppGroup.destinations.first(where: { $0.id == id })?.destination else {
            AppGroup.widgetLog.note("widget", "the destination you picked is gone")
            return .result()
        }
        AppGroup.widgetPick = .widget(spot, at: .now)
        AppGroup.choosingUntil = .distantPast
        AppGroup.tappedAt = .now
        WidgetCenter.shared.reloadAllTimelines()
        return .result()
    }
}

/// Has the widget offer your destinations for a while, in place of its Trains.
struct ChangeDestination: AppIntent {
    static let title: LocalizedStringResource = "Change destination"
    static let isDiscoverable = false

    func perform() async throws -> some IntentResult {
        AppGroup.choosingUntil = .now.addingTimeInterval(120)
        AppGroup.tappedAt = .now
        WidgetCenter.shared.reloadAllTimelines()
        return .result()
    }
}
