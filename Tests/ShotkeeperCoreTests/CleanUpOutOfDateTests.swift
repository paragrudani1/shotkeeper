import XCTest
@testable import ShotkeeperCore

/// Clean-up ticket 08: the list goes out of date. Seam 2 (`CleanUpReviewState` driven by change-feed events and a
/// `TrashReport`), plus one seam 1 case: the index publishes an event for every listed-row change the window locks.
final class CleanUpOutOfDateTests: XCTestCase {
    typealias Base = CleanUpReviewStateTests
    static let checkedAt = Base.checkedAt
    /// Before the check: when the listed rows were analyzed.
    static let analyzedAt = checkedAt.addingTimeInterval(-30 * 86_400)

    static let invoice = Base.invoice            // id 1, the Keep copy
    static let invoiceDesktop = Base.invoiceDesktop  // rowless
    static let invoice2 = Base.invoice2          // id 3
    static let chat = Base.chat                  // id 4, the Keep copy
    static let chatCopy = Base.desktop + "/Screenshot 2026-11-22 at 09.00.00.png"  // rowless
    static let boarding = NeverOpenedReviewStateTests.boarding  // id 10, 14 months old
    static let receipt = NeverOpenedReviewStateTests.receipt    // id 11, 4 months old
    static let recent = Base.organized + "/Recent.png"         // id 12, 2 months old: hidden at 3 months

    static func snapshot(_ path: String, title: String?) -> CleanUpRowSnapshot {
        CleanUpRowSnapshot(path: path, status: .done, title: title, contentHash: "h-\(path)", processedAt: analyzedAt)
    }

    static func indexed(_ path: String, id: Int64, title: String, size: Int64 = 2_400_000) -> CleanUpCandidate {
        var candidate = Base.copy(path, .indexed, size: size, title: title)
        candidate.rowID = id
        candidate.indexRow = snapshot(path, title: title)
        return candidate
    }

    static func old(_ path: String, id: Int64, monthsAgo: Int, title: String) -> CleanUpCandidate {
        var candidate = NeverOpenedReviewStateTests.old(path, monthsAgo: monthsAgo, title: title)
        candidate.rowID = id
        candidate.indexRow = snapshot(path, title: title)
        return candidate
    }

    static var plan: CleanUpPlan {
        CleanUpPlan(watched: .listed, organized: .listed, duplicateGroups: [
            CleanUpGroup(id: "g1", copies: [indexed(invoice, id: 1, title: "Invoice from Acme"),
                                            Base.copy(invoiceDesktop), indexed(invoice2, id: 3, title: "Invoice 2")],
                         keepReason: .hasSearchEntry),
            CleanUpGroup(id: "g2", copies: [indexed(chat, id: 4, title: "Chat with Ann", size: 1_000_000),
                                            Base.copy(chatCopy, size: 1_000_000)],
                         keepReason: .hasSearchEntry),
        ], filesChecked: 40, knownScreenshots: 12, checkedAt: checkedAt, neverOpenedPool: [
            old(boarding, id: 10, monthsAgo: 14, title: "Boarding pass"),
            old(receipt, id: 11, monthsAgo: 4, title: "Corner shop receipt"),
            old(recent, id: 12, monthsAgo: 2, title: "Recent"),
        ], age: .threeMonths, calendar: Base.format.calendar)
    }

    func listed(_ plan: CleanUpPlan = plan) -> CleanUpReviewState {
        var state = CleanUpReviewState(watchedName: "Desktop", organizedName: "Screenshots", format: Base.format)
        state.startCheck()
        state.finishCheck(plan)
        return state
    }

    func row(_ state: CleanUpReviewState, _ path: String) -> CleanUpReviewState.CopyRow? {
        state.groups.flatMap(\.copies).first { $0.path == path }
    }

    func neverOpened(_ state: CleanUpReviewState, _ path: String) -> CleanUpReviewState.NeverOpenedRow? {
        state.neverOpenedRows.first { $0.path == path }
    }

    /// `.updated` for `id`, with the row as `listed` would have it after `change`.
    func updated(_ id: Int64, _ path: String, title: String?,
                 _ change: (inout CleanUpRowSnapshot) -> Void = { _ in }) -> CleanUpRowChange {
        var row = Self.snapshot(path, title: title)
        change(&row)
        return CleanUpRowChange(kind: .updated, id: id, path: row.path, row: row)
    }

