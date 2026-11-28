import XCTest
@testable import ShotkeeperCore

/// Wording for "Sort Existing Screenshots…" (wave 2 ticket 05; design §4, §7, §8): the menu's Undo label, the
/// Settings alert and progress, the menu status and last message, and the sort and "Moved back" toasts.
final class SortTextTests: XCTestCase {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func record(_ from: String, _ to: String, batch: UUID? = nil) -> UndoRecord {
        UndoRecord(timestamp: now, from: from, to: to, batch: batch)
    }

    // MARK: Menu Undo (design §8)

    func testAMoveOnlyRecordReadsUndoMove() {
        XCTAssertEqual(MenuText.undoItem(for: record("/o/Invoice from Acme.png", "/o/Receipts/Invoice from Acme.png")),
                       "Undo Move: Invoice from Acme")
        XCTAssertEqual(MenuText.undoItem(for: record("/d/Screenshot 1.png", "/d/Invoice.png")), "Undo: Invoice",
                       "a rename keeps “Undo:”")
        XCTAssertEqual(MenuText.undoItem(for: record("/d/Screenshot 1.png", "/o/Receipts/Invoice.png")), "Undo: Invoice",
                       "renamed and moved keeps “Undo:”")
    }

    func testTheWholeLastSortReadsUndoSortWithItsCount() {
        let batch = UUID()
        let sort = UndoAction(records: (1...180).map { record("/o/Shot \($0).png", "/o/Receipts/Shot \($0).png", batch: batch) })
        XCTAssertEqual(MenuText.undoItem(action: sort), "Undo Sort: 180 screenshots")
        XCTAssertEqual(MenuText.undoItem(action: UndoAction(records: [sort.records[0]])), "Undo Sort: 1 screenshot")
        XCTAssertEqual(MenuText.undoItem(action: UndoAction(records: [record("/o/A.png", "/o/Code/A.png")])), "Undo Move: A")
        XCTAssertEqual(MenuText.undoItem(action: nil), "Undo")
    }

    // MARK: "Moved back" (design §7)

    func testUndoingOneSortMoveSaysMovedBack() {
        let toast = RestoredToast(restored: [record("/u/Screenshots/Invoice from Acme.png",
                                                    "/u/Screenshots/Receipts/Invoice from Acme.png", batch: UUID())])
        XCTAssertEqual(toast.label, "Moved back")
        XCTAssertEqual(toast.title, "Invoice from Acme")
        XCTAssertEqual(toast.subline, "Back in “Screenshots”. Shotkeeper will not move this file again.")
        XCTAssertEqual(toast.restoredPaths, ["/u/Screenshots/Invoice from Acme.png"])
        XCTAssertEqual(ToastContent.restored(toast).announcement, "Moved back")
    }

    func testUndoAllOfASortSaysTheyAreBackWhereTheyWere() {
        let batch = UUID()
        let records = (1...180).map { record("/u/S/Shot \($0).png", "/u/S/Receipts/Shot \($0).png", batch: batch) }
        let all = RestoredToast(restored: records)
        XCTAssertEqual(all.label, "Moved back")
        XCTAssertEqual(all.title, "180 screenshots are back where they were")
        XCTAssertEqual(all.subline, "Shotkeeper will not sort these files again")

        let partial = RestoredToast(restored: Array(records.prefix(178)), failedCount: 2)
        XCTAssertEqual(partial.label, "Moved back")
        XCTAssertEqual(partial.title, "178 of 180 screenshots are back")
        XCTAssertEqual(partial.subline, "2 could not be moved back: moved, renamed or name taken")
        XCTAssertEqual(RestoredToast(restored: [records[0]], failedCount: 1).title, "1 of 2 screenshots is back")
    }

