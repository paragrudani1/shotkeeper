import AppKit
import ShotkeeperCore
import XCTest
@testable import Shotkeeper

/// Copy Text in the panel (wave 1 ticket 06): ⇧⌘C and the badge perform core's `CopyTextOutcome` on a private
/// pasteboard, with the pills and VoiceOver announcements, and a waiting copy follows the late-copy rule through a real
/// in-memory index and its change feed. Ticket 07: a never-read row and "Read text again" ask the runner to read the
/// row now. The rules are core's (`SearchCopyTextTests`, `TextRecognitionRunnerTests`).
@MainActor
final class SearchCopyTextAppTests: XCTestCase {
    /// The panel over an in-memory index, with a private pasteboard and recorded announcements. Read requests are
    /// recorded and marked in the index the way the runner's `readNow` marks them (`ScreenshotIndex.requestText`);
    /// the test then writes the result the runner would.
    @MainActor
    private final class Harness {
        let index: ScreenshotIndex
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("shotkeeper-test-\(UUID().uuidString)"))
        let controller: SearchPanelController
        var announced: [String] = []
        var readRequests: [Int64] = []
        var readFails = false

        init(debounce: Duration = .zero) throws {
            let index = try ScreenshotIndex.inMemory()
            self.index = index
            controller = SearchPanelController(model: SearchViewModel(debounce: debounce, search: { query, limit, now, calendar in
                try index.search(query, limit: limit, now: now, calendar: calendar)
            }, sources: { try index.sources() }))
            controller.indexChanges = { index.changes() }
            controller.resultActions.pasteboard = pasteboard
            controller.resultActions.announce = { [unowned self] in self.announced.append($0) }
            controller.resultActions.readText = { [unowned self] id in
                self.readRequests.append(id)
                if self.readFails { throw CocoaError(.fileWriteOutOfSpace) }
                return try self.index.requestText(id: id)
            }
        }

