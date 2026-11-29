import XCTest
@testable import ShotkeeperCore

/// Seam 2 for Clean Up's Never opened section (wave 4 ticket 06): `CleanUpReviewState` with plans built by hand (the
/// duplicate groups from `CleanUpReviewStateTests`). Checks what the window would show: rows, ticks, Select All/None,
/// the age picker, the totals across both sections, the note and the empty states.
final class NeverOpenedReviewStateTests: XCTestCase {
    typealias Base = CleanUpReviewStateTests
    static let calendar = Base.format.calendar
    /// 2026-11-21 16:24 UTC.
    static let checkedAt = Base.checkedAt

    static let boarding = Base.organized + "/Travel/Boarding pass.png"
    static let receipt = Base.organized + "/Receipt.png"
    static let desktopShot = Base.desktop + "/Screenshot 2026-07-01 at 10.00.00.png"

    static func old(_ path: String, monthsAgo: Int, size: Int64 = 1_100_000, fingerprint: String = "fp",
                    title: String? = nil) -> CleanUpCandidate {
        var candidate = Base.copy(path, .indexed, size: size, fingerprint: fingerprint, title: title)
        candidate.capturedAt = calendar.date(byAdding: .month, value: -monthsAgo, to: checkedAt)!
            .addingTimeInterval(-60)
        return candidate
    }

    /// Oldest first, as the plan lists them: 14, 7 and 4 months old.
    static var pool: [CleanUpCandidate] {
        [
            old(boarding, monthsAgo: 14, title: "Boarding pass for flight to Lisbon"),
            old(desktopShot, monthsAgo: 7, size: 500_000),
            old(receipt, monthsAgo: 4, size: 2_000_000, title: "Corner shop receipt"),
        ]
    }

    static func plan(groups: [CleanUpGroup]? = nil, pool: [CleanUpCandidate] = pool, age: CleanUpAge = .threeMonths,
                     since: Date? = Date(timeIntervalSince1970: 1_795_000_000)) -> CleanUpPlan {
        let base = Base.plan(groups: groups)
        return CleanUpPlan(watched: base.watched, organized: base.organized, duplicateGroups: base.duplicateGroups,
                           filesChecked: base.filesChecked, knownScreenshots: base.knownScreenshots,
                           checkedAt: checkedAt, neverOpenedPool: pool, age: age, opensRecordedSince: since,
                           calendar: calendar)
    }

    func listed(_ plan: CleanUpPlan = plan(), age: CleanUpAge = .threeMonths) -> CleanUpReviewState {
        var state = CleanUpReviewState(watchedName: "Desktop", organizedName: "Screenshots", format: Base.format,
                                       age: age)
        state.startCheck()
        state.finishCheck(plan)
        return state
    }

    // MARK: Rows and ticks

    func testNothingIsPreTickedAndRowsShowTitleFolderDateAndSize() throws {
        let state = listed()

        XCTAssertEqual(state.neverOpenedRows.map(\.path), [Self.boarding, Self.desktopShot, Self.receipt])
        XCTAssertEqual(state.neverOpenedRows.map(\.isTicked), [false, false, false])
        let boarding = try XCTUnwrap(state.neverOpenedRows.first)
        XCTAssertEqual(boarding.title, "Boarding pass for flight to Lisbon")
        XCTAssertEqual(boarding.folder, "Screenshots › Travel")
        XCTAssertEqual(boarding.folderHelp, Base.organized + "/Travel")
        XCTAssertEqual(boarding.date, "Sep 21, 2025")
        XCTAssertEqual(boarding.size, "1.1 MB")
        XCTAssertEqual(boarding.accessibilityLabel,
                       "Boarding pass for flight to Lisbon, taken Sep 21, 2025, Screenshots, Travel, 1.1 MB, not ticked")
        XCTAssertEqual(state.neverOpenedRows[1].title, "Screenshot 2026-07-01 at 10.00.00", "no title: the file name")
        XCTAssertEqual(state.neverOpenedRows[1].folder, "Desktop")
        // Only the duplicate extras are ticked.
        XCTAssertEqual(state.tickedCount, 2)
        XCTAssertEqual(state.neverOpenedSummary, "ago and never opened. 3 screenshots, 3.6 MB.")
        XCTAssertEqual(state.checkFinishedAnnouncement, "Found 3 duplicate copies and 3 screenshots never opened.")
        XCTAssertNil(state.neverOpenedEmptyText)
        XCTAssertTrue(state.showsNeverOpenedSelectButtons)
    }

