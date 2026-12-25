import Foundation

/// Whether iOS may still show its blue location mark after the app stopped using location in the
/// background. Nothing says so, and it can outlast the app itself, so this goes by how the last run
/// ended. On a phone it stayed on after runs that ended off screen or within a second, and one of
/// three seconds, stopped on screen, cleared it.
public struct LocationMark: Sendable, Hashable, Codable {
    public static let shortestRun: TimeInterval = 3

    /// True until a run is known to have cleared it.
    public private(set) var mayLinger = true
    private var startedAt: Date?

    public init() {}

    public mutating func started(at now: Date) {
        mayLinger = true
        startedAt = now
    }

    public mutating func stopped(at now: Date, isOnScreen: Bool) {
        mayLinger = !isOnScreen || wait(at: now) > 0
        startedAt = nil
    }

    /// How much longer to run, so that stopping clears it.
    public func wait(at now: Date) -> TimeInterval {
        startedAt.map { max(0, Self.shortestRun - now.timeIntervalSince($0)) } ?? Self.shortestRun
    }
}
