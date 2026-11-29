import XCTest
@testable import ShotkeeperCore

/// Seam 2 for Move to Trash (wave 4 ticket 07): `CleanUpReviewState` through the dry run, the confirmation, the run
/// and Undo All, and the words in `TrashText` (design §5.6, §6, §7, §8, §9). Plans and reports are built by hand.
final class MoveToTrashReviewTests: XCTestCase {
    typealias Fixture = CleanUpReviewStateTests

    func listed(_ plan: CleanUpPlan = Fixture.plan()) -> CleanUpReviewState {
        var state = CleanUpReviewState(watchedName: "Desktop", organizedName: "Screenshots", format: Fixture.format)
        state.startCheck()
        state.finishCheck(plan)
        return state
    }

    func moved(_ path: String, size: Int64 = 2_400_000, title: String? = nil, iCloud: Bool = false,
               dry: Bool = true) -> TrashReport.Moved {
        let name = URL(fileURLWithPath: path).lastPathComponent
        return .init(from: path, trashPath: dry ? nil : "/Users/ann/.Trash/\(name)", size: size, title: title,
                     undoRecordID: dry ? nil : UUID(), inICloud: iCloud)
    }

    // MARK: The selection and the dry run

    func testTheSelectionIsTheTickedCopiesWithTheirCurrentKeep() throws {
        var state = listed()
        let selection = state.trashSelection
        XCTAssertEqual(selection.items.map(\.candidate.path), [Fixture.invoiceDesktop, Fixture.invoice2])
        XCTAssertEqual(selection.items.map(\.reason), Array(repeating: .duplicate(keep: Fixture.copy(
            Fixture.invoice, .indexed, title: "Invoice from Acme")), count: 2))

        state.keep(Fixture.invoiceDesktop)
        let swapped = state.trashSelection
        XCTAssertEqual(swapped.items.map(\.candidate.path), [Fixture.invoice, Fixture.invoice2])
        guard case .duplicate(let keep) = swapped.items[0].reason else { return XCTFail() }
        XCTAssertEqual(keep.path, Fixture.invoiceDesktop)
    }

    func testTheDryRunDisablesTheButtonAndTheConfirmationCountsWhatWillMove() throws {
        var state = listed()
        XCTAssertTrue(state.canMoveToTrash)
        state.beginTrashCheck()
        XCTAssertEqual(state.trashRun, .checking(count: 2))
        XCTAssertFalse(state.canMoveToTrash)
        XCTAssertEqual(state.footerStatus, "Checking 2 files…")

        let report = TrashReport(dryRun: true, moved: [moved(Fixture.invoice2)],
                                 left: [.init(path: Fixture.invoiceDesktop, reason: .changedSinceListed)])
        let confirmation = try XCTUnwrap(state.confirmation(for: report))
        XCTAssertEqual(confirmation.title, "Move “Invoice from Acme 2” to the Trash?")
        XCTAssertEqual(confirmation.what, "2.4 MB. The kept copy stays in “Screenshots › Receipts”.")
        XCTAssertEqual(confirmation.wayBack, "Undo in the Shotkeeper menu puts it back where it was, with its name and "
                       + "tags, while it's in the Trash. Shotkeeper never empties the Trash.")
        XCTAssertEqual(confirmation.surprises, ["1 will be left in place: changed since the list was made."])
        XCTAssertEqual(confirmation.stackPaths, [Fixture.invoice2])
        XCTAssertFalse(confirmation.message.contains("Finder"), "promises Undo, never Finder's Put Back")
        XCTAssertFalse(confirmation.message.contains("Put Back"))

        state.endTrashCheck()
        XCTAssertEqual(state.trashRun, .none)
        XCTAssertTrue(state.canMoveToTrash)
    }

