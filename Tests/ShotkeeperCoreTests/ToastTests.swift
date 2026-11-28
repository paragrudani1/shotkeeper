import XCTest
@testable import ShotkeeperCore

final class ToastBatcherTests: XCTestCase {
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    private func renamed(_ n: Int, id: UUID = UUID()) -> ScreenshotEvent {
        .processed(ProcessingReport(originalURL: URL(fileURLWithPath: "/d/Screenshot \(n).png"),
                                    outcome: .processed(finalURL: URL(fileURLWithPath: "/d/Title \(n).png"),
                                                        renamed: true, moved: false),
                                    undoRecordID: id))
    }

    private func skipped(_ n: Int, _ reason: SkipReason) -> ScreenshotEvent {
        .processed(ProcessingReport(originalURL: URL(fileURLWithPath: "/d/Screenshot \(n).png"), outcome: .skipped(reason)))
    }

    private func at(_ seconds: Double) -> Date { t0.addingTimeInterval(seconds) }

    func testSingleRenameGivesARenamedToast() throws {
        var batcher = ToastBatcher()
        let id = UUID()
        guard case .renamed(let toast)? = batcher.record(renamed(1, id: id), at: t0) else { return XCTFail() }
        XCTAssertEqual(toast.label, "Renamed")
        XCTAssertEqual(toast.name, "Title 1")
        XCTAssertEqual(toast.subline, "was: Screenshot 1")
        XCTAssertEqual(toast.undoRecordIDs, [id])
        XCTAssertEqual(toast.undoTitle, "Undo")
        XCTAssertEqual(toast.editTitle, "Edit name")
    }

    func testFourthFileWithinTenSecondsTurnsIntoOneSummaryCountingAllFour() {
        var batcher = ToastBatcher()
        let ids = (0..<5).map { _ in UUID() }
        for n in 0..<3 {
            guard case .renamed? = batcher.record(renamed(n, id: ids[n]), at: at(Double(n) * 3)) else {
                return XCTFail("the first three are single toasts")
            }
        }
        guard case .batch(let summary)? = batcher.record(renamed(3, id: ids[3]), at: at(9.5)) else { return XCTFail() }
        XCTAssertEqual(summary.renamedCount, 4)
        XCTAssertEqual(summary.title, "Renamed 4 screenshots")
        XCTAssertNil(summary.subline)
        XCTAssertEqual(summary.undoRecordIDs, Array(ids[0..<4]))
        XCTAssertEqual(summary.thumbnailPaths, ["/d/Title 1.png", "/d/Title 2.png", "/d/Title 3.png"])
        XCTAssertEqual(summary.primaryTitle, "View in Search")
        XCTAssertEqual(summary.undoTitle, "Undo All")

        // The burst continues while files keep arriving within 10 s of the previous one.
        guard case .batch(let more)? = batcher.record(renamed(4, id: ids[4]), at: at(19)) else { return XCTFail() }
        XCTAssertEqual(more.renamedCount, 5)
        XCTAssertEqual(more.undoRecordIDs, ids)

        // A gap of more than 10 s ends it.
        guard case .renamed? = batcher.record(renamed(5), at: at(30)) else { return XCTFail("burst over") }
    }

    func testSlowFilesStaySingleToasts() {
        var batcher = ToastBatcher()
        for n in 0..<6 {
            guard case .renamed? = batcher.record(renamed(n), at: at(Double(n) * 4)) else {
                return XCTFail("only 3 files fit in any 10 s window at this pace (file \(n))")
            }
        }
    }

    func testExcludedFilesCountTowardsTheBurstAndTheSubline() {
        var batcher = ToastBatcher()
        let rule = ExcludeRules.Rule(.filenameContains, "bank")
        XCTAssertNil(batcher.record(skipped(0, .excluded(rule)), at: t0), "a lone excluded file shows nothing")
        _ = batcher.record(renamed(1), at: at(1))
        XCTAssertNil(batcher.record(skipped(2, .excluded(rule)), at: at(2)))
        guard case .batch(let summary)? = batcher.record(renamed(3), at: at(3)) else { return XCTFail() }
        XCTAssertEqual(summary.renamedCount, 2)
        XCTAssertEqual(summary.excludedCount, 2)
        XCTAssertEqual(summary.title, "Renamed 2 screenshots")
        XCTAssertEqual(summary.subline, "2 skipped by your exclude rules")
    }

