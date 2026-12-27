import Foundation

/// A tap on the wrist or a buzz of the phone, for a moment of the Ride you'd miss with it in your pocket.
public struct JourneyAlert: Sendable, Hashable, Codable, Identifiable {
    public enum Kind: Sendable, Hashable, Codable {
        /// It's the Leave-by time. A canceled Train still says so, rather than letting the time pass.
        /// `from` is nil at an address you searched for, which isn't to be saved.
        case leave(from: String?, isCanceled: Bool)
        /// The Last call is near and you're still there.
        case lastCall(from: String?)
        case track(String, isChange: Bool)
        /// You get off at the next Station, to change Trains or for good.
        case nextStop
        /// Another Train has taken the place of one you can't make.
        case switched(Switch)
    }

    public let kind: Kind
    public let leg: Int
    public let at: Date

    /// The same for every version of one alert, so a new time replaces the old one.
    public var id: String {
        switch kind {
        case .leave: "leave"
        case .lastCall: "last-call"
        case .track: "track-\(leg)"
        case .nextStop: "stop-\(leg)"
        case .switched: "switched"
        }
    }
}

/// The next Last call to warn you of, in words, for the Watch to send by itself. iOS shows an alert of the
/// iPhone's on the iPhone alone while you're using that.
public struct WristCall: Sendable, Hashable, Codable {
    public let at: Date
    public let title, body: String

    public init(at: Date, title: String, body: String) { (self.at, self.title, self.body) = (at, title, body) }

    /// How long to wait, or nil when it's over. The iPhone knows of none further off than its week of Reminders.
    public func wait(from now: Date) -> TimeInterval? {
        let wait = at.timeIntervalSince(now)
        return (1...604_800).contains(wait) ? wait : nil
    }
}

/// The alerts handed to the system for one Ride. They're scheduled ahead, so they still come if iOS
/// stops the app or there's no connection, and move as the delay does.
public struct AlertPlan: Sendable, Hashable, Codable {
    /// Hand each of `add` over, replacing any with its ID, and withdraw `remove`.
    public struct Changes: Sendable, Hashable {
        public var add: [JourneyAlert] = []
        public var remove: [JourneyAlert.ID] = []
    }

    /// Less than this isn't worth a new time: fixes come every second, each with its own delay.
    static let tolerance: TimeInterval = 15
    /// On a long run to your Station, its name straight after the last stop comes too soon.
    static let nextStopNotice: TimeInterval = 300

    private var option: Option.ID?
    /// Those handed over, which includes those that have gone off.
    private var planned: [JourneyAlert.ID: JourneyAlert] = [:]
    /// The Track last seen for each leg: empty when the Realtime Feed had the Train but no Track yet.
    private var tracks: [Int: String] = [:]

    public init() {}

    /// The Last call that's still to go off.
    public func lastCall(after now: Date) -> JourneyAlert? { planned["last-call"].flatMap { $0.at > now ? $0 : nil } }

    /// Those still to go off.
    public func ahead(of now: Date) -> [JourneyAlert] { planned.values.filter { $0.at > now } }

    /// `position` is where you are now, if that's known well. `switched` is set when `ride` took another's place.
    /// `lastCall` is how many minutes before the Last call to say so, or 0 for never.
    public mutating func update(_ ride: Ride?, switched: Switch? = nil, realtime: Realtime?, places: Places, position: Coordinate?, lastCall: Int = 0, at now: Date) -> Changes {
        var changes = Changes()
        if ride?.option.id != option {
            changes.remove = planned.keys.sorted()
            self = AlertPlan()
            option = ride?.option.id
            // You're looking at the Track as you choose the Train.
            if let ride { _ = newTracks(Outlook(ride.option, realtime: realtime), at: now) }
            if let switched, switched.isRoutine != true { changes.add.append(JourneyAlert(kind: .switched(switched), leg: switched.leg, at: now)) }
        }
        guard let ride else { return changes }

        let outlook = Outlook(ride.option, realtime: realtime)
        let timed = [leave(ride, outlook, realtime: realtime, places: places, position: position, at: now),
                     lastCall > 0 ? self.lastCall(ride, outlook, realtime: realtime, places: places, position: position, minutesBefore: lastCall, at: now) : nil].compactMap { $0 }
            + ride.option.legs.indices.filter { !outlook.legs[$0].isCanceled }.compactMap { nextStop(ride, leg: $0, at: now) }
        for alert in timed {
            if let old = planned[alert.id] {
                guard old.at > now else { continue }  // gone off
                if old.kind == alert.kind, abs(old.at.timeIntervalSince(alert.at)) < Self.tolerance { continue }
            } else if alert.at <= now {
                // Its time had passed when you chose the Train. A later delay can still bring it back.
                continue
            }
            planned[alert.id] = alert
            changes.add.append(alert)
        }
        for alert in planned.values where alert.at > now && !timed.contains(where: { $0.id == alert.id }) {
            planned[alert.id] = nil
            changes.remove.append(alert.id)
        }
        changes.add += newTracks(outlook, at: now)
        return changes
    }

