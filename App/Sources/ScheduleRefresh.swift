import BackgroundTasks

/// Asks iOS to wake the app now and then to check for a new Schedule. iOS picks the time, from how
/// often the app is used, and never does it after the app is force quit.
enum ScheduleRefresh {
    /// Also in project.yml, or iOS refuses the request.
    static let task = "net.rbrtr.gettowork.schedule"

    static func request() {
        guard Demo.requested == nil else { return }
        let request = BGAppRefreshTaskRequest(identifier: task)
        request.earliestBeginDate = .now.addingTimeInterval(21_600)
        do { try BGTaskScheduler.shared.submit(request) } catch { Debug.note("feed", "no background refresh", error) }
    }
}
