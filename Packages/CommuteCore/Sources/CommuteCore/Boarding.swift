import Foundation

/// Whether you're on the Train you follow. You may have missed it, or be meeting someone off it, so
/// following it isn't enough to say so.
public struct Boarding: Sendable, Hashable {
    public enum Presence: String, Sendable, Codable { case aboard, elsewhere }

    /// Nil when nothing says either way, as before it leaves or with no position.
    public private(set) var presence: Presence?
    private var doubtedSince: Date?

    /// How long fixes have to put you elsewhere once you've been aboard. Under Park Avenue one can stray.
    static let patience: TimeInterval = 60
    /// Further than this from where the Realtime Feed has the Train, you're not on it. The Feed can be
    /// a couple of minutes behind.
    static let farAway = 5_000.0

    public init(_ presence: Presence? = nil) { self.presence = presence }

    public mutating func update(_ fix: Fix, on ride: Ride, realtime: Realtime?, in schedule: Schedule) {
        guard fix.accuracy <= 100 else { return }
        switch ride.progress(at: fix.time) {
        case .waiting: self = Boarding()
        // Off the Train by now, so where you are says nothing about it.
        case .changing, .arrived: doubtedSince = nil
        case .riding(let leg, _, _):
            if [Outlook(ride.option, realtime: realtime)].nearby(to: fix, realtime: realtime, in: schedule) != nil {
                self = Boarding(.aboard)
            } else if !isElsewhere(fix, from: ride, leg: ride.option.legs[leg], realtime: realtime, in: schedule) {
                doubtedSince = nil
            } else if presence != .aboard || fix.time.timeIntervalSince(doubtedSince ?? fix.time) >= Self.patience {
                self = Boarding(.elsewhere)
            } else if doubtedSince == nil {
                doubtedSince = fix.time
            }
        }
    }

    /// Whether `fix` can say how late the Train is: from on it, or from the platform it's yet to leave.
    /// Anywhere else near the track, staying put would look like a Train running later and later.
    public func measuresDelay(_ fix: Fix, of ride: Ride) -> Bool {
        guard fix.accuracy <= 200, let leg = ride.currentLeg(at: fix.time) else { return false }
        switch presence {
        case .aboard: return true
        case .elsewhere: return false
        case nil: return fix.coordinate.metres(to: ride.option.legs[leg].origin.coordinate) <= Ride.platformRadius
        }
    }

    private func isElsewhere(_ fix: Fix, from ride: Ride, leg: Option.Leg, realtime: Realtime?, in schedule: Schedule) -> Bool {
        // A bus has no track to be away from, and the Feed doesn't place it.
        if leg.isBus { return false }
        if leg.planned(at: fix.coordinate) == nil, schedule.path(of: leg).distance(to: fix.coordinate) > 500 { return true }
        let isCurrent = ride.delay(at: fix.time).map { $0.source == .realtime && fix.time.timeIntervalSince($0.measuredAt) < Ride.realtimeLifetime } ?? false
        guard let train = ride.trainPosition(at: fix.time, realtime: realtime, schedule: schedule), train.isLive || isCurrent else { return false }
        return train.coordinate.metres(to: fix.coordinate) > Self.farAway
    }
}