    func testSpaceTicksANeverOpenedRowAndTheTotalsIncludeBothSections() {
        var state = listed()

        XCTAssertEqual(state.toggleTick(Self.receipt), .ticked)
        XCTAssertEqual(state.announcement(for: .ticked), "Ticked. 3 ticked, 6.8 MB.")
        XCTAssertEqual(state.footerText, "3 ticked, 6.8 MB")
        XCTAssertEqual(state.neverOpenedRows.last?.isTicked, true)
        XCTAssertEqual(state.stackPaths.last, Self.receipt)
        XCTAssertEqual(state.candidate(Self.receipt)?.size, 2_000_000)
        XCTAssertEqual(state.section(Self.receipt), .neverOpened)
        XCTAssertEqual(state.toggleTick(Self.receipt), .unticked)
        XCTAssertEqual(state.footerText, "2 ticked, 4.8 MB")
    }

    func testSelectAllAndNoneForThisSectionLeaveDuplicatesAlone() {
        var state = listed()
        XCTAssertTrue(state.canSelectAll(.neverOpened))
        XCTAssertFalse(state.canSelectNone(.neverOpened))

        state.selectAll(.neverOpened)
        XCTAssertEqual(state.neverOpenedRows.map(\.isTicked), [true, true, true])
        XCTAssertEqual(state.tickedCount, 5)
        XCTAssertFalse(state.canSelectAll(.neverOpened))

        state.selectNone(.duplicates)
        XCTAssertEqual(state.tickedCount, 3, "Duplicates' Select None leaves Never opened ticked")
        state.selectNone(.neverOpened)
        XCTAssertEqual(state.tickedCount, 0)
        state.selectAll(.duplicates)
        XCTAssertEqual(state.neverOpenedRows.filter(\.isTicked), [], "Duplicates' Select All leaves Never opened")
    }

    func testArrowsWalkFromDuplicatesIntoNeverOpenedAndCommandASelectsItsSection() {
        var state = listed()
        state.select(Base.chatPending)  // the last duplicate row
        state.moveSelection(by: 1)
        XCTAssertEqual(state.selection, Self.boarding)
        XCTAssertEqual(state.selectedSection, .neverOpened)
        XCTAssertEqual(state.neverOpenedRows.first?.isSelected, true)
        state.moveSelection(by: 10)
        XCTAssertEqual(state.selection, Self.receipt)
    }

    // MARK: The age

    func testChangingTheAgeRelistsThisSectionOnlyAndKeepsTicksOnFilesStillListed() {
        var state = listed()
        state.toggleTick(Self.boarding)
        state.toggleTick(Self.receipt)
        state.select(Self.receipt)
        let duplicateRows = state.groups

        state.setAge(.sixMonths)

        XCTAssertEqual(state.age, .sixMonths)
        XCTAssertEqual(state.plan?.age, .sixMonths)
        XCTAssertEqual(state.neverOpenedRows.map(\.path), [Self.boarding, Self.desktopShot])
        XCTAssertEqual(state.neverOpenedRows.map(\.isTicked), [true, false], "the 14-month-old tick stays")
        XCTAssertFalse(state.isTicked(Self.receipt), "a file no longer listed is not ticked")
        XCTAssertNil(state.selection, "the selected row left the list")
        XCTAssertEqual(state.groups.map(\.copies), duplicateRows.map(\.copies), "Duplicates untouched")
        XCTAssertEqual(state.tickedCount, 3)

        state.setAge(.oneMonth)
        XCTAssertEqual(state.neverOpenedRows.count, 3)
        XCTAssertFalse(state.isTicked(Self.receipt), "back in the list, unticked")
        XCTAssertEqual(state.neverOpenedRows.first?.isTicked, true)

        state.setAge(.oneYear)
        XCTAssertEqual(state.neverOpenedRows.map(\.path), [Self.boarding])
    }

