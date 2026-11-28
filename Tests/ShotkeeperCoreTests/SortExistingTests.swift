import XCTest
@testable import ShotkeeperCore

/// Seam 1 for "Sort Existing Screenshots…" (wave 2 ticket 05): `ScreenshotProcessor.sortPlan(settings:)`,
/// `sort(_:progress:)` and `undo(ids:)` with a `TempDir`, an in-memory index and a real `UndoLog`. Checks where the
/// files end up on disk, their names, the index rows and the undo records. The analyzer is a stub that fails the
/// test if it is ever called: sorting uploads and analyzes nothing.
final class SortExistingTests: XCTestCase {
    var dir: TempDir!
    var index: ScreenshotIndex!
    var undoLog: UndoLog!
    var organized: URL!
    var settings = AppSettings()
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    override func setUpWithError() throws {
        dir = try TempDir()
        index = try ScreenshotIndex.inMemory()
        undoLog = UndoLog(fileURL: dir.url.appendingPathComponent("state/undo.jsonl"))
        organized = dir.url.appendingPathComponent("Organized", isDirectory: true).standardizedFileURL
        try FileManager.default.createDirectory(at: organized, withIntermediateDirectories: true)
        settings.moveEnabled = true
        settings.organizedFolder = organized
        settings.subfolderRule = .byType
    }

    override func tearDown() { dir = nil }

    func processor(undoLog: UndoLog? = nil) -> ScreenshotProcessor {
        let settings = self.settings
        let now = self.now
        return ScreenshotProcessor(analyzer: NeverCalledAnalyzer(), imagePreparer: PassthroughImagePreparer(),
                                   index: index, undoLog: undoLog ?? self.undoLog, settings: { settings },
                                   now: { now })
    }

    /// A file at `relative` below the organized folder (or `in:` another folder) with a `done` row.
    @discardableResult
    func indexed(_ relative: String, type: ContentType = .receipt, source: String? = nil, in root: URL? = nil,
                 onDisk: Bool = true, _ configure: (inout IndexedScreenshot) -> Void = { _ in }) throws -> URL {
        let url = (root ?? organized).appendingPathComponent(relative).standardizedFileURL
        if onDisk {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("bytes of \(relative)".utf8).write(to: url)
        }
        try index.save(.testRow(url.path) {
            $0.contentType = type
            $0.sourceAppOrSite = source
            configure(&$0)
        })
        return url
    }

    func path(_ relative: String) -> String { organized.appendingPathComponent(relative).standardizedFileURL.path }

    // MARK: Plan

    func testThePlanMovesFilesNotInTheirRuleFolderAndCountsTheOthers() throws {
        try indexed("Invoice.png", type: .receipt)                        // root → Receipts
        try indexed("Old/Chat with Ann.png", type: .chat)                 // any depth → Chats
        try indexed("Receipts/Already.png", type: .receipt)               // in place
        try indexed("Gone.png", type: .code, onDisk: false)               // moved or renamed in Finder
        try indexed("Restored.png", type: .tweet) { $0.restoredByUndo = true }   // restored: not a candidate
        try indexed("Pending.png", type: .tweet) { $0.status = .pending }        // not done: not a candidate
        try indexed("Elsewhere.png", type: .code, in: dir.url.appendingPathComponent("Desktop"))  // outside

        let plan = try processor().sortPlan(settings: settings)

        XCTAssertEqual(plan.moves.map(\.from.path), [path("Invoice.png"), path("Old/Chat with Ann.png")])
        XCTAssertEqual(plan.moves.map(\.subfolder), [["Receipts"], ["Chats"]])
        XCTAssertEqual(plan.inPlace, 1)
        XCTAssertEqual(plan.missing, 1)
        XCTAssertEqual(plan.organizedFolder, organized)
        XCTAssertEqual(plan.rule, .byType)
    }

    func testNothingIsPlannedWhenTheRuleIsOffOrMovingIsOff() throws {
        try indexed("Invoice.png", type: .receipt)
        settings.subfolderRule = .off
        XCTAssertEqual(try processor().sortPlan(settings: settings), SortPlan(organizedFolder: nil, rule: .off),
                       "Off never moves files back out of subfolders (out of scope)")
        settings.subfolderRule = .byType
        settings.moveEnabled = false
        XCTAssertEqual(try processor().sortPlan(settings: settings).moves, [])
    }