    // MARK: Listed rows

    func testARenamedCopyLocksItsWholeGroupAndLeavesTheTotals() throws {
        var state = listed()
        XCTAssertEqual(state.tickedCount, 3, "invoiceDesktop, invoice2 and the chat copy")
        state.toggleTick(Self.boarding)
        XCTAssertNil(state.outOfDateBanner)

        let renamed = Base.organized + "/Receipts/Acme March.png"
        state.noteIndexChange(updated(3, renamed, title: "Acme March") { $0.path = renamed })

        let group = try XCTUnwrap(state.groups.first { $0.id == "g1" })
        XCTAssertEqual(group.copies.map(\.isTicked), [false, false, false])
        XCTAssertEqual(group.copies.map(\.canTick), [false, false, false])
        XCTAssertEqual(group.copies.map(\.canKeep), [false, false, false])
        XCTAssertEqual(group.copies.map(\.note), Array(repeating: .changedSinceListed, count: 3))
        XCTAssertEqual(group.copies[1].note?.text, "Changed since the list was made")
        XCTAssertTrue(group.copies[1].note?.isWarning ?? false)
        XCTAssertTrue(group.copies[1].accessibilityLabel.hasSuffix("not ticked, changed since the list was made"))
        // The other group and Never opened are untouched.
        XCTAssertEqual(row(state, Self.chatCopy)?.isTicked, true)
        XCTAssertEqual(row(state, Self.chatCopy)?.canKeep, true)
        XCTAssertEqual(neverOpened(state, Self.boarding)?.isTicked, true)
        XCTAssertEqual(state.tickedCount, 2)
        XCTAssertEqual(state.tickedBytes, 1_000_000 + 1_100_000)
        XCTAssertEqual(state.trashSelection.items.map(\.candidate.path), [Self.chatCopy, Self.boarding])
        XCTAssertFalse(state.canSelectAll(.duplicates), "the locked group can't be ticked; the chat copy is")
        XCTAssertEqual(state.lockedCount, 3)
        XCTAssertEqual(state.outOfDateBanner, "3 screenshots changed since this list was made. They're unticked and "
                       + "can't be ticked until you check again.")
    }

    func testAMoveTrashReanalysisTitleRestoreOrRemovalIsAChange() {
        let cases: [(String, CleanUpRowChange)] = [
            ("moved", updated(1, Self.invoice, title: "Invoice from Acme") { $0.path = "/Users/ann/Screenshots/x.png" }),
            ("binned elsewhere", updated(1, Self.invoice, title: "Invoice from Acme") { $0.status = .trashed }),
            ("analyzed again, same title", updated(1, Self.invoice, title: "Invoice from Acme") {
                $0.processedAt = Self.checkedAt.addingTimeInterval(60)
            }),
            ("new title", updated(1, Self.invoice, title: "Acme invoice")),
            ("restored with Undo", updated(1, Self.invoice, title: "Invoice from Acme") { $0.restoredByUndo = true }),
            ("other content", updated(1, Self.invoice, title: "Invoice from Acme") { $0.contentHash = "new" }),
            ("removed", CleanUpRowChange(kind: .removed, id: 1, path: Self.invoice, row: nil)),
            ("gone when looked up", CleanUpRowChange(kind: .updated, id: 1, path: Self.invoice, row: nil)),
        ]
        for (name, change) in cases {
            var state = listed()
            state.noteIndexChange(change)
            XCTAssertTrue(state.isLocked(Self.invoiceDesktop), name)
            XCTAssertEqual(state.lockedCount, 3, name)
        }
    }

    func testARowAtARowlessCopysPathLocksItsGroup() {
        var state = listed()
        let inserted = Self.snapshot(Self.chatCopy, title: nil)
        state.noteIndexChange(CleanUpRowChange(kind: .inserted, id: 99, path: Self.chatCopy, row: inserted))
        XCTAssertTrue(state.isLocked(Self.chatCopy))
        XCTAssertTrue(state.isLocked(Self.chat))
        XCTAssertEqual(row(state, Self.chatCopy)?.isTicked, false)
    }

