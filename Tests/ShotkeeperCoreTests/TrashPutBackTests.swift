import XCTest
#if canImport(Glibc)
import Glibc
#elseif canImport(Darwin)
import Darwin
#endif
@testable import ShotkeeperCore

/// Seam 1 for clean-up ticket 09: `ScreenshotProcessor.undo` / `undo(ids:)` / `undoLastAction()`, `reconcileTrash()`
/// and `process`, with a `TempDir` holding a watched folder ("Desktop"), an organized folder and a fake Trash; an
/// in-memory index; a real `UndoLog`; a `FileOrganizer` whose trash primitive is a no-replace move into the fake
/// Trash and whose `lstat` can answer `EPERM` for chosen paths (TCC, which root in Docker can't produce); and a stub
/// analyzer with consent given, so any analysis would be recorded. Checks files, rows, undo records and wording.
final class TrashPutBackTests: XCTestCase {
    var dir: TempDir!
    var index: ScreenshotIndex!
    var undoLogURL: URL!
    var desktop: URL!
    var organized: URL!
    var trash: URL!
    var analyzer: StubAnalyzer!
    /// Paths (prefixes) whose `lstat` answers `EPERM`.
    let blocked = Locked<[String]>([])
    /// Rename results forced for a source prefix (e.g. `EPERM` from the Trash).
    let renameErrors = Locked<[String: Int32]>([:])
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    override func setUpWithError() throws {
        dir = try TempDir()
        index = try ScreenshotIndex.inMemory()
        undoLogURL = dir.url.appendingPathComponent("state/undo.jsonl")
        desktop = dir.url.appendingPathComponent("Desktop", isDirectory: true).standardizedFileURL
        organized = dir.url.appendingPathComponent("Screenshots", isDirectory: true).standardizedFileURL
        trash = dir.url.appendingPathComponent(".Trash", isDirectory: true).standardizedFileURL
        for folder in [desktop!, organized!, trash!] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        analyzer = StubAnalyzer(analysis(title: "Something New"))
    }

    override func tearDown() { dir = nil }

    var organizer: FileOrganizer {
        let trash = self.trash!, blocked = self.blocked, renameErrors = self.renameErrors
        return FileOrganizer(renameNoReplace: { from, to in
            if let forced = renameErrors.get.first(where: { from.hasPrefix($0.key) })?.value { return forced }
            return NoReplaceRename.rename(from, to)
        }, trashPrimitive: { url in
            for suffix in 1...99 {
                let target = trash.appendingPathComponent(FileOrganizer.filename(
                    stem: url.deletingPathExtension().lastPathComponent, ext: url.pathExtension, suffix: suffix))
                let result = NoReplaceRename.rename(url.path, target.path)
                if result == 0 { return target }
                if result != EEXIST { throw POSIXError(POSIXErrorCode(rawValue: result) ?? .EIO) }
            }
            throw POSIXError(.EEXIST)
        }, lstat: { path in
            blocked.get.contains(where: { path.hasPrefix($0) }) ? EPERM : FileOrganizer.lstatErrno(path)
        })
    }

    func processor(trashPrimitive: (@Sendable (URL) throws -> URL?)? = nil) -> ScreenshotProcessor {
        let now = self.now
        var configured = AppSettings()
        configured.uploadGrants = [AppSettings.cloudflareSinceEver]
        let settings = configured
        let organizer = trashPrimitive.map { FileOrganizer(trashPrimitive: $0) } ?? self.organizer
        return ScreenshotProcessor(analyzer: analyzer, imagePreparer: PassthroughImagePreparer(), index: index,
                                   organizer: organizer, undoLog: UndoLog(fileURL: undoLogURL, organizer: organizer),
                                   settings: { settings }, now: { now })
    }

    struct Binned {
        var original: URL
        var inTrash: URL
        var record: UndoRecord
        var rowID: Int64
    }

