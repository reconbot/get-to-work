import CommuteCore
import UserNotifications
import WatchConnectivity
import WatchKit

/// Taps the wrist near the Last call, even while you're using the iPhone: iOS would show its own only there.
/// https://developer.apple.com/documentation/watchos-apps/taking-advantage-of-notification-forwarding
@MainActor
final class WristAlerts: NSObject {
    static let shared = WristAlerts()
    /// The iPhone's ID for the same alert.
    private static let id = "last-call"
    private let center = UNUserNotificationCenter.current()
    private var latest: WristCall?

    /// The iPhone works it out and sends it again when it moves. Nil once you've left, or there's none.
    func schedule(_ call: WristCall?) {
        center.delegate = self
        latest = call
        center.removePendingNotificationRequests(withIdentifiers: [Self.id])
        guard let call, call.wait(from: .now) != nil else { return }
        Task {
            do {
                // Asks only if you haven't answered on either device.
                guard try await center.requestAuthorization(options: [.alert, .sound]) else { return Debug.note("alert", "the Watch may not send alerts") }
                guard latest == call, let wait = call.wait(from: .now) else { return }
                let content = UNMutableNotificationContent()
                (content.title, content.body, content.sound) = (call.title, call.body, .default)
                // The completion runs off the main thread.
                center.add(UNNotificationRequest(identifier: Self.id, content: content, trigger: UNTimeIntervalNotificationTrigger(timeInterval: wait, repeats: false))) { @Sendable error in
                    if let error { Debug.note("alert", "watchOS refused the last call", error) }
                }
                Debug.note("alert", "last call at \(call.at.formatted(.iso8601))")
            } catch {
                Debug.note("alert", "can't ask to send alerts", error)
            }
        }
    }
}

extension WristAlerts: UNUserNotificationCenterDelegate {
    // Not the async form, for the same reason as the iPhone's AlertCenter.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler answer: @escaping (UNNotificationPresentationOptions) -> Void) {
        answer([.banner, .list, .sound])
    }
}

/// watchOS opens the app off screen when the iPhone sends something, and closes it again once the task is done:
/// https://developer.apple.com/documentation/watchkit/wkwatchconnectivityrefreshbackgroundtask
final class WatchAppDelegate: NSObject, WKApplicationDelegate {
    func handle(_ backgroundTasks: Set<WKRefreshBackgroundTask>) {
        for task in backgroundTasks {
            guard task is WKWatchConnectivityRefreshBackgroundTask else {
                task.setTaskCompletedWithSnapshot(false)
                continue
            }
            Task {
                // `Commute` connects as the app opens. Ten seconds at most, inside what watchOS allows.
                for _ in 0..<20 where WCSession.default.activationState != .activated || WCSession.default.hasContentPending {
                    try? await Task.sleep(for: .milliseconds(500))
                }
                // For what came last to be read, and its alert handed over.
                try? await Task.sleep(for: .seconds(1))
                task.setTaskCompletedWithSnapshot(false)
            }
        }
    }
}
