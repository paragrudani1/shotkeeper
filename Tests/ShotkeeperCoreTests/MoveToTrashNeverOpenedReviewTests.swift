import XCTest
@testable import ShotkeeperCore

/// Seam 2 for tickets 06 and 07 together: ticked Never opened rows in a Move to Trash run. `CleanUpReviewState` with
/// the plans of `NeverOpenedReviewStateTests` (two duplicate groups; never-opened files 14, 7 and 4 months old).
final class MoveToTrashNeverOpenedReviewTests: XCTestCase {
    typealias Base = CleanUpReviewStateTests
    typealias Never = NeverOpenedReviewStateTests

    func listed(age: CleanUpAge = .threeMonths) -> CleanUpReviewState {
        var state = CleanUpReviewState(watchedName: "Desktop", organizedName: "Screenshots", format: Base.format,
                                       age: age)
        state.startCheck()
        state.finishCheck(Never.plan(age: age))
        return state
    }

    func moved(_ path: String, size: Int64 = 1_100_000, title: String? = nil, dry: Bool = false) -> TrashReport.Moved {
        .init(from: path, trashPath: dry ? nil : "/Users/ann/.Trash/" + URL(fileURLWithPath: path).lastPathComponent,
              size: size, title: title, undoRecordID: dry ? nil : UUID())
    }

    func testTheSelectionTakesTickedNeverOpenedRowsWithNoKeptCopy() {
        var state = listed()
        state.toggleTick(Never.receipt)
        state.toggleTick(Never.boarding)

        let selection = state.trashSelection

        XCTAssertEqual(selection.items.map(\.candidate.path),
                       [Base.invoiceDesktop, Base.invoice2, Never.boarding, Never.receipt], "list order, not tick order")
        XCTAssertEqual(selection.items.suffix(2).map(\.reason), [.neverOpened, .neverOpened])
        XCTAssertEqual(selection.items.suffix(2).map(\.candidate.capturedAt),
                       [Never.pool[0].capturedAt, Never.pool[2].capturedAt])

        state.selectNone(.duplicates)
        XCTAssertEqual(state.trashSelection.items.map(\.candidate.path), [Never.boarding, Never.receipt])
        state.selectNone(.neverOpened)
        XCTAssertTrue(state.trashSelection.isEmpty)
        XCTAssertFalse(state.canMoveToTrash)
    }

    func testTheConfirmationNamesNeverOpenedFilesWithoutAKeptCopy() throws {
        var state = listed()
        state.selectNone(.duplicates)
        state.toggleTick(Never.boarding)
        state.beginTrashCheck()
        XCTAssertEqual(state.trashRun, .checking(count: 1))

        let one = try XCTUnwrap(state.confirmation(for: TrashReport(dryRun: true, moved: [
            moved(Never.boarding, title: "Boarding pass for flight to Lisbon", dry: true)])))
        XCTAssertEqual(one.title, "Move “Boarding pass for flight to Lisbon” to the Trash?")
        XCTAssertEqual(one.what, "1.1 MB.", "no kept copy to name")

        let both = try XCTUnwrap(state.confirmation(for: TrashReport(dryRun: true, moved: [
            moved(Base.invoiceDesktop, size: 2_400_000, dry: true), moved(Never.boarding, dry: true),
            moved(Never.receipt, size: 2_000_000, dry: true)])))
        XCTAssertEqual(both.title, "Move 3 screenshots to the Trash?")
        XCTAssertEqual(both.what, "1 extra copy and 2 screenshots you never opened, 5.5 MB.")

        let nothing = state.nothingToMove(for: TrashReport(dryRun: true, left: [
            .init(path: Never.boarding, reason: .changedSinceListed)]))
        XCTAssertEqual(nothing.message, "The ticked screenshot changed since the list was made.")
    }