    func testTextAndAnOpenOfADuplicateCopyAreNotChanges() {
        var state = listed()
        let before = state
        // The text runner and Read Existing Text write text only: the snapshot is the same.
        state.noteIndexChange(updated(1, Self.invoice, title: "Invoice from Acme"))
        // Opening a duplicate copy decides nothing in Duplicates.
        state.noteIndexChange(updated(3, Self.invoice2, title: "Invoice 2") { $0.lastOpenedAt = Self.checkedAt })
        XCTAssertEqual(state, before)
        XCTAssertNil(state.outOfDateBanner)
    }

    func testAListedRowWithoutASnapshotChangesOnEveryEvent() {
        var plan = Self.plan
        plan.duplicateGroups[0].copies[2].indexRow = nil
        var state = listed(plan)
        state.noteIndexChange(updated(3, Self.invoice2, title: "Invoice 2"))
        XCTAssertTrue(state.isLocked(Self.invoice2))
    }

    func testAnOpenOfANeverOpenedScreenshotLocksItAlone() throws {
        var state = listed()
        state.selectAll(.neverOpened)
        XCTAssertEqual(state.neverOpenedRows.map(\.isTicked), [true, true])

        state.noteIndexChange(updated(10, Self.boarding, title: "Boarding pass") { $0.lastOpenedAt = Self.checkedAt })

        let boarding = try XCTUnwrap(neverOpened(state, Self.boarding))
        XCTAssertFalse(boarding.isTicked)
        XCTAssertFalse(boarding.canTick)
        XCTAssertEqual(boarding.note, .changedSinceListed)
        XCTAssertEqual(neverOpened(state, Self.receipt)?.canTick, true)
        XCTAssertEqual(neverOpened(state, Self.receipt)?.isTicked, true)
        XCTAssertEqual(state.lockedCount, 1)
        XCTAssertEqual(state.outOfDateBanner, "1 screenshot changed since this list was made. It's unticked and "
                       + "can't be ticked until you check again.")
        // Select All skips the locked row.
        state.selectNone(.neverOpened)
        state.selectAll(.neverOpened)
        XCTAssertEqual(state.neverOpenedRows.map(\.isTicked), [false, true])
    }

    func testANeverOpenedRowTheAgeHidesShowsLockedAfterAnAgeChange() {
        var state = listed()
        state.noteIndexChange(updated(12, Self.recent, title: "Retitled"))
        XCTAssertNil(neverOpened(state, Self.recent))
        XCTAssertEqual(state.outOfDateBanner, CleanUpText.otherChangesBanner, "changed, though not shown at this age")

        state.setAge(.oneMonth)
        XCTAssertEqual(neverOpened(state, Self.recent)?.canTick, false)
        XCTAssertEqual(state.toggleTick(Self.recent), .changedSinceListed)
        XCTAssertEqual(state.lockedCount, 1)
    }

    // MARK: Other changes

    func testEventsForUnlistedRowsOnlySayFilesChanged() {
        let quiet: [CleanUpRowChange] = [
            // Text read for an unlisted row, an open, a rename: none of them adds to a list.
            CleanUpRowChange(kind: .updated, id: 50, path: "/Users/ann/Desktop/Other.png",
                             row: Self.snapshot("/Users/ann/Desktop/Other.png", title: "Other")),
            CleanUpRowChange(kind: .removed, id: 51, path: "/Users/ann/.Trash/Gone.png", row: nil),
            CleanUpRowChange(kind: .updated, id: 52, path: "/Users/ann/Desktop/Queued.png",
                             row: CleanUpRowSnapshot(path: "/Users/ann/Desktop/Queued.png", status: .pending,
                                                     processedAt: Self.checkedAt.addingTimeInterval(5))),
        ]
        for change in quiet {
            var state = listed()
            state.noteIndexChange(change)
            XCTAssertNil(state.outOfDateBanner, "\(change)")
        }

        let loud: [CleanUpRowChange] = [
            CleanUpRowChange(kind: .inserted, id: 60, path: "/Users/ann/Desktop/New.png",
                             row: CleanUpRowSnapshot(path: "/Users/ann/Desktop/New.png", status: .pending)),
            // A screenshot named since the check began may now be a copy of a listed one.
            CleanUpRowChange(kind: .updated, id: 61, path: "/Users/ann/Screenshots/Named.png",
                             row: CleanUpRowSnapshot(path: "/Users/ann/Screenshots/Named.png", status: .done,
                                                     processedAt: Self.checkedAt.addingTimeInterval(5))),
        ]
        for change in loud {
            var state = listed()
            let ticks = state.tickedCount
            state.noteIndexChange(change)
            XCTAssertEqual(state.outOfDateBanner, "Files changed since this list was made. Check again to include them.")
            XCTAssertEqual(state.tickedCount, ticks, "nothing is unticked")
            XCTAssertEqual(state.lockedCount, 0)
        }
    }