    func testTheAgeChosenBeforeTheListIsTheOneListed() {
        // The plan was cut at 3 months; the window's age is 1 year.
        let state = listed(Self.plan(age: .threeMonths), age: .oneYear)
        XCTAssertEqual(state.neverOpenedRows.map(\.path), [Self.boarding])
        XCTAssertEqual(state.plan?.age, .oneYear)

        var checking = CleanUpReviewState(watchedName: "Desktop", organizedName: nil, format: Base.format)
        checking.setAge(.sixMonths)
        XCTAssertEqual(checking.age, .sixMonths)
        checking.startCheck()
        checking.finishCheck(Self.plan())
        XCTAssertEqual(checking.neverOpenedRows.count, 2)
    }

    func testCheckAgainKeepsNeverOpenedTicksOnUnchangedFiles() {
        var state = listed()
        state.toggleTick(Self.boarding)
        state.toggleTick(Self.receipt)

        state.startCheck()
        var pool = Self.pool
        pool[2].fingerprint = "changed"  // the receipt changed: its tick is not carried over
        state.finishCheck(Self.plan(pool: pool))

        XCTAssertEqual(state.neverOpenedRows.map(\.isTicked), [true, false, false])
    }

    // MARK: Note, empty states, Show Only Ticked

    func testTheNoteSaysSinceWhenShotkeeperCountsOpens() {
        XCTAssertEqual(listed().neverOpenedNote,
                       "Shotkeeper has counted opens since Nov 18, 2026. Before that, it relies on macOS, which "
                       + "records opens from Finder but not from every app.")
        XCTAssertEqual(listed(Self.plan(since: Self.checkedAt.addingTimeInterval(-3_600))).neverOpenedNote,
                       "Shotkeeper started counting opens today. Before that, it relies on macOS, which records "
                       + "opens from Finder but not from every app.")
        XCTAssertEqual(listed(Self.plan(since: nil)).neverOpenedNote,
                       "Shotkeeper relies on macOS, which records opens from Finder but not from every app.")
    }

    func testEmptyStatesForThisSectionAndForBoth() {
        let none = listed(Self.plan(pool: []))
        XCTAssertEqual(none.neverOpenedRows, [])
        XCTAssertEqual(none.neverOpenedEmptyText,
                       "Every screenshot taken more than 3 months ago has been opened at least once.")
        XCTAssertEqual(none.neverOpenedSummary, "ago and never opened.")
        XCTAssertFalse(none.showsNeverOpenedSelectButtons)
        XCTAssertEqual(none.body, .list, "the age picker stays in reach")

        let both = listed(Self.plan(groups: [], pool: []), age: .oneYear)
        XCTAssertEqual(both.body, .list)
        XCTAssertEqual(both.groups, [])
        XCTAssertNil(both.duplicatesSummary)
        XCTAssertEqual(both.neverOpenedEmptyText,
                       "Every screenshot taken more than 1 year ago has been opened at least once.")
        XCTAssertEqual(both.checkFinishedAnnouncement, "Nothing to clean up.")
        XCTAssertEqual(both.footerText, "Nothing ticked")

        let onlyNeverOpened = listed(Self.plan(groups: []))
        XCTAssertEqual(onlyNeverOpened.checkFinishedAnnouncement, "Found 3 screenshots never opened.")
    }

    func testShowOnlyTickedShowsTickedNeverOpenedRowsAndLetsAnUntickedOneLinger() {
        var state = listed()
        state.toggleTick(Self.desktopShot)
        state.toggleShowOnlyTicked()

        XCTAssertEqual(state.neverOpenedRows.map(\.path), [Self.desktopShot])
        XCTAssertEqual(state.showingTickedLine, "Showing the 3 ticked screenshots.")
        state.toggleTick(Self.desktopShot)
        XCTAssertEqual(state.neverOpenedRows.map(\.path), [Self.desktopShot], "lingers")
        state.dropLingering()
        XCTAssertEqual(state.neverOpenedRows, [])
        XCTAssertEqual(state.neverOpenedEmptyText, "No ticked screenshots.")
    }
}
