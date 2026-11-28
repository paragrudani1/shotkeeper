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

    func testTheIndexErrorStateWhenTheIndexIsNotOpen() async {
        let check = CleanUpCheck()
        await check.check()
        XCTAssertEqual(check.state.body, .indexError)
    }
}