    /// What a Clean Up run does to one indexed file: the Trash call, the trash record, `markTrashed`.
    @discardableResult
    func binned(_ name: String, _ contents: String, in folder: URL? = nil, batch: UUID = UUID()) throws -> Binned {
        let url = (folder ?? organized).appendingPathComponent(name).standardizedFileURL
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(contents.utf8).write(to: url)
        let hash = try ContentFingerprint.compute(for: url)
        let id = try index.save(.testRow(url.path) {
            $0.title = "Title of \(url.deletingPathExtension().lastPathComponent)"
            $0.tags = ["receipt", "acme"]
            $0.contentHash = hash
        })
        let inTrash = try organizer.trash(url)
        let record = try UndoLog(fileURL: undoLogURL).appendTrash(from: url, to: inTrash, at: now, batch: batch)
        XCTAssertTrue(try index.markTrashed(id: id, trashPath: inTrash.path))
        return Binned(original: url, inTrash: inTrash, record: record, rowID: id)
    }

    /// Finder's Put Back, or a drag back: a plain rename, outside Shotkeeper.
    func putBackByHand(_ binned: Binned, to destination: URL? = nil) {
        XCTAssertEqual(NoReplaceRename.rename(binned.inTrash.path, (destination ?? binned.original).path), 0)
    }

    var records: [UndoRecord] { (try? UndoLog(fileURL: undoLogURL).records()) ?? [] }

    // MARK: The Trash was emptied

    func testAnEmptiedTrashRemovesTheRowAndMarksItsRecordGone() async throws {
        let kept = try binned("Kept.png", "kept")
        let emptied = try binned("Invoice.png", "invoice")
        try FileManager.default.removeItem(at: emptied.inTrash)  // the test's fake Trash, emptied
        let changes = index.changes()

        let report = processor().reconcileTrash()

        XCTAssertEqual(report.removed, [emptied.rowID])
        XCTAssertEqual(report.inTrash, [kept.rowID])
        XCTAssertNil(try index.lookup(id: emptied.rowID), "the row is gone")
        XCTAssertEqual(try index.lookup(id: kept.rowID)?.status, .trashed, "still in the Trash: nothing")
        XCTAssertEqual(records.map(\.id), [kept.record.id], "a gone line: Undo no longer offers it")
        let events = await collectOrFail(changes, "the row's .removed") { $0.contains { $0.kind == .removed } }
        XCTAssertEqual(events?.filter { $0.kind == .removed }.map(\.id), [emptied.rowID])
        XCTAssertEqual(analyzer.calls.get.count, 0)
    }

    /// Undo after the Trash was emptied: `fileNotAtDestination`, a `gone` line, the row removed by reconcile, and the
    /// menu's Undo moves to the record before it.
    func testUndoOfAFileNoLongerInTheTrashMovesTheMenuToThePreviousRecord() throws {
        let earlier = try binned("Earlier.png", "earlier")
        let emptied = try binned("Invoice.png", "invoice")
        try FileManager.default.removeItem(at: emptied.inTrash)
        let p = processor()
        XCTAssertEqual(p.lastUndoAction()?.records.map(\.id), [emptied.record.id])

        let result = try p.undoLastAction()

        XCTAssertEqual(result.restored, [])
        XCTAssertEqual(result.failures, [UndoFailure(record: emptied.record, reason: .noLongerInTrash)])
        XCTAssertEqual(p.lastUndoAction()?.records.map(\.id), [earlier.record.id], "the menu's Undo moved back one")
        XCTAssertNil(try index.lookup(id: emptied.rowID), "reconcile ran: the row is removed")
        XCTAssertEqual(MoveBackText.errorToast(result.failures).title,
                       "Can't move “Invoice” back. It's no longer in the Trash; the Trash may have been emptied.")

        // The single-record path says the same and settles the same way.
        try FileManager.default.removeItem(at: earlier.inTrash)
        XCTAssertThrowsError(try p.undo(id: earlier.record.id)) {
            XCTAssertEqual($0 as? UndoError, .fileNotAtDestination(earlier.inTrash.path))
            XCTAssertEqual(MoveBackFailure($0), .noLongerInTrash)
        }
        XCTAssertEqual(records, [])
        XCTAssertNil(try index.lookup(id: earlier.rowID))
        XCTAssertNil(p.lastUndoAction())
    }

    // MARK: Put back by hand

