import AppKit
import ShotkeeperCore
import SwiftUI
import XCTest
@testable import Shotkeeper

/// The rename toast (UI polish PR 1a). Each entry is rendered light and dark by `ToastSnapshotsTests`.
/// Add a state with ONE line here (see `UISnapshotCatalog`).
@MainActor
enum ToastSnapshots {
    static var all: [UISnapshot] {
        [
            UISnapshot("toast-renamed") { Fixtures.toast(.renamed(Fixtures.renamed)) },
            UISnapshot("toast-renamed-long-name") { Fixtures.toast(.renamed(Fixtures.renamedLong)) },
            UISnapshot("toast-sorted") { Fixtures.toast(.renamed(Fixtures.sorted)) },
            UISnapshot("toast-editing") { Fixtures.toast(.renamed(Fixtures.renamed), editing: true) },
            UISnapshot("toast-editing-error") {
                Fixtures.toast(.renamed(Fixtures.renamed), editing: true,
                               problem: "That name cannot be used as a file name.", text: "...")
            },
            UISnapshot("toast-restored") { Fixtures.toast(.restored(RestoredToast(restoredPaths: [Fixtures.originalPath]))) },
            UISnapshot("toast-restored-all") {
                Fixtures.toast(.restored(RestoredToast(restoredPaths: Fixtures.batchPaths, failedCount: 2)))
            },
            UISnapshot("toast-batch") { Fixtures.toast(.batch(Fixtures.batch(excluded: 2))) },
            // Sort Existing Screenshots… (wave 2 ticket 05, design §7): finished, stopped, and undone.
            UISnapshot("toast-sort-batch") { Fixtures.toast(Fixtures.sortToast(SortReport(
                movedPaths: Fixtures.sortedPaths(180), undoRecordIDs: (0..<180).map { _ in UUID() }))) },
            UISnapshot("toast-sort-stopped") { Fixtures.toast(Fixtures.sortToast(SortReport(
                movedPaths: Fixtures.sortedPaths(60), undoRecordIDs: (0..<60).map { _ in UUID() }, stopped: true,
                left: 120))) },
            UISnapshot("toast-moved-back") {
                Fixtures.toast(.restored(RestoredToast(restored: [UndoRecord(
                    timestamp: Fixtures.now, from: "/Users/parag/Pictures/Screenshots/Invoice from Acme.png",
                    to: "/Users/parag/Pictures/Screenshots/Receipts/Invoice from Acme.png", batch: UUID())])))
            },
            // Clean-up ticket 07 (design §8): Move to Trash summaries and the "Moved back" toasts after Undo.
            UISnapshot("toast-trash-batch") { Fixtures.trashToast(moved: 12) },
            UISnapshot("toast-trash-one") { Fixtures.trashToast(moved: 1) },
            UISnapshot("toast-trash-left") {
                Fixtures.trashToast(moved: 11, left: [.init(path: "/x", reason: .changedSinceListed)])
            },
            UISnapshot("toast-trash-stopped") { Fixtures.trashToast(moved: 4, stoppedLeft: 8) },
            UISnapshot("toast-trash-none") {
                Fixtures.trashToast(moved: 0, left: (1...2).map { .init(path: "/\($0)", reason: .noTrashOnVolume) })
            },
            UISnapshot("toast-moved-back-trash") { Fixtures.toast(.restored(Fixtures.movedBackFromTrash(12))) },
            UISnapshot("toast-moved-back-partial") {
                Fixtures.toast(.restored(Fixtures.movedBackFromTrash(10, failed: 2)))
            },
            // Clean-up ticket 09 (design §8 "Can't move back"): the error toasts after an Undo that couldn't.
            UISnapshot("toast-cant-move-back-emptied") { Fixtures.cantMoveBack(.noLongerInTrash) },
            UISnapshot("toast-cant-move-back-name-taken") { Fixtures.cantMoveBack(.nameTaken) },
            UISnapshot("toast-cant-move-back-folder-gone") { Fixtures.cantMoveBack(.folderGone) },
            UISnapshot("toast-batch-no-skipped") { Fixtures.toast(.batch(Fixtures.batch(excluded: 0))) },
            // Analyze Again finished while the search panel was hidden (wave 2 ticket 08, design §7).
            UISnapshot("toast-analyzed-again") { Fixtures.toast(Fixtures.analyzedAgain(.updated(
                finalURL: URL(fileURLWithPath: "/Users/parag/Pictures/Screenshots/Receipts/Invoice from Acme Cloud Services.png"),
                renamed: true, moved: true, titleKept: nil, suggestedTitle: nil))) },
            UISnapshot("toast-analyzed-kept-your-name") { Fixtures.toast(Fixtures.analyzedAgain(.updated(
                finalURL: URL(fileURLWithPath: "/Users/parag/Desktop/Acme March.png"), renamed: false, moved: false,
                titleKept: .yourName, suggestedTitle: "Acme invoice for November"))) },
            UISnapshot("toast-error") {
                Fixtures.toast(.error(ErrorToast(.rename, UserFacingProblem(message: "Cloudflare API token is not set",
                                                                             needsSettings: true))))
            },
            UISnapshot("toast-error-openrouter-out-of-credits") {
                Fixtures.toast(.error(ErrorToast(.rename, UserFacingError.problem(
                    for: AnalyzerError.accountState(OpenRouterBackend.outOfCreditsText)))))
            },
            UISnapshot("toast-error-no-fix") {
                Fixtures.toast(.error(ErrorToast(.undo, UserFacingProblem(message: "another file now has the original name"))))
            },
        ]
    }
}

