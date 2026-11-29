import ShotkeeperCore
import XCTest
@testable import Shotkeeper

/// The Clean Up window's check in the app (wave 4 ticket 05): the coordinator's scope, the check off the main actor,
/// the menu item, and that Quick Look and Reveal here change nothing. The rules are core's (`CleanUpPlanTests`,
/// `CleanUpReviewStateTests`).
@MainActor
final class CleanUpAppTests: TempDirectoryTestCase {
    private func coordinatorWithACopy() throws -> (AppCoordinator, organized: URL, copy: URL) {
        let coordinator = AppCoordinator.forTesting(in: directory)
        let organized = directory.appendingPathComponent("Screenshots", isDirectory: true)
        let watched = directory.appendingPathComponent("Desktop", isDirectory: true)
        for folder in [organized, watched] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        coordinator.updateSettings {
            $0.organizedFolder = organized
            $0.watchedFolderOverride = watched  // never the CI runner's own Desktop
        }
        try Data("invoice".utf8).write(to: organized.appendingPathComponent("Invoice.png"))
        let copy = watched.appendingPathComponent("Screenshot 2026-11-21 at 15.10.02.png")
        try Data("invoice".utf8).write(to: copy)
        try XCTUnwrap(coordinator.index).save(ScreenshotRow.make("Invoice", folder: organized.path))
        return (coordinator, organized, copy)
    }

    func testTheCheckListsTheCopyWithTheIndexedOneKept() async throws {
        let (coordinator, organized, copy) = try coordinatorWithACopy()
        let check = coordinator.fileActions.cleanUp
        var announcements: [String] = []
        check.announce = { announcements.append($0) }

        await check.check()

        XCTAssertEqual(check.state.body, .list)
        XCTAssertEqual(check.state.groups.count, 1)
        let copies = try XCTUnwrap(check.state.groups.first?.copies)
        XCTAssertEqual(copies.map(\.isKeep), [true, false])
        XCTAssertEqual(copies.first?.path, organized.appendingPathComponent("Invoice.png").standardizedFileURL.path)
        XCTAssertEqual(copies.last?.path, copy.standardizedFileURL.path)
        XCTAssertEqual(copies.last?.isTicked, true, "extra copies are pre-ticked")
        XCTAssertEqual(check.state.headerLine, "Looks in Desktop and in Screenshots, with its subfolders.")
        XCTAssertEqual(announcements, ["Found 1 duplicate copy."])
        XCTAssertTrue(FileManager.default.fileExists(atPath: copy.path), "listing moves nothing")
    }

    func testQuickLookAndRevealChangeNothing() async throws {
        let (coordinator, _, copy) = try coordinatorWithACopy()
        let check = coordinator.fileActions.cleanUp
        var revealed: [URL] = []
        check.reveal = { revealed.append($0) }
        check.announce = { _ in }
        await check.check()
        let index = try XCTUnwrap(coordinator.index)
        let before = try index.entries(withStatus: .done, limit: 100)

        check.select(copy.standardizedFileURL.path)
        check.quickLook()
        XCTAssertEqual(check.quickLookURL?.path, copy.standardizedFileURL.path)
        check.quickLook()
        XCTAssertNil(check.quickLookURL, "⌘Y again closes Quick Look")
        check.revealInFinder()

        XCTAssertEqual(revealed.map(\.path), [copy.standardizedFileURL.path])
        XCTAssertEqual(try index.entries(withStatus: .done, limit: 100), before, "not counted as opened")
    }

    func testStopEndsTheCheckWithNothingListed() async throws {
        let (coordinator, _, _) = try coordinatorWithACopy()
        let check = coordinator.fileActions.cleanUp
        check.announce = { _ in }
        let running = Task { await check.check() }
        check.stop()
        await running.value
        XCTAssertTrue([CleanUpReviewState.Body.checkStopped, .list].contains(check.state.body), "stopped, or finished before Stop arrived")
        check.stop()  // nothing to stop: no change
    }

    func testCleanUpShowsInTheMenuOnceSetupIsFinished() throws {
        let coordinator = AppCoordinator.forTesting(in: directory)
        XCTAssertFalse(MenuViewState.make(from: coordinator).rows.contains(.cleanUp))
        coordinator.acceptPrivacyStep()
        XCTAssertTrue(MenuViewState.make(from: coordinator).showsCleanUp)

        var state = MenuViewState(status: MenuStatusSummary(dot: .green, headline: "", detail: ""), now: Date(),
                                  undoTitle: "Undo", canUndo: false, isPaused: false, searchShortcut: "⌥⌘S", version: "1")
        state.showsCleanUp = true
        state.sortingLeft = 120
        XCTAssertEqual(state.rows, [.pause, .processExisting, .cleanUp, .stopSorting, .search, .settings, .about, .quit])
    }

