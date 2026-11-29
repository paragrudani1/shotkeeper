import Foundation
import ShotkeeperCore

/// What `FileActions` reports back to the coordinator (the menu message, recents, the toast).
@MainActor
protocol FileActionsHost: AnyObject {
    /// The menu's last message (an error that the menu shows for 30 s).
    var lastMessage: String? { get set }
    /// An action worked: a stale error in the menu goes away.
    func clearMessageAfterSuccess()
    /// Re-reads the menu's recents, the "Undo: <title>" target and the index count.
    func refreshHistory()
    /// Shows a toast, or the menu message when rename toasts are off (a sort's toasts and errors show either way).
    func showToast(_ content: ToastContent)
}

/// Changes to a user's file after it was processed: undo (menu and toast) and the toast's "Edit name". Every change
/// goes through `ScreenshotProcessor`, which uses `FileOrganizer` and writes the undo record (CODING_STANDARDS #1).
///
/// Features that act on processed files (sort into subfolders, move to the Bin, analyze again) add their action
/// here, in a `FileActions+<Feature>.swift` file, instead of in `AppCoordinator`.
@MainActor
final class FileActions {
    /// Set by the coordinator once the index opened; nil when it did not (every action then reports that).
    /// Assigned exactly once, in `AppCoordinator.openStorage()`: it cannot go through `init` because the coordinator
    /// must initialize this stored `let` before it may call its own methods, and the processor comes from one of them.
    /// Nothing reassigns it afterwards.
    var processor: ScreenshotProcessor? {
        didSet {
            sorting.processor = processor
            cleanUp.processor = processor
        }
    }
    weak var host: (any FileActionsHost)? {
        didSet {
            sorting.host = host
            cleanUp.host = host
        }
    }
    /// "Sort Existing Screenshots…" (`FileActions+Subfolders.swift`; observable for Settings and the menu).
    let sorting = SortExistingRun()
    /// The Clean Up window's check, ticks and Keep choices (`FileActions+CleanUp.swift`; observable for the window).
    let cleanUp = CleanUpCheck()
    /// Analyze Again's settings, request issuer and queue (`FileActions+Retitle.swift`); the coordinator.
    weak var analyzeAgainHost: (any AnalyzeAgainHost)?

    static let indexNotOpen = UserFacingProblem(message: "the index is not open")

    init() {
        // The Clean Up window's Undo All and ⌘Z are the toast's and the menu's actions (clean-up design §5.6, §10).
        cleanUp.undo = { [weak self] ids in
            guard let self else { return }
            self.host?.showToast(self.undo(ids: ids))
        }
        cleanUp.undoLast = { [weak self] in self?.undoLast() }
    }

    /// No Undo while a run moves files (a sort, or a clean-up Move to Trash): it would take back part of the run while
    /// the run goes on. The menu disables its row then; the run's one Undo All comes after it.
    var isRunGoing: Bool { sorting.progress != nil || cleanUp.state.isMoving }

    /// The menu's Undo (⌘Z): the most recent rename or move ("Undo: <title>", "Undo Move: <title>"), or the whole
    /// last batch in one action: a sort ("Undo Sort: 180 screenshots") or a clean-up Move to Trash ("Undo Move to
    /// Trash: 12 screenshots"). Shows the "restored" or "Moved back" toast. Does nothing while a sort or a Move to
    /// Trash runs (`isRunGoing`; the menu disables the row then).
    func undoLast() {
        guard let processor, !isRunGoing else { return }
        let fromTrash = processor.lastUndoAction()?.kind == .trash
        do {
            let result = try processor.undoLastAction()
            host?.refreshHistory()
            guard !result.restored.isEmpty else {
                // A clean-up batch says why per file (ticket 09, design §8 "Can't move back"), as an error toast.
                if fromTrash {
                    host?.showToast(.error(MoveBackText.errorToast(result.failures)))
                    return
                }
                host?.lastMessage = "Cannot undo: \(RestoredToast.nothingUndone(fromTrash: fromTrash))."
                return
            }
            host?.clearMessageAfterSuccess()
            host?.showToast(.restored(RestoredToast(restored: result.restored, failedCount: result.failed.count,
                                                    backInSearch: result.backInSearch, failures: result.failures)))
            noteMovedBack(result.restored)
        } catch {
            host?.lastMessage = StatusText.describe(error)
        }
    }

    /// The toast's Undo / Undo All. Returns the toast to show next. Records of a clean-up run always go through
    /// `undo(ids:)`, even one, so a failure comes back with its reason (`MoveBackText`, clean-up ticket 09).
    func undo(ids: [UUID]) -> ToastContent {
        guard let processor else { return .error(ErrorToast(.undo, Self.indexNotOpen)) }
        defer { host?.refreshHistory() }
        let fromTrash = processor.undoKinds(of: ids) == [.trash]
        if ids.count == 1 && !fromTrash {
            do {
                let record = try processor.undo(id: ids[0])
                host?.clearMessageAfterSuccess()
                noteMovedBack([record])
                return .restored(RestoredToast(restored: [record]))
            } catch {
                return .error(ErrorToast(.undo, UserFacingError.problem(for: error)))
            }
        }
        let result = processor.undo(ids: ids)
        if result.restored.isEmpty {
            if fromTrash { return .error(MoveBackText.errorToast(result.failures)) }
            return .error(ErrorToast(.undo, UserFacingProblem(message: RestoredToast.nothingUndone(fromTrash: false))))
        }
        host?.clearMessageAfterSuccess()
        noteMovedBack(result.restored)
        return .restored(RestoredToast(restored: result.restored, failedCount: result.failed.count,
                                       backInSearch: result.backInSearch, failures: result.failures))
    }

    /// Files a clean-up run moved to the Trash are back: the open Clean Up window says so and checks again.
    private func noteMovedBack(_ restored: [UndoRecord]) {
        let fromTrash = restored.filter { $0.kind == .trash }.count
        if fromTrash > 0 { cleanUp.movedBack(count: fromTrash) }
    }

    /// The toast's "Edit name": rename through the pipeline's rules, update the index, write an undo record.
    func rename(_ toast: RenamedToast, to name: String) -> Result<RenamedToast, UserFacingProblem> {
        guard let processor else { return .failure(Self.indexNotOpen) }
        do {
            let result = try processor.rename(toast.currentURL, to: name)
            processor.recordOpened(at: result.finalURL, after: .editName)
            host?.clearMessageAfterSuccess()
            host?.refreshHistory()
            return .success(toast.edited(to: result.finalURL, undoRecordID: result.undoRecordID))
        } catch {
            return .failure(UserFacingError.problem(for: error))
        }
    }

    /// The user did `action` with row `rowID` and it succeeded: records an open when the action counts as one
    /// (core `ScreenshotProcessor.recordOpened(rowID:after:)`, clean-up ticket 04). The search panel, the menu's
    /// Recent rows and Analyze Again's result come here; Edit name and Use This Name record in this type.
    func recordOpened(rowID: Int64, after action: ScreenshotAction) {
        processor?.recordOpened(rowID: rowID, after: action)
    }
}