    private func leave(_ ride: Ride, _ outlook: Outlook, realtime: Realtime?, places: Places, position: Coordinate?, at now: Date) -> JourneyAlert? {
        let plan = Plan(ride, realtime: realtime, places: places)
        guard let start = plan.start, let leaveBy = plan.leaveBy, now < plan.departure else { return nil }
        if let position, start.isBehind(position, headingFor: ride.option.legs[0].origin) { return nil }
        return JourneyAlert(kind: .leave(from: start.isSaved ? start.nameInSentence : nil, isCanceled: outlook.isCanceled), leg: 0, at: leaveBy)
    }

    /// None when it would come with the one to leave, or before.
    private func lastCall(_ ride: Ride, _ outlook: Outlook, realtime: Realtime?, places: Places, position: Coordinate?, minutesBefore: Int, at now: Date) -> JourneyAlert? {
        let plan = Plan(ride, realtime: realtime, places: places)
        guard !outlook.isCanceled, let start = plan.start, let leaveBy = plan.leaveBy, let lastCall = plan.lastCall, now < lastCall else { return nil }
        if let position, start.isBehind(position, headingFor: ride.option.legs[0].origin, by: Plan.End.outOfTheDoor) { return nil }
        let time = lastCall.addingTimeInterval(-Double(minutesBefore) * 60)
        return time > leaveBy ? JourneyAlert(kind: .lastCall(from: start.isSaved ? start.nameInSentence : nil), leg: 0, at: time) : nil
    }

    private func nextStop(_ ride: Ride, leg: Int, at now: Date) -> JourneyAlert? {
        let calls = ride.option.legs[leg].calls.suffix(2).map { ride.expected($0, leg: leg) }
        guard calls.count == 2, now < calls[1].arrival else { return nil }
        return JourneyAlert(kind: .nextStop, leg: leg, at: max(calls[0].departure, calls[1].arrival.addingTimeInterval(-Self.nextStopNotice)))
    }

    /// Only Grand Central posts a Track late. Elsewhere the Feed has it hours ahead and it's the
    /// planned one (checked 2026-12-24), which is no news.
    private mutating func newTracks(_ outlook: Outlook, at now: Date) -> [JourneyAlert] {
        var alerts: [JourneyAlert] = []
        for (index, leg) in outlook.legs.enumerated() where leg.isLive && !leg.isCanceled && !leg.hasDeparted && now < leg.departure {
            guard case .posted(let track) = leg.track else {
                if tracks[index] == nil { tracks[index] = "" }
                continue
            }
            let last = tracks.updateValue(track, forKey: index) ?? outlook.option.legs[index].track
            if last != track { alerts.append(JourneyAlert(kind: .track(track, isChange: last?.isEmpty == false), leg: index, at: now)) }
        }
        return alerts
    }
}

extension Ride {
    static let followedAhead: TimeInterval = 10_800

    /// While there may be a delay or a Track to hear about, so it's worth the battery to run off
    /// screen. Not all night for a Train you chose the evening before.
    public func needsFollowing(at now: Date) -> Bool { now < arrival && option.departure.timeIntervalSince(now) <= Self.followedAhead }

    /// The Realtime Feed changes about twice a minute, but only a Train you're about to board needs all of it.
    public func feedInterval(at now: Date) -> TimeInterval {
        option.legs.contains { (-300...1_800).contains($0.departure.timeIntervalSince(now)) } ? 30 : 120
    }
}