        func close() {
            controller.hide()
            pasteboard.releaseGlobally()
        }
    }

    private var harness: Harness!
    private var index: ScreenshotIndex { harness.index }
    private var pasteboard: NSPasteboard { harness.pasteboard }
    private var controller: SearchPanelController { harness.controller }
    private var announced: [String] { harness.announced }
    private var readRequests: [Int64] { harness.readRequests }

    /// A fresh harness for the test; the test closes it (`defer { close() }`).
    private func start(debounce: Duration = .zero) throws {
        harness = try Harness(debounce: debounce)
    }

    private func close() {
        harness.close()
    }

    /// Saves one row with the given text columns and shows the panel with it selected.
    @discardableResult
    private func show(status: TextStatus?, text: String? = nil, error: String? = nil,
                      source: String? = nil) async throws -> IndexedScreenshot {
        var row = ScreenshotRow.make("Terminal error", processedAt: Date(), source: source, type: .code)
        row.textStatus = status
        row.recognizedText = text
        row.textError = error
        try index.save(row)
        controller.show()
        await controller.model.waitForPendingSearch()
        let selected = try XCTUnwrap(controller.model.selected, "the saved row is shown")
        row.id = selected.id
        return row
    }

    // MARK: Ready, no text, failed, never read

    func testShiftCommandCCopiesThePlainTextAndSaysSo() async throws {
        try start()
        defer { close() }
        try await show(status: .done, text: "error: no such module 'Vision'\n  at line 2")
        XCTAssertTrue(controller.handle(.copyText))
        XCTAssertEqual(pasteboard.pasteboardItems?.count, 1)
        XCTAssertEqual(pasteboard.pasteboardItems?.first?.types, [.string])
        XCTAssertEqual(pasteboard.string(forType: .string), "error: no such module 'Vision'\n  at line 2")
        XCTAssertEqual(controller.model.pill, .textCopied)
        XCTAssertEqual(announced, ["Text copied"])
    }

    func testCommandCStillCopiesTheImage() async throws {
        try start()
        defer { close() }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("copy-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let rep = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 2, pixelsHigh: 2, bitsPerSample: 8,
                                                 samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                                 colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        var row = ScreenshotRow.make("Shot", folder: directory.path, processedAt: Date())
        try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: row.path))
        row.textStatus = .done
        row.recognizedText = "text"
        try index.save(row)
        controller.show()
        await controller.model.waitForPendingSearch()
        XCTAssertTrue(controller.handle(.copyImage))
        XCTAssertNotNil(pasteboard.data(forType: .png), "⌘C copies the image, not the text")
        XCTAssertNil(pasteboard.string(forType: .string))
        XCTAssertEqual(controller.model.pill, .copied)
    }

    func testNoTextShowsItsPillAndWritesNothing() async throws {
        try start()
        defer { close() }
        try await show(status: .noText)
        let before = pasteboard.changeCount
        XCTAssertTrue(controller.handle(.copyText))
        XCTAssertEqual(pasteboard.changeCount, before)
        XCTAssertEqual(controller.model.pill, .noText)
        XCTAssertEqual(announced, ["No text found in this screenshot."])
        XCTAssertNil(controller.model.state.copyTextBadge, "no badge for a screenshot without text")
    }

    /// ⇧⌘C on a failed row only shows why; it doesn't re-read (the badge does).
    func testAFailedReadShowsWhy() async throws {
        try start()
        defer { close() }
        try await show(status: .failed, error: "VNErrorDomain 9")
        XCTAssertTrue(controller.handle(.copyText))
        XCTAssertEqual(controller.model.pill, .problem("The text could not be read."))
        XCTAssertEqual(announced, ["The text could not be read."])
        XCTAssertEqual(controller.model.state.copyTextBadge, .readAgain)
        await controller.resultActions.readRequest?.value
        XCTAssertEqual(readRequests, [], "⇧⌘C does not re-read")
    }

    func testAFileMissingAtReadTimeGetsTheMissingFileSentence() async throws {
        try start()
        defer { close() }
        try await show(status: .failed, error: "file missing")
        XCTAssertTrue(controller.handle(.copyText))
        XCTAssertEqual(controller.model.pill, .problem(SearchWindowState.missingFileMessage))
    }

    // MARK: Ticket 07: never read, and "Read text again"

    /// The runner's write for row `row` (what `TextRecognitionRunner` stores after reading it).
    private func finishRead(_ row: IndexedScreenshot, _ result: TextRecognitionResult) throws {
        XCTAssertTrue(try index.setRecognizedText(result, recognizedBy: "test", id: row.id,
                                                  ifContentHash: row.contentHash, ifPath: row.path))
    }

    /// A never-read row shows the same badge as a ready one; ⇧⌘C reads it now, says "Reading text", and copies when
    /// the text arrives (late-copy rule).
    func testCopyTextOnANeverReadRowReadsItThenCopies() async throws {
        try start()
        defer { close() }
        let row = try await show(status: nil)
        XCTAssertEqual(controller.model.state.copyTextBadge, .copyText, "looks the same as a ready row")
        XCTAssertTrue(controller.handle(.copyText))
        await controller.resultActions.readRequest?.value
        XCTAssertEqual(readRequests, [row.id], "read now, ahead of the queue")
        XCTAssertEqual(announced, ["Reading text"])
        XCTAssertNil(controller.model.pill)
        let reading = await waitUntil { self.controller.model.state.copyTextBadge == .reading }
        XCTAssertTrue(reading, "the badge switches to reading after the mark's refresh")
        try finishRead(row, .text("Receipt 2024-03"))
        let copied = await waitUntil { self.pasteboard.string(forType: .string) == "Receipt 2024-03" }
        XCTAssertTrue(copied)
        XCTAssertEqual(pasteboard.pasteboardItems?.first?.types, [.string])
        XCTAssertEqual(controller.model.pill, .textCopied)
        XCTAssertEqual(announced, ["Reading text", "Text copied"])
    }

    /// The badge on a never-read row does what ⇧⌘C does.
    func testTheBadgeOnANeverReadRowReadsItThenCopies() async throws {
        try start()
        defer { close() }
        let row = try await show(status: nil)
        controller.resultActions.clickCopyTextBadge()
        await controller.resultActions.readRequest?.value
        XCTAssertEqual(readRequests, [row.id])
        try finishRead(row, .text("Receipt 2024-03"))
        let copied = await waitUntil { self.pasteboard.string(forType: .string) == "Receipt 2024-03" }
        XCTAssertTrue(copied)
    }

    /// Switching rows while a never-read row is being read leaves the clipboard alone; the text is still stored.
    func testSwitchingRowsDuringTheReadLeavesTheClipboardAlone() async throws {
        try start()
        defer { close() }
        var older = ScreenshotRow.make("Older", processedAt: Date(timeIntervalSinceNow: -60), type: .receipt)
        older.textStatus = .done
        older.recognizedText = "older text"
        try index.save(older)
        let row = try await show(status: nil)
        XCTAssertTrue(controller.handle(.copyText))
        await controller.resultActions.readRequest?.value
        let before = pasteboard.changeCount
        controller.model.moveSelection(by: 1)
        try finishRead(row, .text("Receipt 2024-03"))
        let refreshed = await waitUntil { self.controller.model.state.items.first { $0.id == row.id }?.textStatus == .done }
        XCTAssertTrue(refreshed)
        XCTAssertEqual(pasteboard.changeCount, before)
        XCTAssertEqual(announced, ["Reading text"])
    }

    /// "Read text again" re-queues the failed row and switches to reading; when the read succeeds the badge reads Copy
    /// Text and nothing is copied (the user didn't ask to copy).
    func testReadTextAgainReadsTheRowAndCopiesNothing() async throws {
        try start()
        defer { close() }
        let row = try await show(status: .failed, error: TextRecognitionRunner.fileMissingReason)
        let before = pasteboard.changeCount
        controller.resultActions.clickCopyTextBadge()
        await controller.resultActions.readRequest?.value
        XCTAssertEqual(readRequests, [row.id])
        let reading = await waitUntil { self.controller.model.state.copyTextBadge == .reading }
        XCTAssertTrue(reading, "the badge switches to reading")
        XCTAssertNil(controller.model.pill, "no error pill for the badge")
        try finishRead(row, .text("Boarding pass"))
        let ready = await waitUntil { self.controller.model.state.copyTextBadge == .copyText }
        XCTAssertTrue(ready)
        XCTAssertEqual(pasteboard.changeCount, before, "nothing is copied")
        XCTAssertNil(controller.model.pill)
        XCTAssertEqual(announced, [])
    }

    /// The request could not be stored (the index refused the write): say the text could not be read.
    func testARequestThatCannotBeStoredSaysTheTextCouldNotBeRead() async throws {
        try start()
        defer { close() }
        try await show(status: nil)
        harness.readFails = true
        XCTAssertTrue(controller.handle(.copyText))
        await controller.resultActions.readRequest?.value
        XCTAssertEqual(controller.model.pill, .problem("The text could not be read."))
        XCTAssertEqual(announced, ["Reading text", "The text could not be read."])
        XCTAssertNil(controller.model.state.waitingTextCopy, "a later read of the row copies nothing")
    }

    func testWithoutASelectionTheKeyIsNotHandled() throws {
        try start()
        defer { close() }
        XCTAssertFalse(controller.handle(.copyText))
    }

    func testTheDatePickerIgnoresShiftCommandC() async throws {
        try start()
        defer { close() }
        try await show(status: .done, text: "text")
        XCTAssertTrue(controller.handle(.dateFilter))
        let before = pasteboard.changeCount
        XCTAssertTrue(controller.handle(.copyText), "consumed while the picker is open")
        XCTAssertEqual(pasteboard.changeCount, before)
    }

    func testTheSourcePickerIgnoresShiftCommandC() async throws {
        try start()
        defer { close() }
        try await show(status: .done, text: "text", source: "Slack")
        await controller.model.waitForSourceLoad()
        XCTAssertTrue(controller.handle(.sourceFilter))
        XCTAssertNotNil(controller.model.state.sourcePicker, "the picker opened")
        let before = pasteboard.changeCount
        XCTAssertTrue(controller.handle(.copyText), "consumed while the picker is open")
        XCTAssertEqual(pasteboard.changeCount, before)
        XCTAssertNil(controller.model.pill)
        XCTAssertEqual(announced, [])
    }

    // MARK: Waiting (`pending`) and the late-copy rule

    func testAWaitingCopyHappensWhenTheRowIsRead() async throws {
        try start()
        defer { close() }
        let row = try await show(status: .pending)
        XCTAssertEqual(controller.model.state.copyTextBadge, .reading)
        XCTAssertTrue(controller.handle(.copyText))
        XCTAssertNil(controller.model.pill)
        try index.setRecognizedText(.text("Order #A-20417"), recognizedBy: "test", id: row.id, ifContentHash: row.contentHash, ifPath: row.path)
        let copied = await waitUntil { self.pasteboard.string(forType: .string) == "Order #A-20417" }
        XCTAssertTrue(copied, "the row's `.updated` change refreshed the panel and the copy happened")
        XCTAssertEqual(controller.model.pill, .textCopied)
        XCTAssertEqual(announced, ["Text copied"])
        XCTAssertEqual(controller.model.state.copyTextBadge, .copyText)
    }

    /// Story 37: the user copied something else while the row was read; their clipboard is left alone.
    func testAWaitingCopyLeavesANewerClipboardAlone() async throws {
        try start()
        defer { close() }
        let row = try await show(status: .pending)
        XCTAssertTrue(controller.handle(.copyText))
        pasteboard.clearContents()
        pasteboard.setString("copied meanwhile", forType: .string)
        try index.setRecognizedText(.text("Order #A-20417"), recognizedBy: "test", id: row.id, ifContentHash: row.contentHash, ifPath: row.path)
        let refreshed = await waitUntil { self.controller.model.state.copyTextBadge == .copyText }
        XCTAssertTrue(refreshed)
        XCTAssertEqual(pasteboard.string(forType: .string), "copied meanwhile")
        XCTAssertNil(controller.model.pill)
        XCTAssertEqual(announced, [])
        XCTAssertNil(controller.model.state.waitingTextCopy)
    }

    func testHidingThePanelDropsAWaitingCopy() async throws {
        try start()
        defer { close() }
        let row = try await show(status: .pending)
        XCTAssertTrue(controller.handle(.copyText))
        let before = pasteboard.changeCount
        controller.hide()
        try index.setRecognizedText(.text("Order #A-20417"), recognizedBy: "test", id: row.id, ifContentHash: row.contentHash, ifPath: row.path)
        controller.model.refresh()
        await controller.model.waitForPendingSearch()
        XCTAssertEqual(pasteboard.changeCount, before)
    }

    /// Story 36 (PR #37 review): ⇧⌘C on a queued row reads it now, ahead of the queue. A row queued by "Read Text in
    /// Existing Screenshots…" leaves that run, so Stop leaves it queued and the copy still happens.
    func testShiftCommandCOnARowQueuedByARunReadsItNowAndStopLeavesIt() async throws {
        try start()
        defer { close() }
        var row = try await show(status: nil)
        XCTAssertEqual(try index.queueExistingForText(), [row.id])
        await controller.model.waitForPendingSearch()
        let queued = await waitUntil { self.controller.model.state.copyTextBadge == .reading }
        XCTAssertTrue(queued)

        XCTAssertTrue(controller.handle(.copyText))
        await controller.resultActions.readRequest?.value
        XCTAssertEqual(readRequests, [row.id], "read now, ahead of the queue")
        XCTAssertNil(try index.lookup(id: row.id)?.textStatusBeforeRun, "no longer the run's")
        let putBack = try await ReadExistingText(index: index).stop()
        XCTAssertEqual(putBack, [], "Stop leaves it")
        row = try XCTUnwrap(index.lookup(id: row.id))
        XCTAssertEqual(row.textStatus, .pending)
        try index.setRecognizedText(.text("Order #A-20417"), recognizedBy: "test", id: row.id, ifContentHash: row.contentHash, ifPath: row.path)
        let copied = await waitUntil { self.pasteboard.string(forType: .string) == "Order #A-20417" }
        XCTAssertTrue(copied)
    }

    /// The backstop: rows Stop put back drop a Copy Text waiting for them; a copy waiting for another row is kept.
    func testRowsPutBackByStopDropTheirWaitingCopy() async throws {
        try start()
        defer { close() }
        let row = try await show(status: .pending)
        XCTAssertTrue(controller.handle(.copyText))
        controller.resultActions.readsCancelled([row.id + 1])
        XCTAssertEqual(controller.model.state.waitingTextCopy?.id, row.id)
        controller.resultActions.readsCancelled([row.id])
        XCTAssertNil(controller.model.state.waitingTextCopy)
    }

    // MARK: The change feed (refreshes while the panel is shown)

    /// Saves `count` pending rows and shows the panel with all of them listed.
    private func showPendingRows(_ count: Int) async throws -> [IndexedScreenshot] {
        var rows: [IndexedScreenshot] = []
        for number in 1...count {
            var row = ScreenshotRow.make("Receipt \(number)", processedAt: Date(timeIntervalSinceNow: Double(-number)),
                                         type: .receipt)
            row.textStatus = .pending
            row.id = try index.save(row)
            rows.append(row)
        }
        controller.show()
        await controller.model.waitForPendingSearch()
        XCTAssertEqual(Set(controller.model.state.items.map(\.id)), Set(rows.map(\.id)), "every row is listed")
        return rows
    }

    /// Ticket 07 marks many rows at once: a burst of `.updated` changes for listed rows runs one search after the
    /// debounce, not one per change.
    func testABurstOfChangesRunsOneSearch() async throws {
        try start(debounce: .milliseconds(150))
        defer { close() }
        let rows = try await showPendingRows(8)
        let before = controller.model.searchesRun
        for row in rows {
            try index.setRecognizedText(.text("Total \(row.id)"), recognizedBy: "test", id: row.id,
                                        ifContentHash: row.contentHash, ifPath: row.path)
        }
        let refreshed = await waitUntil { self.controller.model.searchesRun > before }
        XCTAssertTrue(refreshed, "the changes refreshed the panel")
        try await Task.sleep(for: .milliseconds(400))  // longer than the debounce: a second search would have run
        await controller.model.waitForPendingSearch()
        XCTAssertEqual(controller.model.searchesRun, before + 1)
        XCTAssertEqual(controller.model.state.copyTextBadge, .copyText, "the one search saw every change")
    }

    /// A change while a typed search waits for its debounce neither cancels nor delays it: one search, of the words.
    func testAChangeWhileTypingKeepsTheTypedSearch() async throws {
        try start(debounce: .milliseconds(150))
        defer { close() }
        let rows = try await showPendingRows(3)
        let before = controller.model.searchesRun
        controller.model.setText("Receipt 2")
        try index.setRecognizedText(.text("Total"), recognizedBy: "test", id: rows[0].id, ifContentHash: rows[0].contentHash, ifPath: rows[0].path)
        let searched = await waitUntil { self.controller.model.searchesRun > before }
        XCTAssertTrue(searched)
        try await Task.sleep(for: .milliseconds(400))
        await controller.model.waitForPendingSearch()
        XCTAssertEqual(controller.model.searchesRun, before + 1)
        XCTAssertEqual(controller.model.state.query.text, "Receipt 2")
        XCTAssertEqual(controller.model.selected?.title, "Receipt 2", "the typed words were searched")
    }

    /// Hiding the panel ends the subscription: a later write to a listed row runs no search.
    func testAfterHideAnIndexWriteRunsNoSearch() async throws {
        try start()
        defer { close() }
        let row = try await show(status: .pending)
        controller.hide()
        await controller.model.waitForPendingSearch()
        let before = controller.model.searchesRun
        let feed = index.changes()  // a subscriber of our own, to know the change was published
        try index.setRecognizedText(.text("Order #A-20417"), recognizedBy: "test", id: row.id, ifContentHash: row.contentHash, ifPath: row.path)
        let change = await firstChange(of: feed)
        XCTAssertEqual(change?.id, row.id, "the change was published")
        try await Task.sleep(for: .milliseconds(200))
        await controller.model.waitForPendingSearch()
        XCTAssertEqual(controller.model.searchesRun, before)
    }

    /// The first change on `feed` (`for await` keeps the iteration on the main actor).
    private func firstChange(of feed: AsyncStream<IndexChange>) async -> IndexChange? {
        for await change in feed { return change }
        return nil
    }

    /// A write to a row that is not in the list doesn't refresh the panel.
    func testAWriteToAnUnlistedRowRunsNoSearch() async throws {
        try start()
        defer { close() }
        var other = ScreenshotRow.make("Invoice", processedAt: Date(timeIntervalSinceNow: -60), type: .receipt)
        other.textStatus = .pending
        other.id = try index.save(other)
        try await show(status: .pending)
        controller.model.setText("Terminal")
        await controller.model.waitForPendingSearch()
        XCTAssertFalse(controller.model.state.items.contains { $0.id == other.id }, "the other row is not listed")
        let before = controller.model.searchesRun
        let feed = index.changes()
        try index.setRecognizedText(.text("Total"), recognizedBy: "test", id: other.id, ifContentHash: other.contentHash, ifPath: other.path)
        let change = await firstChange(of: feed)
        XCTAssertEqual(change?.id, other.id, "the change was published")
        try await Task.sleep(for: .milliseconds(200))
        await controller.model.waitForPendingSearch()
        XCTAssertEqual(controller.model.searchesRun, before)
    }

    // MARK: The badge's mouse handling

    /// A press on the badge is the badge's: no click reported to the image (so no double-click opens the file), and a
    /// release on it runs Copy Text. The next press on the image is not counted as its double-click.
    func testAClickOnTheBadgeIsNotAClickOnTheImage() throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 220), styleMask: .borderless,
                              backing: .buffered, defer: false)
        let view = FileDragView(frame: NSRect(x: 0, y: 0, width: 400, height: 220))
        window.contentView = view
        view.badgeFrame = CGRect(x: 270, y: 184, width: 120, height: 26)  // bottom-right, inset 10 (top-left origin)
        var clicks: [Int] = []
        var badgeClicks = 0
        view.onMouseDown = { clicks.append($0) }
        view.onBadgeClick = { badgeClicks += 1 }
        func event(_ type: NSEvent.EventType, x: CGFloat, y: CGFloat, clickCount: Int) throws -> NSEvent {
            // Window coordinates have their origin at the bottom left.
            try XCTUnwrap(NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: 220 - y), modifierFlags: [],
                                             timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                             eventNumber: 0, clickCount: clickCount, pressure: 1))
        }

        view.mouseDown(with: try event(.leftMouseDown, x: 300, y: 196, clickCount: 2))
        view.mouseUp(with: try event(.leftMouseUp, x: 300, y: 196, clickCount: 2))
        XCTAssertEqual(badgeClicks, 1)
        XCTAssertEqual(clicks, [], "the image never sees a press on the badge")

        view.mouseDown(with: try event(.leftMouseDown, x: 300, y: 196, clickCount: 1))
        view.mouseUp(with: try event(.leftMouseUp, x: 100, y: 100, clickCount: 1))
        XCTAssertEqual(badgeClicks, 1, "released off the badge: no action")

        view.mouseDown(with: try event(.leftMouseDown, x: 100, y: 100, clickCount: 2))
        view.mouseUp(with: try event(.leftMouseUp, x: 100, y: 100, clickCount: 2))
        XCTAssertEqual(clicks, [1], "a press right after the badge is a single click")
        view.mouseDown(with: try event(.leftMouseDown, x: 100, y: 100, clickCount: 2))
        XCTAssertEqual(clicks, [1, 2], "a real double-click on the image still opens it")

        view.badgeFrame = nil
        view.mouseDown(with: try event(.leftMouseDown, x: 300, y: 196, clickCount: 1))
        XCTAssertEqual(clicks, [1, 2, 1], "no badge: the corner is image")
    }

    /// The drag view lies over the badge, so it carries the badge's tooltip: a rectangle over the badge's frame
    /// (converted to AppKit's bottom-left origin) that asks for the badge's help text.
    func testTheDragViewShowsTheBadgeTooltip() {
        let view = FileDragView(frame: NSRect(x: 0, y: 0, width: 400, height: 220))
        view.badgeHelp = CopyTextBadge.copyText.help
        XCTAssertNil(view.badgeToolTipRect, "no badge frame yet: no tooltip")
        view.badgeFrame = CGRect(x: 270, y: 184, width: 120, height: 26)  // top-left origin
        XCTAssertEqual(view.badgeToolTipRect, NSRect(x: 270, y: 10, width: 120, height: 26))
        XCTAssertEqual(view.view(view, stringForToolTip: 0, point: NSPoint(x: 300, y: 20), userData: nil),
                       "Copy the text in this screenshot (⇧⌘C)")
        view.setFrameSize(NSSize(width: 400, height: 300))
        XCTAssertEqual(view.badgeToolTipRect, NSRect(x: 270, y: 90, width: 120, height: 26), "follows the height")
        view.badgeHelp = CopyTextBadge.readAgain.help
        XCTAssertEqual(view.view(view, stringForToolTip: 0, point: .zero, userData: nil), CopyTextBadge.readAgain.help)
        view.badgeFrame = nil
        XCTAssertNil(view.badgeToolTipRect, "no badge: no tooltip")
    }
}
