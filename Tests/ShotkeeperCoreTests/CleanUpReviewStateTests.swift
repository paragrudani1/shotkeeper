import XCTest
@testable import ShotkeeperCore

/// Seam 2 for Clean Up (wave 4 ticket 05): `CleanUpReviewState`, the window's state, with plans built by hand. Checks
/// what the window would show: ticks, the Keep copy, notes, totals, sections and the window's states.
final class CleanUpReviewStateTests: XCTestCase {
    static let format: CleanUpFormat = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return CleanUpFormat(calendar: calendar, locale: Locale(identifier: "en_US"))
    }()
    static let desktop = "/Users/ann/Desktop"
    static let organized = "/Users/ann/Screenshots"
    static let checkedAt = Date(timeIntervalSince1970: 1_795_278_240)  // 2026-11-21 16:24 UTC

    static func copy(_ path: String, _ state: CleanUpCandidate.RowState = .rowless, size: Int64 = 2_400_000,
                     fingerprint: String = "fp", title: String? = nil, day: Int = 0) -> CleanUpCandidate {
        let location: CleanUpScope.Location
        if path.hasPrefix(organized + "/") {
            let below = path.dropFirst(organized.count + 1).split(separator: "/").map(String.init)
            location = .organized(subfolder: Array(below.dropLast()))
        } else {
            location = .watched
        }
        return CleanUpCandidate(url: URL(fileURLWithPath: path), rowID: state == .rowless ? nil : 1, size: size,
                                capturedAt: Date(timeIntervalSince1970: 1_795_000_000 + Double(day) * 86_400),
                                fingerprint: fingerprint, location: location, rowState: state, title: title)
    }

    static let invoice = organized + "/Receipts/Invoice from Acme.png"
    static let invoiceDesktop = desktop + "/Screenshot 2026-11-21 at 15.10.02.png"
    static let invoice2 = organized + "/Receipts/Invoice from Acme 2.png"
    static let chat = organized + "/Chat.png"
    static let chatPending = desktop + "/Screenshot 2026-11-22 at 09.00.00.png"

    static func plan(groups: [CleanUpGroup]? = nil, watched: CleanUpPlan.FolderState = .listed,
                     organized: CleanUpPlan.FolderState = .listed, files: Int = 40, known: Int = 12,
                     skipped: CleanUpPlan.Skipped = .init()) -> CleanUpPlan {
        CleanUpPlan(watched: watched, organized: organized, duplicateGroups: groups ?? [
            CleanUpGroup(id: "g1", copies: [copy(invoice, .indexed, title: "Invoice from Acme"), copy(invoiceDesktop),
                                            copy(invoice2)], keepReason: .hasSearchEntry),
            CleanUpGroup(id: "g2", copies: [copy(chat, .indexed, size: 1_000_000, title: "Chat with Ann"),
                                            copy(chatPending, .stillBeingNamed, size: 1_000_000)],
                         keepReason: .hasSearchEntry),
        ], skipped: skipped, filesChecked: files, knownScreenshots: known, checkedAt: checkedAt)
    }

    func listed(_ plan: CleanUpPlan = plan()) -> CleanUpReviewState {
        var state = CleanUpReviewState(watchedName: "Desktop", organizedName: "Screenshots", format: Self.format)
        state.startCheck()
        state.finishCheck(plan)
        return state
    }

    func row(_ state: CleanUpReviewState, _ path: String) -> CleanUpReviewState.CopyRow? {
        state.groups.flatMap(\.copies).first { $0.path == path }
    }

    // MARK: Ticks and Keep

    func testDuplicateExtrasArePreTickedAndTheKeepCopyIsNot() throws {
        let state = listed()

        XCTAssertEqual(state.groups.map(\.id), ["g1", "g2"])
        let invoice = try XCTUnwrap(state.groups.first)
        XCTAssertEqual(invoice.title, "Invoice from Acme")
        XCTAssertEqual(invoice.copiesText, "3 copies, 2.4 MB each")
        XCTAssertEqual(invoice.thumbnailPath, Self.invoice)
        XCTAssertEqual(invoice.copies.map(\.isKeep), [true, false, false])
        XCTAssertEqual(invoice.copies.map(\.isTicked), [false, true, true])
        XCTAssertEqual(invoice.copies.map(\.canTick), [false, true, true])
        XCTAssertEqual(invoice.copies[0].keepHelp, "Kept: Shotkeeper named this copy and search shows it")
        XCTAssertEqual(invoice.copies[0].folder, "Screenshots › Receipts")
        XCTAssertEqual(invoice.copies[0].folderHelp, Self.organized + "/Receipts")
        XCTAssertEqual(invoice.copies[1].folder, "Desktop")
        XCTAssertEqual(invoice.copies[1].note, .notInSearch)
        XCTAssertEqual(invoice.copies[1].date, "Nov 18, 2026")
        // A still-being-named copy is shown but never ticked.
        XCTAssertEqual(row(state, Self.chatPending)?.isTicked, false)
        XCTAssertEqual(row(state, Self.chatPending)?.canTick, false)
        XCTAssertEqual(row(state, Self.chatPending)?.note, .stillBeingNamed)
        XCTAssertEqual(state.tickedCount, 2)
        XCTAssertEqual(state.footerText, "2 ticked, 4.8 MB")
        XCTAssertEqual(state.duplicatesSummary,
                       "3 extra copies in 2 groups, 5.8 MB. One copy in each group is kept.")
        XCTAssertEqual(state.checkFinishedAnnouncement, "Found 3 duplicate copies.")
    }

    func testSpaceTicksAndUnticksButNotTheKeepOrALockedCopy() {
        var state = listed()

        XCTAssertEqual(state.toggleTick(Self.invoice2), .unticked)
        XCTAssertEqual(state.announcement(for: .unticked), "Unticked. 1 ticked, 2.4 MB.")
        XCTAssertEqual(state.toggleTick(Self.invoice2), .ticked)
        XCTAssertEqual(state.announcement(for: .ticked), "Ticked. 2 ticked, 4.8 MB.")
        XCTAssertEqual(state.toggleTick(Self.invoice), .isKeep)
        XCTAssertEqual(state.announcement(for: .isKeep), "This copy is kept. Keep another copy to tick this one.")
        XCTAssertEqual(state.toggleTick(Self.chatPending), .stillBeingNamed)
        XCTAssertEqual(state.toggleTick("/nowhere.png"), .notListed)
        XCTAssertEqual(state.tickedCount, 2)
    }

    func testKeepingAnotherCopySwapsTheTwoStates() {
        var state = listed()

        // The new Keep was ticked: it loses the tick and the old Keep takes it.
        let outcome = state.keep(Self.invoiceDesktop)
        XCTAssertEqual(outcome, .kept(previous: Self.invoice, previousTicked: true))
        XCTAssertEqual(state.announcement(for: outcome, kept: Self.invoiceDesktop),
                       "Keeping the copy in Desktop. The copy in Screenshots, Receipts is ticked.")
        XCTAssertEqual(state.groups[0].copies.map(\.path), [Self.invoiceDesktop, Self.invoice, Self.invoice2])
        XCTAssertEqual(state.groups[0].copies.map(\.isTicked), [false, true, true])
        XCTAssertEqual(state.groups[0].copies.map(\.isKeep), [true, false, false])
        XCTAssertEqual(state.groups[0].copies[0].keepHelp, "Kept: you chose this copy")
        XCTAssertEqual(state.groups[0].thumbnailPath, Self.invoiceDesktop)
        // Keeping a rowless copy while the indexed one is ticked: search follows the kept copy.
        XCTAssertEqual(state.groups[0].copies[0].note, .searchWillShow)
        XCTAssertEqual(state.tickedCount, 2)

        // The indexed copy unticked again: the note goes back.
        state.toggleTick(Self.invoice)
        XCTAssertEqual(state.groups[0].copies[0].note, .notInSearch)

        // The new Keep was not ticked: the old Keep ends unticked.
        state.toggleTick(Self.invoice2)
        XCTAssertEqual(state.keep(Self.invoice2), .kept(previous: Self.invoiceDesktop, previousTicked: false))
        XCTAssertEqual(state.keep(Self.invoice2), .alreadyKept)
        XCTAssertEqual(state.keep("/nowhere.png"), .notListed)
        XCTAssertEqual(state.groups[0].copies.filter(\.isKeep).map(\.path), [Self.invoice2])
    }

    func testALockedCopyCanBeKeptButNeverTicked() {
        var state = listed()

        XCTAssertEqual(state.keep(Self.chatPending), .kept(previous: Self.chat, previousTicked: false))
        XCTAssertEqual(state.groups[1].copies.map(\.isKeep), [true, false])
        XCTAssertEqual(state.groups[1].copies.map(\.isTicked), [false, false])
        XCTAssertEqual(state.toggleTick(Self.chat), .ticked)
        // Back to the indexed copy: the still-being-named copy can't take the tick.
        XCTAssertEqual(state.keep(Self.chat), .kept(previous: Self.chatPending, previousTicked: false))
        XCTAssertFalse(state.isTicked(Self.chatPending))
    }

    func testEachGroupAlwaysHasExactlyOneKeep() {
        var state = listed()
        for path in [Self.invoice2, Self.chatPending, Self.invoiceDesktop, Self.invoice, Self.chat, Self.invoice2] {
            state.keep(path)
            state.toggleTick(path)
            for group in state.groups { XCTAssertEqual(group.copies.filter(\.isKeep).count, 1, group.id) }
        }
    }

    func testARestoredCopyIsNeverTicked() {
        let restored = Self.desktop + "/Restored.png"
        let plan = Self.plan(groups: [CleanUpGroup(id: "g", copies: [
            Self.copy(restored, .restoredByUndo), Self.copy(Self.invoice, .indexed), Self.copy(Self.invoice2, .indexed),
        ], keepReason: .restoredByUndo)])
        var state = listed(plan)

        XCTAssertEqual(state.groups[0].copies[0].keepHelp, "Kept: you restored this copy with Undo")
        state.keep(Self.invoice)
        XCTAssertEqual(state.toggleTick(restored), .restoredByUndo)
        XCTAssertEqual(row(state, restored)?.note, .restoredWithUndo)
        XCTAssertEqual(row(state, restored)?.canTick, false)
    }

    // MARK: Select All / None, totals, Show Only Ticked

    func testSelectAllAndNoneTouchOnlyCopiesThatMayBeTicked() {
        var state = listed()
        XCTAssertFalse(state.canSelectAll(.duplicates))
        XCTAssertTrue(state.canSelectNone(.duplicates))

        state.selectNone(.duplicates)
        XCTAssertEqual(state.tickedCount, 0)
        XCTAssertEqual(state.footerText, "Nothing ticked")
        XCTAssertFalse(state.canSelectNone(.duplicates))
        XCTAssertFalse(state.showsTickedToggle)

        state.selectAll(.duplicates)
        XCTAssertEqual(Set(state.groups.flatMap(\.copies).filter(\.isTicked).map(\.path)),
                       [Self.invoiceDesktop, Self.invoice2])
        XCTAssertEqual(state.groups.flatMap(\.copies).filter(\.isKeep).count, 2)
        XCTAssertTrue(state.canMoveToTrash)
        state.selectNone(.duplicates)
        XCTAssertFalse(state.canMoveToTrash, "disabled at 0 ticked")
    }

    func testTheFooterStackShowsTheLastThreeTicked() {
        let a = Self.desktop + "/a.png", b = Self.desktop + "/b.png", c = Self.desktop + "/c.png"
        var state = listed(Self.plan(groups: [CleanUpGroup(id: "g", copies: [
            Self.copy(Self.invoice, .indexed, size: 10), Self.copy(a, size: 10), Self.copy(b, size: 10),
            Self.copy(c, size: 10),
        ], keepReason: .hasSearchEntry)]))
        XCTAssertEqual(state.stackPaths, [a, b, c])
        XCTAssertEqual(state.footerText, "3 ticked, 30 bytes")

        state.toggleTick(a)
        state.toggleTick(a)
        XCTAssertEqual(state.stackPaths, [b, c, a])
        state.toggleTick(b)
        XCTAssertEqual(state.stackPaths, [c, a])
    }

    func testShowOnlyTickedKeepsTitlesAndKeepRowsAndLetsAnUntickedRowLinger() {
        var state = listed()
        state.toggleTick(Self.invoice2)
        state.toggleShowOnlyTicked()

        XCTAssertEqual(state.showingTickedLine, "Showing the 1 ticked screenshot.")
        XCTAssertEqual(state.groups.map(\.id), ["g1"])  // the chat group has nothing ticked
        XCTAssertEqual(state.groups[0].copies.map(\.path), [Self.invoice, Self.invoiceDesktop])
        XCTAssertTrue(state.showsTickedToggle)

        state.toggleTick(Self.invoiceDesktop)
        XCTAssertEqual(state.groups[0].copies.map(\.path), [Self.invoice, Self.invoiceDesktop])  // lingers
        XCTAssertEqual(state.showingTickedLine, "Showing the 0 ticked screenshots.")
        state.dropLingering()
        XCTAssertEqual(state.groups, [])
        XCTAssertTrue(state.showsTickedToggle)  // "Show All" stays reachable

        state.toggleShowOnlyTicked()
        XCTAssertNil(state.showingTickedLine)
        XCTAssertEqual(state.groups.count, 2)
    }

    func testArrowsMoveThroughVisibleFileRows() {
        var state = listed()
        state.moveSelection(by: 1)
        XCTAssertEqual(state.selection, Self.invoice)
        state.moveSelection(by: 1)
        state.moveSelection(by: 1)
        state.moveSelection(by: 1)
        XCTAssertEqual(state.selection, Self.chat)  // across the group title
        XCTAssertEqual(state.selectedSection, .duplicates)
        state.moveSelection(by: 5)
        XCTAssertEqual(state.selection, Self.chatPending)
        XCTAssertEqual(row(state, Self.chatPending)?.isSelected, true)
        state.select(nil)
        state.moveSelection(by: -1)
        XCTAssertEqual(state.selection, Self.chatPending)
        state.select("/nowhere.png")
        XCTAssertNil(state.selection)
        XCTAssertNil(state.selectedSection)
    }

    // MARK: Check Again

    func testCheckAgainKeepsTicksAndKeepChoicesOnUnchangedFiles() {
        var state = listed()
        state.keep(Self.invoice2)              // invoice takes invoice2's tick
        state.toggleTick(Self.invoiceDesktop)  // unticked by the user
        state.select(Self.invoiceDesktop)

        state.startCheck()
        XCTAssertEqual(state.body, .checking(nil))
        state.report(.listing(files: 12))
        XCTAssertEqual(state.body, .checking(.listing(files: 12)))
        state.finishCheck(Self.plan())

        XCTAssertEqual(state.groups[0].copies.map(\.path), [Self.invoice2, Self.invoice, Self.invoiceDesktop])
        XCTAssertEqual(state.groups[0].copies.map(\.isTicked), [false, true, false])
        XCTAssertEqual(state.selection, Self.invoiceDesktop)

        // A changed file (new fingerprint) starts again from the default.
        state.startCheck()
        state.finishCheck(Self.plan(groups: [CleanUpGroup(id: "g1", copies: [
            Self.copy(Self.invoice, .indexed), Self.copy(Self.invoiceDesktop, fingerprint: "changed"),
            Self.copy(Self.invoice2, fingerprint: "changed"),
        ], keepReason: .hasSearchEntry)]))
        XCTAssertEqual(state.groups[0].copies.map(\.isKeep), [true, false, false])
        XCTAssertEqual(state.groups[0].copies.map(\.isTicked), [false, true, true])
        XCTAssertEqual(state.groups[0].copies[0].keepHelp, "Kept: Shotkeeper named this copy and search shows it")
    }

    func testStoppingTheCheckListsNothing() {
        var state = listed()
        state.startCheck()
        state.stopCheck()
        XCTAssertEqual(state.body, .checkStopped)
        XCTAssertEqual(state.groups, [])
        XCTAssertEqual(state.tickedCount, 0)
        XCTAssertFalse(state.isChecking)
        state.report(.listing(files: 3))  // a late report after Stop changes nothing
        XCTAssertEqual(state.body, .checkStopped)
    }

    // MARK: Window states and words

    func testTheWindowStates() {
        var state = CleanUpReviewState(watchedName: "Desktop", organizedName: "Screenshots", format: Self.format)
        XCTAssertEqual(state.body, .checking(nil))
        XCTAssertEqual(state.checkingTitle, "Looking through Desktop and Screenshots…")
        state.failCheck()
        XCTAssertEqual(state.body, .indexError)

        XCTAssertEqual(listed(Self.plan(watched: .notSet, organized: .notSet)).body, .noFolders)
        XCTAssertEqual(listed(Self.plan(watched: .missing, organized: .missing)).body,
                       .foldersUnavailable(title: "Can't find your folders",
                                           message: "Desktop and Screenshots are missing. Choose them again in Settings."))
        XCTAssertEqual(listed(Self.plan(watched: .unreadable, organized: .notSet)).body,
                       .foldersUnavailable(title: "Can't open your folders",
                                           message: "Shotkeeper can't open Desktop. Choose them again in Settings."))
        XCTAssertEqual(listed(Self.plan(groups: [], known: 0)).body, .indexEmpty)
        let empty = listed(Self.plan(groups: []))
        XCTAssertEqual(empty.body, .list)
        XCTAssertNil(empty.duplicatesSummary)
        XCTAssertEqual(empty.checkFinishedAnnouncement, "Nothing to clean up.")

        let missing = listed(Self.plan(organized: .missing))
        XCTAssertEqual(missing.body, .list)
        XCTAssertEqual(missing.banners,
                       ["Can't find “Screenshots”, so its screenshots aren't listed. Choose it again in Settings."])
        let unreadable = listed(Self.plan(watched: .unreadable))
        XCTAssertEqual(unreadable.banners, ["Shotkeeper can't open “Desktop”, so its screenshots aren't listed. "
            + "Allow access in Finder (Get Info › Sharing & Permissions), or choose another folder."])
        XCTAssertEqual(listed().banners, [])
    }

    func testTheHeaderLines() {
        XCTAssertEqual(listed().headerLine, "Looks in Desktop and in Screenshots, with its subfolders.")
        XCTAssertEqual(listed().headerDetail, "Nothing moves until you confirm.")
        XCTAssertEqual(CleanUpReviewState(watchedName: "Desktop", organizedName: "Desktop", sameFolder: true).headerLine,
                       "Looks in Desktop, with its subfolders.")
        XCTAssertEqual(CleanUpReviewState(watchedName: "Desktop", organizedName: nil).headerLine,
                       "Looks in Desktop. No organized folder is set.")
        XCTAssertEqual(CleanUpReviewState(watchedName: nil, organizedName: "Screenshots").headerLine,
                       "Looks in Screenshots, with its subfolders. No watched folder is set.")

        let many = listed(Self.plan(files: 3_512, skipped: .init(unreadable: 14, outsideScope: 3, stillProcessing: 6)))
        XCTAssertEqual(many.headerDetail.replacingOccurrences(of: "\u{202F}", with: " "), "Nothing moves until you confirm. 3,512 files checked at 4:24 PM. "
            + "14 files couldn't be read and aren't listed. 6 are still being named and aren't listed.")
        let one = listed(Self.plan(skipped: .init(unreadable: 1, stillProcessing: 1)))
        XCTAssertEqual(one.headerDetail, "Nothing moves until you confirm. 1 file couldn't be read and isn't listed. "
            + "1 is still being named and isn't listed.")
    }

    func testRowAndGroupAccessibilityLabels() {
        let state = listed()
        XCTAssertEqual(state.groups[0].accessibilityLabel,
                       "Duplicate group, Invoice from Acme, 3 identical copies, 2.4 MB each")
        XCTAssertEqual(row(state, Self.invoice)?.accessibilityLabel,
                       "Invoice from Acme.png, in Screenshots, Receipts, Nov 18, 2026, kept")
        XCTAssertEqual(row(state, Self.invoiceDesktop)?.accessibilityLabel,
                       "Screenshot 2026-11-21 at 15.10.02.png, in Desktop, Nov 18, 2026, ticked, not in search")
    }

    func testAGroupWithoutATitleUsesTheFileName() {
        let state = listed(Self.plan(groups: [CleanUpGroup(id: "g", copies: [
            Self.copy(Self.invoice, .indexed), Self.copy(Self.invoice2),
        ], keepReason: .hasSearchEntry)]))
        XCTAssertEqual(state.groups[0].title, "Invoice from Acme")
    }

    func testFormats() {
        XCTAssertEqual(CleanUpFormat.size(1), "1 byte")
        XCTAssertEqual(CleanUpFormat.size(820), "820 bytes")
        XCTAssertEqual(CleanUpFormat.size(245_400), "245 KB")
        XCTAssertEqual(CleanUpFormat.size(2_400_000), "2.4 MB")
        XCTAssertEqual(CleanUpFormat.size(34_150_000), "34.2 MB")
        XCTAssertEqual(CleanUpFormat.size(5_000_000), "5.0 MB")
        XCTAssertEqual(CleanUpFormat.size(1_205_000_000), "1.21 GB")
        XCTAssertEqual(CleanUpFormat.size(1_006_000_000), "1.01 GB")
        XCTAssertEqual(CleanUpFormat.count(0), "0")
        XCTAssertEqual(CleanUpFormat.count(999), "999")
        XCTAssertEqual(CleanUpFormat.count(1_204), "1,204")
        XCTAssertEqual(CleanUpFormat.count(1_234_567), "1,234,567")
        XCTAssertEqual(CleanUpText.filesSoFar(1_240), "1,240 files so far")
        XCTAssertEqual(CleanUpText.comparing(total: 86), "Comparing 86 possible copies…")
        XCTAssertEqual(CleanUpText.comparingProgress(done: 31, total: 86), "31 of 86")
        XCTAssertEqual(CleanUpText.checkingOpens(total: 412), "Checking 412 screenshots for opens…")
        XCTAssertEqual(CleanUpText.checkingOpens(total: 1), "Checking 1 screenshot for opens…")
        XCTAssertEqual(CleanUpText.checkingOpens(total: 1_204), "Checking 1,204 screenshots for opens…")
        XCTAssertEqual(CleanUpText.duplicatesSummary(extraCopies: 1, groups: 1, bytes: 2_400_000),
                       "1 extra copy in 1 group, 2.4 MB. One copy in each group is kept.")
        XCTAssertEqual(CleanUpText.keepHelp(.inOrganizedFolder), "Kept: it's in the organized folder")
        XCTAssertEqual(CleanUpText.keepHelp(.oldest), "Kept: it's the oldest copy")
    }
}
