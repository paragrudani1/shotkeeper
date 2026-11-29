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

/// An Undo is putting files back (`FileActions.startUndo`, `startUndoLast`). Observable for the menu and the Clean Up
/// window, which disable their Undo while it is set (clean-up design has no progress for an Undo, so a busy state).
@MainActor
@Observable
final class UndoActivity {
    var isRunning = false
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
            guard let task = self.startUndo(ids: ids) else { return self.cleanUp.beep() }  // one Undo at a time
            Task { @MainActor in self.host?.showToast(await task.value) }
        }
        cleanUp.undoLast = { [weak self] in _ = self?.startUndoLast() }
    }

    /// An Undo is putting files back (the menu's, a toast's, the Clean Up window's): observable, so the menu's Undo row
    /// and the window's Undo All and Move to Trash… are disabled meanwhile. Owned by the window's model, which reads it.
    var undoActivity: UndoActivity { cleanUp.undoActivity }
    /// The Undo running now (`startUndo`, `startUndoLast`), awaited by `finishForQuit`.
    private var undoTask: Task<Void, Never>?
    /// The app is quitting (`finishForQuit`): no new Undo starts.
    private var isQuitting = false

    /// No Undo while a run moves files (a sort, or a clean-up Move to Trash): it would take back part of the run while
    /// the run goes on. Nor while another Undo puts files back (final review of PR 65, S2). The menu disables its row
    /// then; the run's one Undo All comes after it.
    var isRunGoing: Bool { sorting.progress != nil || cleanUp.state.isMoving || undoActivity.isRunning }

    /// The menu's Undo (⌘Z): the most recent rename or move ("Undo: <title>", "Undo Move: <title>"), or the whole
    /// last batch in one action: a sort ("Undo Sort: 180 screenshots") or a clean-up Move to Trash ("Undo Move to
    /// Trash: 12 screenshots"). Shows the "restored" or "Moved back" toast. Does nothing while a sort, a Move to
    /// Trash or another Undo runs (`isRunGoing`; the menu disables the row then). Returns when the toast is shown.
    func undoLast() async {
        await startUndoLast()?.value
    }

    /// `undoLast()` started, or nil when it can't start (no index, a run or an Undo going on, quitting). The files
    /// move off the main actor (`undoLastAction()` costs an `lstat`, a rename, a log line and an index transaction per
    /// file, which froze the UI for a batch of thousands: final review of PR 65, S2); the toast and the menu's message
    /// come back on it. `undoActivity` is set from the call until the toast.
    @discardableResult
    func startUndoLast() -> Task<Void, Never>? {
        guard let processor, !isRunGoing, !isQuitting else { return nil }
        undoActivity.isRunning = true
        let task = Task { @MainActor in
            let (fromTrash, outcome) = await Task.detached {
                (processor.lastUndoAction()?.kind == .trash, Result { try processor.undoLastAction() })
            }.value
            self.undoEnded()
            self.showUndoLast(outcome, fromTrash: fromTrash)
        }
        undoTask = task
        return task
    }

    private func showUndoLast(_ outcome: Result<UndoBatchResult, any Error>, fromTrash: Bool) {
        switch outcome {
        case .success(let result):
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
        case .failure(let error):
            host?.lastMessage = StatusText.describe(error)
        }
    }

    /// The toast's Undo / Undo All. Returns the toast to show next, or nil when another Undo is still putting files
    /// back or the app is quitting (nothing happens then). Records of a clean-up run always go through `undo(ids:)`,
    /// even one, so a failure comes back with its reason (`MoveBackText`, clean-up ticket 09).
    func undo(ids: [UUID]) async -> ToastContent? {
        await startUndo(ids: ids)?.value
    }

    /// `undo(ids:)` started, or nil when another Undo runs or the app is quitting. A toast's Undo stays available
    /// during a sort or a Move to Trash run, as in wave 2; only one Undo runs at a time (final review of PR 65, S2).
    /// The files move off the main actor; the toast is built on it.
    func startUndo(ids: [UUID]) -> Task<ToastContent, Never>? {
        guard let processor else { return Task { () -> ToastContent in .error(ErrorToast(.undo, Self.indexNotOpen)) } }
        guard !undoActivity.isRunning, !isQuitting else { return nil }
        undoActivity.isRunning = true
        let task = Task { @MainActor () -> ToastContent in
            let outcome = await Task.detached { Self.undoFiles(ids, with: processor) }.value
            self.undoEnded()
            return self.toast(for: outcome)
        }
        undoTask = Task { _ = await task.value }
        return task
    }

    /// What `undo(ids:)` did, off the main actor: one move record alone, or a batch (and every clean-up record).
    private enum UndoOutcome: Sendable {
        case single(Result<UndoRecord, any Error>)
        case batch(UndoBatchResult, fromTrash: Bool)
    }

    private nonisolated static func undoFiles(_ ids: [UUID], with processor: ScreenshotProcessor) -> UndoOutcome {
        let fromTrash = processor.undoKinds(of: ids) == [.trash]
        if ids.count == 1 && !fromTrash { return .single(Result { try processor.undo(id: ids[0]) }) }
        return .batch(processor.undo(ids: ids), fromTrash: fromTrash)
    }

    private func toast(for outcome: UndoOutcome) -> ToastContent {
        switch outcome {
        case .single(.success(let record)):
            host?.clearMessageAfterSuccess()
            noteMovedBack([record])
            return .restored(RestoredToast(restored: [record]))
        case .single(.failure(let error)):
            return .error(ErrorToast(.undo, UserFacingError.problem(for: error)))
        case .batch(let result, let fromTrash):
            if result.restored.isEmpty {
                if fromTrash { return .error(MoveBackText.errorToast(result.failures)) }
                return .error(ErrorToast(.undo, UserFacingProblem(message: RestoredToast.nothingUndone(fromTrash: false))))
            }
            host?.clearMessageAfterSuccess()
            noteMovedBack(result.restored)
            return .restored(RestoredToast(restored: result.restored, failedCount: result.failed.count,
                                           backInSearch: result.backInSearch, failures: result.failures))
        }
    }

    /// An Undo's files are where it left them: the busy state ends and the menu reads the log again.
    private func undoEnded() {
        undoActivity.isRunning = false
        undoTask = nil
        host?.refreshHistory()
    }

    // MARK: Quitting (final review of PR 65, S4)

    /// Files are moving: a Move to Trash run, a sort, or an Undo. Quitting now waits for `finishForQuit`.
    var isMovingFiles: Bool { isRunGoing }

    /// Quit (the menu, ⌘Q, logout, Sparkle's install and relaunch) while files move: a Move to Trash run or a sort stops
    /// after the file in hand, which gets its undo record (core writes it right after the move, in the same
    /// synchronous step: `moveToTrash`, `sort`); an Undo can't stop mid-batch and runs to its end. Returns when all of
    /// them have, so the app never exits between a move and its record. Nothing new starts afterwards.
    func finishForQuit() async {
        isQuitting = true
        await sorting.finishForQuit()
        await cleanUp.finishForQuit()
        await undoTask?.value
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