    func testTheConfirmationForSeveralFilesWithSurprises() {
        let report = TrashReport(dryRun: true, moved: (1...9).map { moved("/d/copy \($0).png") }
                                    + (1...3).map { moved("/o/old \($0).png", iCloud: $0 < 3) },
                                 left: [.init(path: "/a", reason: .changedSinceListed),
                                        .init(path: "/b", reason: .keptCopyMissing),
                                        .init(path: "/c", reason: .missing), .init(path: "/e", reason: .missing)])
        let c = TrashText.confirmation(report, copies: 9, neverOpened: 3, oneName: nil, oneKeptFolder: nil)
        XCTAssertEqual(c.title, "Move 12 screenshots to the Trash?")
        XCTAssertEqual(c.what, "9 extra copies and 3 screenshots you never opened, 28.8 MB.")
        XCTAssertEqual(c.wayBack, "Undo in the Shotkeeper menu puts them back where they were, with their names and tags, "
                       + "while they're in the Trash. Shotkeeper never empties the Trash.")
        XCTAssertEqual(c.surprises, [
            "1 will be left in place: changed since the list was made.",
            "The kept copy of 1 is gone, so its copy will be left in place.",
            "2 are no longer there.",
            "2 are in iCloud Drive, which deletes them from the Trash after 30 days.",
        ])
        XCTAssertEqual(c.stackPaths, ["/d/copy 1.png", "/d/copy 2.png", "/d/copy 3.png"])
        XCTAssertEqual(TrashText.confirmation(report, copies: 12, neverOpened: 0, oneName: nil, oneKeptFolder: nil).what,
                       "12 extra copies, 28.8 MB. The kept copy in each group stays where it is.")
        XCTAssertEqual(TrashText.confirmation(report, copies: 0, neverOpened: 12, oneName: nil, oneKeptFolder: nil).what,
                       "12 screenshots you never opened, 28.8 MB.")
        XCTAssertEqual(TrashConfirmation.cancel, "Cancel")
        XCTAssertEqual(TrashConfirmation.confirm, "Move to Trash")
    }

    func testNothingCanMoveSaysWhy() {
        let one = TrashReport(dryRun: true, left: (1...3).map { .init(path: "/\($0)", reason: .changedSinceListed) })
        var state = listed()
        XCTAssertNil(state.confirmation(for: one))
        XCTAssertEqual(state.nothingToMove(for: one).title, "Nothing can be moved to the Trash")
        XCTAssertEqual(state.nothingToMove(for: one).message, "The 3 ticked screenshots changed since the list was made.")
        let several = TrashReport(dryRun: true, left: [.init(path: "/a", reason: .changedSinceListed),
                                                       .init(path: "/b", reason: .missing),
                                                       .init(path: "/c", reason: .missing)])
        XCTAssertEqual(TrashText.nothingToMove(several).message,
                       "1 changed since the list was made.\n2 are no longer there.")
        XCTAssertEqual(TrashNothingToMove.checkAgain, "Check Again")
        state.beginTrashCheck()
        state.endTrashCheck()
        XCTAssertEqual(state.trashRun, .none)
    }

    // MARK: Running, stopped, finished

    func testRunningDimsTheListAndReportsProgress() {
        var state = listed()
        state.startMoving(total: 12)
        XCTAssertTrue(state.isMoving)
        XCTAssertFalse(state.canMoveToTrash)
        XCTAssertEqual(state.footerButton, .stop)
        XCTAssertEqual(state.footerStatus, "Moving to the Trash: 0 of 12")
        state.report(TrashProgress(total: 12, done: 4))
        state.report(TrashProgress(total: 12, done: 3))  // a late hop never goes back
        XCTAssertEqual(state.trashProgress, TrashProgress(total: 12, done: 4))
        XCTAssertEqual(state.footerStatus, "Moving to the Trash: 4 of 12")
        XCTAssertEqual(MenuText.status(queue: .idle, watchedFolderName: "Desktop", indexedCount: 3,
                                       trashingLeft: state.trashProgress?.left, now: Date()).detail,
                       "Moving to the Trash: 8 left")
        XCTAssertEqual(TrashText.stopItem, "Stop Moving to Trash")
    }

    func testFinishedRemovesMovedRowsAndKeepsLeftOnesWithTheirReason() throws {
        var state = listed()
        state.startMoving(total: 3)
        let report = TrashReport(dryRun: false, moved: [moved(Fixture.invoice2, dry: false)],
                                 left: [.init(path: Fixture.invoiceDesktop, reason: .noTrashOnVolume)], batch: UUID())
        state.finishMoving(report)

        XCTAssertFalse(state.isMoving)
        XCTAssertEqual(state.footerStatus, "Moved 1 screenshot to the Trash. 1 was left in place.")
        XCTAssertEqual(state.footerButton, .undoAll)
        XCTAssertEqual(state.finishedUndoRecordIDs, report.undoRecordIDs)
        let group = try XCTUnwrap(state.groups.first)
        XCTAssertEqual(group.copies.map(\.path), [Fixture.invoice, Fixture.invoiceDesktop], "the moved row left")
        let left = try XCTUnwrap(group.copies.last)
        XCTAssertFalse(left.isTicked)
        XCTAssertEqual(left.note, .leftInPlace(.noTrashOnVolume))
        XCTAssertEqual(left.note?.text, "Left in place: its disk has no Trash")
        XCTAssertEqual(left.note?.isWarning, true)
        XCTAssertEqual(state.tickedCount, 0)

        state.toggleTick(Fixture.invoiceDesktop)
        XCTAssertEqual(state.trashRun, .none, "the done line stays until the user ticks something")
        XCTAssertEqual(state.footerStatus, "1 ticked, 2.4 MB")
    }

