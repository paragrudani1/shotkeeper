import AppIntents
import Foundation
import ShotkeeperCore

/// What the app's intents need from the running app: the index opened at launch (nil when it failed, with the
/// reason) and the launch's setup gate. Registered with `AppDependencyManager` in `AppDelegate.init`, before an intent
/// can run: "the system can run app intents soon after your app … launches" (docs/research/spotlight-shortcuts-ocr.md
/// [AI14], https://developer.apple.com/documentation/appintents/appdependencymanager, macOS 13+).
final class ShortcutsAppAccess: Sendable {
    let index: ScreenshotIndex?
    let indexProblem: UserFacingProblem?
    let launchGate: LaunchSetupGate
    /// When this process registered its intents' dependencies, for the "started N ms after launch" log line.
    let registeredAt: ContinuousClock.Instant

    init(index: ScreenshotIndex?, indexProblem: UserFacingProblem?, launchGate: LaunchSetupGate,
         registeredAt: ContinuousClock.Instant = .now) {
        self.index = index
        self.indexProblem = indexProblem
        self.launchGate = launchGate
        self.registeredAt = registeredAt
    }

    /// Makes this the value every intent's `@AppDependency var access: ShortcutsAppAccess` gets.
    @MainActor
    func register() {
        AppDependencyManager.shared.add(dependency: self)
    }
}