    func testASourceFolderInAnotherSpellingCountsAsInPlace() throws {
        settings.subfolderRule = .bySource
        try indexed("slack/Chat.png", type: .chat, source: "Slack")   // folder made earlier as "slack"
        try indexed("Chat 2.png", type: .chat, source: "SLACK")
        try indexed("x.com/Tweet.png", type: .tweet, source: "X")

        let plan = try processor().sortPlan(settings: settings)

        XCTAssertEqual(plan.inPlace, 2)
        XCTAssertEqual(plan.moves.map(\.subfolder), [["slack"]], "reuses the existing folder")
    }

    // MARK: Run

    func testSortMovesEachFileWithItsNameUnchangedAndOneUndoRecordInOneBatch() async throws {
        try indexed("Invoice.png", type: .receipt)
        try indexed("Old/Chat with Ann.png", type: .chat)
        try indexed("Receipts/Invoice.png", type: .receipt)               // its name is taken in Receipts
        let p = processor()

        let report = await p.sort(try p.sortPlan(settings: settings))

        XCTAssertEqual(report.movedPaths, [path("Receipts/Invoice 2.png"), path("Chats/Chat with Ann.png")],
                       "names kept; a clash gives “Name 2”")
        XCTAssertEqual(read(URL(fileURLWithPath: path("Receipts/Invoice.png"))), "bytes of Receipts/Invoice.png",
                       "the file already there is untouched")
        XCTAssertEqual(read(URL(fileURLWithPath: path("Receipts/Invoice 2.png"))), "bytes of Invoice.png")
        XCTAssertFalse(FileManager.default.fileExists(atPath: path("Invoice.png")))
        XCTAssertEqual(report.skipped, 0)
        XCTAssertEqual(report.failures, [])
        XCTAssertFalse(report.stopped)

        let records = try undoLog.records()
        XCTAssertEqual(records.map(\.id), report.undoRecordIDs)
        XCTAssertEqual(records.map(\.from), [path("Invoice.png"), path("Old/Chat with Ann.png")])
        XCTAssertEqual(records.map(\.to), report.movedPaths)
        XCTAssertNotNil(records.first?.batch)
        XCTAssertEqual(Set(records.map(\.batch)).count, 1, "one batch for the whole run")
        XCTAssertEqual(try index.lookup(byPath: path("Chats/Chat with Ann.png"))?.status, .done, "the row followed")
        XCTAssertNil(try index.lookup(byPath: path("Old/Chat with Ann.png")))
    }

    func testStopEndsTheRunBetweenFilesAndLeavesTheRestWhereTheyAre() async throws {
        for n in 1...5 { try indexed("Invoice \(n).png", type: .receipt) }
        let p = processor()
        let plan = try p.sortPlan(settings: settings)
        var seen: [SortProgress] = []

        // Stop after the second file, from inside the run: no timing involved.
        let report = await p.sort(plan) { progress in
            seen.append(progress)
            if progress.done == 2 { withUnsafeCurrentTask { $0?.cancel() } }
        }

        XCTAssertEqual(seen.map(\.left), [4, 3])
        XCTAssertTrue(report.stopped)
        XCTAssertEqual(report.left, 3)
        XCTAssertEqual(report.movedPaths, [path("Receipts/Invoice 1.png"), path("Receipts/Invoice 2.png")])
        XCTAssertEqual(try undoLog.records().map(\.to), report.movedPaths, "every moved file has its undo record")
        for n in 3...5 {
            XCTAssertTrue(FileManager.default.fileExists(atPath: path("Invoice \(n).png")), "left where it was")
            XCTAssertNotNil(try index.lookup(byPath: path("Invoice \(n).png")))
        }
        XCTAssertEqual(try p.sortPlan(settings: settings).moves.count, 3, "a later Sort picks up the rest")
    }

    func testAFileThatVanishesOrIsRenamedDuringTheRunIsSkippedNotFailed() async throws {
        let gone = try indexed("Gone.png", type: .receipt)
        let renamed = try indexed("Renamed.png", type: .receipt)
        let restored = try indexed("Restored.png", type: .receipt)
        try indexed("Stays.png", type: .receipt)
        let p = processor()
        let plan = try p.sortPlan(settings: settings)
        XCTAssertEqual(plan.moves.count, 4)

        try FileManager.default.removeItem(at: gone)
        try FileManager.default.moveItem(at: renamed, to: organized.appendingPathComponent("Mine.png"))
        XCTAssertTrue(try index.markRestoredByUndo(path: restored.path))
        let report = await p.sort(plan)

        XCTAssertEqual(report.skipped, 3)
        XCTAssertEqual(report.failures, [])
        XCTAssertEqual(report.movedPaths, [path("Receipts/Stays.png")])
        XCTAssertTrue(FileManager.default.fileExists(atPath: path("Mine.png")), "the user's renamed file is left alone")
        XCTAssertTrue(FileManager.default.fileExists(atPath: restored.path), "a file restored meanwhile is left alone")
    }