    func testIgnoredOutcomesShowNothingAndDoNotCount() {
        var batcher = ToastBatcher()
        let keptName = ScreenshotEvent.processed(ProcessingReport(
            originalURL: URL(fileURLWithPath: "/d/a.png"),
            outcome: .processed(finalURL: URL(fileURLWithPath: "/d/a.png"), renamed: false, moved: false)))
        let ignored: [ScreenshotEvent] = [keptName, skipped(1, .alreadyIndexed), skipped(2, .missing),
                                          skipped(3, .restoredByUndo), skipped(4, .paused(until: at(60)))]
        for (n, event) in ignored.enumerated() { XCTAssertNil(batcher.record(event, at: at(Double(n)))) }
        guard case .renamed? = batcher.record(renamed(9), at: at(5)) else { return XCTFail("still a single toast") }
    }

    func testMoveOnlyIsLabelledMoved() {
        var batcher = ToastBatcher()
        let event = ScreenshotEvent.processed(ProcessingReport(
            originalURL: URL(fileURLWithPath: "/d/Screenshot.png"),
            outcome: .processed(finalURL: URL(fileURLWithPath: "/o/Screenshot.png"), renamed: false, moved: true)))
        guard case .renamed(let toast)? = batcher.record(event, at: t0) else { return XCTFail() }
        XCTAssertEqual(toast.label, "Moved")
    }

    func testASortedScreenshotSaysWhereItWent() {
        var batcher = ToastBatcher()
        let event = ScreenshotEvent.processed(ProcessingReport(
            originalURL: URL(fileURLWithPath: "/d/Screenshot.png"),
            outcome: .processed(finalURL: URL(fileURLWithPath: "/o/Chats/Slack/Standup.png"), renamed: true, moved: true),
            undoRecordID: UUID(), sortedInto: ["Chats", "Slack"]))
        guard case .renamed(let toast)? = batcher.record(event, at: t0) else { return XCTFail() }
        XCTAssertEqual(toast.label, "Sorted into Chats › Slack")
        XCTAssertEqual(toast.sortedInto, ["Chats", "Slack"])
    }

    func testExplicitRunIsOneSummaryHoweverSlowAndOtherFilesStaySingle() {
        var batcher = ToastBatcher()
        let runURLs = (0..<3).map { URL(fileURLWithPath: "/d/Screenshot \($0).png") }
        batcher.beginRun(runURLs)
        guard case .batch(let first)? = batcher.record(renamed(0), at: t0) else { return XCTFail() }
        XCTAssertEqual(first.title, "Renamed 1 screenshot")
        guard case .renamed? = batcher.record(renamed(7), at: at(1)) else { return XCTFail("not part of the run") }
        let rule = ExcludeRules.Rule(.filenameGlob, "*")
        guard case .batch(let second)? = batcher.record(skipped(1, .excluded(rule)), at: at(60)) else { return XCTFail() }
        XCTAssertEqual(second.excludedCount, 1)
        XCTAssertEqual(second.subline, "1 skipped by your exclude rules")
        guard case .batch(let last)? = batcher.record(renamed(2), at: at(120)) else { return XCTFail() }
        XCTAssertEqual(last.renamedCount, 2)
        // The run is over: the same path again is an ordinary single rename.
        guard case .renamed? = batcher.record(renamed(0), at: at(500)) else { return XCTFail("run finished") }
    }

    func testFailureGivesAnErrorToastAndFinishesItsRunItem() {
        var batcher = ToastBatcher()
        batcher.beginRun([URL(fileURLWithPath: "/d/Screenshot 0.png")])
        let problem = UserFacingProblem(message: "Cloudflare API token is not set", needsSettings: true)
        guard case .error(let toast)? = batcher.record(.failed(originalURL: URL(fileURLWithPath: "/d/Screenshot 0.png"),
                                                               problem: problem), at: t0) else { return XCTFail() }
        XCTAssertEqual(toast.title, "Could not rename: Cloudflare API token is not set")
        XCTAssertEqual(toast.fixTitle, "Fix Settings…")
        guard case .renamed? = batcher.record(renamed(0), at: at(1)) else { return XCTFail("run ended with the failure") }
        XCTAssertNil(ErrorToast(.undo, UserFacingProblem(message: "x")).fixTitle)
        XCTAssertEqual(ErrorToast(.undo, UserFacingProblem(message: "x")).title, "Could not undo: x")
    }
}

