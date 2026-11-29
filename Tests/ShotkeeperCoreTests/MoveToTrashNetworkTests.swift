import XCTest
@testable import ShotkeeperCore

/// Clean-up ticket 10: files on network disks are left in place. Apple documents nothing about the Trash call on a
/// network volume and research check 4 (SMB: throws, file stays) can't run before 0.4.0, so the run never tries the
/// Trash there. The answer comes from the injected `isOnLocalVolume` seam (the app reads `volumeIsLocalKey`).
extension MoveToTrashTests {
    /// "Share" in the organized folder stands in for an SMB mount.
    var share: URL { organized.appendingPathComponent("Share", isDirectory: true) }
    var onLocalDisk: @Sendable (URL) -> Bool {
        let share = share.path + "/"
        return { !$0.standardizedFileURL.path.hasPrefix(share) }
    }

    /// A Trash primitive that fails the test when asked to move a file on the "network disk".
    func trashOnlyLocal() -> FileOrganizer {
        let share = share.path + "/", trash = fakeTrash()
        return FileOrganizer(trashPrimitive: { url in
            if url.standardizedFileURL.path.hasPrefix(share) { XCTFail("the Trash was tried on a network disk: \(url.path)") }
            return try trash(url)
        })
    }

    func testFilesOnANetworkDiskAreLeftInPlaceAndTheConfirmationCountsThem() async throws {
        try indexed("Invoice.png", "invoice")
        let onShare = try file("Share/Invoice 2.png", "invoice")
        try indexed("Receipt.png", "receipt")
        let local = try file("Copies/Receipt 2.png", "receipt")
        let p = processor(organizer: trashOnlyLocal())
        let plan = try p.cleanUpPlan(scope: scope, lastUsed: NoLastUsedDates())
        let selection = allExtras(plan)
        XCTAssertEqual(Set(selection.items.map(\.candidate.path)), [onShare.path, local.path])

        let dryRun = await p.moveToTrashDryRun(selection, scope: { [scope] in scope }, isInICloud: { _ in false },
                                               isOnLocalVolume: onLocalDisk)
        XCTAssertEqual(dryRun.moved.map(\.from), [local.path])
        XCTAssertEqual(dryRun.left, [.init(path: onShare.path, reason: .networkVolume)])
        XCTAssertFalse(TrashLeftReason.networkVolume.isSkip, "the file didn't change: the row stays tickable")

        var state = CleanUpReviewState(watchedName: "Desktop", organizedName: "Screenshots")
        state.startCheck()
        state.finishCheck(plan)
        let confirmation = try XCTUnwrap(state.confirmation(for: dryRun))
        XCTAssertEqual(confirmation.surprises, ["1 is on a network disk and will be left in place."])
        state.noteChanged(by: dryRun)
        XCTAssertFalse(state.isLocked(onShare.path))

        let run = try XCTUnwrap(state.startMoving(selection, confirmed: dryRun))
        let report = await p.moveToTrash(run, scope: { [scope] in scope }, isInICloud: { _ in false },
                                         isOnLocalVolume: onLocalDisk)
        XCTAssertEqual(report.moved.map(\.from), [local.path])
        XCTAssertEqual(report.left, [.init(path: onShare.path, reason: .networkVolume)])
        XCTAssertEqual(read(onShare), "invoice", "still at its path")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: trash.path), ["Receipt 2.png"])
        XCTAssertEqual(try UndoLog(fileURL: undoLogURL).records().map(\.from), [local.path])
        XCTAssertEqual(TrashText.leftInPlaceNote(.networkVolume), "Left in place: on a network disk")
    }

    /// The run checks again: a disk that reads as not local by the time the confirmed run reaches the file (a share
    /// mounted at the same path, a kind that can't be read) is left in place.
    func testTheRunChecksTheDiskAgainAfterTheConfirmation() async throws {
        try indexed("Invoice.png", "invoice")
        let onShare = try file("Share/Invoice 2.png", "invoice")
        let p = processor(organizer: trashOnlyLocal())
        let selection = allExtras(try p.cleanUpPlan(scope: scope, lastUsed: NoLastUsedDates()))
        let dryRun = await p.moveToTrashDryRun(selection, scope: { [scope] in scope }, isInICloud: { _ in false },
                                               isOnLocalVolume: { _ in true })
        XCTAssertEqual(dryRun.moved.map(\.from), [onShare.path])

        let report = await p.moveToTrash(selection, confirmed: dryRun, scope: { [scope] in scope },
                                         isInICloud: { _ in false }, isOnLocalVolume: onLocalDisk)
        XCTAssertEqual(report.moved, [])
        XCTAssertEqual(report.left, [.init(path: onShare.path, reason: .networkVolume)])
        XCTAssertEqual(read(onShare), "invoice")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: trash.path), [])
        XCTAssertFalse(FileManager.default.fileExists(atPath: undoLogURL.path), "no undo record")
    }

    /// The list's checks come first: a file on a network disk that also changed says it changed.
    func testAChangedFileOnANetworkDiskSaysItChanged() async throws {
        try indexed("Invoice.png", "invoice")
        let onShare = try file("Share/Invoice 2.png", "invoice")
        let p = processor(organizer: trashOnlyLocal())
        let selection = allExtras(try p.cleanUpPlan(scope: scope, lastUsed: NoLastUsedDates()))
        try Data("edited".utf8).write(to: onShare)
        let report = await p.moveToTrash(selection, dryRun: false, scope: { [scope] in scope },
                                         isInICloud: { _ in false }, isOnLocalVolume: onLocalDisk)
        XCTAssertEqual(report.left.map(\.reason), [.changedSinceListed])
    }

    func testTheNetworkDiskWords() {
        XCTAssertEqual(TrashText.reason(.networkVolume), "on a network disk")
        let all = TrashReport(dryRun: false, left: (1...2).map { .init(path: "/Volumes/Share/\($0).png", reason: .networkVolume) })
        XCTAssertEqual(TrashText.nothingToMove(TrashReport(dryRun: true, left: all.left)).message,
                       "The 2 ticked screenshots are on a network disk.")
        guard case .error(let toast)? = TrashText.toast(all) else { return XCTFail("an error toast when nothing moved") }
        XCTAssertEqual(toast.title, "No screenshots were moved to the Trash: 2 are on a network disk.")
        XCTAssertEqual(TrashText.leftLines([.networkVolume: 3], willBeLeft: true),
                       ["3 are on a network disk and will be left in place."])
    }

    /// The default answer: a temp folder is on a local disk on both macOS (`volumeIsLocalKey`) and Linux (always true).
    func testATemporaryFolderIsOnALocalDisk() {
        XCTAssertTrue(ScreenshotProcessor.isOnLocalVolume(dir.url))
    }
}