    func testAFinishedRunTakesMovedNeverOpenedFilesOutAndNotesTheOnesLeft() throws {
        var state = listed()
        state.toggleTick(Never.boarding)
        state.toggleTick(Never.receipt)
        state.toggleTick(Never.desktopShot)
        state.select(Never.boarding)
        state.startMoving(total: 5)

        state.finishMoving(TrashReport(dryRun: false, moved: [moved(Base.invoiceDesktop), moved(Never.boarding)],
                                       left: [.init(path: Never.receipt, reason: .changedSinceListed),
                                              .init(path: Never.desktopShot, reason: .undoNotRecordedStillInTrash)],
                                       notTried: [Base.invoice2], batch: UUID()))

        XCTAssertEqual(state.neverOpenedRows.map(\.path), [Never.receipt],
                       "moved, and in the Trash without a record, both leave")
        for gone in [Never.boarding, Never.desktopShot] {
            XCTAssertNil(state.candidate(gone))
            XCTAssertNil(state.section(gone))
            XCTAssertFalse(state.isTicked(gone))
            XCTAssertEqual(state.toggleTick(gone), .notListed)
        }
        XCTAssertNil(state.selection, "the selected row left")
        XCTAssertFalse(state.plan?.neverOpenedPool.contains { $0.path == Never.boarding } ?? true)

        let left = try XCTUnwrap(state.neverOpenedRows.first)
        XCTAssertEqual(left.note, .leftInPlace(.changedSinceListed))
        XCTAssertEqual(left.note?.text, "Left in place: changed since the list was made")
        XCTAssertFalse(left.isTicked)
        XCTAssertTrue(left.accessibilityLabel.hasSuffix("not ticked, left in place: changed since the list was made"))
        XCTAssertEqual(state.candidate(Never.receipt)?.path, Never.receipt, "still listed")
        XCTAssertEqual(state.tickedCount, 1, "only the duplicate copy Stop didn't reach")
        XCTAssertEqual(state.neverOpenedSummary, "ago and never opened. 1 screenshot, 2.0 MB.")

        state.startCheck()
        state.finishCheck(Never.plan(pool: [Never.pool[2]]))
        XCTAssertNil(state.neverOpenedRows.first?.note, "the next check clears the note")
    }

    /// The pool is what another age is cut from: a run must take moved files out of it too.
    func testChangingTheAgeAfterARunDoesNotListTrashedFilesAgain() {
        var state = listed(age: .sixMonths)
        XCTAssertEqual(state.neverOpenedRows.map(\.path), [Never.boarding, Never.desktopShot])
        state.toggleTick(Never.boarding)
        state.startMoving(total: 3)
        state.finishMoving(TrashReport(dryRun: false, moved: [moved(Base.invoiceDesktop), moved(Base.invoice2),
                                                              moved(Never.boarding)], batch: UUID()))
        XCTAssertEqual(state.neverOpenedRows.map(\.path), [Never.desktopShot])

        state.setAge(.oneMonth)
        XCTAssertEqual(state.neverOpenedRows.map(\.path), [Never.desktopShot, Never.receipt])
        state.setAge(.oneYear)
        XCTAssertEqual(state.neverOpenedRows.map(\.path), [], "the 14-month-old file is in the Trash")
        XCTAssertEqual(state.neverOpenedEmptyText,
                       "Every screenshot taken more than 1 year ago has been opened at least once.")
        XCTAssertNil(state.candidate(Never.boarding))
    }

    func testRemoveNeverOpenedTakesPathsOutOfThePoolAndTheList() {
        var plan = Never.plan(age: .oneYear)
        XCTAssertEqual(plan.neverOpened.map(\.path), [Never.boarding])

        plan.removeNeverOpened(paths: [Never.boarding, Never.receipt, "/not/listed.png"])

        XCTAssertEqual(plan.neverOpened, [])
        XCTAssertEqual(plan.neverOpenedPool.map(\.path), [Never.desktopShot])
        plan.setAge(.oneMonth, calendar: Never.calendar)
        XCTAssertEqual(plan.neverOpened.map(\.path), [Never.desktopShot])
    }
}