final class ToastTextTests: XCTestCase {
    func testSortedLabelAndVoiceOver() {
        let original = URL(fileURLWithPath: "/d/Screenshot 2026-11-28 at 09.12.00.png")
        let sorted = RenamedToast(originalURL: original,
                                  currentURL: URL(fileURLWithPath: "/o/Receipts/Invoice from Acme.png"),
                                  undoRecordIDs: [UUID()], sortedInto: ["Receipts"])
        XCTAssertEqual(sorted.label, "Sorted into Receipts")
        XCTAssertEqual(sorted.accessibilityLabel, "Renamed and sorted into Receipts: Invoice from Acme.")

        var keptName = sorted
        keptName.renamed = false
        keptName.currentURL = URL(fileURLWithPath: "/o/Receipts/Screenshot 2026-11-28 at 09.12.00.png")
        XCTAssertEqual(keptName.label, "Sorted into Receipts")
        XCTAssertEqual(keptName.accessibilityLabel, "Sorted into Receipts: Screenshot 2026-11-28 at 09.12.00.")

        // No subfolder (sorting off, or the fallback put it in the organized folder itself): today's labels.
        let plain = RenamedToast(originalURL: original, currentURL: URL(fileURLWithPath: "/o/Invoice from Acme.png"),
                                 undoRecordIDs: [])
        XCTAssertEqual(plain.label, "Renamed")
        XCTAssertEqual(plain.accessibilityLabel, "Renamed: Invoice from Acme.")
        var moved = plain
        moved.renamed = false
        XCTAssertEqual(moved.label, "Moved")
        XCTAssertEqual(moved.accessibilityLabel, "Moved: Invoice from Acme.")

        // "Edit name" keeps the place.
        XCTAssertEqual(sorted.edited(to: URL(fileURLWithPath: "/o/Receipts/Acme.png"), undoRecordID: nil).label,
                       "Sorted into Receipts")
    }

    func testEditedToastKeepsTheOriginalAndAppendsTheUndoRecord() {
        let first = UUID(), second = UUID()
        let toast = RenamedToast(originalURL: URL(fileURLWithPath: "/d/Screenshot 2026-11-21 at 16.24.11.png"),
                                 currentURL: URL(fileURLWithPath: "/d/Tweet.png"), undoRecordIDs: [first])
        let edited = toast.edited(to: URL(fileURLWithPath: "/d/Tweet semiconductor flashcards.png"), undoRecordID: second)
        XCTAssertEqual(edited.name, "Tweet semiconductor flashcards")
        XCTAssertEqual(edited.subline, "was: Screenshot 2026-11-21 at 16.24.11")
        XCTAssertEqual(edited.undoRecordIDs, [first, second])
        XCTAssertEqual(toast.edited(to: toast.currentURL, undoRecordID: nil).undoRecordIDs, [first])
    }

    func testRestoredWording() {
        let single = RestoredToast(restoredPaths: ["/d/Screenshot 2026-11-21 at 16.24.11.png"])
        XCTAssertEqual(single.label, "Original name restored")
        XCTAssertEqual(single.title, "Screenshot 2026-11-21 at 16.24.11")
        XCTAssertEqual(single.subline, "Shotkeeper will not rename this file again")

        let many = RestoredToast(restoredPaths: ["/a.png", "/b.png", "/c.png"])
        XCTAssertEqual(many.label, "Original names restored")
        XCTAssertEqual(many.title, "Restored 3 screenshots")
        XCTAssertEqual(many.subline, "Shotkeeper will not rename these files again")

        let partial = RestoredToast(restoredPaths: ["/a.png"], failedCount: 2)
        XCTAssertEqual(partial.title, "Restored 1 of 3 screenshots")
        XCTAssertEqual(partial.subline, "2 could not be restored: moved, renamed or name taken")
    }

    func testBatchSingular() {
        XCTAssertEqual(BatchToast(renamedCount: 1).title, "Renamed 1 screenshot")
        XCTAssertEqual(BatchToast(renamedCount: 37, excludedCount: 2).subline, "2 skipped by your exclude rules")
        XCTAssertFalse(BatchToast(renamedCount: 3).canUndo)
    }
}

final class ToastCountdownTests: XCTestCase {
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    func testRunsForFourSecondsThenExpires() {
        let countdown = ToastCountdown(startingAt: t0)
        XCTAssertEqual(countdown.duration, 4)
        XCTAssertEqual(countdown.fraction(at: t0), 1)
        XCTAssertEqual(countdown.fraction(at: t0.addingTimeInterval(1)), 0.75)
        XCTAssertFalse(countdown.isExpired(at: t0.addingTimeInterval(3.9)))
        XCTAssertTrue(countdown.isExpired(at: t0.addingTimeInterval(4)))
    }

