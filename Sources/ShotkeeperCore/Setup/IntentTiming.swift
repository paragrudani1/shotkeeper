import Foundation

/// The timings a Shortcuts action logs (wave 3 tickets 03 and 04; the real-Mac check reads them): when it started
/// relative to this process registering its intents ("started N ms after launch") and to the end of launch
/// (`LaunchSetupGate.launchFinishedInstant`; "before" when the action started first), and how long it ran. Counts
/// and timings only: never the query or a path (spec `docs/specs/shortcuts-spotlight-2026-11.md`, Privacy).
public struct IntentTiming: Sendable, Equatable {
    public let started: ContinuousClock.Instant
    /// Whole milliseconds from registration to `started`.
    public let sinceLaunch: Int
    /// "N ms" from the end of launch to `started`, or "before" when launch had not finished yet.
    public let sinceLaunchFinished: String

    public init(started: ContinuousClock.Instant, registeredAt: ContinuousClock.Instant,
                launchFinishedAt: ContinuousClock.Instant?) {
        self.started = started
        sinceLaunch = Self.milliseconds(registeredAt.duration(to: started))
        sinceLaunchFinished = launchFinishedAt.map { "\(Self.milliseconds($0.duration(to: started))) ms" } ?? "before"
    }

    /// Whole milliseconds from `started` to `now`.
    public func elapsed(at now: ContinuousClock.Instant = .now) -> Int {
        Self.milliseconds(started.duration(to: now))
    }

    /// A duration in whole milliseconds, rounded toward zero.
    public static func milliseconds(_ duration: Duration) -> Int {
        Int(duration.components.seconds * 1000 + duration.components.attoseconds / 1_000_000_000_000_000)
    }
}