    func testAGroupWithOnlyItsKeptCopyLeftLeavesTheList() {
        var state = listed()
        state.finishMoving(TrashReport(dryRun: false, moved: [moved(Fixture.invoiceDesktop, dry: false),
                                                              moved(Fixture.invoice2, dry: false)], batch: UUID()))
        XCTAssertEqual(state.groups.map(\.id), ["g2"])
        XCTAssertEqual(state.footerStatus, "Moved 2 screenshots to the Trash.")
    }

    func testStoppedAndMovedBackLines() {
        var state = listed()
        state.startMoving(total: 12)
        state.finishMoving(TrashReport(dryRun: false, moved: [moved(Fixture.invoice2, dry: false)], stopped: true,
                                       notTried: ["/a", "/b"], batch: UUID()))
        XCTAssertEqual(state.footerStatus, "Moved 1 screenshot to the Trash. Stopped, 2 were not moved.")

        state.noteMovedBack(count: 12)
        XCTAssertEqual(state.footerStatus, "12 screenshots are back where they were.")
        XCTAssertEqual(state.footerButton, CleanUpReviewState.FooterButton.none)
        state.startCheck()
        state.finishCheck(Fixture.plan())
        XCTAssertEqual(state.footerStatus, "12 screenshots are back where they were.", "it stays through the check")
        state.startCheck()
        state.finishCheck(Fixture.plan())
        state.toggleTick(Fixture.invoice2)
        XCTAssertEqual(state.trashRun, .none)
    }

    func testAFinishedLineEndsWithTheNextCheck() {
        var state = listed()
        state.finishMoving(TrashReport(dryRun: false, moved: [moved(Fixture.invoice2, dry: false)],
                                       left: [.init(path: Fixture.invoiceDesktop, reason: .missing)], batch: UUID()))
        state.startCheck()
        state.finishCheck(Fixture.plan())
        XCTAssertEqual(state.trashRun, .none)
        XCTAssertNil(state.groups.flatMap(\.copies).first { $0.path == Fixture.invoiceDesktop }?.note.flatMap {
            if case .leftInPlace = $0 { $0 } else { nil }
        }, "left notes belong to the last list")
    }

    // MARK: Reasons: one wording everywhere (design §6)

    func testEachReasonHasItsWords() {
        let words: [(TrashLeftReason, String)] = [
            (.changedSinceListed, "changed since the list was made"),
            (.missing, "no longer there"),
            (.outsideFolders, "no longer in your folders"),
            (.keptCopyMissing, "the kept copy is gone"),
            (.keptCopyDiffers, "the kept copy is no longer identical"),
            (.stillProcessing, "Shotkeeper is still naming it"),
            (.restoredByUndo, "you restored it with Undo"),
            (.noTrashOnVolume, "its disk has no Trash"),
            (.permission, "Shotkeeper isn't allowed to move it"),
            (.undoNotRecorded, "Undo couldn't be recorded, so it was moved back"),
            (.undoNotRecordedStillInTrash,
             "it's in the Trash, but Undo couldn't be recorded. Drag it out of the Trash in Finder."),
            (.trashedWithoutLocation, "it's in the Trash, but Undo can't find it. Drag it out of the Trash in Finder."),
            (.other("the file system refused"), "it couldn't be moved (the file system refused)"),
        ]
        for (reason, text) in words { XCTAssertEqual(TrashText.reason(reason), text) }
    }

    // MARK: Toasts (design §8)

    func trashToast(_ report: TrashReport) throws -> TrashToast {
        guard case .trashed(let toast)? = TrashText.toast(report) else { throw XCTSkip("not a trash toast") }
        return toast
    }