    func testPauseStopsTheClockAndResumeContinues() {
        var countdown = ToastCountdown(startingAt: t0)
        countdown.pause(at: t0.addingTimeInterval(1))
        XCTAssertFalse(countdown.isRunning)
        XCTAssertFalse(countdown.isExpired(at: t0.addingTimeInterval(60)), "never expires while hovered or editing")
        XCTAssertEqual(countdown.remaining(at: t0.addingTimeInterval(60)), 3)
        countdown.resume(at: t0.addingTimeInterval(60))
        XCTAssertEqual(countdown.remaining(at: t0.addingTimeInterval(61)), 2)
        XCTAssertTrue(countdown.isExpired(at: t0.addingTimeInterval(63)))
    }

    func testResumeLeavesAtLeastTheMinimum() {
        var countdown = ToastCountdown(startingAt: t0)
        countdown.pause(at: t0.addingTimeInterval(3.9))
        countdown.resume(at: t0.addingTimeInterval(10))
        XCTAssertEqual(countdown.remaining(at: t0.addingTimeInterval(10)), ToastCountdown.minimumAfterResume, accuracy: 0.0001)
        countdown.pause(at: t0.addingTimeInterval(10))
        countdown.pause(at: t0.addingTimeInterval(11))
        XCTAssertEqual(countdown.remaining(at: t0.addingTimeInterval(11)), 1.5, accuracy: 0.0001, "double pause is harmless")
    }
}

/// Analyze Again finished while the search panel was hidden (wave 2 ticket 08, design §7).
final class AnalyzedAgainToastTests: XCTestCase {
    private let before = IndexedScreenshot.testRow("/Users/parag/Desktop/Settings window dialog.png") { $0.id = 7 }

    private func toast(_ outcome: ReanalysisOutcome, undo: UUID? = nil) -> ToastContent {
        .analyzedAgain(rowID: 7, .finished(ReanalysisReport(outcome: outcome, before: before, undoRecordID: undo)))
    }

    func testRenamedSaysWasAndOffersUndoAndEditName() throws {
        let id = UUID()
        guard case .renamed(let renamed) = toast(.updated(
            finalURL: URL(fileURLWithPath: "/Users/parag/Desktop/Invoice from Acme.png"), renamed: true, moved: false,
            titleKept: nil, suggestedTitle: nil), undo: id) else { return XCTFail("not a rename toast") }
        XCTAssertEqual(renamed.label, "Analyzed again")
        XCTAssertEqual(renamed.name, "Invoice from Acme")
        XCTAssertEqual(renamed.subline, "was: Settings window dialog")
        XCTAssertEqual(renamed.undoRecordIDs, [id])
        XCTAssertTrue(renamed.canUndo)
        XCTAssertTrue(renamed.canEditName)
        XCTAssertNil(renamed.suggestedTitle)
        XCTAssertEqual(renamed.accessibilityLabel, "Analyzed again. Renamed to Invoice from Acme.")
        XCTAssertEqual(ToastContent.renamed(renamed).announcement, "Analyzed again. Renamed to Invoice from Acme.")
    }

    func testRenamedAndMovedNamesTheFolder() throws {
        guard case .renamed(let renamed) = toast(.updated(
            finalURL: URL(fileURLWithPath: "/Users/parag/Pictures/Screenshots/Receipts/Invoice from Acme.png"),
            renamed: true, moved: true, titleKept: nil, suggestedTitle: nil), undo: UUID()) else { return XCTFail() }
        XCTAssertEqual(renamed.label, "Analyzed again, now in Receipts")
    }

    func testKeptYourNameOffersUseThisNameOnly() throws {
        guard case .renamed(let kept) = toast(.updated(
            finalURL: URL(fileURLWithPath: "/Users/parag/Desktop/Acme March.png"), renamed: false, moved: false,
            titleKept: .yourName, suggestedTitle: "Acme invoice for November")) else { return XCTFail() }
        XCTAssertEqual(kept.label, "Analyzed again")
        XCTAssertEqual(kept.name, "Acme March")
        XCTAssertEqual(kept.subline, "Kept your name. Suggested: “Acme invoice for November”")
        XCTAssertEqual(kept.suggestedTitle, "Acme invoice for November")
        XCTAssertEqual(kept.useSuggestedNameTitle, "Use This Name")
        XCTAssertFalse(kept.canUndo)
        XCTAssertFalse(kept.canEditName)
        XCTAssertEqual(kept.analyzedAgain?.rowID, 7)

        let renamed = kept.edited(to: URL(fileURLWithPath: "/Users/parag/Desktop/Acme invoice for November.png"),
                                  undoRecordID: UUID())
        XCTAssertNil(renamed.analyzedAgain, "after Use This Name it is an ordinary rename confirmation")
        XCTAssertEqual(renamed.label, "Renamed")
    }