    func testASettingsChangeOnlySaysFilesChanged() {
        var state = listed()
        state.noteOtherChange()
        XCTAssertEqual(state.outOfDateBanner, CleanUpText.otherChangesBanner)
        XCTAssertEqual(state.tickedCount, 3)

        // Listed rows locked as well: the banner counts them.
        state.noteIndexChange(updated(4, Self.chat, title: "New title"))
        XCTAssertEqual(state.outOfDateBanner?.hasPrefix("2 screenshots changed"), true)
    }

    // MARK: Runs

    func testARunsChangedSkipsLockThoseRowsAndAFailedMoveStaysTickable() throws {
        var state = listed()
        state.toggleTick(Self.boarding)
        state.toggleTick(Self.receipt)
        state.startMoving(total: 5)
        state.finishMoving(TrashReport(dryRun: false, left: [
            .init(path: Self.invoice2, reason: .changedSinceListed),
            .init(path: Self.chatCopy, reason: .noTrashOnVolume),
            .init(path: Self.boarding, reason: .missing),
            .init(path: Self.receipt, reason: .permission),
        ]))

        let invoice = try XCTUnwrap(state.groups.first { $0.id == "g1" })
        XCTAssertEqual(invoice.copies.map(\.canTick), [false, false, false])
        XCTAssertEqual(row(state, Self.invoice2)?.note, .leftInPlace(.changedSinceListed), "the run's reason wins")
        XCTAssertEqual(row(state, Self.invoiceDesktop)?.note, .changedSinceListed)
        XCTAssertEqual(row(state, Self.chatCopy)?.canTick, true, "a failed move can be tried again")
        XCTAssertEqual(row(state, Self.chatCopy)?.note, .leftInPlace(.noTrashOnVolume))
        XCTAssertEqual(neverOpened(state, Self.boarding)?.canTick, false)
        XCTAssertEqual(neverOpened(state, Self.boarding)?.note, .leftInPlace(.missing))
        XCTAssertEqual(neverOpened(state, Self.receipt)?.canTick, true)
        XCTAssertEqual(state.lockedCount, 4)
        XCTAssertEqual(state.toggleTick(Self.invoiceDesktop), .changedSinceListed)
        XCTAssertEqual(state.toggleTick(Self.chatCopy), .ticked)
    }

    func testADryRunsChangedFilesAreLockedBeforeTheConfirmation() {
        var state = listed()
        state.beginTrashCheck()
        state.noteChanged(by: TrashReport(dryRun: true, moved: [.init(from: Self.chatCopy, size: 1_000_000)],
                                          left: [.init(path: Self.invoiceDesktop, reason: .keptCopyDiffers)]))
        XCTAssertTrue(state.isLocked(Self.invoice2))
        XCTAssertEqual(row(state, Self.invoiceDesktop)?.note, .changedSinceListed)
        XCTAssertEqual(state.tickedCount, 1)
        state.endTrashCheck()
        XCTAssertEqual(state.trashSelection.items.map(\.candidate.path), [Self.chatCopy])
    }

    func testTheRunsOwnIndexWritesAreNotChanges() {
        var state = listed()
        state.selectNone(.duplicates)
        state.toggleTick(Self.invoice2)
        state.toggleTick(Self.boarding)
        state.startMoving(total: 2)
        // markTrashed for the ticked rows while the run goes on.
        state.noteIndexChange(updated(3, Self.invoice2, title: "Invoice 2") { $0.status = .trashed })
        XCTAssertEqual(state.lockedCount, 0)
        state.finishMoving(TrashReport(dryRun: false, moved: [.init(from: Self.invoice2, size: 2_400_000)],
                                       left: [.init(path: Self.boarding, reason: .permission)]))
        // A late event for the moved row is still the run's.
        state.noteIndexChange(updated(3, Self.invoice2, title: "Invoice 2") { $0.path = "/Users/ann/.Trash/x.png" })
        XCTAssertNil(state.outOfDateBanner)
        // A file the run left can change elsewhere like any other.
        state.noteIndexChange(updated(10, Self.boarding, title: "Boarding pass") { $0.lastOpenedAt = Self.checkedAt })
        XCTAssertTrue(state.isLocked(Self.boarding))
    }