    /// What a slow digest saw: it blocks until its task is cancelled (or 10 s pass), like a walk of a big folder.
    private final class SlowDigest: @unchecked Sendable {
        private let lock = NSLock()
        private var _started = 0
        private var _ended = 0
        private var _cancelled = 0
        var started: Int { lock.withLock { _started } }
        var ended: Int { lock.withLock { _ended } }
        var cancelled: Int { lock.withLock { _cancelled } }

        func digest(_ url: URL) throws -> UInt64 {
            lock.withLock { _started += 1 }
            let deadline = Date().addingTimeInterval(10)
            while !Task.isCancelled, Date() < deadline { usleep(1_000) }
            lock.withLock {
                _ended += 1
                if Task.isCancelled { _cancelled += 1 }
            }
            return try ContentDigest.compute(for: url)
        }
    }

    private func waitUntil(_ condition: () -> Bool, _ message: String) async {
        let deadline = Date().addingTimeInterval(5)
        while !condition(), Date() < deadline { try? await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(condition(), message)
    }

    /// Review of PR 54: closing the window by any path cancels the walk, so it reads no file for a window that is
    /// gone. The close button (a real click on it) and ⌘W (`CleanUpWindowActions.close`, the presenter's close).
    func testClosingTheWindowStopsTheCheck() async throws {
        let (coordinator, _, _) = try coordinatorWithACopy()
        let check = coordinator.fileActions.cleanUp
        check.announce = { _ in }
        let slow = SlowDigest()
        check.digest = { try slow.digest($0) }
        let windows = WindowPresenter()
        let actions = CleanUpWindowActions(close: { [weak windows] in windows?.close(id: CleanUpView.windowID) })
        defer { windows.close(id: CleanUpView.windowID) }

        XCTAssertTrue(windows.showCleanUp(check: check, actions: actions), "opening starts the check")
        await waitUntil({ slow.started == 1 }, "the walk reached the digest")
        let window = try XCTUnwrap(windows.window(id: CleanUpView.windowID))
        let closeButton = try XCTUnwrap(window.standardWindowButton(.closeButton))
        closeButton.performClick(nil)
        XCTAssertFalse(window.isVisible, "the close button closed the window")
        await waitUntil({ slow.ended == 1 }, "the walk ended")
        XCTAssertEqual(slow.cancelled, 1, "the close button cancelled the walk")
        XCTAssertEqual(check.state.body, .checkStopped)

        XCTAssertTrue(windows.showCleanUp(check: check, actions: actions), "opening it again checks again")
        XCTAssertFalse(windows.showCleanUp(check: check, actions: actions), "bringing it forward doesn't")
        await waitUntil({ slow.started == 2 }, "the second walk reached the digest")
        actions.close()  // ⌘W
        XCTAssertFalse(windows.isShown(id: CleanUpView.windowID))
        await waitUntil({ slow.ended == 2 }, "the second walk ended")
        XCTAssertEqual(slow.cancelled, 2, "⌘W cancelled the walk")
        XCTAssertEqual(check.state.body, .checkStopped)
    }

    func testClosingTheWindowAfterTheCheckKeepsTheList() async throws {
        let (coordinator, _, _) = try coordinatorWithACopy()
        let check = coordinator.fileActions.cleanUp
        check.announce = { _ in }
        let windows = WindowPresenter()
        defer { windows.close(id: CleanUpView.windowID) }
        windows.showCleanUp(check: check, actions: .none)
        await waitUntil({ check.state.body == .list }, "the check finished")
        XCTAssertEqual(check.checkedScope?.organizedFolder?.lastPathComponent, "Screenshots", "the header's tooltip")

        try XCTUnwrap(windows.window(id: CleanUpView.windowID)?.standardWindowButton(.closeButton)).performClick(nil)

        XCTAssertEqual(check.state.body, .list, "nothing to stop")
    }

    /// macOS's last-used dates by path; every other file has no record.
    private struct FakeLastUsedDates: LastUsedDates {
        var dates: [String: Date] = [:]
        func lastUsed(_ url: URL) -> LastUsedRecord { dates[url.path].map { .date($0) } ?? .noRecord }
    }

    /// Ticket 06: the check lists old screenshots never opened, using the remembered age and macOS's dates, and the
    /// age picker re-lists them and saves the choice. Nothing is pre-ticked and nothing is counted as opened.
    func testNeverOpenedUsesTheRememberedAgeAndMacOSDatesAndThePickerSavesTheAge() async throws {
        let (coordinator, organized, _) = try coordinatorWithACopy()
        let index = try XCTUnwrap(coordinator.index)
        func old(_ title: String, monthsAgo: Int) throws -> String {
            try Data(title.utf8).write(to: organized.appendingPathComponent("\(title).png"))
            let captured = Calendar.current.date(byAdding: .month, value: -monthsAgo, to: Date())!
            try index.save(ScreenshotRow.make(title, folder: organized.path, capturedAt: captured))
            return organized.appendingPathComponent("\(title).png").standardizedFileURL.path
        }
        let boarding = try old("Boarding pass", monthsAgo: 14)
        let receipt = try old("Receipt", monthsAgo: 4)
        let openedInFinder = try old("Opened in Finder", monthsAgo: 8)
        coordinator.updateSettings { $0.cleanUpAge = .sixMonths }
        let check = coordinator.fileActions.cleanUp
        check.announce = { _ in }
        check.lastUsed = FakeLastUsedDates(dates: [openedInFinder: Date(timeIntervalSinceNow: -86_400)])
        let rowsBefore = try index.entries(withStatus: .done, limit: 100)

        await check.check()

        XCTAssertEqual(check.state.age, .sixMonths, "the remembered age")
        XCTAssertEqual(check.state.neverOpenedRows.map(\.path), [boarding])
        XCTAssertEqual(check.state.neverOpenedRows.map(\.isTicked), [false], "nothing pre-ticked")
        XCTAssertNotNil(check.state.plan?.opensRecordedSince, "the note's date: set when the index opened")

        check.setAge(.threeMonths)
        XCTAssertEqual(check.state.neverOpenedRows.map(\.path), [boarding, receipt], "re-listed without a check")
        XCTAssertEqual(coordinator.settings.cleanUpAge, .threeMonths, "the choice is remembered")
        XCTAssertEqual(coordinator.settingsStore.current.cleanUpAge, .threeMonths, "and saved")
        XCTAssertEqual(try index.entries(withStatus: .done, limit: 100), rowsBefore, "not counted as opened")
    }

    func testTheIndexErrorStateWhenTheIndexIsNotOpen() async {
        let check = CleanUpCheck()
        await check.check()
        XCTAssertEqual(check.state.body, .indexError)
    }

    // MARK: Move to Trash (ticket 07)

    /// The dry run asks first, with what will move; Cancel moves nothing and ends the check. (No test confirms a run:
    /// the app's `FileOrganizer` uses the real Trash. Core's `MoveToTrashTests` drive the run with a fake Trash.)
    func testMoveToTrashAsksAfterTheDryRunAndCancelMovesNothing() async throws {
        let (coordinator, organized, copy) = try coordinatorWithACopy()
        let check = coordinator.fileActions.cleanUp
        check.announce = { _ in }
        await check.check()
        XCTAssertTrue(check.state.canMoveToTrash)
        var asked: [TrashQuestion] = []
        check.ask = { question in
            asked.append(question)
            return .cancel
        }

        await check.confirmAndMove()

        guard case .confirm(let confirmation)? = asked.first else { return XCTFail("the confirmation: \(asked)") }
        XCTAssertEqual(confirmation.title, "Move “Screenshot 2026-11-21 at 15.10.02” to the Trash?")
        XCTAssertEqual(confirmation.what, "7 bytes. The kept copy stays in “Screenshots”.")
        XCTAssertTrue(confirmation.wayBack.hasPrefix("Undo in the Shotkeeper menu puts it back"))
        XCTAssertEqual(check.state.trashRun, .none)
        XCTAssertTrue(FileManager.default.fileExists(atPath: copy.path), "Cancel moves nothing")
        XCTAssertTrue(FileManager.default.fileExists(atPath: organized.appendingPathComponent("Invoice.png").path))
        XCTAssertNil(coordinator.fileActions.cleanUp.state.trashProgress)
    }

    /// Tickets 06 and 07 together: ticked Never opened rows go through the same dry run and confirmation as the
    /// duplicate copies, with no kept copy to name, and a changed one is counted as left in place. Cancel moves
    /// nothing. (The run itself would use the real Trash here; core's `MoveToTrashTests` run it with a fake one, and
    /// `MoveToTrashNeverOpenedReviewTests` cover the window state after it.)
    func testTickedNeverOpenedRowsGoThroughTheDryRunAndTheConfirmation() async throws {
        let (coordinator, organized, copy) = try coordinatorWithACopy()
        let index = try XCTUnwrap(coordinator.index)
        func old(_ title: String) throws -> URL {
            let url = organized.appendingPathComponent("\(title).png")
            try Data(title.utf8).write(to: url)
            let captured = Calendar.current.date(byAdding: .month, value: -14, to: Date())!
            try index.save(ScreenshotRow.make(title, folder: organized.path, capturedAt: captured))
            return url
        }
        let boarding = try old("Boarding pass")
        let hotel = try old("Hotel booking")
        let check = coordinator.fileActions.cleanUp
        check.announce = { _ in }
        check.lastUsed = FakeLastUsedDates()
        await check.check()
        XCTAssertEqual(check.state.neverOpenedRows.count, 2)
        XCTAssertEqual(check.state.tickedCount, 1, "only the duplicate copy is pre-ticked")

        check.selectAll(.neverOpened)
        XCTAssertEqual(check.state.tickedCount, 3)
        XCTAssertEqual(check.state.trashSelection.items.map(\.reason).filter { $0 == .neverOpened }.count, 2)
        try Data("edited since".utf8).write(to: hotel)
        var asked: [TrashQuestion] = []
        check.ask = { question in
            asked.append(question)
            return .cancel
        }

        await check.confirmAndMove()

        guard case .confirm(let confirmation)? = asked.first else { return XCTFail("the confirmation: \(asked)") }
        XCTAssertEqual(confirmation.title, "Move 2 screenshots to the Trash?")
        XCTAssertTrue(confirmation.what.hasPrefix("1 extra copy and 1 screenshot you never opened, "), confirmation.what)
        XCTAssertEqual(confirmation.surprises, ["1 will be left in place: changed since the list was made."])
        XCTAssertEqual(check.state.trashRun, .none)
        // Cancel keeps the ticks, except on the file the dry run found changed: unticked and locked (ticket 08).
        XCTAssertEqual(check.state.tickedCount, 2)
        XCTAssertTrue(check.state.isLocked(hotel.standardizedFileURL.path))
        for url in [copy, boarding, hotel] {
            XCTAssertTrue(FileManager.default.fileExists(atPath: url.path), "Cancel moves nothing")
        }
    }

    /// Every ticked file changed: "Nothing can be moved to the Trash", whose Check Again lists again.
    func testNothingCanMoveOffersCheckAgain() async throws {
        let (coordinator, _, copy) = try coordinatorWithACopy()
        let check = coordinator.fileActions.cleanUp
        check.announce = { _ in }
        await check.check()
        try Data("edited since".utf8).write(to: copy)
        var asked: [TrashQuestion] = []
        check.ask = { question in
            asked.append(question)
            return .checkAgain
        }

        await check.confirmAndMove()

        guard case .nothingToMove(let nothing)? = asked.first else { return XCTFail("\(asked)") }
        XCTAssertEqual(nothing.message, "The ticked screenshot changed since the list was made.")
        XCTAssertEqual(check.state.body, .list)
        XCTAssertEqual(check.state.groups.count, 0, "checked again: the edited copy is no longer a duplicate")
        XCTAssertEqual(try String(contentsOf: copy, encoding: .utf8), "edited since")
    }

    /// Menu Undo is off while a Move to Trash run goes on, as wave 2 does for a sort; ⌘Z (the menu's Undo) does
    /// nothing then; the menu shows the run's status line and Stop Moving to Trash. Like a sort's line, it replaces
    /// "Idle" only: a backend problem ("Not watching yet") keeps its line, so the fixture sets a backend up.
    func testUndoIsOffWhileARunMovesFiles() async throws {
        let coordinator = AppCoordinator.forTesting(in: directory)
        coordinator.acceptPrivacyStep()
        let file = directory.appendingPathComponent("Shot.png")
        try Data("img".utf8).write(to: file)
        let renamed = try XCTUnwrap(coordinator.fileActions.processor).rename(file, to: "Invoice")
        coordinator.refreshHistory()
        XCTAssertTrue(MenuViewState.make(from: coordinator).canUndo)

        var state = CleanUpReviewState(watchedName: "Desktop", organizedName: "Screenshots")
        state.startCheck()
        state.finishCheck(CleanUpPlan(watched: .listed, organized: .listed, knownScreenshots: 1, checkedAt: Date()))
        state.startMoving(total: 12)
        state.report(TrashProgress(total: 12, done: 4))
        coordinator.fileActions.cleanUp.state = state

        let notWatching = MenuViewState.make(from: coordinator)
        XCTAssertEqual(notWatching.status.detail, coordinator.notWatchingReason, "the backend problem wins, as for a sort")
        XCTAssertTrue(notWatching.rows.contains(.stopMovingToTrash), "Stop stays reachable")
        coordinator.saveClairicSetup(accountID: "acct", token: "tok", agreedThisRun: true)

        let menu = MenuViewState.make(from: coordinator)
        XCTAssertFalse(menu.canUndo)
        XCTAssertEqual(menu.trashingLeft, 8)
        XCTAssertTrue(menu.rows.contains(.stopMovingToTrash))
        XCTAssertEqual(menu.status.detail, "Moving to the Trash: 8 left")
        await coordinator.fileActions.undoLast()
        XCTAssertTrue(FileManager.default.fileExists(atPath: renamed.finalURL.path), "nothing was undone")
        coordinator.fileActions.cleanUp.undoLast()  // ⌘Z in the window
        XCTAssertTrue(FileManager.default.fileExists(atPath: renamed.finalURL.path))
    }
}