    func testWhenTheUndoRecordCannotBeWrittenTheFileIsMovedBackAndCountsAsFailed() async throws {
        let source = try indexed("Invoice.png", type: .receipt)
        // The log's folder is a file, so no record can be written.
        let blocker = try dir.file("not-a-folder")
        let brokenLog = UndoLog(fileURL: blocker.appendingPathComponent("undo.jsonl"))
        let p = processor(undoLog: brokenLog)

        let report = await p.sort(try p.sortPlan(settings: settings))

        XCTAssertEqual(report.movedPaths, [])
        XCTAssertEqual(report.failures, [SortReport.Failure(path: source.path, reason: "the undo record could not be written")])
        XCTAssertEqual(read(source), "bytes of Invoice.png", "back at its old path")
        XCTAssertFalse(FileManager.default.fileExists(atPath: path("Receipts/Invoice.png")))
        XCTAssertNotNil(try index.lookup(byPath: source.path), "the row still points at the file")
    }

    /// When the file can't be put back either, the failure names where it is now (PR 48 final review), and the row
    /// follows it there.
    func testWhenTheFileCannotBePutBackTheFailureNamesWhereItIs() async throws {
        let source = try indexed("Invoice.png", type: .receipt)
        let blocker = try dir.file("not-a-folder")
        let brokenLog = UndoLog(fileURL: blocker.appendingPathComponent("undo.jsonl"))
        let renames = Locked(0)
        let firstOnly = FileOrganizer(renameNoReplace: { from, to in
            renames.mutate { $0 += 1; return $0 } == 1 ? NoReplaceRename.rename(from, to) : EACCES
        })
        let settings = self.settings
        let now = self.now
        let p = ScreenshotProcessor(analyzer: NeverCalledAnalyzer(), imagePreparer: PassthroughImagePreparer(),
                                    index: index, organizer: firstOnly, undoLog: brokenLog, settings: { settings },
                                    now: { now })

        let report = await p.sort(try p.sortPlan(settings: settings))

        XCTAssertEqual(report.failures, [SortReport.Failure(path: path("Receipts/Invoice.png"),
                                                            reason: "the undo record could not be written")])
        XCTAssertEqual(read(URL(fileURLWithPath: path("Receipts/Invoice.png"))), "bytes of Invoice.png")
        XCTAssertFalse(FileManager.default.fileExists(atPath: source.path))
        XCTAssertNotNil(try index.lookup(byPath: path("Receipts/Invoice.png")), "the row follows the file")
    }

    /// A watched folder inside the organized folder holds the watched folder's files (processed there, e.g. while
    /// moving was off), not sorted ones: they are not sorted (spec "Out of Scope"; PR 48 final review). When the
    /// watched folder is the organized folder itself, its files count as the organized folder's.
    func testFilesInAWatchedFolderInsideTheOrganizedFolderAreNotSorted() throws {
        try indexed("Inbox/Screenshot 1.png", type: .receipt)
        try indexed("Inbox/Old/Screenshot 2.png", type: .receipt)
        try indexed("Invoice.png", type: .receipt)
        let p = processor()
        let watched = organized.appendingPathComponent("Inbox", isDirectory: true)

        let plan = try p.sortPlan(settings: settings, watchedFolder: watched)
        XCTAssertEqual(plan.moves.map(\.from.path), [path("Invoice.png")])
        XCTAssertEqual(plan.inPlace + plan.missing, 0, "not counted either")

        XCTAssertEqual(try p.sortPlan(settings: settings).moves.count, 3, "without a watched folder")
        XCTAssertEqual(try p.sortPlan(settings: settings, watchedFolder: organized).moves.count, 3)
        XCTAssertEqual(try p.sortPlan(settings: settings, watchedFolder: dir.url.appendingPathComponent("Desktop"))
            .moves.count, 3, "a watched folder elsewhere changes nothing")
    }

    func testAFolderThatCannotBeMadeFailsThatFileOnlyAndNamesTheReason() async throws {
        try dir.file("Receipts", contents: "a file, not a folder", in: "Organized")
        let receipt = try indexed("Invoice.png", type: .receipt)
        try indexed("Chat.png", type: .chat)
        let p = processor()

        let report = await p.sort(try p.sortPlan(settings: settings))

        XCTAssertEqual(report.failures, [SortReport.Failure(path: receipt.path, reason: "“Receipts” is a file, not a folder")])
        XCTAssertEqual(report.movedPaths, [path("Chats/Chat.png")], "the run goes on")
        XCTAssertTrue(FileManager.default.fileExists(atPath: receipt.path), "not moved to the organized folder instead")
    }

