import AppKit
import ShotkeeperCore
import XCTest
@testable import Shotkeeper

/// The Move to Trash confirmation's buttons and key rules (clean-up design §7). The open sheet is tested in
/// `CleanUpKeyRoutingTests.testTheShiftAlwaysPicksBetweenTheTwoKeysOnALetterInNewWindows`.
@MainActor
final class CleanUpTrashAlertTests: XCTestCase {

    private func key(_ characters: String, keyCode: UInt16, _ flags: NSEvent.ModifierFlags,
                     isARepeat: Bool = false) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                                       windowNumber: 0, context: nil, characters: characters,
                                       charactersIgnoringModifiers: characters, isARepeat: isARepeat, keyCode: keyCode))
    }

    /// Before the sheet opens, Cancel holds ↩ itself; AppKit's own default for a first "Cancel" is Esc and no default
    /// button (CI run 46213014174), so `make` must set it.
    func testCancelIsTheDefaultAndMoveToTrashHasNoKey() throws {
        let alert = CleanUpTrashAlert.make(.confirm(Fixtures.cleanUpConfirmationOne), thumbnail: { _ in nil })
        XCTAssertEqual(alert.buttons.map(\.title), [TrashConfirmation.cancel, TrashConfirmation.confirm])
        let cancel = alert.buttons[0], move = alert.buttons[1]
        XCTAssertEqual(cancel.keyEquivalent, "\r", "Cancel answers ↩")
        XCTAssertTrue(alert.window.defaultButtonCell === cancel.cell, "Cancel is the window's default button")
        XCTAssertEqual(move.keyEquivalent, "", "Move to Trash answers only ⌘⌫, through the key monitor")
        XCTAssertTrue(move.hasDestructiveAction, "Move to Trash is destructive (red text)")
    }

    func testCommandDeleteConfirmsOnlyAfterTheGuardAndNeverOnKeyRepeat() throws {
        let commandDelete = try key("\u{7F}", keyCode: 51, .command)
        XCTAssertEqual(CleanUpTrashAlert.keyAnswer(commandDelete, onAlert: true, since: 0), .ignore)
        XCTAssertEqual(CleanUpTrashAlert.keyAnswer(commandDelete, onAlert: true, since: 0.49), .ignore,
                       "ignored for the first 0.5 s")
        XCTAssertEqual(CleanUpTrashAlert.keyAnswer(commandDelete, onAlert: true, since: 0.5), .moveToTrash)
        XCTAssertEqual(CleanUpTrashAlert.keyAnswer(commandDelete, onAlert: true, since: 3), .moveToTrash)
        let held = try key("\u{7F}", keyCode: 51, .command, isARepeat: true)
        XCTAssertEqual(CleanUpTrashAlert.keyAnswer(held, onAlert: true, since: 3), .ignore, "a key repeat never confirms")
        // Matched by the physical key, so a layout whose Delete types something else still works.
        let otherLayout = try key("x", keyCode: 51, .command)
        XCTAssertEqual(CleanUpTrashAlert.keyAnswer(otherLayout, onAlert: true, since: 3), .moveToTrash)
    }

    func testOnlyTheAlertsOwnKeysCount() throws {
        let commandDelete = try key("\u{7F}", keyCode: 51, .command)
        let escape = try key("\u{1B}", keyCode: 53, [])
        XCTAssertEqual(CleanUpTrashAlert.keyAnswer(escape, onAlert: true, since: 0), .cancel, "Esc cancels at once")
        XCTAssertEqual(CleanUpTrashAlert.keyAnswer(commandDelete, onAlert: false, since: 3), .pass,
                       "another window (a search panel) keeps its ⌘⌫")
        XCTAssertEqual(CleanUpTrashAlert.keyAnswer(escape, onAlert: false, since: 3), .pass,
                       "another window keeps its Esc")
        XCTAssertEqual(CleanUpTrashAlert.keyAnswer(try key("\u{7F}", keyCode: 51, []), onAlert: true, since: 3), .pass,
                       "plain ⌫ is not the shortcut")
        XCTAssertEqual(CleanUpTrashAlert.keyAnswer(try key("\u{7F}", keyCode: 51, [.command, .shift]), onAlert: true,
                                                   since: 3), .pass, "⇧⌘⌫ is not the shortcut")
        XCTAssertEqual(CleanUpTrashAlert.keyAnswer(try key("\u{1B}", keyCode: 53, .command), onAlert: true, since: 3),
                       .pass, "⌘Esc is not Esc")
        XCTAssertEqual(CleanUpTrashAlert.keyAnswer(try key("\r", keyCode: 36, []), onAlert: true, since: 0), .pass,
                       "↩ goes to AppKit, which clicks the default button, Cancel")
    }
}