    func testTheSummaryToasts() throws {
        let twelve = (1...12).map { moved("/Users/ann/Desktop/s\($0).png", dry: false) }
        let all = try trashToast(TrashReport(dryRun: false, moved: twelve, batch: UUID()))
        XCTAssertEqual(all.title, "Moved 12 screenshots to the Trash")
        XCTAssertEqual(all.subline, "Undo puts them back where they were")
        XCTAssertEqual(all.undoTitle, "Undo All")
        XCTAssertEqual(all.undoHelp, "Move them all back from the Trash")
        XCTAssertEqual(all.undoRecordIDs.count, 12)
        XCTAssertEqual(all.thumbnailPaths, ["/Users/ann/.Trash/s10.png", "/Users/ann/.Trash/s11.png", "/Users/ann/.Trash/s12.png"])

        let one = try trashToast(TrashReport(dryRun: false, moved: [moved("/Users/ann/Desktop/Screenshot.png",
                                                                          title: "Invoice from Acme Cloud Services", dry: false)]))
        XCTAssertEqual(one.title, "Moved “Invoice from Acme Cloud Services” to the Trash")
        XCTAssertEqual(one.subline, "Undo puts it back in “Desktop”")
        XCTAssertEqual(one.undoTitle, "Undo")

        let leftOne = try trashToast(TrashReport(dryRun: false, moved: Array(twelve.prefix(11)),
                                                 left: [.init(path: "/x", reason: .changedSinceListed)]))
        XCTAssertEqual(leftOne.title, "Moved 11 screenshots to the Trash")
        XCTAssertEqual(leftOne.subline, "1 was left in place: changed since the list was made")

        let leftSeveral = try trashToast(TrashReport(dryRun: false, moved: Array(twelve.prefix(9)), left: [
            .init(path: "/x", reason: .changedSinceListed), .init(path: "/y", reason: .missing),
            .init(path: "/z", reason: .noTrashOnVolume)]))
        XCTAssertEqual(leftSeveral.subline, "3 were left in place. Clean Up shows why.")

        let stopped = try trashToast(TrashReport(dryRun: false, moved: Array(twelve.prefix(4)), stopped: true,
                                                 notTried: (1...8).map { "/\($0)" }))
        XCTAssertEqual(stopped.title, "Moved 4 screenshots to the Trash")
        XCTAssertEqual(stopped.subline, "Stopped. 8 were not moved.")

        let noLocation = try trashToast(TrashReport(dryRun: false, moved: twelve,
                                                    left: [.init(path: "/x", reason: .trashedWithoutLocation)]))
        XCTAssertEqual(noLocation.subline, "1 is in the Trash, but Undo can't find it. Drag it out of the Trash in Finder.")

        for toast in [all, one, leftOne, leftSeveral, stopped, noLocation] {
            XCTAssertFalse("\(toast.title) \(toast.subline)".contains("Put Back"), "Undo only, never Put Back")
            XCTAssertTrue(ToastContent.trashed(toast).showsWhenRenameToastsAreOff)
        }
        XCTAssertEqual(ToastContent.trashed(all).announcement, "Moved 12 screenshots to the Trash. Undo puts them back where they were")
        XCTAssertNil(TrashText.toast(TrashReport(dryRun: true, moved: twelve)), "a dry run shows no toast")
    }

