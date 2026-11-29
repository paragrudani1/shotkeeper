import XCTest
#if canImport(Glibc)
import Glibc
#elseif canImport(Darwin)
import Darwin
#endif
@testable import ShotkeeperCore

/// Seam 1 for Move to Trash (wave 4 ticket 07): `ScreenshotProcessor.moveToTrash(_:dryRun:scope:)` and
/// `undo(ids:)`, with a `TempDir` holding a watched folder ("Desktop"), an organized folder and a fake Trash folder;
/// an in-memory index; a real `UndoLog`; a `FileOrganizer` whose trash primitive is a no-replace move into the fake
/// Trash; and an analyzer that fails the test if called. Checks what the user would see: where files are, their
/// bytes, the index rows and the undo records.
final class MoveToTrashTests: XCTestCase {
    var dir: TempDir!
    var index: ScreenshotIndex!
    var undoLogURL: URL!
    var desktop: URL!
    var organized: URL!
    var trash: URL!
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
    }

    override func tearDown() { dir = nil }

    var scope: CleanUpScope { CleanUpScope(watchedFolder: desktop, organizedFolder: organized) }

    /// The fake Trash: a no-replace move into `.Trash`, "a 2.png" on a clash. Never the system Trash.
    func fakeTrash(_ fail: (@Sendable (URL) throws -> Void)? = nil) -> @Sendable (URL) throws -> URL? {
        let trash = self.trash!
        return { url in
            try fail?(url)
            for suffix in 1...99 {
                let target = trash.appendingPathComponent(FileOrganizer.filename(
                    stem: url.deletingPathExtension().lastPathComponent, ext: url.pathExtension, suffix: suffix))
                let result = NoReplaceRename.rename(url.path, target.path)
                if result == 0 { return target }
                if result != EEXIST { throw POSIXError(POSIXErrorCode(rawValue: result) ?? .EIO) }
            }
            throw POSIXError(.EEXIST)
        }
    }

    func processor(organizer: FileOrganizer? = nil, undoLog: UndoLog? = nil) -> ScreenshotProcessor {
        let now = self.now
        let organizer = organizer ?? FileOrganizer(trashPrimitive: fakeTrash())
        return ScreenshotProcessor(analyzer: NeverCalledAnalyzer(), imagePreparer: PassthroughImagePreparer(),
                                   index: index, organizer: organizer,
                                   undoLog: undoLog ?? UndoLog(fileURL: undoLogURL, organizer: organizer),
                                   settings: { AppSettings() }, now: { now })
    }

    func run(_ p: ScreenshotProcessor, _ selection: TrashSelection, dryRun: Bool = false,
             scope: CleanUpScope?? = nil) async -> TrashReport {
        let current = scope ?? self.scope
        return await p.moveToTrash(selection, dryRun: dryRun, scope: { current }, isInICloud: { _ in false })
    }

    @discardableResult
    func file(_ relative: String, _ contents: String, in root: URL? = nil) throws -> URL {
        let url = (root ?? organized).appendingPathComponent(relative).standardizedFileURL
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(contents.utf8).write(to: url)
        return url
    }

    @discardableResult
    func indexed(_ relative: String, _ contents: String, in root: URL? = nil,
                 _ configure: (inout IndexedScreenshot) -> Void = { _ in }) throws -> URL {
        let url = try file(relative, contents, in: root)
        try index.save(.testRow(url.path) {
            $0.title = "Title of \(url.deletingPathExtension().lastPathComponent)"
            $0.tags = ["receipt", "acme"]
            $0.recognizedText = "TOTAL 42.00"
            $0.contentHash = (try? ContentFingerprint.compute(for: url)) ?? $0.contentHash
            configure(&$0)
        })
        return url
    }

    /// The listed group for `path` (any copy).
    func group(_ plan: CleanUpPlan, containing url: URL) throws -> CleanUpGroup {
        try XCTUnwrap(plan.duplicateGroups.first { $0.copies.contains { $0.path == url.path } })
    }

    func copy(_ group: CleanUpGroup, _ url: URL) throws -> CleanUpCandidate {
        try XCTUnwrap(group.copies.first { $0.path == url.path })
    }

    /// Every extra copy of every group, as the window pre-ticks them, Keep = the default.
    func allExtras(_ plan: CleanUpPlan) -> TrashSelection {
        TrashSelection(items: plan.duplicateGroups.flatMap { group in
            group.copies.dropFirst().map { TrashSelection.Item(candidate: $0, reason: .duplicate(keep: group.defaultKeep)) }
        })
    }

    func row(at url: URL) throws -> IndexedScreenshot? { try index.lookup(byPath: url.path) }

    // MARK: The dry run

    func testTheDryRunChangesNothing() async throws {
        try indexed("Receipts/Invoice.png", "invoice")
        try file("Screenshot 2026-11-21 at 15.10.02.png", "invoice", in: desktop)
        try file("Receipts/Invoice 2.png", "invoice")
        try indexed("Chat.png", "chat")
        let chatCopy = try indexed("Screenshot 2026-11-22 at 09.00.00.png", "chat", in: desktop)
        let old = try indexed("Old.png", "old screenshot")
        let p = processor()
        let plan = try p.cleanUpPlan(scope: scope, lastUsed: NoLastUsedDates())
        var selection = allExtras(plan)
        let oldCandidate = CleanUpCandidate(url: old, rowID: try row(at: old)?.id, size: 14, capturedAt: now,
                                            fingerprint: try ContentFingerprint.compute(for: old), location: .organized(subfolder: []),
                                            rowState: .indexed)
        selection.items.append(.init(candidate: oldCandidate, reason: .neverOpened))
        XCTAssertEqual(selection.items.count, 4)
        XCTAssertTrue(selection.items.contains { $0.candidate.path == chatCopy.path })

        let tree = try snapshotTree()
        let rows = try allRows()
        let changes = index.changes()

        let report = await run(p, selection, dryRun: true)

        XCTAssertEqual(report.moved.count, 4, "every listed file would move")
        XCTAssertEqual(report.left, [])
        XCTAssertNil(report.batch)
        XCTAssertEqual(report.undoRecordIDs, [])
        XCTAssertTrue(report.moved.allSatisfy { $0.trashPath == nil })
        XCTAssertEqual(try snapshotTree(), tree, "every path, size, mtime and digest")
        XCTAssertEqual(try allRows(), rows)
        XCTAssertFalse(FileManager.default.fileExists(atPath: undoLogURL.path), "the undo log is untouched")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: trash.path), [], "the fake Trash is empty")
        let marker = organized.appendingPathComponent("Marker.png").path
        try index.save(.testRow(marker))
        let events = await collectOrFail(changes, "the marker row's event") { $0.contains { $0.path == marker } }
        XCTAssertEqual(events?.map(\.path), [marker], "the dry run published nothing")
    }

    func testTheDryRunReportsTheSameSkipsAsTheRun() async throws {
        let kept = try indexed("Invoice.png", "invoice")
        let copy = try file("Screenshot 2026-11-21 at 15.10.02.png", "invoice", in: desktop)
        let p = processor()
        let selection = allExtras(try p.cleanUpPlan(scope: scope, lastUsed: NoLastUsedDates()))
        try FileManager.default.removeItem(at: kept)
        let dry = await run(p, selection, dryRun: true)
        let real = await run(p, selection)
        XCTAssertEqual(dry.left, [.init(path: copy.path, reason: .keptCopyMissing)])
        XCTAssertEqual(real.left, dry.left)
        XCTAssertEqual(read(copy), "invoice")
    }

    // MARK: The run

    func testMovesTheTickedFilesWithOneBatchOfTrashRecords() async throws {
        let kept = try indexed("Receipts/Invoice.png", "invoice")
        let rowless = try file("Screenshot 2026-11-21 at 15.10.02.png", "invoice", in: desktop)
        let indexedCopy = try indexed("Receipts/Invoice 2.png", "invoice")
        let p = processor()
        let plan = try p.cleanUpPlan(scope: scope, lastUsed: NoLastUsedDates())
        let g = try group(plan, containing: kept)
        XCTAssertEqual(g.defaultKeep.path, kept.path, "both have rows; the shorter path is kept")
        let selection = allExtras(plan)
        var progress: [TrashProgress] = []

        let report = await p.moveToTrash(selection, dryRun: false, scope: { [scope] in scope },
                                         isInICloud: { _ in false }, progress: { progress.append($0) })

        XCTAssertEqual(progress.map(\.done), [1, 2])
        XCTAssertEqual(report.moved.count, 2)
        XCTAssertEqual(report.left, [])
        XCTAssertEqual(report.bytesMoved, 14)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: trash.path).sorted(),
                       ["Invoice 2.png", "Screenshot 2026-11-21 at 15.10.02.png"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: rowless.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: indexedCopy.path))
        XCTAssertEqual(read(kept), "invoice", "the Keep copy stays")

        let records = try UndoLog(fileURL: undoLogURL).records()
        XCTAssertEqual(records.map(\.kind), [.trash, .trash])
        XCTAssertEqual(Set(records.map(\.batch)), [report.batch])
        XCTAssertEqual(records.map(\.id), report.undoRecordIDs)
        XCTAssertEqual(Set(records.map(\.from)), [rowless.path, indexedCopy.path])
        XCTAssertEqual(Set(records.map(\.to)), Set(report.moved.compactMap(\.trashPath)))

        let trashedRow = try XCTUnwrap(try index.lookup(byPath: trash.appendingPathComponent("Invoice 2.png").path))
        XCTAssertEqual(trashedRow.status, .trashed)
        XCTAssertEqual(trashedRow.trashedFrom, indexedCopy.path)
        XCTAssertNil(try row(at: indexedCopy))
        XCTAssertEqual(try index.stats().done, 1, "the binned row left search and the count at once")
        XCTAssertNil(try index.lookup(byPath: trash.appendingPathComponent("Screenshot 2026-11-21 at 15.10.02.png").path),
                     "a rowless file gets no row")
    }

    func testSkipsLeaveTheFileUntouchedWithTheReason() async throws {
        let p = processor()
        func listed(_ name: String) throws -> (keep: URL, copy: URL, item: TrashSelection.Item) {
            let keep = try indexed("\(name).png", "\(name) bytes")
            let copy = try indexed("Copies/\(name) 2.png", "\(name) bytes")
            let g = try group(try p.cleanUpPlan(scope: scope, lastUsed: NoLastUsedDates()), containing: keep)
            return (keep, copy, .init(candidate: try self.copy(g, copy), reason: .duplicate(keep: try self.copy(g, keep))))
        }
        let changed = try listed("Changed")
        let missing = try listed("Missing")
        let processing = try listed("Processing")
        let restored = try listed("Restored")
        let keptGone = try listed("KeptGone")

        try Data("Changed bytes, edited".utf8).write(to: changed.copy)
        try FileManager.default.removeItem(at: missing.copy)
        var pending = try XCTUnwrap(try row(at: processing.copy))
        pending.status = .pending
        try index.save(pending)
        XCTAssertTrue(try index.markRestoredByUndo(path: restored.copy.path))
        try FileManager.default.removeItem(at: keptGone.keep)

        let items = [changed.item, missing.item, processing.item, restored.item, keptGone.item]
        let report = await run(p, TrashSelection(items: items))

        XCTAssertEqual(report.moved, [])
        XCTAssertEqual(report.left.map(\.reason),
                       [.changedSinceListed, .missing, .stillProcessing, .restoredByUndo, .keptCopyMissing])
        XCTAssertEqual(read(changed.copy), "Changed bytes, edited")
        XCTAssertEqual(read(processing.copy), "Processing bytes")
        XCTAssertEqual(read(restored.copy), "Restored bytes")
        XCTAssertEqual(read(keptGone.copy), "KeptGone bytes")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: trash.path), [])
        XCTAssertFalse(FileManager.default.fileExists(atPath: undoLogURL.path))
        XCTAssertTrue(report.left.allSatisfy(\.reason.isSkip))
    }

    func testAForcedDigestCollisionIsListedButRefusedAtTheByteComparison() async throws {
        let keep = try indexed("Invoice.png", "AAAA")
        let other = try file("Screenshot 2026-11-21 at 15.10.02.png", "BBBB", in: desktop)
        let p = processor()
        let plan = try p.cleanUpPlan(scope: scope, lastUsed: NoLastUsedDates(), digest: { _ in 42 })
        let g = try group(plan, containing: keep)
        XCTAssertEqual(g.copies.count, 2, "listed together: the digest only groups")

        let report = await run(p, allExtras(plan))

        XCTAssertEqual(report.left, [.init(path: other.path, reason: .keptCopyDiffers)])
        XCTAssertEqual(read(other), "BBBB")
        XCTAssertEqual(read(keep), "AAAA")
    }

    func testTheKeepCopyChangedAfterListingIsRefused() async throws {
        let keep = try indexed("Invoice.png", "AAAA")
        let copy = try file("Screenshot 2026-11-21 at 15.10.02.png", "AAAA", in: desktop)
        let p = processor()
        let selection = allExtras(try p.cleanUpPlan(scope: scope, lastUsed: NoLastUsedDates()))
        try Data("AAAB".utf8).write(to: keep)

        let report = await run(p, selection)

        XCTAssertEqual(report.left.map(\.reason), [.keptCopyDiffers])
        XCTAssertEqual(read(copy), "AAAA")
    }

    func testAScopeChangeBetweenListingAndTheRunSkips() async throws {
        let keep = try indexed("Invoice.png", "invoice")
        let copy = try file("Screenshot 2026-11-21 at 15.10.02.png", "invoice", in: desktop)
        let p = processor()
        let selection = allExtras(try p.cleanUpPlan(scope: scope, lastUsed: NoLastUsedDates()))
        XCTAssertEqual(selection.items.map(\.candidate.path), [copy.path])

        let otherWatched = CleanUpScope(watchedFolder: dir.url.appendingPathComponent("Elsewhere"), organizedFolder: organized)
        let moved = await run(p, selection, scope: .some(otherWatched))
        XCTAssertEqual(moved.left.map(\.reason), [.outsideFolders])
        let noScope = await run(p, selection, scope: .some(nil))
        XCTAssertEqual(noScope.left.map(\.reason), [.outsideFolders])
        let keepOutside = CleanUpScope(watchedFolder: desktop, organizedFolder: dir.url.appendingPathComponent("Other"))
        let keepGone = await run(p, selection, scope: .some(keepOutside))
        XCTAssertEqual(keepGone.left.map(\.reason), [.keptCopyMissing], "the Keep copy must be in your folders too")
        XCTAssertEqual(read(copy), "invoice")
        XCTAssertEqual(read(keep), "invoice")
    }

    /// `FileOrganizer.trash` on a symbolic link would move the link, not the file (review of PR 49): a listed file
    /// replaced by a link is refused before the move, and a link in place of the Keep copy doesn't count as kept.
    func testASymbolicLinkInPlaceOfAListedFileIsNeverTrashed() async throws {
        let keep = try indexed("Invoice.png", "invoice")
        let copy = try file("Screenshot 2026-11-21 at 15.10.02.png", "invoice", in: desktop)
        let p = processor()
        let selection = allExtras(try p.cleanUpPlan(scope: scope, lastUsed: NoLastUsedDates()))
        let elsewhere = try file("Elsewhere/Invoice.png", "invoice", in: dir.url)

        try FileManager.default.removeItem(at: copy)
        try FileManager.default.createSymbolicLink(at: copy, withDestinationURL: elsewhere)
        let linked = await run(p, selection)
        XCTAssertEqual(linked.left.map(\.reason), [.outsideFolders])
        XCTAssertEqual((try FileManager.default.attributesOfItem(atPath: copy.path)[.type] as? FileAttributeType), .typeSymbolicLink)

        try FileManager.default.removeItem(at: copy)
        try Data("invoice".utf8).write(to: copy)
        try FileManager.default.removeItem(at: keep)
        try FileManager.default.createSymbolicLink(at: keep, withDestinationURL: elsewhere)
        let keepLinked = await run(p, TrashSelection(items: [.init(
            candidate: { var c = selection.items[0].candidate; c.fingerprint = (try? ContentFingerprint.compute(for: copy)) ?? ""; return c }(),
            reason: selection.items[0].reason)]))
        XCTAssertEqual(keepLinked.left.map(\.reason), [.keptCopyMissing])
        XCTAssertEqual(read(elsewhere), "invoice")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: trash.path), [])
    }

    func testAKeepCopyThatIsAlsoTickedIsRefused() async throws {
        let a = try indexed("Invoice.png", "invoice")
        let b = try file("Screenshot 2026-11-21 at 15.10.02.png", "invoice", in: desktop)
        let p = processor()
        let g = try group(try p.cleanUpPlan(scope: scope, lastUsed: NoLastUsedDates()), containing: a)
        let both = TrashSelection(items: [.init(candidate: try copy(g, b), reason: .duplicate(keep: try copy(g, a))),
                                          .init(candidate: try copy(g, a), reason: .duplicate(keep: try copy(g, b)))])
        let report = await run(p, both)
        XCTAssertEqual(report.left.map(\.reason), [.keptCopyMissing, .keptCopyMissing], "never bins every copy")
        XCTAssertEqual(read(a), "invoice")
        XCTAssertEqual(read(b), "invoice")
    }

    func testTrashErrorsLeaveTheFileInPlaceAndNeverDelete() async throws {
        let cases: [(any Error, TrashLeftReason, String?)] = [
            (CocoaError(.featureUnsupported), .noTrashOnVolume, "\(NSCocoaErrorDomain) 3328"),
            (CocoaError(.fileWriteNoPermission), .permission, "\(NSCocoaErrorDomain) 513"),
            (NSError(domain: "SomeDomain", code: 9), .other("the file could not be moved to the Trash"), "SomeDomain 9"),
        ]
        for (error, reason, code) in cases {
            let keep = try indexed("Invoice.png", "invoice")
            let copy = try file("Screenshot 2026-11-21 at 15.10.02.png", "invoice", in: desktop)
            let p = processor(organizer: FileOrganizer(trashPrimitive: fakeTrash { _ in throw error }))
            let report = await run(p, allExtras(try p.cleanUpPlan(scope: scope, lastUsed: NoLastUsedDates())))
            XCTAssertEqual(report.left, [.init(path: copy.path, reason: reason, errorCode: code)], "\(error)")
            XCTAssertEqual(read(copy), "invoice", "still at its path")
            XCTAssertEqual(read(keep), "invoice")
            XCTAssertFalse(reason.isSkip)
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: trash.path), [])
        XCTAssertFalse(FileManager.default.fileExists(atPath: undoLogURL.path))
    }

    func testASuccessWithoutALocationIsReportedAsInTheTrash() async throws {
        try indexed("Invoice.png", "invoice")
        let copy = try file("Screenshot 2026-11-21 at 15.10.02.png", "invoice", in: desktop)
        let hidden = dir.url.appendingPathComponent("Somewhere.png")
        let p = processor(organizer: FileOrganizer(trashPrimitive: { url in
            _ = NoReplaceRename.rename(url.path, hidden.path)
            return nil
        }))
        let report = await run(p, allExtras(try p.cleanUpPlan(scope: scope, lastUsed: NoLastUsedDates())))
        XCTAssertEqual(report.left, [.init(path: copy.path, reason: .trashedWithoutLocation)])
        XCTAssertTrue(report.left[0].reason.isInTrash)
        XCTAssertEqual(read(hidden), "invoice", "moved, not deleted")
    }

    func testAnUndoRecordThatCannotBeWrittenPutsTheFileBack() async throws {
        let keep = try indexed("Invoice.png", "invoice")
        let copy = try indexed("Copies/Invoice 2.png", "invoice")
        // A folder where the log file should be: the log can't be opened for writing.
        let blocked = dir.url.appendingPathComponent("blocked.jsonl", isDirectory: true)
        try FileManager.default.createDirectory(at: blocked, withIntermediateDirectories: true)
        let organizer = FileOrganizer(trashPrimitive: fakeTrash())
        let p = processor(organizer: organizer, undoLog: UndoLog(fileURL: blocked, organizer: organizer))

        let report = await run(p, allExtras(try p.cleanUpPlan(scope: scope, lastUsed: NoLastUsedDates())))

        XCTAssertEqual(report.left, [.init(path: copy.path, reason: .undoNotRecorded)])
        XCTAssertEqual(read(copy), "invoice", "put back from the Trash with the no-replace rename")
        XCTAssertEqual(read(keep), "invoice")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: trash.path), [])
        XCTAssertEqual(try row(at: copy)?.status, .done, "the row never left")
    }

    /// The undo record failed and putting the file back failed too (its old name was taken meanwhile): the file is
    /// in the Trash without a record, its row follows it there, and the undo log stays empty.
    func testAnUnrecordedMoveThatCannotBePutBackLeavesTheRowTrashed() async throws {
        let keep = try indexed("Invoice.png", "invoice")
        let copy = try indexed("Copies/Invoice 2.png", "invoice")
        let blocked = dir.url.appendingPathComponent("blocked.jsonl", isDirectory: true)
        try FileManager.default.createDirectory(at: blocked, withIntermediateDirectories: true)
        let move = fakeTrash()
        let organizer = FileOrganizer(trashPrimitive: { url in
            let trashed = try move(url)
            try Data("someone else's file".utf8).write(to: url)  // the old name is taken before the put-back
            return trashed
        })
        let p = processor(organizer: organizer, undoLog: UndoLog(fileURL: blocked, organizer: organizer))
        let rowID = try XCTUnwrap(try row(at: copy)?.id)

        let report = await run(p, allExtras(try p.cleanUpPlan(scope: scope, lastUsed: NoLastUsedDates())))

        let inTrash = trash.appendingPathComponent("Invoice 2.png").path
        XCTAssertEqual(report.moved, [])
        XCTAssertEqual(report.left, [.init(path: copy.path, reason: .undoNotRecordedStillInTrash, trashPath: inTrash)])
        XCTAssertTrue(report.left[0].reason.isInTrash)
        XCTAssertEqual(report.undoRecordIDs, [])
        XCTAssertEqual(read(URL(fileURLWithPath: inTrash)), "invoice", "in the Trash, never deleted")
        XCTAssertEqual(read(copy), "someone else's file", "the other file is untouched")
        XCTAssertEqual(read(keep), "invoice")
        let trashedRow = try XCTUnwrap(try index.lookup(id: rowID))
        XCTAssertEqual(trashedRow.status, .trashed, "the row followed the file (markTrashed)")
        XCTAssertEqual(trashedRow.path, inTrash)
        XCTAssertEqual(trashedRow.trashedFrom, copy.path)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: blocked.path), [], "no undo record anywhere")
        XCTAssertFalse(FileManager.default.fileExists(atPath: undoLogURL.path))
        XCTAssertEqual(report.indexErrors, [])
    }

    // MARK: The confirmed run (design §7: the counts are what will move)

    /// A file the dry run left is never tried by the confirmed run, even when it has become eligible by then; it is
    /// reported with the confirmation's reason, and moved + left + not tried still counts every ticked file.
    func testAFileLeftAtConfirmationIsNeverTrashedEvenIfItBecomesEligible() async throws {
        let p = processor()
        func listed(_ name: String) throws -> (keep: URL, copy: URL, item: TrashSelection.Item) {
            let keep = try indexed("\(name).png", "\(name) bytes")
            let copy = try indexed("Copies/\(name) 2.png", "\(name) bytes")
            let g = try group(try p.cleanUpPlan(scope: scope, lastUsed: NoLastUsedDates()), containing: keep)
            return (keep, copy, .init(candidate: try self.copy(g, copy), reason: .duplicate(keep: try self.copy(g, keep))))
        }
        let naming = try listed("Naming")
        let keptGone = try listed("KeptGone")
        let fine = try listed("Fine")
        let selection = TrashSelection(items: [naming.item, keptGone.item, fine.item])

        var pending = try XCTUnwrap(try row(at: naming.copy))
        pending.status = .pending
        try index.save(pending)
        let keptBytes = try Data(contentsOf: keptGone.keep)
        try FileManager.default.removeItem(at: keptGone.keep)
        let dryRun = await p.moveToTrashDryRun(selection, scope: { [scope] in scope }, isInICloud: { _ in false })
        XCTAssertEqual(dryRun.moved.map(\.from), [fine.copy.path])
        XCTAssertEqual(dryRun.left.map(\.reason), [.stillProcessing, .keptCopyMissing])

        // Between the confirmation and the run, both become eligible.
        pending.status = .done
        try index.save(pending)
        try keptBytes.write(to: keptGone.keep)
        var progress: [TrashProgress] = []
        let report = await p.moveToTrash(selection, confirmed: dryRun, scope: { [scope] in scope },
                                         isInICloud: { _ in false }, progress: { progress.append($0) })

        XCTAssertEqual(report.moved.map(\.from), [fine.copy.path])
        XCTAssertEqual(report.left, dryRun.left, "left with the confirmation's reasons")
        XCTAssertEqual(report.total, selection.items.count)
        XCTAssertEqual(progress, [TrashProgress(total: 1, done: 1)], "progress counts the files tried")
        XCTAssertEqual(read(naming.copy), "Naming bytes", "never trashed")
        XCTAssertEqual(read(keptGone.copy), "KeptGone bytes", "never trashed")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: trash.path), ["Fine 2.png"])
        XCTAssertEqual(try UndoLog(fileURL: undoLogURL).records().map(\.from), [fine.copy.path])
        XCTAssertEqual(try row(at: naming.copy)?.status, .done)

        let unknown = await p.moveToTrash(selection, confirmed: TrashReport(dryRun: true), scope: { [scope] in scope },
                                          isInICloud: { _ in false })
        XCTAssertEqual(unknown.moved, [], "a dry run that approved nothing moves nothing")
        XCTAssertEqual(unknown.left.map(\.reason), Array(repeating: .changedSinceListed, count: 3))
    }

    /// Stop during a confirmed run: the files the confirmation left stay counted as left, the rest as not tried.
    func testStopInAConfirmedRunStillCountsEveryTickedFile() async throws {
        try indexed("A.png", "aaaa")
        try file("Screenshot 2026-11-21 at 15.10.01.png", "aaaa", in: desktop)
        try indexed("B.png", "bbbbb")
        let b2 = try file("Screenshot 2026-11-21 at 15.10.02.png", "bbbbb", in: desktop)
        try indexed("C.png", "cccccc")
        try file("Screenshot 2026-11-21 at 15.10.03.png", "cccccc", in: desktop)
        let p = processor()
        let selection = allExtras(try p.cleanUpPlan(scope: scope, lastUsed: NoLastUsedDates()))
        XCTAssertEqual(selection.items.count, 3)
        try Data("bbbbb edited".utf8).write(to: b2)
        let dryRun = await p.moveToTrashDryRun(selection, scope: { [scope] in scope }, isInICloud: { _ in false })
        XCTAssertEqual(dryRun.left.map(\.path), [b2.path])
        let scope = self.scope

        let report = await p.moveToTrash(selection, confirmed: dryRun, scope: {
            withUnsafeCurrentTask { $0?.cancel() }  // Stop pressed while the first file is checked
            return scope
        }, isInICloud: { _ in false })

        XCTAssertTrue(report.stopped)
        XCTAssertEqual(report.moved.count, 1)
        XCTAssertEqual(report.left.map(\.reason), [.changedSinceListed])
        XCTAssertEqual(report.notTried, [selection.items[2].candidate.path])
        XCTAssertEqual(report.total, 3)
        XCTAssertEqual(TrashText.done(report),
                       "Moved 1 screenshot to the Trash. 1 was left in place. Stopped, 1 was not moved.")
    }

    // MARK: The kept copy is another file

    /// A folder replaced by a symbolic link after listing can make the "kept copy" the very file being trashed:
    /// refused as `keptCopyMissing`, and the file stays.
    func testAFolderReplacedByALinkCannotMakeTheKeptCopyTheTrashedFile() async throws {
        let keep = try indexed("Receipts/Invoice.png", "invoice")
        let copy = try file("Other/Invoice.png", "invoice")
        let p = processor()
        let g = try group(try p.cleanUpPlan(scope: scope, lastUsed: NoLastUsedDates()), containing: keep)
        var candidate = try self.copy(g, copy)
        let item = TrashSelection.Item(candidate: candidate, reason: .duplicate(keep: try self.copy(g, keep)))

        let other = organized.appendingPathComponent("Other")
        try FileManager.default.removeItem(at: other)
        try FileManager.default.createSymbolicLink(at: other, withDestinationURL: organized.appendingPathComponent("Receipts"))
        candidate.fingerprint = try ContentFingerprint.compute(for: copy)  // as if listed now: only the Keep check is left
        let report = await run(p, TrashSelection(items: [.init(candidate: candidate, reason: item.reason)]))

        XCTAssertEqual(report.left.map(\.reason), [.keptCopyMissing])
        XCTAssertEqual(read(keep), "invoice", "the only copy stays")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: trash.path), [])
    }

    /// A hard link put in a copy's place after listing is the Keep copy itself: refused too.
    func testAHardLinkToTheKeptCopyIsRefused() async throws {
        let keep = try indexed("Invoice.png", "invoice")
        let copy = try file("Screenshot 2026-11-21 at 15.10.02.png", "invoice", in: desktop)
        let p = processor()
        let selection = allExtras(try p.cleanUpPlan(scope: scope, lastUsed: NoLastUsedDates()))
        try FileManager.default.removeItem(at: copy)
        try FileManager.default.linkItem(at: keep, to: copy)
        var item = selection.items[0]
        item.candidate.fingerprint = try ContentFingerprint.compute(for: copy)

        let report = await run(p, TrashSelection(items: [item]))

        XCTAssertEqual(report.left.map(\.reason), [.keptCopyMissing])
        XCTAssertEqual(read(keep), "invoice")
        XCTAssertTrue(ScreenshotProcessor.isSameFile(copy, keep))
        XCTAssertFalse(ScreenshotProcessor.isSameFile(copy, try file("Other.png", "invoice")))
    }

    func testStopEndsTheRunBetweenFiles() async throws {
        try indexed("A.png", "aaaa")
        let a2 = try file("Screenshot 2026-11-21 at 15.10.01.png", "aaaa", in: desktop)
        try indexed("B.png", "bbbbb")
        let b2 = try file("Screenshot 2026-11-21 at 15.10.02.png", "bbbbb", in: desktop)
        try indexed("C.png", "cccccc")
        let c2 = try file("Screenshot 2026-11-21 at 15.10.03.png", "cccccc", in: desktop)
        let p = processor()
        let selection = allExtras(try p.cleanUpPlan(scope: scope, lastUsed: NoLastUsedDates()))
        XCTAssertEqual(selection.items.count, 3)
        let scope = self.scope
        let calls = Counter()

        let report = await p.moveToTrash(selection, dryRun: false, scope: {
            calls.increment()
            withUnsafeCurrentTask { $0?.cancel() }  // Stop pressed while the first file is checked
            return scope
        }, isInICloud: { _ in false })

        XCTAssertEqual(calls.value, 1)
        XCTAssertEqual(report.moved.count, 1, "the file in hand finishes")
        XCTAssertTrue(report.stopped)
        XCTAssertEqual(report.notTried, Array(selection.items.dropFirst().map(\.candidate.path)))
        let left = [a2, b2, c2].filter { FileManager.default.fileExists(atPath: $0.path) }
        XCTAssertEqual(left.count, 2, "untouched")
        XCTAssertEqual(try UndoLog(fileURL: undoLogURL).records().count, 1, "each file moved has its record")
    }

    /// Quitting mid-run (final review of PR 65, S4): the app's `applicationShouldTerminate` stops the run and waits for
    /// it. A Stop that arrives while a file is being moved to the Trash (here, inside the Trash call) never splits the
    /// move from its record: that file gets its undo record and its row is marked trashed, and the run ends before
    /// the next file.
    func testAStopDuringTheTrashCallStillWritesThatFilesRecordAndRow() async throws {
        let a = try indexed("A.png", "aaaa")
        try indexed("Screenshot 2026-11-21 at 15.10.01.png", "aaaa", in: desktop)
        let b = try indexed("B.png", "bbbbb")
        try indexed("Screenshot 2026-11-21 at 15.10.02.png", "bbbbb", in: desktop)
        let trashCalls = Counter()
        let organizer = FileOrganizer(trashPrimitive: fakeTrash { _ in
            trashCalls.increment()
            withUnsafeCurrentTask { $0?.cancel() }  // Quit (or Stop) pressed while the file moves
        })
        let p = processor(organizer: organizer)
        let plan = try p.cleanUpPlan(scope: scope, lastUsed: NoLastUsedDates())
        let ga = try group(plan, containing: a), gb = try group(plan, containing: b)
        let aRow = try XCTUnwrap(try row(at: a)?.id)
        // The organized copies are ticked; Keep = the indexed desktop copy, so the ticked copy's row is marked trashed.
        let keepA = try XCTUnwrap(ga.copies.first { $0.path != a.path })
        let keepB = try XCTUnwrap(gb.copies.first { $0.path != b.path })
        let selection = TrashSelection(items: [.init(candidate: try copy(ga, a), reason: .duplicate(keep: keepA)),
                                               .init(candidate: try copy(gb, b), reason: .duplicate(keep: keepB))])

        let report = await run(p, selection)

        XCTAssertEqual(trashCalls.value, 1, "the run ended before the next file")
        XCTAssertTrue(report.stopped)
        XCTAssertEqual(report.moved.map(\.from), [a.path])
        XCTAssertEqual(report.notTried, [b.path])
        let records = try UndoLog(fileURL: undoLogURL).records()
        XCTAssertEqual(records.map(\.from), [a.path], "the file moved has its record")
        XCTAssertEqual(records.first?.kind, .trash)
        XCTAssertTrue(FileManager.default.fileExists(atPath: try XCTUnwrap(records.first?.to)))
        XCTAssertEqual(try index.lookup(id: aRow)?.status, .trashed, "not a done row at an empty path")
        XCTAssertEqual(try index.lookup(id: aRow)?.path, records.first?.to)
        XCTAssertTrue(FileManager.default.fileExists(atPath: b.path), "untouched")
    }

    func testTheRowFollowsAKeptRowlessCopy() async throws {
        let indexedCopy = try indexed("Receipts/Invoice.png", "invoice")
        let rowless = try file("Screenshot 2026-11-21 at 15.10.02.png", "invoice", in: desktop)
        let p = processor()
        let g = try group(try p.cleanUpPlan(scope: scope, lastUsed: NoLastUsedDates()), containing: rowless)
        let rowID = try XCTUnwrap(try row(at: indexedCopy)?.id)

        let report = await run(p, TrashSelection(items: [.init(candidate: try copy(g, indexedCopy),
                                                               reason: .duplicate(keep: try copy(g, rowless)))]))

        XCTAssertEqual(report.moved.count, 1)
        let followed = try XCTUnwrap(try row(at: rowless))
        XCTAssertEqual(followed.id, rowID, "search keeps the screenshot, now at the kept path")
        XCTAssertEqual(followed.status, .done)
        XCTAssertEqual(followed.title, "Title of Invoice")
        XCTAssertEqual(try allRows().count, 1, "not marked trashed")

        let undone = p.undo(ids: report.undoRecordIDs)
        XCTAssertEqual(undone.restored.count, 1)
        XCTAssertEqual(undone.backInSearch, 0)
        XCTAssertEqual(read(indexedCopy), "invoice", "back where it was")
        XCTAssertEqual(try row(at: rowless)?.id, rowID, "and back as a rowless copy, as before")
        XCTAssertNil(try row(at: indexedCopy))
    }

    func testNothingInTheRunAnalyzesOrUploads() async throws {
        // `NeverCalledAnalyzer` fails the test on any call; consent is never asked (no backend is allowed here).
        try indexed("Invoice.png", "invoice")
        try file("Screenshot 2026-11-21 at 15.10.02.png", "invoice", in: desktop)
        let p = processor()
        let report = await run(p, allExtras(try p.cleanUpPlan(scope: scope, lastUsed: NoLastUsedDates())))
        XCTAssertEqual(report.moved.count, 1)
        _ = p.undo(ids: report.undoRecordIDs)
    }

    // MARK: Never opened (tickets 06 and 07 together)

    /// An indexed screenshot taken a year before `now`, never opened: Never opened lists it.
    @discardableResult
    func neverOpened(_ relative: String, _ contents: String, in root: URL? = nil) throws -> URL {
        let captured = now.addingTimeInterval(-365 * 86_400)
        return try indexed(relative, contents, in: root) { $0.capturedAt = captured }
    }

    /// The plan's never-opened files, each ticked as the window would send them.
    func neverOpenedSelection(_ plan: CleanUpPlan) -> TrashSelection {
        TrashSelection(items: plan.neverOpened.map { .init(candidate: $0, reason: .neverOpened) })
    }

    func testNeverOpenedFilesGoThroughTheSameDryRunAndRun() async throws {
        let boarding = try neverOpened("Travel/Boarding pass.png", "boarding pass")
        let hotel = try neverOpened("Hotel booking.png", "hotel", in: desktop)
        let p = processor()
        let plan = try p.cleanUpPlan(scope: scope, lastUsed: NoLastUsedDates())
        XCTAssertEqual(Set(plan.neverOpened.map(\.path)), [boarding.path, hotel.path])
        let selection = neverOpenedSelection(plan)
        let tree = try snapshotTree()
        let rows = try allRows()

        let dry = await p.moveToTrashDryRun(selection, scope: { [scope] in scope }, isInICloud: { _ in false })

        XCTAssertEqual(Set(dry.moved.map(\.from)), [boarding.path, hotel.path], "no kept copy is asked for")
        XCTAssertEqual(Set(dry.moved.compactMap(\.title)), ["Title of Boarding pass", "Title of Hotel booking"])
        XCTAssertEqual(dry.left, [])
        XCTAssertEqual(try snapshotTree(), tree, "the dry run moves nothing")
        XCTAssertEqual(try allRows(), rows)
        XCTAssertFalse(FileManager.default.fileExists(atPath: undoLogURL.path))

        let report = await p.moveToTrash(selection, confirmed: dry, scope: { [scope] in scope },
                                         isInICloud: { _ in false })

        XCTAssertEqual(Set(report.moved.map(\.from)), [boarding.path, hotel.path])
        XCTAssertEqual(report.left, [])
        XCTAssertFalse(FileManager.default.fileExists(atPath: boarding.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: hotel.path))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: trash.path).sorted(),
                       ["Boarding pass.png", "Hotel booking.png"])
        let records = try UndoLog(fileURL: undoLogURL).records()
        XCTAssertEqual(records.map(\.kind), [.trash, .trash])
        XCTAssertEqual(Set(records.map(\.batch)), [report.batch])
        let trashed = try XCTUnwrap(try index.lookup(byPath: trash.appendingPathComponent("Boarding pass.png").path))
        XCTAssertEqual(trashed.status, .trashed)
        XCTAssertEqual(trashed.trashedFrom, boarding.path)
        XCTAssertEqual(try index.stats().done, 0, "both left search at once")

        let undone = p.undo(ids: report.undoRecordIDs)
        XCTAssertEqual(undone.restored.count, 2)
        XCTAssertEqual(read(boarding), "boarding pass", "back where it was")
        XCTAssertEqual(try row(at: boarding)?.title, "Title of Boarding pass")
    }

    /// A never-opened file has no kept copy: the checks before it apply, each with the same reason as for a copy.
    func testNeverOpenedSkipsLeaveTheFileUntouchedWithTheReason() async throws {
        let changed = try neverOpened("Changed.png", "changed")
        let missing = try neverOpened("Missing.png", "missing")
        let processing = try neverOpened("Processing.png", "processing")
        let restored = try neverOpened("Restored.png", "restored")
        let rowGone = try neverOpened("Row gone.png", "row gone")
        let outside = try neverOpened("Outside.png", "outside", in: desktop)
        let p = processor()
        let plan = try p.cleanUpPlan(scope: scope, lastUsed: NoLastUsedDates())
        func item(_ url: URL) throws -> TrashSelection.Item {
            .init(candidate: try XCTUnwrap(plan.neverOpened.first { $0.path == url.path }), reason: .neverOpened)
        }
        let items = try [changed, missing, processing, restored, rowGone, outside].map(item)

        try Data("changed, edited".utf8).write(to: changed)
        try FileManager.default.removeItem(at: missing)
        var pending = try XCTUnwrap(try row(at: processing))
        pending.status = .pending
        try index.save(pending)
        XCTAssertTrue(try index.markRestoredByUndo(path: restored.path))
        _ = try index.remove(id: try XCTUnwrap(try row(at: rowGone)?.id))
        let organizedOnly = CleanUpScope(watchedFolder: nil, organizedFolder: organized)

        let dry = await run(p, TrashSelection(items: items), dryRun: true, scope: organizedOnly)
        let report = await run(p, TrashSelection(items: items), scope: organizedOnly)

        let reasons: [TrashLeftReason] = [.changedSinceListed, .missing, .stillProcessing, .restoredByUndo,
                                          .changedSinceListed, .outsideFolders]
        XCTAssertEqual(dry.left.map(\.reason), reasons)
        XCTAssertEqual(report.left, dry.left)
        XCTAssertEqual(report.moved, [])
        XCTAssertEqual(read(changed), "changed, edited")
        XCTAssertEqual(read(processing), "processing")
        XCTAssertEqual(read(restored), "restored")
        XCTAssertEqual(read(rowGone), "row gone")
        XCTAssertEqual(read(outside), "outside")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: trash.path), [])
        XCTAssertFalse(FileManager.default.fileExists(atPath: undoLogURL.path))
    }

    /// Never opened lists only indexed screenshots: an item with no listed row is refused, never trashed.
    func testANeverOpenedItemWithoutARowIsRefused() async throws {
        let rowless = try file("Screenshot 2025-11-21 at 15.10.02.png", "rowless", in: desktop)
        let candidate = CleanUpCandidate(url: rowless, rowID: nil, size: 7, capturedAt: now.addingTimeInterval(-365 * 86_400),
                                         fingerprint: try ContentFingerprint.compute(for: rowless), location: .watched,
                                         rowState: .rowless)

        let report = await run(processor(), TrashSelection(items: [.init(candidate: candidate, reason: .neverOpened)]))

        XCTAssertEqual(report.left, [.init(path: rowless.path, reason: .changedSinceListed)])
        XCTAssertEqual(read(rowless), "rowless")
    }

    /// Duplicates and Never opened in one run: one batch, each file checked for its own reason.
    /// Clean-up ticket 08 (review of PR 64): the feed locks rows while the confirmation is open, through changes the
    /// run's own checks don't see (an open of a never-opened file, a new title for a kept copy). The confirmed run
    /// the list hands out leaves them out, so they are never trashed.
    func testRowsLockedWhileTheConfirmationIsOpenAreNeverTrashed() async throws {
        let keep = try indexed("Invoice.png", "invoice")
        let extra = try file("Screenshot 2026-11-21 at 15.10.02.png", "invoice", in: desktop)
        let boarding = try neverOpened("Travel/Boarding pass.png", "boarding pass")
        let hotel = try neverOpened("Hotel booking.png", "hotel", in: desktop)
        let p = processor()
        let plan = try p.cleanUpPlan(scope: scope, lastUsed: NoLastUsedDates())
        var state = CleanUpReviewState(watchedName: "Desktop", organizedName: "Screenshots")
        state.startCheck()
        state.finishCheck(plan)
        state.toggleTick(boarding.path)
        state.toggleTick(hotel.path)
        let selection = state.trashSelection
        XCTAssertEqual(Set(selection.items.map(\.candidate.path)), [extra.path, boarding.path, hotel.path])
        state.beginTrashCheck()
        let dryRun = await p.moveToTrashDryRun(selection, scope: { [scope] in scope }, isInICloud: { _ in false })
        state.noteChanged(by: dryRun)
        XCTAssertEqual(dryRun.moved.count, 3)

        // While the sheet is open: Boarding pass is opened, and the kept invoice gets a new name.
        let feed = index.changes()
        let boardingRow = try XCTUnwrap(try row(at: boarding))
        XCTAssertTrue(try index.recordOpened(id: boardingRow.id, at: now))
        XCTAssertTrue(try index.recordTitle(path: keep.path, title: "Acme invoice", source: .user, note: nil))
        let collected = await collectOrFail(feed, "the open and the new title") { $0.count == 2 }
        for event in try XCTUnwrap(collected) {
            state.noteIndexChange(CleanUpRowChange(event, row: try index.lookup(id: event.id)))
        }
        XCTAssertTrue(state.isLocked(boarding.path))
        XCTAssertTrue(state.isLocked(extra.path))
        state.endTrashCheck()

        let run = try XCTUnwrap(state.startMoving(selection, confirmed: dryRun))
        XCTAssertEqual(run.selection.items.map(\.candidate.path), [hotel.path])
        XCTAssertEqual(run.dryRun.moved.map(\.from), [hotel.path])
        XCTAssertEqual(state.trashProgress, TrashProgress(total: 1, done: 0))
        let report = await p.moveToTrash(run, scope: { [scope] in scope }, isInICloud: { _ in false })

        XCTAssertEqual(report.moved.map(\.from), [hotel.path])
        XCTAssertEqual(report.total, 1, "the locked files are not part of the run")
        XCTAssertEqual(read(extra), "invoice", "never trashed")
        XCTAssertEqual(read(boarding), "boarding pass", "never trashed")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: trash.path), ["Hotel booking.png"])
        XCTAssertEqual(try UndoLog(fileURL: undoLogURL).records().map(\.from), [hotel.path])
        state.finishMoving(report)
        XCTAssertTrue(state.isLocked(boarding.path))
        XCTAssertTrue(state.isLocked(extra.path))
    }

    func testOneRunTakesBothReasons() async throws {
        let kept = try indexed("Invoice.png", "invoice")
        let extra = try file("Screenshot 2026-11-21 at 15.10.02.png", "invoice", in: desktop)
        let old = try neverOpened("Old.png", "old")
        let p = processor()
        let plan = try p.cleanUpPlan(scope: scope, lastUsed: NoLastUsedDates())
        XCTAssertEqual(plan.neverOpened.map(\.path), [old.path], "a listed copy is never in Never opened")
        var selection = allExtras(plan)
        selection.items += neverOpenedSelection(plan).items

        let report = await run(p, selection)

        XCTAssertEqual(report.moved.map(\.from), [extra.path, old.path])
        XCTAssertEqual(Set(try UndoLog(fileURL: undoLogURL).records().map(\.batch)), [report.batch])
        XCTAssertEqual(read(kept), "invoice")
    }

    // MARK: Undo of a trash record

    func testUndoAllPutsEveryFileBackWithItsRowAndNoRestoredFlag() async throws {
        try indexed("Receipts/Invoice.png", "invoice")
        let indexedCopy = try indexed("Receipts/Invoice 2.png", "invoice")
        let rowless = try file("Screenshot 2026-11-21 at 15.10.02.png", "invoice", in: desktop)
        let chat = try indexed("Chat.png", "chat")
        let chatCopy = try indexed("Copies/Chat 2.png", "chat")
        let p = processor()
        let plan = try p.cleanUpPlan(scope: scope, lastUsed: NoLastUsedDates())
        let selection = allExtras(plan)
        let before = try XCTUnwrap(try row(at: try group(plan, containing: chat).copies.dropFirst().first!.url))
        let report = await run(p, selection)
        XCTAssertEqual(report.moved.count, 3)
        let changes = index.changes()

        let result = p.undo(ids: report.undoRecordIDs)

        XCTAssertEqual(result.restored.map(\.id), report.undoRecordIDs.reversed(), "newest first")
        XCTAssertEqual(result.failed, [])
        XCTAssertEqual(result.backInSearch, 2)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: trash.path), [])
        XCTAssertEqual(read(rowless), "invoice")
        XCTAssertNil(try row(at: rowless), "a rowless copy gets no row")
        let back = try XCTUnwrap(try row(at: URL(fileURLWithPath: before.path)))
        XCTAssertEqual(back.id, before.id)
        XCTAssertEqual(back.status, .done)
        XCTAssertNil(back.trashedFrom)
        XCTAssertFalse(back.restoredByUndo, "putting a file back from the Trash never flags it")
        XCTAssertEqual(back.title, before.title)
        XCTAssertEqual(back.tags, ["receipt", "acme"])
        XCTAssertEqual(back.recognizedText, "TOTAL 42.00")
        XCTAssertEqual(try index.stats().done, 4, "search and the count show them again")
        XCTAssertEqual(try UndoLog(fileURL: undoLogURL).records(), [])
        let events = await collectOrFail(changes, "two put-back events") { $0.filter { $0.kind == .updated }.count >= 2 }
        XCTAssertEqual(Set(events?.map(\.path) ?? []), [indexedCopy.path, chatCopy.path])
        XCTAssertEqual(read(chat), "chat")
    }

    func testUndoOfOneTrashRecordPutsItBack() async throws {
        let keep = try indexed("Invoice.png", "invoice")
        let copy = try indexed("Copies/Invoice 2.png", "invoice")
        let p = processor()
        let report = await run(p, allExtras(try p.cleanUpPlan(scope: scope, lastUsed: NoLastUsedDates())))
        XCTAssertEqual(report.moved.map(\.from), [copy.path])

        let renamed = try p.rename(try file("Shot.png", "shot", in: desktop), to: "Receipt")
        XCTAssertEqual(p.undoKinds(of: report.undoRecordIDs), [.trash], "read before an Undo, to word a failure")
        XCTAssertEqual(p.undoKinds(of: report.undoRecordIDs + [try XCTUnwrap(renamed.undoRecordID)]), [.trash, .move])
        let record = try p.undo(id: report.undoRecordIDs[0])

        XCTAssertEqual(p.undoKinds(of: report.undoRecordIDs), [], "undone records are no longer undoable")
        XCTAssertEqual(record.kind, .trash)
        XCTAssertEqual(read(copy), "invoice")
        XCTAssertEqual(try row(at: copy)?.status, .done)
        XCTAssertEqual(try row(at: copy)?.restoredByUndo, false)
        XCTAssertEqual(read(keep), "invoice")
    }

    func testUndoNeverReplacesNeverRecreatesAFolderAndNeverCopiesAcrossVolumes() async throws {
        try indexed("Invoice.png", "invoice")
        let copy = try indexed("Copies/Invoice 2.png", "invoice")
        try indexed("Chat.png", "chat")
        let chatCopy = try indexed("Chats/Chat 2.png", "chat")
        let p = processor()
        let report = await run(p, allExtras(try p.cleanUpPlan(scope: scope, lastUsed: NoLastUsedDates())))
        XCTAssertEqual(report.moved.count, 2)
        let copyRecord = try XCTUnwrap(report.moved.first { $0.from == copy.path }?.undoRecordID)
        let chatRecord = try XCTUnwrap(report.moved.first { $0.from == chatCopy.path }?.undoRecordID)

        try Data("someone else's".utf8).write(to: copy)
        XCTAssertThrowsError(try p.undo(id: copyRecord)) {
            XCTAssertEqual($0 as? UndoError, .originalPathOccupied(copy.path))
        }
        XCTAssertEqual(read(copy), "someone else's", "nothing is replaced")
        try FileManager.default.removeItem(at: chatCopy.deletingLastPathComponent())
        XCTAssertThrowsError(try p.undo(id: chatRecord)) {
            XCTAssertEqual($0 as? UndoError, .folderGone(chatCopy.path))
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: chatCopy.deletingLastPathComponent().path),
                       "Undo never recreates a folder the user deleted")
        XCTAssertEqual(try UndoLog(fileURL: undoLogURL).records().count, 2, "both stay undoable")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: trash.path).count, 2, "still in the Trash")

        // EXDEV (another volume): reported, the file stays in the Trash, nothing is copied.
        try FileManager.default.removeItem(at: copy)
        let trash = self.trash!
        let otherVolume = FileOrganizer(renameNoReplace: { from, to in
            from.hasPrefix(trash.path) ? EXDEV : NoReplaceRename.rename(from, to)
        }, trashPrimitive: fakeTrash())
        let q = processor(organizer: otherVolume, undoLog: UndoLog(fileURL: undoLogURL, organizer: otherVolume))
        XCTAssertThrowsError(try q.undo(id: copyRecord)) {
            XCTAssertEqual($0 as? UndoError, .cannotMoveBack(copy.path, errno: EXDEV))
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: copy.path))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: trash.path).count, 2)
        XCTAssertEqual(try row(at: trash.appendingPathComponent("Invoice 2.png"))?.status, .trashed)
    }

    func testTheMenusUndoTakesBackTheWholeRun() async throws {
        try indexed("A.png", "aaaa")
        try file("Screenshot 2026-11-21 at 15.10.01.png", "aaaa", in: desktop)
        try indexed("B.png", "bbbbb")
        try file("Screenshot 2026-11-21 at 15.10.02.png", "bbbbb", in: desktop)
        let p = processor()
        let report = await run(p, allExtras(try p.cleanUpPlan(scope: scope, lastUsed: NoLastUsedDates())))
        let action = try XCTUnwrap(p.lastUndoAction())
        XCTAssertEqual(action.records.map(\.id), report.undoRecordIDs)
        XCTAssertEqual(MenuText.undoItem(action: action), "Undo Move to Trash: 2 screenshots")
        let result = try p.undoLastAction()
        XCTAssertEqual(result.restored.count, 2)
        XCTAssertNil(p.lastUndoAction())
    }

    // MARK: Helpers

    struct Entry: Equatable {
        var size: Int64
        var modified: Date?
        var digest: UInt64?
    }

    func snapshotTree() throws -> [String: Entry] {
        var tree: [String: Entry] = [:]
        let fm = FileManager.default
        var folders = [dir.url]
        while let folder = folders.popLast() {
            for name in try fm.contentsOfDirectory(atPath: folder.path) {
                let url = folder.appendingPathComponent(name)
                let attributes = try fm.attributesOfItem(atPath: url.path)
                let type = attributes[.type] as? FileAttributeType
                if type == .typeDirectory { folders.append(url) }
                tree[url.path] = Entry(size: (attributes[.size] as? NSNumber)?.int64Value ?? 0,
                                       modified: attributes[.modificationDate] as? Date,
                                       digest: type == .typeRegular ? try ContentDigest.compute(for: url) : nil)
            }
        }
        return tree
    }

    func allRows() throws -> [IndexedScreenshot] {
        try ProcessingStatus.allCases.flatMap { try index.entries(withStatus: $0, limit: Int.max) }
    }
}

/// Thread-safe call counter for `@Sendable` closures.
private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var value: Int { lock.withLock { count } }
    func increment() { lock.withLock { count += 1 } }
}