    func testKeptByRuleSameTitleAndRestoredHaveNoButtons() throws {
        let current = URL(fileURLWithPath: "/Users/parag/Desktop/Settings window dialog.png")
        let cases: [(TitleKeptReason?, String)] = [
            (.lowConfidence, "The name stays: the new title is a low-confidence guess."),
            (.renameOff, "The name stays: renaming is off in Settings."),
            (nil, "The title is the same as before."),
            (.restoredByUndo, "Kept the original name because you restored it with Undo."),
        ]
        for (reason, subline) in cases {
            guard case .renamed(let kept) = toast(.updated(finalURL: current, renamed: false, moved: false,
                                                           titleKept: reason, suggestedTitle: nil)) else { return XCTFail() }
            XCTAssertEqual(kept.subline, subline)
            XCTAssertFalse(kept.canUndo)
            XCTAssertFalse(kept.canEditName)
            XCTAssertNil(kept.suggestedTitle)
        }
    }

    func testRefusalsFailuresAndDropsAreErrorToasts() {
        XCTAssertEqual(toast(.refused(.missing)), .error(ErrorToast(.notAnalyzed, UserFacingProblem(
            message: "this file is no longer there. It was moved or deleted after it was indexed"))))
        if case .error(let error) = toast(.refused(.missing)) {
            XCTAssertEqual(error.title,
                           "Not analyzed: this file is no longer there. It was moved or deleted after it was indexed.")
        }
        if case .error(let error) = toast(.skipped(.awaitingConsent)) {
            XCTAssertEqual(error.title, "The destination changed. Analyze again.")
            XCTAssertNil(error.fixTitle)
        } else { XCTFail() }
        let failed = ToastContent.analyzedAgain(rowID: 7, .failed(UserFacingProblem(
            message: "Cloudflare API token was rejected", needsSettings: true)))
        if case .error(let error) = failed {
            XCTAssertEqual(error.title,
                           "Could not analyze again: Cloudflare API token was rejected. The screenshot is unchanged.")
            XCTAssertEqual(error.fixTitle, "Fix Settings…")
        } else { XCTFail() }
    }

    /// Not saved (review of PR #45): never "no longer there". Renamed by this run: Undo through the run's record.
    func testNotSavedToastsSayTheFileIsThereAndOfferUndoWhenItMoved() throws {
        let id = UUID()
        let movedTo = URL(fileURLWithPath: "/Users/parag/Desktop/Settings Dialog.png")
        guard case .renamed(let moved) = toast(.notSaved(movedTo: movedTo, renamed: true, moved: false), undo: id)
        else { return XCTFail("not the rename toast") }
        XCTAssertEqual(moved.label, "Analysis not saved")
        XCTAssertEqual(moved.name, "Settings Dialog")
        XCTAssertEqual(moved.subline, "The screenshot changed while it was analyzed. It was renamed to “Settings "
                       + "Dialog”, but its description and tags were not updated.")
        XCTAssertEqual(moved.undoRecordIDs, [id])
        XCTAssertTrue(moved.canUndo)
        XCTAssertFalse(moved.canEditName)
        XCTAssertNil(moved.suggestedTitle)
        XCTAssertEqual(moved.accessibilityLabel, "Analysis not saved. \(moved.subline)")
        XCTAssertTrue(ToastContent.renamed(moved).showsWhenRenameToastsAreOff)

        let stayed = toast(.notSaved(movedTo: nil, renamed: false, moved: false))
        guard case .error(let error) = stayed else { return XCTFail("not an error toast") }
        XCTAssertEqual(error.title, "Not saved: the screenshot changed while it was analyzed. Nothing was updated. "
                       + "Analyze again to try once more.")
        XCTAssertNil(error.fixTitle)
        XCTAssertTrue(stayed.showsWhenRenameToastsAreOff)
    }

    /// Design §7, polish departure 6: the user asked for this one screenshot, so the answer shows even with "Show a
    /// toast after each rename" off. An ordinary rename confirmation still follows the setting.
    func testAnalyzedAgainToastsShowEvenWithRenameToastsOff() {
        let kept = toast(.updated(finalURL: URL(fileURLWithPath: before.path), renamed: false, moved: false,
                                  titleKept: .renameOff, suggestedTitle: nil))
        XCTAssertTrue(kept.showsWhenRenameToastsAreOff)
        XCTAssertTrue(toast(.refused(.missing)).showsWhenRenameToastsAreOff)
        let plain = ToastContent.renamed(RenamedToast(originalURL: URL(fileURLWithPath: "/a.png"),
                                                      currentURL: URL(fileURLWithPath: "/b.png"), undoRecordIDs: []))
        XCTAssertFalse(plain.showsWhenRenameToastsAreOff)
    }
}