    /// Finder's Put Back into a folder the watcher doesn't see: reconcile brings the row back with its title and tags.
    func testAHandPutBackOutsideTheWatchedFolderComesBackThroughReconcile() throws {
        let binned = try binned("Receipts/Invoice.png", "invoice")
        putBackByHand(binned)

        let report = processor().reconcileTrash()

        XCTAssertEqual(report.putBack, [binned.rowID])
        let row = try XCTUnwrap(try index.lookup(id: binned.rowID))
        XCTAssertEqual(row.status, .done)
        XCTAssertEqual(row.path, binned.original.path)
        XCTAssertNil(row.trashedFrom)
        XCTAssertEqual(row.title, "Title of Invoice")
        XCTAssertEqual(row.tags, ["receipt", "acme"])
        XCTAssertEqual(records, [], "the file isn't in the Trash: Undo no longer offers it")
        XCTAssertEqual(read(binned.original), "invoice")
        XCTAssertEqual(analyzer.calls.get.count, 0)
    }

    /// Finder's Put Back into the watched folder: the watcher's `process` puts the row back before any analysis.
    func testAHandPutBackIntoTheWatchedFolderComesBackThroughProcessWithoutAnalysis() async throws {
        let binned = try binned("Screenshot 2026-11-21 at 15.10.02.png", "shot", in: desktop)
        putBackByHand(binned)

        let outcome = try await processor().process(binned.original)

        XCTAssertEqual(outcome, .skipped(.alreadyIndexed))
        XCTAssertEqual(analyzer.calls.get.count, 0, "nothing analyzed, nothing uploaded")
        let row = try XCTUnwrap(try index.lookup(id: binned.rowID))
        XCTAssertEqual(row.status, .done)
        XCTAssertEqual(row.path, binned.original.path)
        XCTAssertEqual(row.title, "Title of Screenshot 2026-11-21 at 15.10.02")
        XCTAssertEqual(records, [])
        XCTAssertEqual(read(binned.original), "shot", "not renamed")
    }

    /// The put-back rule runs before the consent, Pause and exclusion checks: they are about analyzing, and putting a
    /// row back analyzes nothing. Without consent, `process` would otherwise stop at `.awaitingConsent`.
    func testThePutBackRuleRunsWithoutConsent() async throws {
        let binned = try binned("Screenshot 2026-11-21 at 15.10.02.png", "shot", in: desktop)
        putBackByHand(binned)
        let now = self.now
        var configured = AppSettings()
        configured.uploadGrants = []  // no consent
        let settings = configured
        let p = ScreenshotProcessor(analyzer: analyzer, imagePreparer: PassthroughImagePreparer(), index: index,
                                    organizer: organizer, undoLog: UndoLog(fileURL: undoLogURL, organizer: organizer),
                                    settings: { settings }, now: { now })
        let outcome = try await p.process(binned.original)
        XCTAssertEqual(outcome, .skipped(.alreadyIndexed))
        XCTAssertEqual(try index.lookup(id: binned.rowID)?.status, .done)
    }

    /// Undo's index update first, the watcher after: `process` sees a `done` row with the same content.
    func testUndoThenTheWatcherAnalyzesNothing() async throws {
        let binned = try binned("Screenshot 2026-11-21 at 15.10.02.png", "shot", in: desktop)
        let p = processor()
        let result = p.undo(ids: [binned.record.id])
        XCTAssertEqual(result.restored.map(\.id), [binned.record.id])
        XCTAssertEqual(result.backInSearch, 1)
        let outcome = try await p.process(binned.original)
        XCTAssertEqual(outcome, .skipped(.alreadyIndexed))
        XCTAssertEqual(analyzer.calls.get.count, 0)
    }

    /// Finder's "Keep Both": another file took the name, so the screenshot came back as "Invoice 2.png".
    func testAKeepBothPutBackComesBackAtItsNewName() async throws {
        let outside = try binned("Receipts/Invoice.png", "invoice")
        let watched = try binned("Chat.png", "chat", in: desktop)
        for b in [outside, watched] {
            try Data("someone else's".utf8).write(to: b.original)
            putBackByHand(b, to: b.original.deletingLastPathComponent().appendingPathComponent(
                b.original.deletingPathExtension().lastPathComponent + " 2.png"))
        }
        let p = processor()

        let watchedBack = desktop.appendingPathComponent("Chat 2.png")
        let outcome = try await p.process(watchedBack)
        XCTAssertEqual(outcome, .skipped(.alreadyIndexed))
        XCTAssertEqual(try index.lookup(id: watched.rowID)?.path, watchedBack.path)
        XCTAssertEqual(try index.lookup(id: watched.rowID)?.status, .done)

        XCTAssertEqual(p.reconcileTrash().putBack, [outside.rowID])
        XCTAssertEqual(try index.lookup(id: outside.rowID)?.path,
                       organized.appendingPathComponent("Receipts/Invoice 2.png").path)
        XCTAssertEqual(read(outside.original), "someone else's", "the other file is untouched")
        XCTAssertNil(try index.lookup(byPath: outside.original.path), "and gets no row from this")
        XCTAssertEqual(records, [])
        XCTAssertEqual(analyzer.calls.get.count, 0)
    }

