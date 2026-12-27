import ActivityKit
import CommuteCore
import UIKit

/// Keeps iOS's Live Activities to the ones `CommuteState` calls for. iOS shows them on the Lock Screen, in the
/// Dynamic Island and in the Watch's Smart Stack.
///
/// Starting one takes the app on screen. From iOS 26 that can be ahead of time, for iOS to show at its start with
/// the app closed; changing or ending one works from the background too:
/// https://developer.apple.com/documentation/activitykit/activity/request(attributes:content:pushtype:style:alertconfiguration:start:)
@MainActor
final class LiveActivities {
    /// One handed to iOS. Kept after you swipe it away, so that it doesn't come back.
    private struct Asked: Codable {
        let activity: String
        var id: LiveJourney.ID
        let start: Date
        var journey: RoutineJourney?
    }

    private static let askedKey = "liveActivities"
    private var asked: [Asked] {
        didSet { UserDefaults.standard.set(try? JSONEncoder().encode(asked), forKey: Self.askedKey) }
    }
    /// What each was last given, since iOS takes a moment to show it.
    private var shown: [String: JourneyCard] = [:]
    private var refusedAt = Date.distantPast
    /// In order, so an older one never replaces a newer.
    private var work: Task<Void, Never>?

    init() {
        asked = UserDefaults.standard.data(forKey: Self.askedKey).flatMap { try? SavedJSON.read([Asked].self, from: $0) } ?? []
    }

    /// The Reminder's Journey whose Live Activity has started.
    var started: RoutineJourney? { asked.last { $0.start <= .now && $0.journey != nil }?.journey }

    /// `knowsRoutine` is false until the app hears where you are, and those ahead then stay as they were.
    func update(to wanted: [LiveJourney], knowsRoutine: Bool) {
        guard !wanted.isEmpty || !asked.isEmpty else { return }
        let now = Date.now, isOnScreen = UIApplication.shared.applicationState != .background
        let current = Activity<JourneyActivity>.activities.filter { $0.activityState != .ended && $0.activityState != .dismissed }
        let cards = Dictionary(current.map { ($0.id, $0.content.state) }) { first, _ in first }
        var latest = asked

        for journey in wanted {
            var index = latest.firstIndex { $0.id == journey.id }
            // The one on screen goes on when you follow its Train, or yours changes.
            if index == nil, journey.start <= now {
                index = latest.firstIndex { old in old.start <= now && cards[old.activity] != nil && !wanted.contains { $0.id == old.id } }
                if let index { latest[index].id = journey.id }
            }
            if let found = index {
                let old = latest[found], isAhead = old.start > now
                if isAhead, isOnScreen, cards[old.activity] == nil || abs(old.start.timeIntervalSince(journey.start)) > 300 {
                    end(old.activity)
                    latest.remove(at: found)
                    index = nil
                } else {
                    latest[found].journey = journey.journey
                    guard let card = shown[old.activity] ?? cards[old.activity], cards[old.activity] != nil else { continue }
                    if journey.isOver {
                        end(old.activity, with: journey.card, at: max(journey.end, now))
                    } else if journey.card.isNews(after: card) {
                        shown[old.activity] = journey.card
                        inOrder { await Self.update(old.activity, to: journey.card) }
                    }
                }
            }
            if index == nil, isOnScreen, !journey.isOver, let activity = request(journey, at: now) {
                latest.append(Asked(activity: activity, id: journey.id, start: journey.start, journey: journey.journey))
            }
        }

        latest.removeAll { old in
            guard !wanted.contains(where: { $0.id == old.id }), knowsRoutine || old.start <= now || old.journey == nil else { return false }
            if cards[old.activity] != nil { end(old.activity) }
            return true
        }
        // Left by a run that crashed before it could write them down.
        for id in cards.keys where !latest.contains(where: { $0.activity == id }) && !asked.contains(where: { $0.activity == id }) { end(id) }
        if latest.map(\.activity) != asked.map(\.activity) || latest.map(\.id) != asked.map(\.id) || latest.map(\.journey) != asked.map(\.journey) { asked = latest }
    }

    private func request(_ journey: LiveJourney, at now: Date) -> String? {
        // Asked again each second otherwise, while you move.
        guard ActivityAuthorizationInfo().areActivitiesEnabled, now.timeIntervalSince(refusedAt) > 60 else { return nil }
        do {
            let activity: Activity<JourneyActivity>
            if journey.start <= now {
                activity = try Activity.request(attributes: JourneyActivity(), content: journey.card.content())
            } else if #available(iOS 26, *) {
                // iOS insists on an alert for these.
                let alert = AlertConfiguration(title: "\(journey.card.step.name) \(journey.card.step.date.time)", body: "\(journey.card.step.detail)", sound: .default)
                activity = try Activity.request(attributes: JourneyActivity(), content: journey.card.content(), pushType: nil, style: .standard, alertConfiguration: alert, start: journey.start)
            } else {
                return nil
            }
            shown[activity.id] = journey.card
            Debug.note("live", "asked for one \(journey.start <= now ? "now" : "at \(journey.start.formatted(.iso8601))")")
            return activity.id
        } catch {
            refusedAt = now
            Debug.note("live", "iOS refused one", error)
            return nil
        }
    }

    /// At once, or at a time with the last word on it.
    private func end(_ id: String, with card: JourneyCard? = nil, at date: Date? = nil) {
        shown[id] = nil
        Debug.note("live", "ended one\(date.map { ", gone at \($0.formatted(.iso8601))" } ?? "")")
        inOrder { await Self.end(id, with: card, at: date) }
    }

    private func inOrder(_ step: @escaping @Sendable () async -> Void) {
        work = Task { [work] in
            await work?.value
            await step()
        }
    }

    // Off the main thread, so that no Activity has to cross to it.
    private nonisolated static func update(_ id: String, to card: JourneyCard) async {
        for activity in Activity<JourneyActivity>.activities where activity.id == id { await activity.update(card.content()) }
    }

    private nonisolated static func end(_ id: String, with card: JourneyCard?, at date: Date?) async {
        for activity in Activity<JourneyActivity>.activities where activity.id == id {
            await activity.end(card?.content(), dismissalPolicy: date.map { .after($0) } ?? .immediate)
        }
    }
}
