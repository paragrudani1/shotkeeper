import Foundation
import ShotkeeperCore

/// What Analyze Again needs from the coordinator: the settings and readiness at the click, the request issuer, the
/// queue, and where to record that a row was queued (`AnalyzeAgainTracker`). Its own protocol, so `FileActionsHost`
/// (and the test hosts implementing it) stay as they are.
@MainActor
protocol AnalyzeAgainHost: AnyObject {
    var settings: AppSettings { get }
    var readiness: BackendReadiness { get }
    var userUploadRequests: UserUploadRequests { get }
    var queue: ProcessingQueue? { get }
    /// The row was enqueued: it shows "Waiting to analyze…" until the queue's states and the result arrive.
    func analyzeAgainEnqueued(_ rowID: Int64)
    /// The queue ignored it: the same job was still finishing there (`AnalyzeAgainTracker.notEnqueued`).
    func analyzeAgainNotEnqueued(_ rowID: Int64)
}

/// Fix a title from the search window (wave 2 tickets 07–09). Edit name and Use This Name rename through
/// `ScreenshotProcessor.rename(rowID:to:asSuggestedTitle:)`: the sanitizer and the filename style, no-replace
/// "Name 2" through `FileOrganizer`, an undo record, the index row moved and its title marked (CODING_STANDARDS #1).
/// Analyze Again issues a `UserUploadRequest` and enqueues `.reanalyze(rowID:)` at the front of the queue.
extension FileActions {
    /// Edit name in the search panel. Renames row `rowID`'s file at the path the index has for it now (a sort may
    /// have moved it since the panel's last refresh; review of PR 42). The rename runs off the main actor (the panel
    /// shows a spinner only if it takes over 0.3 s); then the menu's "Undo: <new title>" follows it. Errors are thrown
    /// as they are, and the panel's core state turns them into readable lines (`SearchWindowState.finishEdit`).
    func renameFromSearch(rowID: Int64, to name: String) async throws -> ManualRenameResult {
        try await renameRow(rowID, to: name, asSuggestedTitle: false)
    }

    /// "Use This Name" in the panel's status line: the title Analyze Again suggested, marked as the model's again.
    func useSuggestedName(rowID: Int64, title: String) async throws -> ManualRenameResult {
        try await renameRow(rowID, to: title, asSuggestedTitle: true)
    }

    /// "Use This Name" in the hidden-panel toast (design §7). Returns the toast to show next (an ordinary rename).
    func useSuggestedName(_ toast: RenamedToast) -> Result<RenamedToast, UserFacingProblem> {
        guard let processor else { return .failure(Self.indexNotOpen) }
        guard let rowID = toast.analyzedAgain?.rowID, let title = toast.suggestedTitle else {
            return .failure(UserFacingProblem(message: "there is no suggested name"))
        }
        do {
            let result = try processor.rename(rowID: rowID, to: title, asSuggestedTitle: true)
            processor.recordOpened(rowID: rowID, after: .editName)
            host?.clearMessageAfterSuccess()
            host?.refreshHistory()
            return .success(toast.edited(to: result.finalURL, undoRecordID: result.undoRecordID))
        } catch {
            return .failure(UserFacingError.problem(for: error))
        }
    }

    private func renameRow(_ rowID: Int64, to name: String, asSuggestedTitle: Bool) async throws -> ManualRenameResult {
        guard let processor else { throw Self.indexNotOpen }
        let result = try await Task.detached {
            try processor.rename(rowID: rowID, to: name, asSuggestedTitle: asSuggestedTitle)
        }.value
        processor.recordOpened(rowID: rowID, after: .editName)
        host?.clearMessageAfterSuccess()
        host?.refreshHistory()
        return result
    }

    /// Analyze Again on row `rowID` (✦, ⇧⌘E), after the panel's core state found it available, or after the consent
    /// card's Allow granted the destination through Settings' path (ticket 09). Issues the request
    /// for the destination selected NOW, only if it is allowed now (`UserUploadRequests.request(forSelectedIn:madeIn:)`
    /// reads the grant with `UploadConsent.grant(for:in:)`), with the current generation, and enqueues the job at the
    /// front (ahead of a Process Existing run). Returns nil when queued, else why not (nothing is queued or sent).
    /// `UploadConsent.decide` still decides on the job's own snapshot right before `analyze`.
    func analyzeAgain(rowID: Int64) -> String? {
        guard processor != nil, let host = analyzeAgainHost, let queue = host.queue else {
            return Self.indexNotOpen.message
        }
        guard host.readiness == .ready else {
            return BackendGate.reason(for: host.readiness) ?? BackendGate.consentReason
        }
        let requests = host.userUploadRequests
        guard let request = requests.request(forSelectedIn: host.settings, madeIn: requests.generation) else {
            return BackendGate.consentReason
        }
        host.analyzeAgainEnqueued(rowID)
        Task { [weak host] in
            // A press right after a result, while the queue still holds the finished job, is ignored there (review
            // of PR #45): take it back instead of reporting the job as stopped.
            let accepted = await queue.enqueue(.reanalyze(rowID: rowID), atFront: true, userRequest: request)
            if !accepted { host?.analyzeAgainNotEnqueued(rowID) }
        }
        return nil
    }

    /// "Undo" on the search panel's not-saved line: puts back the rename or move of an Analyze Again whose analysis
    /// was not saved, with its undo record (the index row follows, `ScreenshotProcessor.undo(id:)`). Returns where
    /// the file is now; then the menu's Undo history follows.
    func undoFromSearch(recordID: UUID) throws -> URL {
        guard let processor else { throw Self.indexNotOpen }
        defer { host?.refreshHistory() }
        let record = try processor.undo(id: recordID)
        host?.clearMessageAfterSuccess()
        return URL(fileURLWithPath: record.from)
    }
}
