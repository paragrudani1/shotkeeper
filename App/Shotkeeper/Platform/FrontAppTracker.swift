import AppKit

/// The last other app that became active, for "Search in Shotkeeper": the system activates Shotkeeper before the
/// action runs (`openAppWhenRun`), so when the panel opens, the app the user was in is no longer
/// `NSWorkspace.frontmostApplication`. The panel gives the keyboard back to this app on dismiss, as it does after ⌥⌘S
/// (`docs/wiki/appkit-gotchas.md`). Started in `AppDelegate.init`, before an intent can run. On a launch made by the
/// action itself, `start()` records the frontmost app at that moment, probably still the user's app (Shotkeeper is
/// usually not active yet); the real-Mac check records what actually happens (review of PR #38).
@MainActor
final class FrontAppTracker {
    private(set) var lastOtherApp: NSRunningApplication?
    private var observer: NSObjectProtocol?

    func start() {
        guard observer == nil else { return }
        if let front = NSWorkspace.shared.frontmostApplication, front != NSRunningApplication.current {
            lastOtherApp = front
        }
        // NSWorkspace.didActivateApplicationNotification
        // (https://developer.apple.com/documentation/appkit/nsworkspace/didactivateapplicationnotification): posted on
        // NSWorkspace's own notification center; userInfo's applicationUserInfoKey holds the NSRunningApplication.
        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            // Delivered on the main queue; the app is only read there.
            nonisolated(unsafe) let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated {
                guard let app, app != NSRunningApplication.current else { return }
                self?.lastOtherApp = app
            }
        }
    }
}
