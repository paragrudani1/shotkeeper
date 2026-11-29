import AppIntents
import Foundation
import ShotkeeperCore

/// What the app's intents need from the running app: the index opened at launch (nil when it failed, with the
/// reason), the launch's setup gate, and the search panel (Search in Shotkeeper). Registered with
/// `AppDependencyManager` in `AppDelegate.init`, before an intent can run: "the system can run app intents soon after your app … launches" (docs/research/spotlight-shortcuts-ocr.md
/// [AI14], https://developer.apple.com/documentation/appintents/appdependencymanager, macOS 13+).
final class ShortcutsAppAccess: Sendable {
    let index: ScreenshotIndex?
    let indexProblem: UserFacingProblem?
    let launchGate: LaunchSetupGate
    /// When this process registered its intents' dependencies, for the "started N ms after launch" log line.
    let registeredAt: ContinuousClock.Instant
    /// Opens the search panel through its ⌥⌘S `show()`, with this text typed in when not nil
    /// (`ShortcutSearchText.fieldText(from:)` already applied). Waits for the end of launch when called before it.
    let openSearch: @MainActor @Sendable (String?) -> Void

    init(index: ScreenshotIndex?, indexProblem: UserFacingProblem?, launchGate: LaunchSetupGate,
         registeredAt: ContinuousClock.Instant = .now, openSearch: @escaping @MainActor @Sendable (String?) -> Void) {
        self.index = index
        self.indexProblem = indexProblem
        self.launchGate = launchGate
        self.registeredAt = registeredAt
        self.openSearch = openSearch
    }

    /// Every action's first step: tells the setup gate an intent started (it keeps first-launch setup closed,
    /// `LaunchSetupGate`) and returns the timings its log line reports.
    func intentStarted() -> IntentTiming {
        launchGate.intentStarted()
        return IntentTiming(started: .now, registeredAt: registeredAt, launchFinishedAt: launchGate.launchFinishedInstant)
    }

    /// Makes this the value every intent's `@AppDependency var access: ShortcutsAppAccess` gets.
    @MainActor
    func register() {
        AppDependencyManager.shared.add(dependency: self)
    }
}
