import AppKit
import ShotkeeperCore
import XCTest
@testable import Shotkeeper

/// Clean-up ticket 04: the search panel records one open per counted action, after it succeeded, through
/// `SearchResultActions.recordOpened` (the app delegate sends it to `FileActions.recordOpened(rowID:after:)`; core's
/// `ScreenshotAction.countsAsOpen` decides, `SearchKeyMapTests` and `RecordOpenedTests`). Open and Reveal are not
/// pressed here (they would launch Finder or another app on the runner); they call the same `opened(_:_:)`.
@MainActor
final class SearchRecordOpensAppTests: XCTestCase {
    private var index: ScreenshotIndex!
    private var controller: SearchPanelController!
    private var pasteboard: NSPasteboard!
    private var recorded: [(Int64, ScreenshotAction)] = []
    private var directory: URL!

    override func setUp() async throws {
        let index = try ScreenshotIndex.inMemory()
        self.index = index
        controller = SearchPanelController(model: SearchViewModel(debounce: .zero, search: { query, limit, now, calendar in
            try index.search(query, limit: limit, now: now, calendar: calendar)
        }, sources: { try index.sources() }))
        controller.indexChanges = { index.changes() }
        pasteboard = NSPasteboard(name: NSPasteboard.Name("shotkeeper-test-\(UUID().uuidString)"))
        controller.resultActions.pasteboard = pasteboard
        controller.resultActions.recordOpened = { [unowned self] id, action in self.recorded.append((id, action)) }
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("opens-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        controller.hide()
        pasteboard.releaseGlobally()
        try? FileManager.default.removeItem(at: directory)
    }

    /// Saves rows (a PNG on disk for each unless `onDisk` is false) and shows the panel; returns their ids, newest first.
    @discardableResult
    private func show(_ titles: [String], onDisk: Bool = true, text: String? = nil) async throws -> [Int64] {
        let rep = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 2, pixelsHigh: 2, bitsPerSample: 8,
                                                 samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                                 colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        for (offset, title) in titles.enumerated() {
            var row = ScreenshotRow.make(title, folder: directory.path,
                                         processedAt: Date().addingTimeInterval(-Double(offset)))
            if onDisk { try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: row.path)) }
            if let text {
                row.textStatus = .done
                row.recognizedText = text
            }
            try index.save(row)
        }
        controller.show()
        await controller.model.waitForPendingSearch()
        return controller.model.state.items.map(\.id)
    }

    func testCopyImageRecordsOneOpenOfTheSelectedRow() async throws {
        let ids = try await show(["Shot"])
        XCTAssertTrue(controller.handle(.copyImage))
        XCTAssertEqual(recorded.map(\.0), ids)
        XCTAssertEqual(recorded.map(\.1), [.copyImage])
    }

    func testAFailedActionRecordsNothing() async throws {
        try await show(["Gone"], onDisk: false)
        XCTAssertTrue(controller.handle(.copyImage))
        XCTAssertEqual(controller.model.pill, .problem(SearchWindowState.missingFileMessage))
        XCTAssertTrue(recorded.isEmpty, "the file is gone: nothing was copied")
    }

    func testCopyTextRecordsAnOpenOnlyWhenTextWasCopied() async throws {
        let ids = try await show(["Terminal"], text: "error: no such module")
        XCTAssertTrue(controller.handle(.copyText))
        XCTAssertEqual(recorded.map(\.0), ids)
        XCTAssertEqual(recorded.map(\.1), [.copyText])
    }

    /// Being listed, selected (↑/↓) and filtered (a chip) are not opens.
    func testSelectingAndFilteringRecordNothing() async throws {
        try await show(["One", "Two"])
        XCTAssertTrue(controller.handle(.down))
        XCTAssertTrue(controller.handle(.up))
        XCTAssertTrue(controller.handle(.chip(.code)))
        XCTAssertTrue(recorded.isEmpty)
    }

    func testQuickLookAndADragOutRecordTheirRow() async throws {
        let ids = try await show(["One", "Two"])
        controller.resultActions.quickLookOpened()
        let second = try XCTUnwrap(controller.model.state.items.last)
        controller.resultActions.draggedOut(URL(fileURLWithPath: second.path))
        XCTAssertEqual(recorded.map(\.0), [ids[0], ids[1]])
        XCTAssertEqual(recorded.map(\.1), [.quickLook, .dragOut])
    }
}
