import XCTest
@testable import ShotkeeperCore

/// Wave 3 ticket 04: the "Search in Shotkeeper" action's Text goes into the search field. Design note
/// `docs/design/shortcuts-actions.md` §5: "Any text you give it is typed into the search field", and "Leave empty to
/// open the window as it is". Story 25: a shortcut passes the clipboard, which often ends in a newline.
final class ShortcutSearchTextTests: XCTestCase {
    func testNoTextOpensTheWindowAsItIs() {
        XCTAssertNil(ShortcutSearchText.fieldText(from: nil))
    }

    func testEmptyOrBlankTextOpensTheWindowAsItIs() {
        XCTAssertNil(ShortcutSearchText.fieldText(from: ""))
        XCTAssertNil(ShortcutSearchText.fieldText(from: "   "))
        XCTAssertNil(ShortcutSearchText.fieldText(from: " \n\t\r\n "), "a clipboard of only line breaks is blank")
    }

    func testTextIsTypedIntoTheFieldAsGiven() {
        XCTAssertEqual(ShortcutSearchText.fieldText(from: "invoice"), "invoice")
        XCTAssertEqual(ShortcutSearchText.fieldText(from: "stripe invoice"), "stripe invoice")
        XCTAssertEqual(ShortcutSearchText.fieldText(from: "Café #42 x.com"), "Café #42 x.com")
    }

    /// The field is one line: a copied paragraph or a trailing newline becomes words separated by single spaces.
    func testLineBreaksAndRunsOfSpacesBecomeOneSpace() {
        XCTAssertEqual(ShortcutSearchText.fieldText(from: "invoice\n"), "invoice")
        XCTAssertEqual(ShortcutSearchText.fieldText(from: "  stripe\r\ninvoice\t March  \n"), "stripe invoice March")
        XCTAssertEqual(ShortcutSearchText.fieldText(from: "stripe   invoice"), "stripe invoice")
        XCTAssertEqual(ShortcutSearchText.fieldText(from: "stripe\u{2028}invoice"), "stripe invoice",
                       "Unicode line separator")
    }
}
