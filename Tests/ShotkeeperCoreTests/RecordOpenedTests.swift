import XCTest
@testable import ShotkeeperCore

/// Clean-up ticket 04: `ScreenshotProcessor.recordOpened(rowID:after:)` through seam 1 (stub analyzer, temp files,
/// in-memory index, real `UndoLog`, injected clock).
final class RecordOpenedTests: XCTestCase {
    var dir: TempDir!
    var index: ScreenshotIndex!
    var undoLog: UndoLog!
    var settings: Locked<AppSettings>!
    let shotName = "Screenshot 2026-01-13 at 10.22.11.png"
    let processedAt = Date(timeIntervalSince1970: 1_800_000_000)
    let openedAt = Date(timeIntervalSince1970: 1_800_003_600)

    override func setUpWithError() throws {
        dir = try TempDir()
        index = try ScreenshotIndex.inMemory()
        undoLog = UndoLog(fileURL: dir.url.appendingPathComponent("state/undo.jsonl"))
        var configured = AppSettings()
        configured.uploadGrants = [AppSettings.cloudflareSinceEver]
        settings = Locked(configured)
    }

    override func tearDown() { dir = nil }

    private func processor(_ analyzer: any ScreenshotAnalyzer = StubAnalyzer(analysis(title: "Invoice From Acme")),
                           preparer: any ImagePreparer = PassthroughImagePreparer(),
                           now: Date? = nil) -> ScreenshotProcessor {
        let settings = self.settings!
        let now = now ?? processedAt
        return ScreenshotProcessor(analyzer: analyzer, imagePreparer: preparer, index: index, undoLog: undoLog,
                                   settings: { settings.get }, now: { now })
    }

    /// A screenshot processed once, renamed "Invoice From Acme.png", as a `done` row.
    private func processedRow(contents: String = "png bytes") async throws -> IndexedScreenshot {
        let source = try dir.file(shotName, contents: contents, in: "Desktop")
        guard case .processed(let url, _, _) = try await processor().process(source) else {
            throw XCTSkip("setup did not process")
        }
        return try XCTUnwrap(index.lookup(byPath: url.path))
    }

    // MARK: The rule

    func testEveryCountedActionRecordsTheOpenAtTheClocksTime() async throws {
        for action in ScreenshotAction.allCases where action.countsAsOpen {
            index = try ScreenshotIndex.inMemory()
            let id = try index.save(.testRow("/shots/\(action).png"))
            XCTAssertTrue(processor(now: openedAt).recordOpened(rowID: id, after: action), "\(action)")
            XCTAssertEqual(try index.lookup(id: id)?.lastOpenedAt, openedAt, "\(action)")
        }
    }

    /// Selected, shown, filtered, undone, or anything in the Clean Up window: nothing is written and nothing is
    /// published (the first event the feed sees is a later, counted open of another row).
    func testActionsThatDoNotCountWriteNothingAndPublishNothing() async throws {
        let id = try index.save(.testRow("/shots/a.png"))
        let other = try index.save(.testRow("/shots/b.png"))
        let changes = index.changes()
        let processor = processor(now: openedAt)
        for action in ScreenshotAction.allCases where !action.countsAsOpen {
            XCTAssertFalse(processor.recordOpened(rowID: id, after: action), "\(action)")
            XCTAssertFalse(processor.recordOpened(at: URL(fileURLWithPath: "/shots/a.png"), after: action), "\(action)")
        }
        XCTAssertNil(try index.lookup(id: id)?.lastOpenedAt)
        XCTAssertTrue(processor.recordOpened(rowID: other, after: .open))
        let seen = await collectOrFail(changes, "the counted open's change", until: { $0.count == 1 }) ?? []
        XCTAssertEqual(seen, [IndexChange(.updated, id: other, path: "/shots/b.png")])
    }

    /// Only `done` rows (ticket 01): pending, failed, skipped and trashed rows are left alone; a missing row too.
    func testOnlyADoneRowRecordsAnOpen() throws {
        let processor = processor(now: openedAt)
        for status in [ProcessingStatus.pending, .failed, .skipped, .trashed] {
            let id = try index.save(.testRow("/shots/\(status).png") { $0.status = status })
            XCTAssertFalse(processor.recordOpened(rowID: id, after: .open), "\(status)")
            XCTAssertNil(try index.lookup(id: id)?.lastOpenedAt, "\(status)")
        }
        XCTAssertFalse(processor.recordOpened(rowID: 9_999, after: .open))
    }

    /// An open with an earlier clock (a wrong clock, an old event) never moves a later open back.
    func testALaterOpenIsKept() throws {
        let id = try index.save(.testRow("/shots/a.png"))
        XCTAssertTrue(processor(now: openedAt).recordOpened(rowID: id, after: .reveal))
        XCTAssertTrue(processor(now: processedAt).recordOpened(rowID: id, after: .copyImage))
        XCTAssertEqual(try index.lookup(id: id)?.lastOpenedAt, openedAt)
    }