    /// Review of PR 64: a row locked while the dry run or the confirmation is open is dropped from the run, from
    /// both the selection and the dry run's approved and left files.
    func testTheConfirmedRunDropsRowsLockedSinceTheDryRun() throws {
        var state = listed()
        state.toggleTick(Self.boarding)
        state.toggleTick(Self.receipt)
        let selection = state.trashSelection
        XCTAssertEqual(Set(selection.items.map(\.candidate.path)),
                       [Self.invoiceDesktop, Self.invoice2, Self.chatCopy, Self.boarding, Self.receipt])
        state.beginTrashCheck()
        let dryRun = TrashReport(dryRun: true, moved: [
            .init(from: Self.invoiceDesktop, size: 2_400_000), .init(from: Self.invoice2, size: 2_400_000),
            .init(from: Self.boarding, size: 1_000_000), .init(from: Self.receipt, size: 1_100_000),
        ], left: [.init(path: Self.chatCopy, reason: .keptCopyDiffers)])
        state.noteChanged(by: dryRun)
        // While the sheet is open: the kept invoice gets a new title, and Boarding pass is opened. The run's own
        // checks see neither.
        state.noteIndexChange(updated(1, Self.invoice, title: "Acme invoice"))
        state.noteIndexChange(updated(10, Self.boarding, title: "Boarding pass") { $0.lastOpenedAt = Self.checkedAt })
        state.endTrashCheck()

        let run = try XCTUnwrap(state.startMoving(selection, confirmed: dryRun))
        XCTAssertEqual(run.selection.items.map(\.candidate.path), [Self.receipt])
        XCTAssertEqual(run.dryRun.moved.map(\.from), [Self.receipt])
        XCTAssertEqual(run.dryRun.left, [], "a locked file's dry-run reason goes with it")
        XCTAssertEqual(run.total, 1)
        XCTAssertEqual(state.trashProgress, TrashProgress(total: 1, done: 0))
    }

    func testNoRunStartsWhenEveryConfirmedRowLockedOrTheListIsBeingMadeAgain() {
        var state = listed()
        state.selectNone(.duplicates)
        state.toggleTick(Self.boarding)
        let selection = state.trashSelection
        let dryRun = TrashReport(dryRun: true, moved: [.init(from: Self.boarding, size: 1_000_000)])
        state.beginTrashCheck()
        state.noteIndexChange(updated(10, Self.boarding, title: "Boarding pass") { $0.title = "Gate change" })
        state.endTrashCheck()
        XCTAssertNil(state.startMoving(selection, confirmed: dryRun))
        XCTAssertFalse(state.isMoving)

        var checking = listed()
        checking.selectNone(.duplicates)
        checking.toggleTick(Self.boarding)
        checking.startCheck()  // Check Again while the sheet was open
        XCTAssertNil(checking.startMoving(selection, confirmed: dryRun))
        XCTAssertFalse(checking.isMoving)
    }