    /// `markPutBack` trusts its caller, so the fingerprint is checked first: another file at the original path is not
    /// the screenshot, and the row is removed once the Trash path is empty (files moved elsewhere aren't followed).
    func testAnotherFileAtTheOriginalPathIsNeverTakenForTheScreenshot() async throws {
        let binned = try binned("Receipts/Invoice.png", "invoice")
        try FileManager.default.removeItem(at: binned.inTrash)
        try Data("a different image".utf8).write(to: binned.original)

        XCTAssertEqual(processor().reconcileTrash().removed, [binned.rowID])
        XCTAssertNil(try index.lookup(byPath: binned.original.path))
        XCTAssertEqual(read(binned.original), "a different image")
    }

    /// A copy taken out of the Trash while the file is still there is not a put-back: the trashed row stays and the
    /// copy is analyzed as new (ticket 01's `lookup(byHash:)` rule).
    func testACopyOfAFileStillInTheTrashIsNotAPutBack() async throws {
        let binned = try binned("Screenshot 2026-11-21 at 15.10.02.png", "shot", in: desktop)
        try FileManager.default.copyItem(at: binned.inTrash, to: binned.original)
        // Same content, and the same fingerprint as the row (copyItem keeps the modification date here or not;
        // either way the Trash path still has the file).
        let p = processor()
        XCTAssertEqual(p.reconcileTrash().inTrash, [binned.rowID])
        _ = try await p.process(binned.original)
        XCTAssertEqual(try index.lookup(id: binned.rowID)?.status, .trashed)
        XCTAssertEqual(try index.lookup(id: binned.rowID)?.path, binned.inTrash.path)
    }

    // MARK: Undo can't, and keeps the file in the Trash

    func testAnOccupiedPathKeepsTheFileInTheTrashAndTheRecordUndoable() throws {
        let binned = try binned("Receipts/Invoice.png", "invoice")
        try Data("someone else's".utf8).write(to: binned.original)
        let p = processor()

        let result = p.undo(ids: [binned.record.id])

        XCTAssertEqual(result.failures, [UndoFailure(record: binned.record, reason: .nameTaken)])
        XCTAssertEqual(read(binned.original), "someone else's", "nothing replaced")
        XCTAssertEqual(read(binned.inTrash), "invoice", "still in the Trash")
        XCTAssertEqual(records, [binned.record], "still undoable")
        XCTAssertEqual(try index.lookup(id: binned.rowID)?.status, .trashed)
        XCTAssertEqual(p.reconcileTrash().inTrash, [binned.rowID])
        let toast = MoveBackText.errorToast(result.failures)
        XCTAssertEqual(toast.title, "Can't move “Invoice” back. A file named “Invoice.png” is already in “Receipts”. "
                       + "The screenshot is still in the Trash.")
        XCTAssertEqual(toast.revealTitle, "Reveal in Finder")
        XCTAssertEqual(toast.revealPaths, [binned.inTrash.path], "selects the file in the Trash")
    }

    func testAMissingFolderIsNeverRecreated() throws {
        let binned = try binned("Receipts/Invoice.png", "invoice")
        try FileManager.default.removeItem(at: binned.original.deletingLastPathComponent())

        let result = processor().undo(ids: [binned.record.id])

        XCTAssertEqual(result.failures, [UndoFailure(record: binned.record, reason: .folderGone)])
        XCTAssertFalse(FileManager.default.fileExists(atPath: binned.original.deletingLastPathComponent().path))
        XCTAssertEqual(read(binned.inTrash), "invoice")
        XCTAssertEqual(records, [binned.record])
        XCTAssertEqual(MoveBackText.errorToast(result.failures).title,
                       "Can't move “Invoice” back. The folder “Receipts” no longer exists. The screenshot is still in the Trash.")
    }

