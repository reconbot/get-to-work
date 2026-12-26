import SwiftUI
import WidgetKit

@main
struct GetToWorkApp: App {
    @State private var commute = Commute()
    @Environment(\.scenePhase) private var phase

    init() { CrashReports.shared.start() }

    var body: some Scene {
        WindowGroup {
            #if DEBUG
            if Demo.requested == .widget { WidgetGallery() } else { BoardView(commute: commute).live(commute) }
            #else
            BoardView(commute: commute).live(commute)
            #endif
        }
            .onChange(of: phase) { _, new in
                if new == .background {
                    ScheduleRefresh.request()
                    // Your places or the Feed may have changed. iOS doesn't count these against the widget's daily runs.
                    WidgetCenter.shared.reloadAllTimelines()
                }
            }
            .backgroundTask(.appRefresh(ScheduleRefresh.task)) { [commute] in
                // Each request wakes the app once.
                ScheduleRefresh.request()
                Debug.note("feed", "background refresh")
                await commute.refreshForecast()
                await commute.keepScheduleCurrent()
                await commute.planRoutine().value
            }
    }
}
