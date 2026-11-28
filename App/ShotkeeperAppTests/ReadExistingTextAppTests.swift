import ShotkeeperCore
import XCTest
@testable import Shotkeeper

/// "Read Text in Existing Screenshots…" in the app (wave 1 ticket 08): the menu starts and stops a run through the
/// coordinator, and an open search panel stays calm while a run marks many rows. The run's rules are core's
/// (`ReadExistingTextTests`), the wording too (`ReadExistingTextMenuTests`).
@MainActor
final class ReadExistingTextAppTests: TempDirectoryTestCase {
    func testTheMenuStartsAndStopsARun() async throws {
        let coordinator = AppCoordinator.forTesting(in: directory)
        coordinator.acceptPrivacyStep()
        coordinator.saveClairicSetup(accountID: "acct", token: "tok", agreedThisRun: true)
        let index = try XCTUnwrap(coordinator.index)
        try index.save(ScreenshotRow.make("Receipt", processedAt: Date()))
        var failed = ScreenshotRow.make("Invoice", processedAt: Date(timeIntervalSinceNow: -60))
        failed.textStatus = .failed
        failed.textError = TextRecognitionRunner.fileMissingReason
        try index.save(failed)
        coordinator.refreshHistory()
        XCTAssertTrue(MenuViewState.make(from: coordinator).rows.contains(.readExistingText))

        await coordinator.existingText.start()
        let started = await waitUntil { coordinator.existingText.progress?.left == 2 }
        XCTAssertTrue(started, "the progress reaches the coordinator")
        let reading = MenuViewState.make(from: coordinator)
        XCTAssertEqual(reading.status.detail, "Reading text: 2 left")
        XCTAssertTrue(reading.rows.contains(.stopReadingText))
        XCTAssertFalse(reading.rows.contains(.readExistingText))

        // Services are not started in a unit test, so nothing is read: Stop puts both rows back and hands their ids
        // to the search panel (which drops a Copy Text waiting for one of them).
        var putBack: [Int64] = []
        coordinator.existingText.onRowsPutBack = { putBack += $0 }
        await coordinator.existingText.stop()
        XCTAssertEqual(putBack.count, 2)
        let stopped = await waitUntil { coordinator.lastMessage == "Stopped reading text. 0 screenshots were read." }
        XCTAssertTrue(stopped, "the last message")
        XCTAssertNil(coordinator.existingText.progress)
        XCTAssertEqual(try index.lookup(byPath: failed.path)?.textStatus, .failed)
        XCTAssertEqual(try index.lookup(byPath: failed.path)?.textError, TextRecognitionRunner.fileMissingReason)
        let after = MenuViewState.make(from: coordinator)
        XCTAssertEqual(after.status.detail, "Idle · 2 screenshots in the index")
        XCTAssertTrue(after.rows.contains(.readExistingText), "offered again")
    }

    func testNothingToReadHidesTheItem() throws {
        let coordinator = AppCoordinator.forTesting(in: directory)
        var done = ScreenshotRow.make("Receipt", processedAt: Date())
        done.textStatus = .done
        done.recognizedText = "Total"
        try XCTUnwrap(coordinator.index).save(done)
        coordinator.refreshHistory()
        XCTAssertFalse(MenuViewState.make(from: coordinator).rows.contains(.readExistingText))
    }

    /// PR #18 review: a run marks many rows `pending` at once, one `.updated` change each. With the panel open on
    /// those rows, its debounced refresh runs a bounded number of searches, not one per row: once for Start, once
    /// for Stop.
    func testMarkingManyRowsPendingRunsABoundedNumberOfSearches() async throws {
        let index = try ScreenshotIndex.inMemory()
        for number in 1...300 {
            try index.save(ScreenshotRow.make("Receipt \(number)", processedAt: Date(timeIntervalSinceNow: Double(-number)),
                                              type: .receipt))
        }
        let controller = SearchPanelController(model: SearchViewModel(debounce: .milliseconds(150), search: { query, limit, now, calendar in
            try index.search(query, limit: limit, now: now, calendar: calendar)
        }, sources: { try index.sources() }))
        controller.indexChanges = { index.changes() }
        defer { controller.hide() }
        controller.show()
        await controller.model.waitForPendingSearch()
        XCTAssertNotNil(controller.model.selected)
        let reading = ReadExistingText(index: index)

        var before = controller.model.searchesRun
        let queued = try await reading.start()
        XCTAssertEqual(queued, 300)
        let refreshed = await waitUntil { controller.model.searchesRun > before }
        XCTAssertTrue(refreshed, "the panel shows the rows as being read")
        try await Task.sleep(for: .milliseconds(500))  // longer than the debounce: more searches would have run
        await controller.model.waitForPendingSearch()
        XCTAssertLessThanOrEqual(controller.model.searchesRun - before, 2, "300 changes, not 300 searches")
        XCTAssertEqual(controller.model.state.copyTextBadge, .reading)

        before = controller.model.searchesRun
        try await reading.stop()
        let restored = await waitUntil { controller.model.searchesRun > before }
        XCTAssertTrue(restored)
        try await Task.sleep(for: .milliseconds(500))
        await controller.model.waitForPendingSearch()
        XCTAssertLessThanOrEqual(controller.model.searchesRun - before, 2)
    }
}