    func testARenameUndoneKeepsTheOriginalNameWording() {
        let renamedAndMoved = RestoredToast(restored: [record("/d/Screenshot 1.png", "/u/S/Receipts/Invoice.png")])
        XCTAssertEqual(renamedAndMoved.label, "Original name restored")
        XCTAssertEqual(renamedAndMoved.title, "Screenshot 1")
        XCTAssertEqual(renamedAndMoved.subline, "Shotkeeper will not rename this file again")
        XCTAssertNil(ToastContent.restored(renamedAndMoved).announcement)

        let mixed = RestoredToast(restored: [record("/u/S/A.png", "/u/S/Code/A.png"), record("/d/Screenshot.png", "/d/B.png")])
        XCTAssertEqual(mixed.label, "Original names restored")
        let movedOnly = RestoredToast(restored: [record("/d/A.png", "/u/S/A.png"), record("/d/B.png", "/u/S/B.png")])
        XCTAssertEqual(movedOnly.subline, "Shotkeeper will not move these files again", "a move that was not a sort")
    }

    /// A clash during the sort ("Invoice.png" taken in Receipts) gives "Invoice 2.png": that record renamed its file.
    /// Undo All of the sort is still "Moved back", decided by the batch, not by each record's names (review of PR #41).
    func testUndoAllOfASortWithANameClashStillSaysMovedBack() {
        let batch = UUID()
        let records = [record("/u/S/Invoice.png", "/u/S/Receipts/Invoice 2.png", batch: batch),
                       record("/u/S/Chat.png", "/u/S/Chats/Chat.png", batch: batch)]
        let all = RestoredToast(restored: records)
        XCTAssertTrue(all.fromSort)
        XCTAssertEqual(all.label, "Moved back")
        XCTAssertEqual(all.title, "2 screenshots are back where they were")
        XCTAssertEqual(all.subline, "Shotkeeper will not sort these files again")
        XCTAssertEqual(ToastContent.restored(all).announcement, "Moved back")

        let clashOnly = RestoredToast(restored: [records[0]])
        XCTAssertEqual(clashOnly.label, "Moved back", "the one clashing file of a sort, undone alone")
        XCTAssertEqual(clashOnly.title, "Invoice")

        let twoRuns = RestoredToast(restored: [records[0], record("/u/S/A.png", "/u/S/Code/A 2.png", batch: UUID())])
        XCTAssertFalse(twoRuns.fromSort, "records of two batches are not one sort")
        XCTAssertEqual(twoRuns.label, "Original names restored")
    }

    // MARK: Toasts with "Show a toast after each rename" off (chief of staff, 2026-11-28)

    func testASortsToastsShowEvenWithRenameToastsOff() throws {
        let batchToast = try XCTUnwrap(SortText.toast(for: report(moved: 2)))
        XCTAssertTrue(batchToast.showsWhenRenameToastsAreOff, "the sort's summary")
        let errorToast = try XCTUnwrap(SortText.toast(for: report(moved: 0, failed: 2)))
        XCTAssertTrue(errorToast.showsWhenRenameToastsAreOff, "“Could not sort: …”")
        let batch = UUID()
        let movedBack = ToastContent.restored(RestoredToast(restored: [
            record("/u/S/A.png", "/u/S/Receipts/A.png", batch: batch), record("/u/S/B.png", "/u/S/Receipts/B 2.png", batch: batch),
        ]))
        XCTAssertTrue(movedBack.showsWhenRenameToastsAreOff, "“Moved back” after Undo All or Undo Sort")
    }

    func testRenameConfirmationsStillFollowTheSetting() {
        XCTAssertFalse(ToastContent.batch(BatchToast(renamedCount: 4)).showsWhenRenameToastsAreOff)
        XCTAssertFalse(ToastContent.renamed(RenamedToast(originalURL: URL(fileURLWithPath: "/d/S.png"),
                                                         currentURL: URL(fileURLWithPath: "/d/Invoice.png"),
                                                         undoRecordIDs: [UUID()])).showsWhenRenameToastsAreOff)
        XCTAssertFalse(ToastContent.restored(RestoredToast(restored: [record("/d/S.png", "/d/Invoice.png")]))
            .showsWhenRenameToastsAreOff, "an undone rename")
        XCTAssertFalse(ToastContent.restored(RestoredToast(restored: [record("/d/A.png", "/o/A.png")]))
            .showsWhenRenameToastsAreOff, "an undone move that was not a sort")
    }

    // MARK: Sort finished: toast (design §4 step 5, §7 "Batch")

