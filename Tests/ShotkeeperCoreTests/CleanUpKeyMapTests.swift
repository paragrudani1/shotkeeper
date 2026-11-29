import XCTest
@testable import ShotkeeperCore

/// The Clean Up window's ⌘ keys (docs/wiki/clean-up.md, "Key routing"): exact modifiers, so ⌘A is never ⇧⌘A.
final class CleanUpKeyMapTests: XCTestCase {
    private func command(_ keyCode: Int, _ characters: String?) -> CleanUpKey? {
        CleanUpKeyMap.command(keyCode: keyCode, modifiers: [.command], characters: characters)
    }

    private func shiftCommand(_ keyCode: Int, _ characters: String?) -> CleanUpKey? {
        CleanUpKeyMap.command(keyCode: keyCode, modifiers: [.command, .shift], characters: characters)
    }

    func testEveryKeyHasExactlyOneShortcut() {
        let bound = Array(CleanUpKeyMap.commandKeys.values) + Array(CleanUpKeyMap.shiftCommandKeys.values) + [.moveToTrash]
        for key in CleanUpKey.allCases {
            XCTAssertEqual(bound.filter { $0 == key }.count, 1, "\(key)")
        }
    }

    func testTheShiftDecidesBetweenTheTwoKeysOnALetter() {
        XCTAssertEqual(command(KeyCode.a, "a"), .selectAll)
        XCTAssertEqual(shiftCommand(KeyCode.a, "A"), .selectNone)
        XCTAssertEqual(command(KeyCode.r, "r"), .reveal)
        XCTAssertEqual(shiftCommand(KeyCode.r, "R"), .checkAgain)
    }

    func testTheOtherCommandKeys() {
        XCTAssertEqual(command(KeyCode.k, "k"), .keep)
        XCTAssertEqual(command(KeyCode.y, "y"), .quickLook)
        XCTAssertEqual(command(KeyCode.t, "t"), .showOnlyTicked)
        XCTAssertEqual(command(0x2F, "."), .stop)
        XCTAssertEqual(command(KeyCode.w, "w"), .close)
        XCTAssertEqual(command(KeyCode.delete, "\u{7F}"), .moveToTrash)
        XCTAssertEqual(command(KeyCode.z, "z"), .undo)
    }

    func testOtherModifiersAndUnusedKeysGoToTheMenu() {
        XCTAssertNil(CleanUpKeyMap.command(keyCode: KeyCode.a, modifiers: [], characters: "a"))
        XCTAssertNil(CleanUpKeyMap.command(keyCode: KeyCode.a, modifiers: [.command, .option], characters: "a"))
        XCTAssertNil(CleanUpKeyMap.command(keyCode: KeyCode.a, modifiers: [.command, .control], characters: "a"))
        XCTAssertNil(CleanUpKeyMap.command(keyCode: KeyCode.delete, modifiers: [.command, .shift], characters: "\u{7F}"))
        XCTAssertNil(command(KeyCode.c, "c"), "⌘C stays Copy")
        XCTAssertNil(shiftCommand(KeyCode.k, "K"))
        XCTAssertNil(shiftCommand(KeyCode.z, "Z"), "⇧⌘Z stays the menu's Redo")
        XCTAssertNil(shiftCommand(0x2F, ">"), "⇧⌘. on US types >, not a Clean Up key")
    }

    /// Dvorak types "a" on the QWERTY A key but "r" on the O key: the typed ASCII letter wins.
    func testTheTypedASCIICharacterWinsOverThePhysicalKey() {
        XCTAssertEqual(command(KeyCode.o, "r"), .reveal)
        XCTAssertNil(command(KeyCode.r, "p"))
    }

    /// Russian: the A key types "ф", the R key "к".
    func testNonLatinLayoutsUseThePhysicalKey() {
        XCTAssertEqual(command(KeyCode.a, "ф"), .selectAll)
        XCTAssertEqual(shiftCommand(KeyCode.a, "Ф"), .selectNone)
        XCTAssertEqual(shiftCommand(KeyCode.r, "К"), .checkAgain)
        XCTAssertEqual(command(0x2F, "ю"), .stop)
        XCTAssertEqual(command(KeyCode.z, "я"), .undo)
    }
}