    /// Review of PR 64: while a run moves, events for its rows are held, not dropped. Once it ends, the moved files'
    /// events are its own; a file it left (a failed move) that was renamed or analyzed again meanwhile is locked.
    func testEventsForTheRunsRowsAreHeldAndJudgedWhenItEnds() throws {
        var state = listed()
        state.selectNone(.duplicates)
        state.toggleTick(Self.boarding)
        state.toggleTick(Self.receipt)
        state.toggleTick(Self.chatCopy)
        let selection = state.trashSelection
        let dryRun = TrashReport(dryRun: true, moved: [
            .init(from: Self.chatCopy, size: 1_000_000), .init(from: Self.boarding, size: 1_000_000),
            .init(from: Self.receipt, size: 1_100_000),
        ])
        state.beginTrashCheck()
        state.endTrashCheck()
        _ = try XCTUnwrap(state.startMoving(selection, confirmed: dryRun))
        // The run's own write for Boarding pass, and a new analysis of Corner shop receipt elsewhere.
        state.noteIndexChange(updated(10, Self.boarding, title: "Boarding pass") { $0.status = .trashed })
        state.noteIndexChange(updated(11, Self.receipt, title: "Receipt, corner shop") {
            $0.processedAt = Self.checkedAt.addingTimeInterval(60)
        })
        XCTAssertEqual(state.lockedCount, 0, "held while the run moves")

        state.finishMoving(TrashReport(dryRun: false, moved: [
            .init(from: Self.chatCopy, size: 1_000_000), .init(from: Self.boarding, size: 1_000_000),
        ], left: [.init(path: Self.receipt, reason: .permission)]))

        XCTAssertTrue(state.isLocked(Self.receipt), "renamed while the run tried it")
        XCTAssertEqual(neverOpened(state, Self.receipt)?.canTick, false)
        XCTAssertEqual(neverOpened(state, Self.receipt)?.note, .leftInPlace(.permission))
        XCTAssertEqual(state.toggleTick(Self.receipt), .changedSinceListed)
        XCTAssertEqual(state.lockedCount, 1, "the moved file's own write locks nothing")
    }

    // MARK: Check Again, keys and announcements

    func testCheckAgainClearsTheFlagsAndKeepsTicksAndKeepOnUnchangedFiles() {
        var state = listed()
        state.toggleTick(Self.invoiceDesktop)       // unticked by the user
        state.keep(Self.chatCopy)                   // Keep moved in g2: chat takes the tick
        state.toggleTick(Self.receipt)              // ticked, will stay unchanged
        state.toggleTick(Self.boarding)             // ticked, will change
        state.noteIndexChange(updated(3, Self.invoice2, title: "Renamed"))
        state.noteIndexChange(updated(10, Self.boarding, title: "Opened") { $0.lastOpenedAt = Self.checkedAt })
        state.noteOtherChange()
        XCTAssertEqual(state.lockedCount, 4)

        state.startCheck()
        state.finishCheck(Self.plan)

        XCTAssertNil(state.outOfDateBanner)
        XCTAssertEqual(state.lockedCount, 0)
        XCTAssertEqual(row(state, Self.invoiceDesktop)?.isTicked, false, "its tick from before the lock")
        XCTAssertEqual(row(state, Self.invoice2)?.isTicked, true, "changed: the new list's default")
        XCTAssertEqual(row(state, Self.chatCopy)?.isKeep, true)
        XCTAssertEqual(row(state, Self.chat)?.isTicked, true)
        XCTAssertEqual(neverOpened(state, Self.receipt)?.isTicked, true)
        XCTAssertEqual(neverOpened(state, Self.boarding)?.isTicked, false, "changed: nothing pre-ticked")
        XCTAssertEqual(state.groups.flatMap(\.copies).map(\.canTick).filter { $0 }.count, 3)
    }

    func testSpaceAndKeepOnALockedRowBeepAndSayWhy() {
        var state = listed()
        state.noteIndexChange(updated(1, Self.invoice, title: "Changed"))
        let outcome = state.toggleTick(Self.invoiceDesktop)
        XCTAssertEqual(outcome, .changedSinceListed)
        XCTAssertFalse(outcome.changed, "the app beeps")
        XCTAssertEqual(state.announcement(for: outcome),
                       "This screenshot changed since the list was made. Check again to tick it.")
        XCTAssertEqual(state.toggleTick(Self.invoice), .changedSinceListed, "the Keep row of a locked group too")
        let keep = state.keep(Self.invoice2)
        XCTAssertEqual(keep, .changedSinceListed)
        XCTAssertEqual(state.announcement(for: keep, kept: Self.invoice2), CleanUpText.spaceOnChanged)
        XCTAssertEqual(row(state, Self.invoice)?.isKeep, true)
    }