    /// `EPERM` (TCC) on the file in the Trash: "can't reach the Trash", never "emptied". The record, the row and the
    /// file stay, for Undo and for reconcile.
    func testEPERMNeverCountsAsGone() throws {
        let binned = try binned("Receipts/Invoice.png", "invoice")
        blocked.set([trash.path])
        let p = processor()

        XCTAssertThrowsError(try p.undo(id: binned.record.id)) {
            XCTAssertEqual($0 as? UndoError, .cannotMoveBack(binned.original.path, errno: EPERM))
            XCTAssertEqual(MoveBackFailure($0), .cantReachTrash)
        }
        XCTAssertEqual(records, [binned.record], "still undoable")
        XCTAssertEqual(try index.lookup(id: binned.rowID)?.status, .trashed)

        // Even when the file really left the Trash: blocked means "can't check now".
        try FileManager.default.removeItem(at: binned.inTrash)
        let result = p.undo(ids: [binned.record.id])
        XCTAssertEqual(result.failures.map(\.reason), [.cantReachTrash])
        XCTAssertEqual(p.reconcileTrash().kept, [binned.rowID])
        XCTAssertEqual(try index.lookup(id: binned.rowID)?.status, .trashed, "kept")
        XCTAssertEqual(records, [binned.record])
        XCTAssertEqual(MoveBackText.errorToast(result.failures).title,
                       "Can't reach the Trash to move “Invoice” back. Nothing changed. Undo is still in the menu.")
        XCTAssertEqual(MoveBackText.errorToast(result.failures).revealPaths, [])

        // Gone from the Trash, and the original path blocked: kept too.
        blocked.set([binned.original.deletingLastPathComponent().path + "/"])
        XCTAssertEqual(p.reconcileTrash().kept, [binned.rowID])
        XCTAssertEqual(try index.lookup(id: binned.rowID)?.status, .trashed)
    }

    /// Research §3's order: source `ENOENT` first (even with the folder gone), then the folder, then the name, then
    /// `EPERM` from the rename.
    func testTheErrorOrder() throws {
        let p = processor()
        let both = try binned("Gone/Both.png", "both")
        try FileManager.default.removeItem(at: both.inTrash)
        try FileManager.default.removeItem(at: both.original.deletingLastPathComponent())
        XCTAssertEqual(p.undo(ids: [both.record.id]).failures.map(\.reason), [.noLongerInTrash], "source first")

        let named = try binned("Named.png", "named")
        try Data("other".utf8).write(to: named.original)
        renameErrors.set([trash.path: EPERM])
        XCTAssertEqual(p.undo(ids: [named.record.id]).failures.map(\.reason), [.nameTaken], "EEXIST before EPERM")

        let folder = try binned("Folder/F.png", "folder")
        try FileManager.default.removeItem(at: folder.original.deletingLastPathComponent())
        XCTAssertEqual(p.undo(ids: [folder.record.id]).failures.map(\.reason), [.folderGone], "folder before EPERM")

        let perm = try binned("Perm.png", "perm")
        XCTAssertEqual(p.undo(ids: [perm.record.id]).failures.map(\.reason), [.cantReachTrash])
        renameErrors.set([trash.path: EXDEV])
        XCTAssertEqual(p.undo(ids: [perm.record.id]).failures.map(\.reason), [.otherDisk])
        XCTAssertEqual(read(perm.inTrash), "perm", "every one stays in the Trash")
        XCTAssertEqual(Set(records.map(\.id)), [named.record.id, folder.record.id, perm.record.id])
    }

    /// Undo All reports per file: some back, the others each with their reason.
    func testUndoAllReportsPerFile() throws {
        let batch = UUID()
        let back = try binned("Back.png", "back", batch: batch)
        let emptied = try binned("Emptied.png", "emptied", batch: batch)
        let taken = try binned("Taken.png", "taken", batch: batch)
        try FileManager.default.removeItem(at: emptied.inTrash)
        try Data("other".utf8).write(to: taken.original)
        let p = processor()

        let result = try p.undoLastAction()

        XCTAssertEqual(result.restored.map(\.id), [back.record.id])
        XCTAssertEqual(result.failures, [UndoFailure(record: taken.record, reason: .nameTaken),
                                         UndoFailure(record: emptied.record, reason: .noLongerInTrash)])
        XCTAssertEqual(p.lastUndoAction()?.records.map(\.id), [taken.record.id], "only the emptied one is gone")
        XCTAssertNil(try index.lookup(id: emptied.rowID))
        XCTAssertEqual(try index.lookup(id: back.rowID)?.status, .done)
        let toast = RestoredToast(restored: result.restored, failedCount: result.failed.count,
                                  backInSearch: result.backInSearch, failures: result.failures)
        XCTAssertEqual(toast.title, "1 of 3 screenshots is back")
        XCTAssertEqual(toast.subline, "2 couldn't be moved back: one is no longer in the Trash, one's name is taken.")
    }

