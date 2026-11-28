import AppKit
import ShotkeeperCore
import XCTest
@testable import Shotkeeper

/// "Search in Shotkeeper" (wave 3 ticket 04): the action's text goes into the field through the model's `setText`,
/// then the panel opens through the same `show()` as ⌥⌘S, so filters and Esc behave as usual (story 28). The text
/// rules are core's (`ShortcutSearchTextTests`); this checks the panel performs them.
@MainActor
final class SearchShortcutAppTests: XCTestCase {
    private func makeController() -> (SearchPanelController, LockedValue<[ScreenshotQuery]>) {
        let queries = LockedValue<[ScreenshotQuery]>([])
        let controller = SearchPanelController(model: SearchViewModel(debounce: .zero) { query, _, _, _ in
            queries.withValue { $0.append(query) }
            return ScreenshotSearchResult(rows: [], matchCount: 0, totalCount: 5)
        })
        return (controller, queries)
    }

    func testTextFromTheShortcutIsSearchedInTheOpenPanel() async {
        let (controller, queries) = makeController()
        controller.show(typing: "invoice", returningFocusTo: nil)
        XCTAssertTrue(controller.isVisible)
        XCTAssertEqual(controller.model.state.text, "invoice")
        await controller.model.waitForPendingSearch()
        XCTAssertEqual(queries.value.last?.text, "invoice")
        controller.hide()
    }

    func testNoTextOpensThePanelAsItIs() async {
        let (controller, queries) = makeController()
        controller.show()
        controller.model.setText("receipt")
        controller.model.selectChip(.code)
        controller.hide()
        controller.show(typing: nil, returningFocusTo: nil)
        XCTAssertTrue(controller.isVisible)
        XCTAssertEqual(controller.model.state.text, "receipt")
        XCTAssertEqual(controller.model.state.chip, .code, "filters stay as they were")
        await controller.model.waitForPendingSearch()
        XCTAssertEqual(queries.value.last?.text, "receipt")
        controller.hide()
    }

    /// Esc first clears the typed text, then closes, as after ⌥⌘S.
    func testEscAfterAShortcutBehavesAsAfterTheHotKey() {
        let (controller, _) = makeController()
        controller.show(typing: "invoice", returningFocusTo: nil)
        XCTAssertTrue(controller.handle(.close))
        XCTAssertTrue(controller.isVisible, "the first esc only clears the query")
        XCTAssertEqual(controller.model.state.text, "")
        XCTAssertTrue(controller.handle(.close))
        XCTAssertFalse(controller.isVisible)
    }
}
