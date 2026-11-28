import XCTest
@testable import ShotkeeperCore

/// The timings both Shortcuts actions log (`IntentTiming`): one copy for Find Screenshots and Search in Shotkeeper.
final class IntentTimingTests: XCTestCase {
    private let registered = ContinuousClock.now

    func testMillisecondsSinceRegistrationAndLaunchFinished() {
        let timing = IntentTiming(started: registered + .milliseconds(1_250), registeredAt: registered,
                                  launchFinishedAt: registered + .milliseconds(400))
        XCTAssertEqual(timing.sinceLaunch, 1_250)
        XCTAssertEqual(timing.sinceLaunchFinished, "850 ms")
        XCTAssertEqual(timing.elapsed(at: timing.started + .milliseconds(37)), 37)
    }

    func testAnActionThatStartsBeforeLaunchFinishedSaysBefore() {
        let timing = IntentTiming(started: registered + .milliseconds(5), registeredAt: registered, launchFinishedAt: nil)
        XCTAssertEqual(timing.sinceLaunch, 5)
        XCTAssertEqual(timing.sinceLaunchFinished, "before")
    }

    func testMillisecondsRoundTowardZero() {
        XCTAssertEqual(IntentTiming.milliseconds(.microseconds(1_999)), 1)
        XCTAssertEqual(IntentTiming.milliseconds(.seconds(2) + .microseconds(500)), 2_000)
        XCTAssertEqual(IntentTiming.milliseconds(.zero), 0)
    }
}
