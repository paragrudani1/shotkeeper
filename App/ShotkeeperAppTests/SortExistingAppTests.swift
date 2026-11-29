import ShotkeeperCore
import XCTest
@testable import Shotkeeper

/// "Sort Existing Screenshots…" in the app (wave 2 ticket 05): Settings counts and asks, the run reports to the menu
/// and the toast, and the menu's Undo takes the whole sort back. The rules are core's (`SortExistingTests`), the
/// wording too (`SortTextTests`). Each step is awaited: no polling.
@MainActor
final class SortExistingAppTests: TempDirectoryTestCase {
    private func coordinatorWithTwoReceipts() throws -> (AppCoordinator, URL) {
        let coordinator = AppCoordinator.forTesting(in: directory)
        let organized = directory.appendingPathComponent("Screenshots", isDirectory: true)
        try FileManager.default.createDirectory(at: organized, withIntermediateDirectories: true)
        coordinator.updateSettings {
            $0.organizedFolder = organized
            $0.moveEnabled = true
            $0.subfolderRule = .byType
        }
        let index = try XCTUnwrap(coordinator.index)
        for name in ["Invoice", "Receipt"] {
            try Data(name.utf8).write(to: organized.appendingPathComponent("\(name).png"))
            try index.save(ScreenshotRow.make(name, folder: organized.path, type: .receipt))
        }
        return (coordinator, organized)
    }

    func testCountSortThenUndoSortFromTheMenu() async throws {
        let (coordinator, organized) = try coordinatorWithTwoReceipts()
        var toasts: [ToastContent] = []
        coordinator.onToast = { toasts.append($0) }
        let sorting = coordinator.fileActions.sorting

        await sorting.count(settings: coordinator.settings, folderName: "Screenshots")
        let question = try XCTUnwrap(sorting.question, "the alert asks first")
        XCTAssertEqual(question.alert.title, "Sort 2 screenshots into subfolders?")
        XCTAssertTrue(FileManager.default.fileExists(atPath: organized.appendingPathComponent("Invoice.png").path),
                      "counting moves nothing")

        await sorting.start(question.plan)
        XCTAssertNil(sorting.progress, "the run is over")
        XCTAssertEqual(coordinator.lastMessage, "Sorted 2 screenshots into subfolders")
        guard case .batch(let toast)? = toasts.last else { return XCTFail("the summary toast") }
        XCTAssertEqual(toast.title, "Sorted 2 screenshots")
        XCTAssertEqual(toast.renamedPaths.count, 2)
        XCTAssertTrue(FileManager.default.fileExists(atPath: organized.appendingPathComponent("Receipts/Invoice.png").path))
        XCTAssertEqual(MenuViewState.make(from: coordinator).undoTitle, "Undo Sort: 2 screenshots")

        await coordinator.fileActions.undoLast()
        guard case .restored(let restored)? = toasts.last else { return XCTFail("the Moved back toast") }
        XCTAssertEqual(restored.label, "Moved back")
        XCTAssertEqual(restored.title, "2 screenshots are back where they were")
        XCTAssertTrue(FileManager.default.fileExists(atPath: organized.appendingPathComponent("Invoice.png").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: organized.appendingPathComponent("Receipt.png").path))
    }

    /// A sort the user started always shows its result, even with "Show a toast after each rename" off (chief of
    /// staff, 2026-11-28): the summary, then "Moved back" after the menu's Undo Sort.
    func testASortShowsItsToastsWithRenameToastsOff() async throws {
        let (coordinator, _) = try coordinatorWithTwoReceipts()
        coordinator.updateSettings { $0.showRenameToast = false }
        var toasts: [ToastContent] = []
        coordinator.onToast = { toasts.append($0) }
        let sorting = coordinator.fileActions.sorting

        await sorting.count(settings: coordinator.settings, folderName: "Screenshots")
        await sorting.start(try XCTUnwrap(sorting.question).plan)
        guard case .batch(let toast)? = toasts.last else { return XCTFail("the summary toast") }
        XCTAssertEqual(toast.title, "Sorted 2 screenshots")

        await coordinator.fileActions.undoLast()
        guard case .restored(let restored)? = toasts.last else { return XCTFail("the Moved back toast") }
        XCTAssertEqual(restored.label, "Moved back")
        XCTAssertEqual(toasts.count, 2)
    }

    /// The menu's Undo is off while a sort runs (PR 48 final review): it would take back the files moved so far while
    /// the run goes on. The run's one Undo All comes after it.
    func testTheMenusUndoIsOffWhileASortRuns() async throws {
        let (coordinator, organized) = try coordinatorWithTwoReceipts()
        let sorting = coordinator.fileActions.sorting
        await sorting.count(settings: coordinator.settings, folderName: "Screenshots")
        await sorting.start(try XCTUnwrap(sorting.question).plan)
        XCTAssertTrue(MenuViewState.make(from: coordinator).canUndo, "after the run: Undo Sort")

        sorting.phase = .sorting(SortProgress(total: 5, done: 2))  // a run in progress
        let running = MenuViewState.make(from: coordinator)
        XCTAssertFalse(running.canUndo)
        XCTAssertFalse(running.rows.contains(.undo), "⌘Z does nothing either")
        await coordinator.fileActions.undoLast()
        XCTAssertTrue(FileManager.default.fileExists(atPath: organized.appendingPathComponent("Receipts/Invoice.png").path),
                      "nothing undone")

        sorting.phase = .idle
        XCTAssertTrue(MenuViewState.make(from: coordinator).canUndo)
    }

    func testTheMenuShowsTheRunAndStopSorting() {
        var state = MenuViewState(status: MenuStatusSummary(dot: .green, headline: "", detail: ""), now: Date(),
                                  undoTitle: "Undo", canUndo: false, isPaused: false, searchShortcut: "⌥⌘S", version: "1")
        XCTAssertFalse(state.rows.contains(.stopSorting))
        state.sortingLeft = 120
        XCTAssertEqual(state.rows, [.pause, .processExisting, .stopSorting, .search, .settings, .about, .quit])
    }
}
