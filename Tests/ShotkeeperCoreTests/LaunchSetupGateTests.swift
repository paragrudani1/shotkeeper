import XCTest
@testable import ShotkeeperCore

/// Ticket 03 (wave 3): a launch that the system makes to run an App Intent in the background shows no setup window.
final class LaunchSetupGateTests: XCTestCase {
    func testAFirstLaunchByTheUserShowsSetup() {
        XCTAssertTrue(LaunchSetupGate().showsSetup(hasSeenPrivacyNotice: false, isDefaultLaunch: true))
    }

    func testSetupThatWasSeenDoesNotShowAgain() {
        XCTAssertFalse(LaunchSetupGate().showsSetup(hasSeenPrivacyNotice: true, isDefaultLaunch: true))
    }

    func testAnIntentThatStartedBeforeSetupWouldShowKeepsItClosed() {
        let gate = LaunchSetupGate()
        gate.intentStarted()
        XCTAssertFalse(gate.showsSetup(hasSeenPrivacyNotice: false, isDefaultLaunch: true))
        XCTAssertFalse(gate.showsSetup(hasSeenPrivacyNotice: false, isDefaultLaunch: nil), "the launch stays an intent launch")
    }

    /// AppKit's `launchIsDefaultLaunch` is false when the app "was launched to open or print a file, to perform a Service
    /// action, … or … in some other sense not a 'default' launch". Unknown (nil, the key is absent) counts as default.
    func testALaunchThatMacOSCallsNotDefaultShowsNoSetup() {
        XCTAssertFalse(LaunchSetupGate().showsSetup(hasSeenPrivacyNotice: false, isDefaultLaunch: false))
        XCTAssertTrue(LaunchSetupGate().showsSetup(hasSeenPrivacyNotice: false, isDefaultLaunch: nil))
    }
}
