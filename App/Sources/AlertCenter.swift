import CommuteCore
import Foundation
import UserNotifications

/// Hands the Ride's alerts to iOS, which taps the Watch when the iPhone is locked and the Watch is
/// on your wrist, and buzzes the iPhone otherwise:
/// https://developer.apple.com/documentation/watchos-apps/taking-advantage-of-notification-forwarding
@MainActor
final class AlertCenter: NSObject {
    private let center = UNUserNotificationCenter.current()
    /// Kept, so a relaunch in the middle of a Ride repeats nothing.
    private var plan: AlertPlan
    private var ride: Ride?
    private var realtime: Realtime?
    private var places = Places()
    private static let planKey = "alertPlan"
    private var notices: [Notice] = []
    private var settings = ReminderSettings()
    private var wantsReminders = false
    private var isTimeSensitive = true

    override init() {
        plan = UserDefaults.standard.data(forKey: Self.planKey).flatMap { try? SavedJSON.read(AlertPlan.self, from: $0) } ?? AlertPlan()
        super.init()
    }

    func update(_ ride: Ride?, switched: Switch?, realtime: Realtime?, places: Places, position: Coordinate?, settings: ReminderSettings) {
        (self.ride, self.realtime, self.places, isTimeSensitive) = (ride, realtime, places, settings.isTimeSensitive)
        let old = plan
        let changes = plan.update(ride, switched: switched, realtime: realtime, places: places, position: position, lastCall: settings.lastCallMinutes, at: .now)
        guard plan != old else { return }
        UserDefaults.standard.set(try? JSONEncoder().encode(plan), forKey: Self.planKey)
        if !changes.remove.isEmpty {
            center.removePendingNotificationRequests(withIdentifiers: changes.remove)
            Debug.note("alert", "withdrew \(changes.remove.joined(separator: ", "))")
        }
        changes.add.forEach(schedule)
    }

    /// For the Watch to send too. The Ride's comes first, as your Routine leaves the time of a Ride alone.
    var wristCall: WristCall? {
        if let ride {
            guard let alert = plan.lastCall(after: .now), ride.option.legs.indices.contains(alert.leg) else { return nil }
            let words = alert.words(for: ride, realtime: realtime, places: places)
            return WristCall(at: alert.at, title: words.title, body: words.body)
        }
        return notices.first { $0.isLastCall && $0.at > .now }.map { WristCall(at: $0.at, title: $0.words.title, body: $0.words.body) }
    }

    /// Asks once, and hands over what iOS refused before you allowed it. False when alerts are off.
    func prepare(forReminders: Bool) async -> Bool {
        wantsReminders = forReminders
        // Without this iOS shows nothing while the app is open.
        center.delegate = self
        guard ride != nil || wantsReminders else { return await center.notificationSettings().authorizationStatus != .denied }
        do {
            guard try await center.requestAuthorization(options: [.alert, .sound]) else { return false }
        } catch {
            Debug.note("alert", "can't ask to send alerts", error)
            return false
        }
        let pending = Set(await center.pendingNotificationRequests().map(\.identifier))
        plan.ahead(of: .now).filter { !pending.contains($0.id) }.forEach(schedule)
        notices.filter { !pending.contains($0.id) && $0.at > .now }.forEach(schedule)
        return true
    }

    /// Replaces every reminder of your Routine, so one for a day or a time you've dropped goes too.
    func remind(of latest: [Notice], as settings: ReminderSettings) {
        guard latest != notices || latest.isEmpty || settings != self.settings else { return }
        (notices, self.settings) = (latest, settings)
        Task {
            let old = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(RoutineJourney.idPrefix) }
            let wanted = Set(notices.map(\.id)), dropped = old.filter { !wanted.contains($0) }
            if !dropped.isEmpty { center.removePendingNotificationRequests(withIdentifiers: dropped) }
            notices.filter { $0.at > .now }.forEach(schedule)
            if !notices.isEmpty { Debug.note("alert", "\(notices.count) reminders, next at \(notices[0].at.formatted(.iso8601))") }
        }
    }

    /// You skipped it on the Watch.
    func drop(_ id: RoutineJourney.ID) {
        notices.removeAll { $0.journey.id == id }
        Task {
            let dropped = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(id) }
            center.removePendingNotificationRequests(withIdentifiers: dropped)
        }
    }

    private func schedule(_ notice: Notice) {
        let content = UNMutableNotificationContent()
        (content.title, content.body) = notice.words
        content.sound = settings.hasSound ? .default : nil
        content.interruptionLevel = settings.isTimeSensitive ? .timeSensitive : .active
        let trigger = UNCalendarNotificationTrigger(dateMatching: notice.components, repeats: false)
        let id = notice.id
        center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger)) { @Sendable error in
            if let error { Debug.note("alert", "iOS refused \(id)", error) }
        }
    }

    private func schedule(_ alert: JourneyAlert) {
        // A saved plan can be from before the Ride changed.
        guard let ride, ride.option.legs.indices.contains(alert.leg) else { return }
        let content = UNMutableNotificationContent()
        (content.title, content.body) = alert.words(for: ride, realtime: realtime, places: places)
        content.sound = .default
        // The one you can't miss, so it comes through a Focus like the reminders do.
        if case .lastCall = alert.kind, isTimeSensitive { content.interruptionLevel = .timeSensitive }
        let wait = alert.at.timeIntervalSinceNow
        let trigger = wait > 1 ? UNTimeIntervalNotificationTrigger(timeInterval: wait, repeats: false) : nil
        // The completion runs off the main thread.
        center.add(UNNotificationRequest(identifier: alert.id, content: content, trigger: trigger)) { @Sendable error in
            if let error { Debug.note("alert", "iOS refused \(alert.id)", error) }
        }
        Debug.note("alert", "\(alert.id) \(wait > 1 ? "at \(alert.at.formatted(.iso8601))" : "now")")
    }
}

extension AlertCenter: UNUserNotificationCenterDelegate {
    // Not the async form: Swift would answer it off the main thread, which UIKit can stop the app for.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler answer: @escaping (UNNotificationPresentationOptions) -> Void) {
        answer([.banner, .list, .sound])
    }
}