    // MARK: A success without a location (ticket 07's `.trashedWithoutLocation`)

    func testARowTrashedWithoutALocationIsSettledByReconcile() async throws {
        let keep = organized.appendingPathComponent("Invoice.png")
        let copy = organized.appendingPathComponent("Copies/Invoice 2.png")
        try FileManager.default.createDirectory(at: copy.deletingLastPathComponent(), withIntermediateDirectories: true)
        for url in [keep, copy] {
            try Data("invoice".utf8).write(to: url)
            let hash = try ContentFingerprint.compute(for: url)
            try index.save(.testRow(url.path) { $0.contentHash = hash })
        }
        let hidden = dir.url.appendingPathComponent("Somewhere.png")
        let p = processor(trashPrimitive: { url in
            _ = NoReplaceRename.rename(url.path, hidden.path)
            return nil
        })
        let scope = CleanUpScope(watchedFolder: desktop, organizedFolder: organized)
        let plan = try p.cleanUpPlan(scope: scope, lastUsed: NoLastUsedDates())
        let group = try XCTUnwrap(plan.duplicateGroups.first)
        let extra = try XCTUnwrap(group.copies.first { $0.path == copy.path })
        let selection = TrashSelection(items: [.init(candidate: extra, reason: .duplicate(keep: group.defaultKeep))])
        let report = await p.moveToTrash(selection, dryRun: false, scope: { scope }, isInICloud: { _ in false })
        XCTAssertEqual(report.left.map(\.reason), [.trashedWithoutLocation])
        let row = try XCTUnwrap(try index.lookup(byPath: copy.path))
        XCTAssertEqual(row.status, .trashed, "out of search: its file isn't there")
        XCTAssertEqual(row.trashedFrom, copy.path)

        XCTAssertEqual(p.reconcileTrash().removed, [row.id], "nothing at its path: removed")
        XCTAssertEqual(read(hidden), "invoice", "moved, never deleted")
    }

    func testARowTrashedWithoutALocationComesBackWhenItsFileDoes() async throws {
        let url = desktop.appendingPathComponent("Screenshot 2026-11-21 at 15.10.02.png")
        try Data("shot".utf8).write(to: url)
        let hash = try ContentFingerprint.compute(for: url)
        let id = try index.save(.testRow(url.path) { $0.contentHash = hash })
        XCTAssertTrue(try index.markTrashed(id: id, trashPath: url.path))  // as the run does after no location
        let p = processor()
        XCTAssertEqual(p.reconcileTrash().putBack, [id], "its file is there: put back")
        XCTAssertEqual(try index.lookup(id: id)?.status, .done)

        XCTAssertTrue(try index.markTrashed(id: id, trashPath: url.path))
        let outcome = try await p.process(url)
        XCTAssertEqual(outcome, .skipped(.alreadyIndexed), "or through process")
        XCTAssertEqual(try index.lookup(id: id)?.status, .done)
        XCTAssertEqual(analyzer.calls.get.count, 0)
    }

    // MARK: Names

    func testKeepBothNames() {
        let url = URL(fileURLWithPath: "/d/Invoice.png")
        XCTAssertEqual(ScreenshotProcessor.keepBothNames(for: url).prefix(2), ["/d/Invoice 2.png", "/d/Invoice 3.png"])
        XCTAssertEqual(ScreenshotProcessor.keepBothOriginal(of: URL(fileURLWithPath: "/d/Invoice 2.png"))?.path,
                       "/d/Invoice.png")
        XCTAssertNil(ScreenshotProcessor.keepBothOriginal(of: URL(fileURLWithPath: "/d/Invoice.png")))
        XCTAssertNil(ScreenshotProcessor.keepBothOriginal(of: URL(fileURLWithPath: "/d/Invoice 10.png")))
        XCTAssertNil(ScreenshotProcessor.keepBothOriginal(of: URL(fileURLWithPath: "/d/ 2.png")))
    }
}