    private func report(moved: Int, failed: Int = 0, skipped: Int = 0, stoppedLeft: Int? = nil,
                        reason: String = "“Receipts” is a file, not a folder") -> SortReport {
        SortReport(movedPaths: (0..<moved).map { "/u/S/Receipts/Shot \($0).png" }, undoRecordIDs: (0..<moved).map { _ in UUID() },
                   skipped: skipped, failures: (0..<failed).map { .init(path: "/u/S/F\($0).png", reason: reason) },
                   stopped: stoppedLeft != nil, left: stoppedLeft ?? 0)
    }

    func testAFinishedSortShowsSortedWithViewInSearchAndUndoAll() throws {
        let finished = report(moved: 180)
        guard case .batch(let toast)? = SortText.toast(for: finished) else { return XCTFail("a batch toast") }
        XCTAssertEqual(toast.title, "Sorted 180 screenshots")
        XCTAssertNil(toast.subline)
        XCTAssertEqual(toast.primaryTitle, "View in Search")
        XCTAssertEqual(toast.undoTitle, "Undo All")
        XCTAssertEqual(toast.undoHelp, "Move them all back")
        XCTAssertEqual(toast.renamedPaths, finished.movedPaths)
        XCTAssertEqual(toast.undoRecordIDs, finished.undoRecordIDs)
        XCTAssertEqual(ToastContent.batch(toast).announcement, "Sorted 180 screenshots")
        XCTAssertEqual(BatchToast(renamedCount: 2).undoHelp, "Restore the original names", "rename batches unchanged")
        XCTAssertNil(ToastContent.batch(BatchToast(renamedCount: 2)).announcement)
    }

    func testFailuresAndStopGetASubline() {
        func subline(_ report: SortReport) -> String? {
            guard case .batch(let toast)? = SortText.toast(for: report) else { return "no batch toast" }
            return toast.subline
        }
        XCTAssertEqual(subline(report(moved: 177, failed: 3)), "3 could not be moved")
        XCTAssertEqual(subline(report(moved: 60, stoppedLeft: 120)), "Stopped, 120 left where they are")
        XCTAssertEqual(subline(report(moved: 60, failed: 1, stoppedLeft: 119)),
                       "Stopped, 119 left where they are · 1 could not be moved")
        XCTAssertEqual(subline(report(moved: 5, skipped: 2)), nil, "files gone meanwhile are left alone, not failures")
    }

    func testNoBatchToastWhenNothingMoved() {
        XCTAssertNil(SortText.toast(for: report(moved: 0, stoppedLeft: 180)), "stopped after 0: no toast")
        XCTAssertNil(SortText.toast(for: report(moved: 0, skipped: 3)))
        guard case .error(let error)? = SortText.toast(for: report(moved: 0, failed: 3)) else {
            return XCTFail("every file failed: an error toast")
        }
        XCTAssertEqual(error.title, "Could not sort: “Receipts” is a file, not a folder")
    }

    // MARK: Sort finished: menu last message (design §4 step 5)

    func testTheMenusLastMessagePerOutcome() {
        XCTAssertEqual(SortText.result(report(moved: 180)), "Sorted 180 screenshots into subfolders")
        XCTAssertEqual(SortText.result(report(moved: 177, failed: 3)),
                       "Sorted 177 screenshots. 3 could not be moved: “Receipts” is a file, not a folder.")
        XCTAssertEqual(SortText.result(report(moved: 60, stoppedLeft: 120)), "Stopped sorting. 60 screenshots were sorted.")
        XCTAssertEqual(SortText.result(report(moved: 1, stoppedLeft: 3)), "Stopped sorting. 1 screenshot was sorted.")
        XCTAssertEqual(SortText.result(report(moved: 0, stoppedLeft: 180)), "Stopped sorting. No screenshots were moved.")
        XCTAssertEqual(SortText.result(report(moved: 0, failed: 2)),
                       "No screenshots were sorted. 2 could not be moved: “Receipts” is a file, not a folder.")
        XCTAssertEqual(SortText.result(report(moved: 0, skipped: 3)),
                       "No screenshots were sorted. 3 were moved or renamed in Finder and are left alone.")
    }

    // MARK: Settings: counting, the alert, progress (design §4)

