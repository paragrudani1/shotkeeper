import Foundation

/// Whether the setup window opens at launch (ticket 03 of wave 3, "Find Screenshots"). The system launches Shotkeeper
/// to run an App Intent in the background when it isn't running; that launch must show no window. AppKit doesn't say
/// whether such a launch is a "default" one, so the app asks this gate after `intentGrace`, and the intent tells the
/// gate when it starts. `docs/wiki/shortcuts-spotlight.md`, ticket 03.
public final class LaunchSetupGate: @unchecked Sendable {
    /// How long the app waits after launch before showing setup, so an intent that launched it can say so first.
    public static let intentGrace: TimeInterval = 1

    private let lock = NSLock()
    private var intentRan = false
    private var launchFinishedAt: ContinuousClock.Instant?

    public init() {}

    /// An App Intent started in this process. Setup then stays closed at launch (`showsSetupAtLaunch`).
    public func intentStarted() {
        lock.withLock { intentRan = true }
    }

    /// `applicationDidFinishLaunching` ran, for the intent's "N ms after launch finished" log line.
    public func launchFinished(at instant: ContinuousClock.Instant = .now) {
        lock.withLock { launchFinishedAt = instant }
    }

    /// When `launchFinished` was called; nil while launch hasn't finished (an intent can start before it does).
    public var launchFinishedInstant: ContinuousClock.Instant? {
        lock.withLock { launchFinishedAt }
    }

    /// Asked `intentGrace` after launch. AppKit's `launchIsDefaultLaunch` plays no part: it is also false when the app
    /// restores saved state, so a user's first launch could lose setup (approved by Parag 2026-11-28).
    public func showsSetupAtLaunch(hasSeenPrivacyNotice: Bool) -> Bool {
        guard !hasSeenPrivacyNotice else { return false }
        return !lock.withLock { intentRan }
    }

    /// The user opened the app again while it runs (Finder, Dock, Spotlight). That is the user asking, so an earlier
    /// intent launch doesn't keep setup closed.
    public func showsSetupOnReopen(hasSeenPrivacyNotice: Bool) -> Bool {
        !hasSeenPrivacyNotice
    }
}