    func testEventsDuringTheCheckAreJudgedAgainstItsList() {
        var state = CleanUpReviewState(watchedName: "Desktop", organizedName: "Screenshots", format: Base.format)
        state.startCheck()
        // Read before the list: the same as listed, no change.
        state.noteIndexChange(updated(1, Self.invoice, title: "Invoice from Acme"))
        // After the list read the row: a change.
        state.noteIndexChange(updated(4, Self.chat, title: "Retitled"))
        XCTAssertNil(state.outOfDateBanner)
        state.finishCheck(Self.plan)
        XCTAssertFalse(state.isLocked(Self.invoice2))
        XCTAssertTrue(state.isLocked(Self.chatCopy))
        XCTAssertEqual(state.lockedCount, 2)

        // A new check forgets them.
        state.startCheck()
        state.noteOtherChange()
        state.finishCheck(Self.plan)
        XCTAssertEqual(state.lockedCount, 0)
        XCTAssertEqual(state.outOfDateBanner, CleanUpText.otherChangesBanner, "a change during the check")
    }

    func testNoBannerWithoutAList() {
        var state = CleanUpReviewState(watchedName: "Desktop", organizedName: "Screenshots", format: Base.format)
        state.startCheck()
        state.stopCheck()
        state.noteOtherChange()
        state.noteIndexChange(CleanUpRowChange(kind: .inserted, id: 1, path: "/a.png", row: nil))
        XCTAssertNil(state.outOfDateBanner)
    }

    // MARK: Seam 1: the feed publishes every listed-row change the window locks

    /// Each write the window treats as a change publishes an event for the listed row; with the row looked up after
    /// it, the state locks the row. Text and an open of a duplicate copy publish too, and lock nothing.
    func testTheFeedPublishesEveryListedRowChangeTheWindowCaresAbout() async throws {
        typealias Write = (ScreenshotIndex, Int64) throws -> Void
        let path = "/Users/ann/Screenshots/a.png"
        let changes: [(String, Bool, Write)] = [
            ("Edit name", true, { index, _ in
                _ = try index.recordRename(from: path, to: "/Users/ann/Screenshots/b.png", title: "b", source: .user,
                                           note: nil)
            }),
            ("moved by a sort", true, { index, _ in _ = try index.updatePath(from: path, to: "/Users/ann/S/a.png") }),
            ("binned elsewhere", true, { index, id in
                _ = try index.markTrashed(id: id, trashPath: "/Users/ann/.Trash/a.png")
            }),
            ("Use This Name", true, { index, _ in
                _ = try index.recordTitle(path: path, title: "Acme", source: .user, note: nil)
            }),
            ("analyzed again", true, { index, id in
                let read = try XCTUnwrap(index.lookup(id: id))
                var entry = read
                entry.processedAt = Self.checkedAt.addingTimeInterval(60)
                _ = try index.saveAnalyzedAgain(entry, ifUnchangedSince: read)
            }),
            ("restored with Undo", true, { index, _ in _ = try index.markRestoredByUndo(path: path) }),
            ("removed", true, { index, id in _ = try index.remove(id: id) }),
            ("text read", false, { index, id in
                _ = try index.setRecognizedText(.text("Total 12"), recognizedBy: "vision", id: id,
                                                ifContentHash: "h-\(path)", ifPath: path)
            }),
            ("opened", false, { index, id in _ = try index.recordOpened(id: id, at: Self.checkedAt) }),
        ]
        for (name, locks, write) in changes {
            var index: ScreenshotIndex! = try ScreenshotIndex.inMemory()
            let id = try index.save(.testRow(path) {
                $0.title = "Invoice"
                $0.processedAt = Self.analyzedAt
                $0.textStatus = .pending  // queued for the text runner
            })
            let listedRow = try XCTUnwrap(index.lookup(id: id))
            var copy = Base.copy(path, .indexed, title: "Invoice")
            copy.rowID = id
            copy.indexRow = CleanUpRowSnapshot(listedRow)
            let plan = CleanUpPlan(watched: .listed, organized: .listed, duplicateGroups: [
                CleanUpGroup(id: "g", copies: [Base.copy(Base.desktop + "/Screenshot.png"), copy],
                             keepReason: .inOrganizedFolder),
            ], knownScreenshots: 1, checkedAt: Self.checkedAt)
            var state = listed(plan)

            let feed = index.changes()
            try write(index, id)
            let after = try index.lookup(id: id)
            index = nil
            let events = await collectOrFail(feed, "the feed to finish") ?? []
            XCTAssertFalse(events.isEmpty, "\(name) publishes")
            for event in events { state.noteIndexChange(CleanUpRowChange(event, row: event.id == id ? after : nil)) }
            XCTAssertEqual(state.isLocked(path), locks, name)
        }
    }
}