    // MARK: Undo

    func testUndoAllPutsEachFileBackAtItsOldOrganizedPathAndTheNextPlanSkipsThem() async throws {
        try indexed("Invoice.png", type: .receipt)
        try indexed("Old/Chat.png", type: .chat)
        let p = processor()
        let report = await p.sort(try p.sortPlan(settings: settings))

        let result = p.undo(ids: report.undoRecordIDs)

        XCTAssertEqual(result.failed, [])
        XCTAssertEqual(result.restored.map(\.from), [path("Old/Chat.png"), path("Invoice.png")], "newest first")
        XCTAssertEqual(read(URL(fileURLWithPath: path("Old/Chat.png"))), "bytes of Old/Chat.png",
                       "back in the organized folder, not the watched folder")
        XCTAssertEqual(try index.lookup(byPath: path("Invoice.png"))?.restoredByUndo, true)
        let next = try p.sortPlan(settings: settings)
        XCTAssertEqual(next.moves, [], "restored files are never sorted again")
        XCTAssertEqual(next.inPlace + next.missing, 0)
    }

    /// The undo log's final flush fails after Undo All put the files back: every file still counts as restored and
    /// its row follows it, flagged restored (review of PR #41: the `try?` used to report all of them as failed).
    func testUndoAllWhoseLogFlushFailsStillUpdatesTheIndexForEveryRestoredFile() async throws {
        let failing = Locked(false)
        let log = UndoLog(fileURL: dir.url.appendingPathComponent("state/undo.jsonl"), organizer: FileOrganizer()) {
            if failing.get { throw CocoaError(.fileWriteUnknown) }
            try $0.synchronize()
        }
        try indexed("Invoice.png", type: .receipt)
        try indexed("Chat.png", type: .chat)
        let p = processor(undoLog: log)
        let report = await p.sort(try p.sortPlan(settings: settings))
        failing.set(true)

        let result = p.undo(ids: report.undoRecordIDs)

        XCTAssertEqual(result.restored.map(\.from), [path("Chat.png"), path("Invoice.png")])
        XCTAssertEqual(result.failed, [])
        XCTAssertNotNil(result.logProblem)
        for name in ["Invoice.png", "Chat.png"] {
            XCTAssertTrue(FileManager.default.fileExists(atPath: path(name)))
            XCTAssertEqual(try index.lookup(byPath: path(name))?.restoredByUndo, true, "\(name)'s row followed it")
        }
        XCTAssertNil(try index.lookup(byPath: path("Receipts/Invoice.png")))
        XCTAssertEqual(try index.stats().count, 2)
    }

    /// The menu's Undo takes the newest action: a rename made after a sort is undone first, then the whole sort.
    func testAfterASortThenARenameTheMenusUndoTakesTheRenameFirst() async throws {
        try indexed("Invoice.png", type: .receipt)
        try indexed("Chat.png", type: .chat)
        let p = processor()
        let report = await p.sort(try p.sortPlan(settings: settings))
        let renamed = try XCTUnwrap(p.rename(URL(fileURLWithPath: path("Receipts/Invoice.png")), to: "Acme Invoice")
            .undoRecordID)

        let first = try XCTUnwrap(p.lastUndoAction())
        XCTAssertFalse(first.isBatch)
        XCTAssertEqual(first.records.map(\.id), [renamed])
        XCTAssertEqual(MenuText.undoItem(action: first), "Undo: Acme Invoice")
        XCTAssertEqual(try p.undoLastAction().restored.map(\.id), [renamed])
        XCTAssertTrue(FileManager.default.fileExists(atPath: path("Receipts/Invoice.png")), "only the rename undone")

        let second = try XCTUnwrap(p.lastUndoAction())
        XCTAssertTrue(second.isBatch)
        XCTAssertEqual(second.records.map(\.id), report.undoRecordIDs)
        XCTAssertEqual(MenuText.undoItem(action: second), "Undo Sort: 2 screenshots")
    }

    /// The spec's known cost: Undo All of N files. Measured here with 1,000 (wiki, ticket 05).
    func testUndoAllOfAThousandSortedFiles() async throws {
        for n in 1...1_000 { try indexed("Invoice \(n).png", type: .receipt) }
        let p = processor()
        let report = await p.sort(try p.sortPlan(settings: settings))
        XCTAssertEqual(report.moved, 1_000)

        let start = Date()
        let result = p.undo(ids: report.undoRecordIDs)
        let seconds = Date().timeIntervalSince(start)
        print("Undo All of 1,000 sorted files: \(String(format: "%.2f", seconds)) s")

        XCTAssertEqual(result.restored.count, 1_000)
        XCTAssertEqual(result.failed, [])
        // 25 s when each record read the whole log; 0.3 s reading it once (Linux test box). A loose backstop only.
        XCTAssertLessThan(seconds, 10, "Undo All must read the undo log once, not once per record")
        XCTAssertEqual(try undoLog.records(), [])
    }