    private func plan(moves: Int, inPlace: Int = 0, missing: Int = 0, rule: SubfolderRule = .byType) -> SortPlan {
        SortPlan(organizedFolder: URL(fileURLWithPath: "/u/Screenshots"), rule: rule,
                 moves: (0..<moves).map { .init(rowID: Int64($0), from: URL(fileURLWithPath: "/u/Screenshots/\($0).png"),
                                                subfolder: ["Receipts"]) },
                 inPlace: inPlace, missing: missing)
    }

    func testTheSortAlertNamesTheRuleAndTheCounts() {
        let alert = SortText.alert(for: plan(moves: 180, inPlace: 34, missing: 6), folderName: "Screenshots")
        XCTAssertEqual(alert.title, "Sort 180 screenshots into subfolders?")
        XCTAssertEqual(alert.message, """
            They move into folders by type inside “Screenshots”, with their names unchanged. Nothing is uploaded.

            34 are already in the right folder.
            6 were moved or renamed in Finder and are left alone.
            """)
        XCTAssertEqual(alert.defaultButton, "Sort")
        XCTAssertEqual(alert.cancelButton, "Cancel")
        XCTAssertTrue(alert.asksToSort)

        XCTAssertEqual(SortText.alert(for: plan(moves: 2, rule: .bySource), folderName: "S").message,
                       "They move into folders by app or site inside “S”, with their names unchanged. Nothing is uploaded.",
                       "no count sentence at 0")
        let one = SortText.alert(for: plan(moves: 1, inPlace: 1, missing: 1, rule: .byTypeThenSource), folderName: "S")
        XCTAssertEqual(one.title, "Sort 1 screenshot into subfolders?")
        XCTAssertEqual(one.message, """
            It moves into a folder by type, then app or site inside “S”, with its name unchanged. Nothing is uploaded.

            1 is already in the right folder.
            1 was moved or renamed in Finder and is left alone.
            """)
    }

    func testTheThreeNothingToSortAnswers() {
        let allInPlace = SortText.alert(for: plan(moves: 0, inPlace: 214), folderName: "Screenshots")
        XCTAssertEqual(allInPlace.title, "Nothing to sort")
        XCTAssertEqual(allInPlace.message, "All 214 screenshots in “Screenshots” are already in the right folder.")
        XCTAssertEqual(allInPlace.defaultButton, "OK")
        XCTAssertNil(allInPlace.cancelButton)
        XCTAssertFalse(allInPlace.asksToSort)

        XCTAssertEqual(SortText.alert(for: plan(moves: 0, inPlace: 208, missing: 6), folderName: "Screenshots").message,
                       "208 are already in the right folder. 6 were moved or renamed in Finder and are left alone.")
        XCTAssertEqual(SortText.alert(for: plan(moves: 0), folderName: "Screenshots").message,
                       "Shotkeeper hasn't put any screenshots in “Screenshots” yet.")
        XCTAssertEqual(SortText.alert(for: plan(moves: 0, inPlace: 1), folderName: "S").message,
                       "The 1 screenshot in “S” is already in the right folder.")
    }

    func testProgressAndTheMenuWhileSorting() {
        XCTAssertEqual(SortText.progress(SortProgress(total: 180, done: 60)), "Sorting: 120 of 180 left")
        XCTAssertEqual(SortText.button, "Sort Existing Screenshots…")
        XCTAssertEqual(SortText.counting, "Counting screenshots…")
        XCTAssertEqual(SortText.stopItem, "Stop Sorting")

        let sorting = MenuText.status(queue: .idle, watchedFolderName: "Desktop", indexedCount: 214, sortingLeft: 120,
                                      now: now)
        XCTAssertEqual(sorting, MenuStatusSummary(dot: .green, headline: "Watching Desktop",
                                                  detail: "Sorting into subfolders: 120 left"))
        XCTAssertEqual(MenuText.status(queue: .idle, watchedFolderName: "Desktop", indexedCount: 214, readingTextLeft: 9,
                                       sortingLeft: 120, now: now).detail,
                       "Sorting into subfolders: 120 left", "the run the user just started wins over reading text")
        XCTAssertEqual(MenuText.status(queue: .processing(current: nil, remaining: 2), watchedFolderName: "Desktop",
                                       indexedCount: 214, sortingLeft: 120, now: now).detail,
                       "Processing: 3 left", "like reading text: shown instead of Idle only")
    }
}