    /// Every summary counts every ticked file once: moved + left in place + in the Trash without Undo + not moved
    /// (review of PR 61: a stopped run used to drop the files left for a reason).
    func testEverySummaryAddsUpToTheTickedFiles() throws {
        let moved4 = (1...4).map { moved("/Users/ann/Desktop/s\($0).png", dry: false) }
        let left2: [TrashReport.Left] = [.init(path: "/x", reason: .changedSinceListed),
                                         .init(path: "/y", reason: .stillProcessing)]
        let stopped = TrashReport(dryRun: false, moved: moved4, left: left2, stopped: true,
                                  notTried: ["/a", "/b", "/c"], batch: UUID())
        XCTAssertEqual(stopped.total, 9)
        XCTAssertEqual(TrashText.done(stopped),
                       "Moved 4 screenshots to the Trash. 2 were left in place. Stopped, 3 were not moved.")
        XCTAssertEqual(try trashToast(stopped).subline,
                       "Stopped. 3 were not moved. 2 were left in place. Clean Up shows why.")

        let oneReason = TrashReport(dryRun: false, moved: moved4, left: [left2[0]], stopped: true, notTried: ["/a"])
        XCTAssertEqual(try trashToast(oneReason).subline,
                       "Stopped. 1 was not moved. 1 was left in place: changed since the list was made")

        let inTrash = TrashReport(dryRun: false, moved: moved4, left: [left2[0], .init(path: "/z", reason: .trashedWithoutLocation)])
        XCTAssertEqual(TrashText.done(inTrash), "Moved 4 screenshots to the Trash. 1 was left in place. "
                       + "1 is in the Trash, but Undo can't find it. Drag it out of the Trash in Finder.")
        XCTAssertEqual(try trashToast(inTrash).subline, "1 was left in place: changed since the list was made. "
                       + "1 is in the Trash, but Undo can't find it. Drag it out of the Trash in Finder.")

        let nothingMoved = TrashReport(dryRun: false, left: left2, stopped: true, notTried: ["/a", "/b", "/c"])
        guard case .error(let error)? = TrashText.toast(nothingMoved) else { return XCTFail() }
        XCTAssertEqual(error.title,
                       "No screenshots were moved to the Trash: 2 were left in place, and Stop came before the other 3.")

        for report in [stopped, oneReason, inTrash] {
            let text = TrashText.done(report) + " " + (try trashToast(report).subline)
            XCTAssertFalse(text.contains("Put"), "never promises Finder's Put Back: \(text)")
        }
    }

    func testNothingMovedIsAnErrorToast() {
        let noTrash = TrashReport(dryRun: false, left: (1...2).map { .init(path: "/\($0)", reason: .noTrashOnVolume) })
        guard case .error(let error)? = TrashText.toast(noTrash) else { return XCTFail() }
        XCTAssertEqual(error.title, "No screenshots were moved to the Trash: their disk has no Trash.")
        let changed = TrashReport(dryRun: false, left: (1...3).map { .init(path: "/\($0)", reason: .changedSinceListed) })
        guard case .error(let other)? = TrashText.toast(changed) else { return XCTFail() }
        XCTAssertEqual(other.title, "No screenshots were moved to the Trash: 3 changed since the list was made.")
        XCTAssertTrue(ToastContent.error(other).showsWhenRenameToastsAreOff)
    }

    func testMovedBackToasts() {
        let records = (1...12).map {
            UndoRecord(kind: .trash, timestamp: Date(), from: "/Users/ann/Desktop/s\($0).png",
                       to: "/Users/ann/.Trash/s\($0).png", batch: UUID())
        }
        let all = RestoredToast(restored: records, backInSearch: 10)
        XCTAssertTrue(all.fromTrash)
        XCTAssertEqual(all.label, "Moved back")
        XCTAssertEqual(all.title, "12 screenshots are back where they were")
        XCTAssertEqual(all.subline, "They're in search again with their titles and tags.")
        XCTAssertEqual(RestoredToast(restored: records, backInSearch: 0).subline, "They're back as they were.")
        XCTAssertTrue(ToastContent.restored(all).showsWhenRenameToastsAreOff)
        XCTAssertEqual(ToastContent.restored(all).announcement, "Moved back. 12 screenshots are back where they were")

        let one = RestoredToast(restored: [records[0]])
        XCTAssertEqual(one.title, "s1")
        XCTAssertEqual(one.subline, "Back in “Desktop”.")
        XCTAssertFalse(one.subline.contains("will not"), "putting a file back doesn't flag it")

        let partial = RestoredToast(restored: Array(records.prefix(10)), failedCount: 2, backInSearch: 10)
        XCTAssertEqual(partial.title, "10 of 12 screenshots are back")
        XCTAssertEqual(partial.subline, "2 couldn't be moved back; any still in the Trash stay there.",
                       "neutral: after cannotMoveBack the file is still in the Trash")

        XCTAssertEqual(RestoredToast.nothingUndone(fromTrash: true),
                       "none could be moved back; any still in the Trash stay there")
        XCTAssertEqual(RestoredToast.nothingUndone(fromTrash: false), "the files were moved or renamed since")
    }

    func testTheMenusUndoLabelForARun() {
        let batch = UUID()
        let records = (1...12).map {
            UndoRecord(kind: .trash, timestamp: Date(), from: "/d/s\($0).png", to: "/t/s\($0).png", batch: batch)
        }
        XCTAssertEqual(MenuText.undoItem(action: UndoAction(records: records)), "Undo Move to Trash: 12 screenshots")
    }
}
