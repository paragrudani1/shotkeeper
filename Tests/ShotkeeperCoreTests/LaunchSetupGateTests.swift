import XCTest
@testable import ShotkeeperCore

/// Ticket 03 (wave 3): a launch that the system makes to run an App Intent in the background shows no setup window.
///
/// The gate has no `launchIsDefaultLaunch` input. Apple's `launchIsDefaultUserInfoKey` page
/// (https://developer.apple.com/documentation/appkit/nsapplication/launchisdefaultuserinfokey): "The value for this
/// key is an `NSNumber` containing a Boolean value. The value is `false` if the app was launched to open or print a
/// file, to perform a Service action, if the app had saved state that will be restored, or if the app launch was in
/// some other sense not a default launch. Otherwise its value will be `true`." The saved-state case would hide
/// setup from a user's own launch, so the app only logs the flag.
final class LaunchSetupGateTests: XCTestCase {
    func testAFirstLaunchByTheUserShowsSetup() {
        XCTAssertTrue(LaunchSetupGate().showsSetupAtLaunch(hasSeenPrivacyNotice: false))
    }

    func testSetupThatWasSeenDoesNotShowAgain() {
        XCTAssertFalse(LaunchSetupGate().showsSetupAtLaunch(hasSeenPrivacyNotice: true))
        XCTAssertFalse(LaunchSetupGate().showsSetupOnReopen(hasSeenPrivacyNotice: true))
    }

    func testAnIntentThatStartedBeforeSetupWouldShowKeepsItClosed() {
        let gate = LaunchSetupGate()
        gate.intentStarted()
        XCTAssertFalse(gate.showsSetupAtLaunch(hasSeenPrivacyNotice: false))
        XCTAssertFalse(gate.showsSetupAtLaunch(hasSeenPrivacyNotice: false), "the launch stays an intent launch")
    }

    /// The user opening the app after an intent launched it is the user asking: setup shows.
    func testReopeningAfterAnIntentLaunchShowsSetup() {
        let gate = LaunchSetupGate()
        gate.intentStarted()
        XCTAssertTrue(gate.showsSetupOnReopen(hasSeenPrivacyNotice: false))
    }

    func testLaunchFinishedIsRecordedForTheIntentLog() {
        let gate = LaunchSetupGate()
        XCTAssertNil(gate.launchFinishedInstant)
        let instant = ContinuousClock.now
        gate.launchFinished(at: instant)
        XCTAssertEqual(gate.launchFinishedInstant, instant)
        XCTAssertTrue(gate.showsSetupAtLaunch(hasSeenPrivacyNotice: false), "finishing launch is not an intent")
    }
}