    /// The toast's Edit name knows only the file: the row at that path records the open.
    func testRecordingByFileFindsTheRow() async throws {
        let row = try await processedRow()
        let renamed = try processor().rename(URL(fileURLWithPath: row.path), to: "Acme Receipt")
        XCTAssertTrue(processor(now: openedAt).recordOpened(at: renamed.finalURL, after: .editName))
        XCTAssertEqual(try index.lookup(id: row.id)?.lastOpenedAt, openedAt)
        XCTAssertFalse(processor(now: openedAt).recordOpened(at: dir.url.appendingPathComponent("none.png"), after: .open))
    }

    // MARK: Not counted

    /// Processing, a rename and its Undo record nothing by themselves: only the app's call after a counted action
    /// does. (Undo is not an open, spec "\"Never opened\"".)
    func testProcessingRenamingAndUndoRecordNoOpen() async throws {
        let row = try await processedRow()
        XCTAssertNil(row.lastOpenedAt, "processing is not an open")
        let processor = processor(now: openedAt)
        let renamed = try processor.rename(URL(fileURLWithPath: row.path), to: "Acme Receipt")
        XCTAssertNil(try index.lookup(id: row.id)?.lastOpenedAt, "the rename alone records nothing")
        _ = try processor.undo(id: XCTUnwrap(renamed.undoRecordID))
        XCTAssertNil(try index.lookup(id: row.id)?.lastOpenedAt, "an Undo is not an open")
    }

    // MARK: A stale save keeps the open (ticket 01's merge rule)

    /// The user opens the row while Analyze Again is analyzing it: the run saves the row it read before the open,
    /// and the open survives.
    func testAnalyzeAgainRacingAnOpenKeepsTheOpen() async throws {
        let row = try await processedRow()
        let openingProcessor = processor(now: openedAt)
        let analyzer = HookAnalyzer(analysis(title: "Acme Invoice For November")) {
            XCTAssertTrue(openingProcessor.recordOpened(rowID: row.id, after: .open))
        }
        let outcome = try await processor(analyzer).reanalyze(rowID: row.id)
        guard case .updated = outcome else { return XCTFail("\(outcome)") }
        XCTAssertEqual(analyzer.calls.get, 1)
        let after = try XCTUnwrap(index.lookup(id: row.id))
        XCTAssertEqual(after.title, "Acme Invoice For November", "the analysis was saved")
        XCTAssertEqual(after.lastOpenedAt, openedAt, "and the open was kept")
    }

    /// `process` can only meet an open of a `done` row when the file at that path changed (the same content is
    /// skipped as `.alreadyIndexed` before any save). An open of the old content while the new one is prepared is
    /// of another image, so ticket 01's rule drops it with the changed `content_hash`; an open after the new save
    /// is kept by later saves of the same content.
    func testProcessRacingAnOpenOfTheOldContentDropsItAndKeepsALaterOne() async throws {
        let row = try await processedRow()
        let url = URL(fileURLWithPath: row.path)
        try Data("new png bytes".utf8).write(to: url)
        let openingProcessor = processor(now: openedAt)
        let preparer = HookPreparer {
            XCTAssertTrue(openingProcessor.recordOpened(rowID: row.id, after: .quickLook), "the old row is done")
        }
        let outcome = try await processor(StubAnalyzer(analysis(title: "Acme Receipt")), preparer: preparer)
            .process(url)
        guard case .processed(let finalURL, _, _) = outcome else { return XCTFail("\(outcome)") }
        let fresh = try XCTUnwrap(index.lookup(byPath: finalURL.path))
        XCTAssertEqual(fresh.id, row.id)
        XCTAssertNil(fresh.lastOpenedAt, "the open was of the old image")

        XCTAssertTrue(openingProcessor.recordOpened(rowID: fresh.id, after: .open))
        try index.save(fresh)  // a stale copy of the row, read before the open
        XCTAssertEqual(try index.lookup(id: fresh.id)?.lastOpenedAt, openedAt, "a stale save keeps the open")
        let again = try await processor().process(finalURL)
        XCTAssertEqual(again, .skipped(.alreadyIndexed))
        XCTAssertEqual(try index.lookup(id: fresh.id)?.lastOpenedAt, openedAt)
    }
}

/// Runs `hook` inside `analyze` (the moment between a job reading the row and saving it), then returns `result`.
private final class HookAnalyzer: ScreenshotAnalyzer, @unchecked Sendable {
    let backendID = "hook"
    let result: ScreenshotAnalysis
    let hook: @Sendable () -> Void
    let calls = Locked(0)

    init(_ result: ScreenshotAnalysis, hook: @escaping @Sendable () -> Void) {
        self.result = result
        self.hook = hook
    }

    func analyze(_ image: ImagePayload, context: AnalysisContext) async throws -> ScreenshotAnalysis {
        calls.mutate { $0 += 1 }
        hook()
        return result
    }
}

/// Runs `hook` inside `prepare` (before `process` saves its fresh row), then prepares as usual.
private struct HookPreparer: ImagePreparer {
    let hook: @Sendable () -> Void

    func prepare(_ url: URL) throws -> ImagePayload {
        hook()
        return try PassthroughImagePreparer().prepare(url)
    }
}