    func testTheMenusUndoTakesBackTheWholeLastSort() async throws {
        let p = processor()
        let single = try dir.file("Screenshot.png", in: "Desktop")
        try index.save(.testRow(single.standardizedFileURL.path))
        let renamed = try p.rename(single, to: "Earlier rename")   // an older, separate record
        try indexed("Invoice.png", type: .receipt)
        try indexed("Chat.png", type: .chat)
        let report = await p.sort(try p.sortPlan(settings: settings))

        let action = try XCTUnwrap(p.lastUndoAction())
        XCTAssertTrue(action.isBatch)
        XCTAssertEqual(action.records.map(\.id), report.undoRecordIDs)

        let result = try p.undoLastAction()
        XCTAssertEqual(result.restored.count, 2)
        XCTAssertTrue(FileManager.default.fileExists(atPath: path("Invoice.png")))
        XCTAssertTrue(FileManager.default.fileExists(atPath: path("Chat.png")))

        let next = try XCTUnwrap(p.lastUndoAction(), "then the earlier single rename")
        XCTAssertFalse(next.isBatch)
        XCTAssertEqual(next.records.map(\.id), [renamed.undoRecordID])
    }

    /// Clean-up ticket 03: a trash batch written after a sort is the menu's target, as a whole; `gone` lines take its
    /// records out, and once all are gone the menu's Undo is the whole sort again, undone in one action.
    func testATrashBatchAfterASortIsTheMenusTargetUntilItsRecordsAreGone() async throws {
        try indexed("Invoice.png", type: .receipt)
        try indexed("Chat.png", type: .chat)
        let p = processor()
        let report = await p.sort(try p.sortPlan(settings: settings))
        XCTAssertEqual(MenuText.undoItem(action: p.lastUndoAction()), "Undo Sort: 2 screenshots")

        let cleanUp = UUID()
        let trashed = try (1...3).map { n in
            let from = try dir.file("Copy \(n).png", in: "Desktop").standardizedFileURL
            let to = dir.url.appendingPathComponent("Trash/Copy \(n).png").standardizedFileURL
            try FileOrganizer().move(from, to: to)
            return try undoLog.appendTrash(from: from, to: to, at: now, batch: cleanUp)
        }
        let action = try XCTUnwrap(p.lastUndoAction())
        XCTAssertTrue(action.isBatch)
        XCTAssertEqual(action.kind, .trash)
        XCTAssertEqual(action.records.map(\.id), trashed.map(\.id))
        XCTAssertEqual(MenuText.undoItem(action: action), "Undo Move to Trash: 3 screenshots")

        try undoLog.markGone(id: trashed[2].id)
        XCTAssertEqual(MenuText.undoItem(action: p.lastUndoAction()), "Undo Move to Trash: 2 screenshots")
        try undoLog.markGone(id: trashed[1].id)
        XCTAssertEqual(MenuText.undoItem(action: p.lastUndoAction()), "Undo Move to Trash: Copy 1")
        try undoLog.markGone(id: trashed[0].id)

        let sort = try XCTUnwrap(p.lastUndoAction())
        XCTAssertEqual(sort.kind, .move)
        XCTAssertEqual(sort.records.map(\.id), report.undoRecordIDs)
        XCTAssertEqual(MenuText.undoItem(action: sort), "Undo Sort: 2 screenshots")
        let result = try p.undoLastAction()
        XCTAssertEqual(result.restored.map(\.id), report.undoRecordIDs.reversed(), "newest first, one action")
        XCTAssertEqual(result.failed, [])
        XCTAssertTrue(FileManager.default.fileExists(atPath: path("Invoice.png")))
        XCTAssertTrue(FileManager.default.fileExists(atPath: path("Chat.png")))
        XCTAssertNil(p.lastUndoAction())
        for record in trashed { XCTAssertTrue(FileManager.default.fileExists(atPath: record.to), "gone lines move nothing") }
    }
}

/// Sorting never analyzes: any call fails the test.
final class NeverCalledAnalyzer: ScreenshotAnalyzer, @unchecked Sendable {
    let backendID = "never"
    func analyze(_ image: ImagePayload, context: AnalysisContext) async throws -> ScreenshotAnalysis {
        XCTFail("sorting must not analyze or upload anything")
        throw CancellationError()
    }
}
