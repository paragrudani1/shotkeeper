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

    public init() {}

    /// An App Intent started in this process. Setup then stays closed for the rest of this launch.
    public func intentStarted() {
        lock.withLock { intentRan = true }
    }

    /// - Parameter isDefaultLaunch: AppKit's `launchIsDefaultLaunch` (nil when the launch notification lacks it). False
    ///   means macOS launched the app for something other than the user opening it, so setup waits for the menu's
    ///   "Finish Setup…".
    public func showsSetup(hasSeenPrivacyNotice: Bool, isDefaultLaunch: Bool?) -> Bool {
        guard !hasSeenPrivacyNotice, isDefaultLaunch != false else { return false }
        return !lock.withLock { intentRan }
    }
}
