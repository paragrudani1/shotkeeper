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
    /// Paths (prefixes) whose `lstat` answers `ENOENT`: an unmounted disk's Trash folder and folders.
    let unmounted = Locked<[String]>([])
    /// How many times the undo log was read (`UndoLog`'s read seam).
    let logReads = Locked(0)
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
        let trash = self.trash!, blocked = self.blocked, unmounted = self.unmounted, renameErrors = self.renameErrors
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
            if unmounted.get.contains(where: { path.hasPrefix($0) }) { return ENOENT }
            return blocked.get.contains(where: { path.hasPrefix($0) }) ? EPERM : FileOrganizer.lstatErrno(path)
        })
    }

    func processor(trashPrimitive: (@Sendable (URL) throws -> URL?)? = nil) -> ScreenshotProcessor {
        let now = self.now
        var configured = AppSettings()
        configured.uploadGrants = [AppSettings.cloudflareSinceEver]
        let settings = configured
        let organizer = trashPrimitive.map { FileOrganizer(trashPrimitive: $0) } ?? self.organizer
        let reads = logReads
        let undoLog = UndoLog(fileURL: undoLogURL, organizer: organizer, synchronize: { try $0.synchronize() },
                              read: { url in
                                  reads.mutate { $0 += 1 }
                                  return FileManager.default.contents(atPath: url.path)
                              })
        return ScreenshotProcessor(analyzer: analyzer, imagePreparer: PassthroughImagePreparer(), index: index,
                                   organizer: organizer, undoLog: undoLog, settings: { settings }, now: { now })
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

    /// The report says so, for an open Clean Up window (ticket 10); an ordinary `.alreadyIndexed` doesn't.
    func testTheReportSaysWhenProcessPutARowBack() async throws {
        let binned = try binned("Screenshot 2026-11-21 at 15.10.02.png", "shot", in: desktop)
        putBackByHand(binned)
        let p = processor()
        let report = try await p.processWithReport(binned.original)
        XCTAssertEqual(report.outcome, .skipped(.alreadyIndexed))
        XCTAssertTrue(report.putBackFromTrash)

        let again = try await p.processWithReport(binned.original)
        XCTAssertEqual(again.outcome, .skipped(.alreadyIndexed), "now a done row with the same content")
        XCTAssertFalse(again.putBackFromTrash)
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
        XCTAssertEqual(ScreenshotProcessor.keepBothNames(for: url).last, "/d/Invoice 9.png")
    }

    /// The put-back rule in `process` takes any name in any folder (final review of PR 65): a "Keep Both" name other
    /// than "Invoice 2.png" (Finder's naming is undocumented), and a subfolder. Not a path another row already has.
    func testProcessPutsBackAnyNameInAnyFolder() async throws {
        let binned = try binned("Chat.png", "chat", in: desktop)
        try Data("someone else's".utf8).write(to: binned.original)
        let sub = desktop.appendingPathComponent("Sub/Chat copy.png")
        try FileManager.default.createDirectory(at: sub.deletingLastPathComponent(), withIntermediateDirectories: true)
        putBackByHand(binned, to: sub)
        let p = processor()

        let outcome = try await p.process(sub)
        XCTAssertEqual(outcome, .skipped(.alreadyIndexed))
        XCTAssertEqual(try index.lookup(id: binned.rowID)?.path, sub.path)
        XCTAssertEqual(try index.lookup(id: binned.rowID)?.status, .done)
        XCTAssertEqual(try index.lookup(id: binned.rowID)?.title, "Title of Chat")
        XCTAssertEqual(analyzer.calls.get.count, 0, "nothing analyzed")
        XCTAssertEqual(records, [], "its trash record is gone")
        XCTAssertEqual(read(binned.original), "someone else's")
        XCTAssertEqual(read(sub), "chat", "left where the user put it")
    }

    // MARK: Out of the Trash into another folder (final review of PR 65, S1)

    /// `Organized/Receipts/Invoice.png`, moved to the Trash by Clean Up, dragged out onto the watched Desktop: its row
    /// comes back at the new path with its title and tags. Nothing is analyzed or uploaded, and the file is neither
    /// renamed nor moved (story 41): it stays where the user put it.
    func testAFileDraggedOutOfTheTrashIntoAnotherFolderIsPutBackWithoutAnalysis() async throws {
        let binned = try binned("Receipts/Invoice.png", "invoice")
        let dropped = desktop.appendingPathComponent("Invoice.png")
        putBackByHand(binned, to: dropped)
        let p = processor()

        let report = try await p.processWithReport(dropped)

        XCTAssertEqual(report.outcome, .skipped(.alreadyIndexed))
        XCTAssertTrue(report.putBackFromTrash)
        XCTAssertEqual(analyzer.calls.get.count, 0, "nothing analyzed, nothing uploaded")
        let row = try XCTUnwrap(try index.lookup(id: binned.rowID))
        XCTAssertEqual(row.status, .done)
        XCTAssertEqual(row.path, dropped.path)
        XCTAssertNil(row.trashedFrom)
        XCTAssertEqual(row.title, "Title of Invoice")
        XCTAssertEqual(row.tags, ["receipt", "acme"])
        XCTAssertEqual(read(dropped), "invoice", "not renamed or moved")
        XCTAssertFalse(FileManager.default.fileExists(atPath: binned.original.path))
        XCTAssertEqual(records, [], "the trash record is gone: Undo can't take it back")
        XCTAssertEqual(p.reconcileTrash(), TrashReconcileReport(), "nothing left to settle")

        let again = try await p.processWithReport(dropped)
        XCTAssertEqual(again.outcome, .skipped(.alreadyIndexed))
        XCTAssertFalse(again.putBackFromTrash)
        XCTAssertEqual(analyzer.calls.get.count, 0)
    }

    /// A fresh copy in another folder while the original is still in the Trash is analyzed as new (spec "Out of
    /// scope": a binned screenshot's analysis is not reused for a copy). The trashed row stays as it was.
    func testACopyInAnotherFolderOfAFileStillInTheTrashIsAnalyzedAsNew() async throws {
        let binned = try binned("Receipts/Invoice.png", "invoice")
        let copy = desktop.appendingPathComponent("Invoice.png")
        try twin(of: binned.inTrash, at: copy)
        XCTAssertEqual(try ContentFingerprint.compute(for: copy), try index.lookup(id: binned.rowID)?.contentHash)

        let report = try await processor().processWithReport(copy)

        XCTAssertFalse(report.putBackFromTrash)
        XCTAssertEqual(analyzer.calls.get.count, 1, "analyzed as new")
        XCTAssertEqual(try index.lookup(id: binned.rowID)?.status, .trashed)
        XCTAssertEqual(try index.lookup(id: binned.rowID)?.path, binned.inTrash.path)
        XCTAssertEqual(records.filter { $0.kind == .trash }, [binned.record], "Undo still offers the original")
    }

    /// A rowless twin (same fingerprint, no row: a duplicate copy) that Clean Up moved to the Trash with its indexed
    /// twin, then dragged out onto the Desktop:
    /// - while the indexed twin is still in the Trash, it is a fresh copy and is analyzed as new;
    /// - once the indexed twin has left the Trash and isn't anywhere Shotkeeper looks, the two can't be told apart, so
    ///   the twin takes the trashed row: nothing is uploaded, and the analysis was of identical content.
    func testARowlessTwinComingBackAfterItsIndexedTwinWasTrashed() async throws {
        let p = processor()

        let first = try binned("Receipts/First.png", "first")
        let firstTwin = try rowlessTwinInTrash(of: first, named: "First twin.png")
        let firstBack = desktop.appendingPathComponent("First twin.png")
        XCTAssertEqual(NoReplaceRename.rename(firstTwin.path, firstBack.path), 0)
        _ = try await p.process(firstBack)
        XCTAssertEqual(analyzer.calls.get.count, 1, "the indexed twin is still in the Trash: analyzed as new")
        XCTAssertEqual(try index.lookup(id: first.rowID)?.status, .trashed)

        let second = try binned("Receipts/Second.png", "second")
        let secondTwin = try rowlessTwinInTrash(of: second, named: "Second twin.png")
        try FileManager.default.removeItem(at: second.inTrash)  // the indexed twin left the Trash for good
        let secondBack = desktop.appendingPathComponent("Second twin.png")
        XCTAssertEqual(NoReplaceRename.rename(secondTwin.path, secondBack.path), 0)
        let outcome = try await p.process(secondBack)
        XCTAssertEqual(outcome, .skipped(.alreadyIndexed))
        XCTAssertEqual(analyzer.calls.get.count, 1, "nothing more analyzed")
        XCTAssertEqual(try index.lookup(id: second.rowID)?.path, secondBack.path)
        XCTAssertEqual(try index.lookup(id: second.rowID)?.status, .done)
        XCTAssertEqual(try index.lookup(id: second.rowID)?.title, "Title of Second")
    }

    /// A file with `source`'s bytes and modification date at `url`: the same fingerprint.
    func twin(of source: URL, at url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: source, to: url)
        let date = try FileManager.default.attributesOfItem(atPath: source.path)[.modificationDate]
        try FileManager.default.setAttributes([.modificationDate: try XCTUnwrap(date)], ofItemAtPath: url.path)
    }

    /// What a run does to a rowless duplicate of `binned`: a twin on the Desktop, the Trash call and its record.
    func rowlessTwinInTrash(of binned: Binned, named name: String) throws -> URL {
        let url = desktop.appendingPathComponent(name)
        try twin(of: binned.inTrash, at: url)
        let inTrash = try organizer.trash(url)
        try UndoLog(fileURL: undoLogURL).appendTrash(from: url, to: inTrash, at: now, batch: binned.record.batch)
        return inTrash
    }

    func testProcessNeverPutsBackOverAnotherRowsPath() async throws {
        let binned = try binned("Chat.png", "chat", in: desktop)
        let other = desktop.appendingPathComponent("Other.png")
        try index.save(.testRow(other.path) { $0.title = "Other" })
        putBackByHand(binned, to: other)

        _ = try await processor().process(other)
        XCTAssertEqual(try index.lookup(id: binned.rowID)?.status, .trashed, "the other row's path isn't taken")
        XCTAssertNotEqual(try index.lookup(byPath: other.path)?.id, binned.rowID)
    }

    /// The check `process` makes for every file is answered from migration 6's partial index, not a table scan, and
    /// the lookup by fingerprint finds trashed rows from any folder.
    func testTheTrashedRowsCheckUsesItsIndex() throws {
        let db = try SQLiteDatabase(path: ":memory:")
        try db.migrate(ScreenshotIndex.migrations)
        var plan: [String] = []
        try db.query("EXPLAIN QUERY PLAN " + ScreenshotIndex.anyTrashedQuery, []) { plan.append($0.text(3) ?? "") }
        XCTAssertTrue(plan.contains { $0.contains("screenshots_trashed_from") }, "\(plan)")

        XCTAssertFalse(try index.hasTrashedRows())
        let a = try binned("A.png", "a", in: desktop), b = try binned("Sub/B.png", "b")
        XCTAssertTrue(try index.hasTrashedRows())
        let bHash = try XCTUnwrap(try index.lookup(id: b.rowID)?.contentHash)
        XCTAssertEqual(try index.trashedRows(withHash: bHash).map(\.id), [b.rowID])
        try index.save(.testRow(desktop.appendingPathComponent("Done.png").path) { $0.contentHash = bHash })
        XCTAssertEqual(try index.trashedRows(withHash: bHash).map(\.id), [b.rowID], "only trashed rows")
        _ = a
    }

    // MARK: Reconcile never puts back over another row (final review of PR 65, N2)

    /// The original is in the Trash; a copy taken out to its old path is analyzed as new and gets its own row; then
    /// the original leaves the Trash for good. Reconcile finds the original's fingerprint at `trashed_from`, but that
    /// path has another row: the copy's row stays, and the trashed row is removed instead of replacing it. The same
    /// for a "keep both" name.
    func testReconcileNeverPutsBackOverAnotherRow() async throws {
        let invoice = try binned("Receipts/Invoice.png", "invoice")
        try twin(of: invoice.inTrash, at: invoice.original)
        let copyRow = try index.save(.testRow(invoice.original.path) {
            $0.title = "The copy's own analysis"
            $0.contentHash = (try? ContentFingerprint.compute(for: invoice.original)) ?? ""
        })
        try FileManager.default.removeItem(at: invoice.inTrash)

        let kept = try binned("Receipts/Chat.png", "chat")
        try Data("someone else's".utf8).write(to: kept.original)
        let keepBoth = organized.appendingPathComponent("Receipts/Chat 2.png")
        try twin(of: kept.inTrash, at: keepBoth)
        let keepBothRow = try index.save(.testRow(keepBoth.path) { $0.title = "Keep Both's own" })
        try FileManager.default.removeItem(at: kept.inTrash)

        let report = processor().reconcileTrash()

        XCTAssertEqual(Set(report.removed), [invoice.rowID, kept.rowID])
        XCTAssertEqual(report.putBack, [])
        XCTAssertEqual(try index.lookup(id: copyRow)?.title, "The copy's own analysis")
        XCTAssertEqual(try index.lookup(id: copyRow)?.path, invoice.original.path)
        XCTAssertEqual(try index.lookup(id: keepBothRow)?.title, "Keep Both's own")
        XCTAssertNil(try index.lookup(id: invoice.rowID))
        XCTAssertNil(try index.lookup(id: kept.rowID))
        XCTAssertEqual(records, [], "neither file is in the Trash: Undo no longer offers them")
        XCTAssertEqual(analyzer.calls.get.count, 0)
    }

    // MARK: Older records of a file gone for good (final review of PR 65, S3)

    /// Renamed twice, then moved to the Trash, then the Trash was emptied. Reconcile marks the trash record gone, and
    /// also the renames that brought the file to where it was trashed from: Undo of one could only fail "moved or
    /// renamed since" and would hide every record before it. The walk stops where another file left a path before
    /// this one arrived without a record, so that file's records stay.
    func testAFileGoneForGoodTakesItsOlderRecordsWithIt() throws {
        let log = UndoLog(fileURL: undoLogURL)
        let unrelated = try log.append(from: URL(fileURLWithPath: "/x/a.png"), to: URL(fileURLWithPath: "/x/b.png"), at: now)
        let shot = desktop.appendingPathComponent("Screenshot.png")
        // Another screenshot once had the same name: it came to Screenshot.png and left it, before ours arrived.
        let otherCame = try log.append(from: desktop.appendingPathComponent("Old.png"), to: shot, at: now)
        let otherLeft = try log.append(from: shot, to: organized.appendingPathComponent("Other.png"), at: now)
        let renamed = desktop.appendingPathComponent("Renamed.png")
        let firstRename = try log.append(from: shot, to: renamed, at: now)
        let secondRename = try log.append(from: renamed, to: organized.appendingPathComponent("Title.png"), at: now)
        let title = try binned("Title.png", "title")
        XCTAssertEqual(records.map(\.id), [unrelated.id, otherCame.id, otherLeft.id, firstRename.id, secondRename.id,
                                           title.record.id])
        try FileManager.default.removeItem(at: title.inTrash)  // the Trash was emptied
        let p = processor()

        XCTAssertEqual(p.reconcileTrash().removed, [title.rowID])

        XCTAssertEqual(records.map(\.id), [unrelated.id, otherCame.id, otherLeft.id],
                       "the file's renames are gone with it; the other file's records stay")
        XCTAssertEqual(p.lastUndoAction()?.records.map(\.id), [otherLeft.id], "the menu's Undo isn't stuck")
        XCTAssertThrowsError(try log.undo(id: secondRename.id)) {
            XCTAssertEqual($0 as? UndoError, .fileNotAtDestination(organized.appendingPathComponent("Title.png").path))
        }
    }

    /// A file put back by hand keeps its older records: they can still be undone.
    func testAFilePutBackKeepsItsOlderRecords() throws {
        let original = organized.appendingPathComponent("Title.png")
        let rename = try UndoLog(fileURL: undoLogURL).append(from: desktop.appendingPathComponent("Screenshot.png"),
                                                             to: original, at: now)
        let title = try binned("Title.png", "title")
        putBackByHand(title)
        XCTAssertEqual(processor().reconcileTrash().putBack, [title.rowID])
        XCTAssertEqual(records.map(\.id), [rename.id])
    }

    // MARK: An unmounted disk (review of PR 63)

    /// A file trashed on an external or network disk, then the disk unmounted: its Trash path and `trashed_from` both
    /// answer `ENOENT`, and so does the Trash folder (`/Volumes/X/.Trashes/501`). That is "can't reach", never
    /// "emptied": reconcile keeps the row, Undo keeps the record. After a remount, Undo works.
    func testAnUnmountedDiskIsNeverTakenForAnEmptiedTrash() throws {
        let binned = try binned("Receipts/Invoice.png", "invoice")
        let receipts = binned.original.deletingLastPathComponent().path
        unmounted.set([trash.path, receipts])
        let p = processor()

        XCTAssertEqual(p.reconcileTrash().kept, [binned.rowID])
        XCTAssertEqual(try index.lookup(id: binned.rowID)?.status, .trashed)
        XCTAssertEqual(records, [binned.record], "no gone line")

        let result = p.undo(ids: [binned.record.id])
        XCTAssertEqual(result.failures, [UndoFailure(record: binned.record, reason: .cantReachTrash)])
        let toast = MoveBackText.errorToast(result.failures)
        XCTAssertEqual(toast.title,
                       "Can't reach the Trash to move “Invoice” back. Nothing changed. Undo is still in the menu.")
        XCTAssertEqual(toast.revealPaths, [])
        XCTAssertThrowsError(try p.undo(id: binned.record.id)) {
            XCTAssertEqual($0 as? UndoError, .trashUnreachable(binned.inTrash.path, errno: ENOENT))
        }
        XCTAssertThrowsError(try p.undoLast())
        XCTAssertEqual(p.lastUndoAction()?.records.map(\.id), [binned.record.id], "Undo is still in the menu")
        XCTAssertEqual(records, [binned.record])
        XCTAssertEqual(try index.lookup(id: binned.rowID)?.status, .trashed)

        unmounted.set([])  // remounted
        let back = p.undo(ids: [binned.record.id])
        XCTAssertEqual(back.restored.map(\.id), [binned.record.id])
        XCTAssertEqual(read(binned.original), "invoice")
        XCTAssertEqual(try index.lookup(id: binned.rowID)?.status, .done)
    }

    /// A copy of a file whose Trash is on an unplugged disk, processed from the watched Desktop (re-check of PR 65's
    /// final-review fixes): `process` can't tell whether the file left the Trash, so it neither puts the row back nor
    /// marks the record gone, and it analyzes nothing. After a remount, the original is still in the Trash, so the copy
    /// is a fresh copy, analyzed as new, and Undo still moves the original back.
    func testACopyWhileTheTrashIsOnAnUnmountedDiskChangesNothing() async throws {
        let binned = try binned("Receipts/Invoice.png", "invoice")
        let copy = desktop.appendingPathComponent("Invoice.png")
        try twin(of: binned.inTrash, at: copy)
        unmounted.set([trash.path, binned.original.deletingLastPathComponent().path])
        let p = processor()

        let report = try await p.processWithReport(copy)

        XCTAssertEqual(report.outcome, .skipped(.alreadyIndexed))
        XCTAssertFalse(report.putBackFromTrash)
        XCTAssertEqual(analyzer.calls.get.count, 0, "nothing analyzed, nothing uploaded")
        XCTAssertEqual(try index.lookup(id: binned.rowID)?.status, .trashed)
        XCTAssertEqual(try index.lookup(id: binned.rowID)?.path, binned.inTrash.path)
        XCTAssertEqual(records, [binned.record], "no gone line")

        unmounted.set([])  // remounted
        let again = try await p.processWithReport(copy)
        XCTAssertFalse(again.putBackFromTrash)
        XCTAssertEqual(analyzer.calls.get.count, 1, "a fresh copy, analyzed as new")
        let back = p.undo(ids: [binned.record.id])
        XCTAssertEqual(back.restored.map(\.id), [binned.record.id])
        XCTAssertEqual(read(binned.original), "invoice")
    }

    /// `EPERM` on the Trash path (TCC) is never "out of the Trash" for `process` either: an Option-drag copy of a file
    /// still in the Trash leaves its row and record alone and is not analyzed while the Trash can't be read.
    func testACopyWhileTheTrashAnswersEPERMChangesNothing() async throws {
        let binned = try binned("Receipts/Invoice.png", "invoice")
        let copy = desktop.appendingPathComponent("Invoice.png")
        try twin(of: binned.inTrash, at: copy)
        blocked.set([trash.path])

        let report = try await processor().processWithReport(copy)

        XCTAssertEqual(report.outcome, .skipped(.alreadyIndexed))
        XCTAssertFalse(report.putBackFromTrash)
        XCTAssertEqual(analyzer.calls.get.count, 0)
        XCTAssertEqual(try index.lookup(id: binned.rowID)?.status, .trashed)
        XCTAssertEqual(records, [binned.record], "no gone line")
    }

    /// A row trashed without a location on an unmounted disk: its own path and its folder answer `ENOENT`. Kept.
    func testARowTrashedWithoutALocationOnAnUnmountedDiskIsKept() throws {
        let url = organized.appendingPathComponent("Receipts/Invoice.png")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("invoice".utf8).write(to: url)
        let hash = try ContentFingerprint.compute(for: url)
        let id = try index.save(.testRow(url.path) { $0.contentHash = hash })
        XCTAssertTrue(try index.markTrashed(id: id, trashPath: url.path))
        unmounted.set([url.deletingLastPathComponent().path])
        XCTAssertEqual(processor().reconcileTrash().kept, [id])
        XCTAssertEqual(try index.lookup(id: id)?.status, .trashed)
    }

    func testTrashItemStatus() throws {
        let binned = try binned("Invoice.png", "invoice")
        XCTAssertEqual(organizer.trashItemStatus(atPath: binned.inTrash.path), .there)
        try FileManager.default.removeItem(at: binned.inTrash)
        XCTAssertEqual(organizer.trashItemStatus(atPath: binned.inTrash.path), .gone)
        unmounted.set([trash.path])
        XCTAssertEqual(organizer.trashItemStatus(atPath: binned.inTrash.path),
                       .unreachable(path: trash.path, errno: ENOENT))
        unmounted.set([])
        blocked.set([trash.path])
        XCTAssertEqual(organizer.trashItemStatus(atPath: binned.inTrash.path),
                       .unreachable(path: binned.inTrash.path, errno: EPERM))
    }

    // MARK: Already back (review of PR 63)

    /// Put back by hand into the watched folder (`process` writes a `gone` line marked back), then the toast's Undo:
    /// "already back", not "no longer in the Trash".
    func testUndoAfterAPutBackSeenByProcessSaysItIsAlreadyBack() async throws {
        let binned = try binned("Chat.png", "chat", in: desktop)
        putBackByHand(binned)
        let p = processor()
        _ = try await p.process(binned.original)

        let result = p.undo(ids: [binned.record.id])
        XCTAssertEqual(result.failures, [UndoFailure(record: binned.record, reason: .alreadyBack)])
        XCTAssertEqual(MoveBackText.errorToast(result.failures).title, "“Chat” is already back in “Desktop”.")
        XCTAssertEqual(MoveBackText.errorToast(result.failures).revealPaths, [])
        XCTAssertThrowsError(try p.undo(id: binned.record.id)) {
            XCTAssertEqual($0 as? UndoError, .alreadyBack(binned.original.path))
        }
        XCTAssertEqual(try index.lookup(id: binned.rowID)?.status, .done)
        XCTAssertEqual(read(binned.original), "chat")

        // Moved away since: no longer "already back".
        try FileManager.default.removeItem(at: binned.original)
        XCTAssertEqual(p.undo(ids: [binned.record.id]).failures.map(\.reason), [.noLongerInTrash])
    }

    /// Put back by hand outside the watched folder, then Undo before any reconcile: the settle after the failure finds
    /// it back, and says so. The menu's Undo the same.
    func testUndoBeforeReconcileOfAFilePutBackByHandSaysItIsAlreadyBack() throws {
        let batch = UUID()
        let taken = try binned("Receipts/Taken.png", "taken", batch: batch)
        let back = try binned("Receipts/Invoice.png", "invoice", batch: batch)
        let undone = try binned("Receipts/Undone.png", "undone", batch: batch)
        try Data("other".utf8).write(to: taken.original)
        putBackByHand(back)
        let p = processor()

        let result = try p.undoLastAction()
        XCTAssertEqual(result.restored.map(\.id), [undone.record.id])
        XCTAssertEqual(result.failures, [UndoFailure(record: back.record, reason: .alreadyBack),
                                         UndoFailure(record: taken.record, reason: .nameTaken)])
        XCTAssertEqual(try index.lookup(id: back.rowID)?.status, .done, "its row is back")
        XCTAssertEqual(try index.lookup(id: back.rowID)?.path, back.original.path)
        let toast = RestoredToast(restored: result.restored, failedCount: result.failed.count,
                                  backInSearch: result.backInSearch, failures: result.failures)
        XCTAssertEqual(toast.subline, "1 couldn't be moved back: its name is taken. 1 was already back.")
        XCTAssertEqual(records, [taken.record], "only the name-taken one stays undoable")

        let single = try binned("Receipts/Single.png", "single")
        putBackByHand(single)
        XCTAssertThrowsError(try p.undo(id: single.record.id)) {
            XCTAssertEqual($0 as? UndoError, .alreadyBack(single.original.path))
        }
        let menu = try binned("Receipts/Menu.png", "menu")
        putBackByHand(menu)
        XCTAssertThrowsError(try p.undoLast()) { XCTAssertEqual($0 as? UndoError, .alreadyBack(menu.original.path)) }
        XCTAssertEqual(try index.lookup(id: menu.rowID)?.status, .done)
    }

    // MARK: Cost (review of PR 63)

    /// Reconcile reads the undo log once per pass, not once per row; a failed Undo settles only its own rows.
    func testOneLogReadPerPassAndOnlyTheFailedRowsSettled() throws {
        let rows = try (1...5).map { try binned("Receipts/S\($0).png", "s\($0)") }
        for row in rows.prefix(2) { putBackByHand(row) }
        for row in rows[2...3] { try FileManager.default.removeItem(at: row.inTrash) }
        let p = processor()
        logReads.set(0)
        let report = p.reconcileTrash()
        XCTAssertEqual(report.putBack.count + report.removed.count, 4)
        XCTAssertEqual(logReads.get, 1, "one read for the whole pass")
        XCTAssertEqual(records.map(\.id), [rows[4].record.id])

        let a = try binned("Receipts/A.png", "a"), b = try binned("Receipts/B.png", "b")
        let unrelated = try binned("Receipts/C.png", "c")
        for row in [a, b, unrelated] { try FileManager.default.removeItem(at: row.inTrash) }
        logReads.set(0)
        let result = p.undo(ids: [a.record.id, b.record.id])
        XCTAssertEqual(result.failures.map(\.reason), [.noLongerInTrash, .noLongerInTrash])
        XCTAssertEqual(logReads.get, 2, "the undo's read, then one for the settle")
        XCTAssertNil(try index.lookup(id: a.rowID))
        XCTAssertNil(try index.lookup(id: b.rowID))
        XCTAssertEqual(try index.lookup(id: unrelated.rowID)?.status, .trashed, "not part of this Undo: left for reconcile")
    }
}
