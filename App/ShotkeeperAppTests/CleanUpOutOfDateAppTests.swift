import ShotkeeperCore
import XCTest
@testable import Shotkeeper

/// The Clean Up list goes out of date in the app (clean-up ticket 08): the window follows the index's change feed
/// while it is open, and a change to the folders it looks in says so. The rules are core's (`CleanUpOutOfDateTests`).
@MainActor
final class CleanUpOutOfDateAppTests: TempDirectoryTestCase {
    private func coordinatorWithACopy() throws -> (AppCoordinator, invoice: URL, copy: URL) {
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
        let invoice = organized.appendingPathComponent("Invoice.png")
        try Data("invoice".utf8).write(to: invoice)
        let copy = watched.appendingPathComponent("Screenshot 2026-11-21 at 15.10.02.png")
        try Data("invoice".utf8).write(to: copy)
        try XCTUnwrap(coordinator.index).save(ScreenshotRow.make("Invoice", folder: organized.path))
        return (coordinator, invoice, copy)
    }

    func testAChangeToAListedRowLocksItsGroupUntilCheckAgain() async throws {
        let (coordinator, invoice, copy) = try coordinatorWithACopy()
        let check = coordinator.fileActions.cleanUp
        var announcements: [String] = []
        check.announce = { announcements.append($0) }
        check.windowOpened()
        defer { check.windowClosed() }
        await check.check()
        XCTAssertEqual(check.state.tickedCount, 1)
        XCTAssertNil(check.state.outOfDateBanner)

        // A new name for the kept copy, as Use This Name in the search panel writes it.
        let index = try XCTUnwrap(coordinator.index)
        XCTAssertTrue(try index.recordTitle(path: invoice.path, title: "Acme invoice", source: .user, note: nil))

        let locked = await waitUntil { check.state.lockedCount == 2 }
        XCTAssertTrue(locked, "the feed locked the group: \(check.state.lockedCount)")
        XCTAssertEqual(check.state.tickedCount, 0)
        XCTAssertEqual(check.state.toggleTick(copy.standardizedFileURL.path), .changedSinceListed)
        let banner = "2 screenshots changed since this list was made. They're unticked and can't be ticked until you "
            + "check again."
        XCTAssertEqual(check.state.outOfDateBanner, banner)
        XCTAssertEqual(announcements.last, banner, "VoiceOver says the banner")

        await check.check()
        XCTAssertNil(check.state.outOfDateBanner)
        XCTAssertEqual(check.state.lockedCount, 0)
        XCTAssertEqual(check.state.tickedCount, 1, "the unchanged copy keeps its tick")
    }

    func testOnlyAChangeToTheFoldersSaysFilesChanged() async throws {
        let (coordinator, _, _) = try coordinatorWithACopy()
        let check = coordinator.fileActions.cleanUp
        check.announce = { _ in }
        check.windowOpened()
        defer { check.windowClosed() }
        await check.check()

        coordinator.updateSettings { $0.cleanUpAge = .oneYear }  // what the window's age picker saves
        XCTAssertNil(check.state.outOfDateBanner)

        let other = directory.appendingPathComponent("Elsewhere", isDirectory: true)
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        coordinator.updateSettings { $0.organizedFolder = other }
        XCTAssertEqual(check.state.outOfDateBanner, CleanUpText.otherChangesBanner)
        XCTAssertEqual(check.state.tickedCount, 1, "nothing is unticked")
    }

    /// Clean-up ticket 10: `process` put a trashed row back (Finder's Put Back into the watched folder) while the
    /// window is open. The feed's `.updated` for that unlisted row can't tell, so the report's flag says it.
    func testAFilePutBackFromTheTrashSaysFilesChanged() async throws {
        let (coordinator, _, copy) = try coordinatorWithACopy()
        let check = coordinator.fileActions.cleanUp
        var announcements: [String] = []
        check.announce = { announcements.append($0) }
        let putBack = ProcessingReport(originalURL: copy, outcome: .skipped(.alreadyIndexed), putBackFromTrash: true)

        coordinator.handle(.processed(putBack))
        XCTAssertNil(check.state.outOfDateBanner, "no window, nothing to say")

        check.windowOpened()
        defer { check.windowClosed() }
        await check.check()
        coordinator.handle(.processed(ProcessingReport(originalURL: copy, outcome: .skipped(.alreadyIndexed))))
        XCTAssertNil(check.state.outOfDateBanner, "an ordinary skip changes nothing")

        coordinator.handle(.processed(putBack))
        XCTAssertEqual(check.state.outOfDateBanner, CleanUpText.otherChangesBanner)
        XCTAssertEqual(announcements.last, CleanUpText.otherChangesBanner, "VoiceOver says the banner")
        XCTAssertEqual(check.state.tickedCount, 1, "nothing is unticked")
    }
}