@MainActor
final class ToastSnapshotsTests: XCTestCase {
    func testRenderToastInLightAndDark() throws {
        try UISnapshotWriter.write(ToastSnapshots.all)
    }
}

@MainActor
extension Fixtures {
    static let originalPath = "/Users/parag/Desktop/Screenshot 2026-11-21 at 16.24.11.png"
    static let renamed = RenamedToast(originalURL: URL(fileURLWithPath: originalPath),
                                      currentURL: URL(fileURLWithPath: "/Users/parag/Desktop/Tweet semiconductor flashcards.png"),
                                      undoRecordIDs: [UUID()])
    static let renamedLong = RenamedToast(
        originalURL: URL(fileURLWithPath: originalPath),
        currentURL: URL(fileURLWithPath: "/Users/parag/Desktop/Invoice from Acme Cloud Services for November with VAT breakdown and payment link.png"),
        undoRecordIDs: [UUID()])
    /// Design §7: "Sorted into Receipts", a long name on two lines.
    static let sorted = RenamedToast(
        originalURL: URL(fileURLWithPath: "/Users/parag/Desktop/Screenshot 2026-11-28 at 09.12.44.png"),
        currentURL: URL(fileURLWithPath: "/Users/parag/Pictures/Screenshots/Receipts/Invoice from Acme Cloud Services for November.png"),
        undoRecordIDs: [UUID()], sortedInto: ["Receipts"])
    static let batchPaths = (1...3).map { "/Users/parag/Desktop/Batch item \($0).png" }

    /// An Analyze Again result as the hidden-panel toast shows it (`ToastContent.analyzedAgain`).
    static func analyzedAgain(_ outcome: ReanalysisOutcome) -> ToastContent {
        var before = IndexedScreenshot(path: "/Users/parag/Desktop/Settings window dialog.png",
                                       originalFilename: "Screenshot 2026-11-21 at 16.24.11.png", contentHash: "h")
        before.id = 2
        var undo: UUID?
        if case .updated(_, let renamed, let moved, _, _) = outcome, renamed || moved { undo = UUID() }
        return .analyzedAgain(rowID: 2, .finished(ReanalysisReport(outcome: outcome, before: before, undoRecordID: undo)))
    }

    static func sortedPaths(_ count: Int) -> [String] {
        (1...count).map { "/Users/parag/Pictures/Screenshots/Receipts/Sorted item \($0).png" }
    }

    /// The sort's summary toast as the app shows it (`SortText.toast(for:)`).
    static func sortToast(_ report: SortReport) -> ToastContent {
        SortText.toast(for: report) ?? .error(ErrorToast(.sort, UserFacingProblem(message: "fixture has no toast")))
    }

    /// A Move to Trash run's toast as the app shows it (`TrashText.toast`).
    static func trashToast(moved: Int, left: [TrashReport.Left] = [], stoppedLeft: Int? = nil) -> some View {
        let names = ["Invoice from Acme Cloud Services", "Boarding pass for flight to Lisbon", "Slack thread about the launch plan"]
        let files = (0..<moved).map { n in
            TrashReport.Moved(from: "/Users/parag/Desktop/\(names[n % 3]) \(n).png",
                              trashPath: "/Users/parag/.Trash/\(names[n % 3]) \(n).png", size: 2_400_000,
                              title: names[n % 3], undoRecordID: UUID())
        }
        let report = TrashReport(dryRun: false, moved: files, left: left, stopped: stoppedLeft != nil,
                                 notTried: (0..<(stoppedLeft ?? 0)).map { "/Users/parag/Desktop/left \($0).png" },
                                 batch: UUID())
        return toast(TrashText.toast(report) ?? .error(ErrorToast(.trash, UserFacingProblem(message: "no toast"))))
    }

    /// A one-file Undo of a clean-up run that couldn't put the file back, as the app shows it (`MoveBackText`).
    static func cantMoveBack(_ reason: MoveBackFailure) -> some View {
        let record = UndoRecord(kind: .trash, timestamp: now, from: "/Users/parag/Desktop/Receipts/Invoice from Acme.png",
                                to: "/Users/parag/.Trash/Invoice from Acme.png", batch: UUID())
        return toast(.error(MoveBackText.errorToast([UndoFailure(record: record, reason: reason)])))
    }

    /// "Moved back" after Undo All of a clean-up run.
    static func movedBackFromTrash(_ count: Int, failed: Int = 0) -> RestoredToast {
        let batch = UUID()
        let records = (0..<count).map { n in
            UndoRecord(kind: .trash, timestamp: now, from: "/Users/parag/Desktop/Copy \(n).png",
                       to: "/Users/parag/.Trash/Copy \(n).png", batch: batch)
        }
        return RestoredToast(restored: records, failedCount: failed, backInSearch: count)
    }

    static func batch(excluded: Int) -> BatchToast {
        BatchToast(renamedCount: 37, excludedCount: excluded, renamedPaths: batchPaths,
                   undoRecordIDs: (0..<37).map { _ in UUID() })
    }

    static func toast(_ content: ToastContent, editing: Bool = false, problem: String? = nil,
                      text: String? = nil) -> some View {
        var countdown = ToastCountdown(startingAt: Date().addingTimeInterval(-1.5))
        countdown.pause(at: Date())  // a frozen bar at ~62% so the PNG is stable
        let model = ToastModel(content: content, countdown: countdown)
        if editing, case .renamed(let toast) = content {
            model.isEditing = true
            model.editText = text ?? toast.name
            model.editProblem = problem
        }
        return ToastView(model: model, actions: .none, opaqueBackground: true)
    }
}
