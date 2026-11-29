import AppKit
import ShotkeeperCore

/// The search panel's action set: what the buttons and keys do to the selected result. `SearchPanelController` maps
/// keys (core `SearchKeyMap`) to these; `SearchView` calls them through `SearchViewActions`. A new result action
/// (copy text, rename, analyze again, move to Bin) goes here, so it does not touch the panel's window and Quick Look code.
@MainActor
final class SearchResultActions {
    let model: SearchViewModel
    /// Hides the search panel (after Open and Reveal).
    var hidePanel: @MainActor () -> Void = {}
    /// Posts a VoiceOver announcement from the panel.
    var announce: @MainActor (String) -> Void = { _ in }
    /// Reads row `id` now, ahead of the queue (core `TextRecognitionRunner.readNow`, through the coordinator): Copy
    /// Text on a never-read row, and "Read text again". Returns whether the row is queued. The default reads nothing.
    var readText: @MainActor (Int64) async throws -> Bool = { _ in false }
    /// The last read request (tests await it).
    private(set) var readRequest: Task<Void, Never>?
    /// Renames index row `id`'s file (at the path the index has for it now) to a typed name:
    /// `FileActions.renameFromSearch` (`ScreenshotProcessor.rename(rowID:to:)`), set by the app delegate. The default
    /// renames nothing.
    var rename: @MainActor (Int64, String) async throws -> ManualRenameResult = { _, _ in throw FileActions.indexNotOpen }
    /// Use This Name: renames row `id` to the suggested title (`FileActions.useSuggestedName`). Set by the app delegate.
    var renameToSuggestion: @MainActor (Int64, String) async throws -> ManualRenameResult = { _, _ in
        throw FileActions.indexNotOpen
    }
    /// The last Use This Name (tests await it).
    private(set) var suggestedNameRequest: Task<Void, Never>?
    /// Whether Analyze Again can be offered now (`AppCoordinator.analyzeAgainAvailability`), read at each press and
    /// when the panel opens. The default offers nothing.
    var analyzeAgainAvailability: @MainActor () -> AnalyzeAgainAvailability = {
        .unavailable(reason: "the model is not ready yet")
    }
    /// Issues the request and enqueues row `id` (`FileActions.analyzeAgain(rowID:)`): nil when queued, else why not.
    var enqueueAnalyzeAgain: @MainActor (Int64) -> String? = { _ in FileActions.indexNotOpen.message }
    /// The consent card's Allow: grants the request through Settings' path (`AppCoordinator.allowUploads`, which
    /// calls `BackendGate.granting` and so grants nothing if the settings no longer match). Set by the app delegate;
    /// the default grants nothing.
    var grantConsent: @MainActor (ConsentRequest) -> Void = { _ in }
    /// "Fix Settings…" in a status line: Settings › Model. Set by the app delegate.
    var fixSettings: @MainActor () -> Void = {}
    /// "Undo" on a not-saved line: undoes that record and returns where the file is now
    /// (`FileActions.undoFromSearch(recordID:)`). Set by the app delegate.
    var undoRecord: @MainActor (UUID) throws -> URL = { _ in throw FileActions.indexNotOpen }
    /// The last rename (tests await it).
    private(set) var renameRequest: Task<Void, Never>?
    /// Records that the user opened row `id` (`FileActions.recordOpened(rowID:after:)`, core decides which actions
    /// count), called once per counted action, after it succeeded: Open, Reveal, Copy Image, Copy Text, Quick Look,
    /// a drag out. Edit name and Analyze Again record in `FileActions` and the coordinator. Set by the app delegate.
    var recordOpened: @MainActor (Int64, ScreenshotAction) -> Void = { _, _ in }
    /// Where Copy Image and Copy Text write (tests use a private one).
    var pasteboard: NSPasteboard = .general

    init(model: SearchViewModel) {
        self.model = model
        model.resultsApplied = { [weak self] in self?.resolveWaitingTextCopy() }
    }

    func open(_ url: URL) {
        guard fileStillExists(url) else { return }
        WorkspaceActions.open(url)
        opened(url, .open)
        hidePanel()
    }

    func reveal(_ url: URL) {
        guard fileStillExists(url) else { return }
        WorkspaceActions.reveal(url)
        opened(url, .reveal)
        hidePanel()
    }

    func copy(_ url: URL) {
        guard fileStillExists(url) else { return }
        guard WorkspaceActions.copyImage(url, to: pasteboard) else {
            report(SearchWindowState.copyFailedMessage)
            return
        }
        opened(url, .copyImage)
        model.showCopied()
        announce("Copied")
    }

    /// Quick Look opened on the selected result (Space or ⌘Y; `SearchPanelController`). Moving the selection while
    /// it shows is not an open.
    func quickLookOpened() {
        if let id = model.selected?.id { recordOpened(id, .quickLook) }
    }

    /// A result (row or preview image) was dragged out and the drop was accepted.
    func draggedOut(_ url: URL) {
        opened(url, .dragOut)
    }

    /// Records an open of the listed result at `url` (a click acts on the row clicked, which may not be selected).
    private func opened(_ url: URL, _ action: ScreenshotAction) {
        guard let id = model.state.items.first(where: { $0.path == url.path })?.id else { return }
        recordOpened(id, action)
    }

    /// ⇧⌘C, by the selection's text status (core `CopyTextOutcome`). A row still being read, or never read (read now),
    /// copies when its text arrives, unless the clipboard changed or the panel moved on (`resolveWaitingTextCopy`).
    /// Returns false when nothing is selected.
    @discardableResult
    func copyText() -> Bool {
        let outcome = model.requestCopyText(pasteboardChangeCount: pasteboard.changeCount)
        guard outcome != .notAvailable else { return false }
        perform(outcome)
        return true
    }

    /// A click on the Copy Text badge (or its VoiceOver action). "Read text again" re-reads the failed row ahead of
    /// the queue and copies nothing; every other badge does what ⇧⌘C does.
    func clickCopyTextBadge() {
        switch model.clickCopyTextBadge(pasteboardChangeCount: pasteboard.changeCount) {
        case .readAgain(let id):
            read(id)  // the badge turns to "Reading text…" on the mark's refresh
        case .copyText(let outcome):
            perform(outcome)
        }
    }

    /// After each refresh: a waiting Copy Text whose row has been read is performed or dropped (late-copy rule).
    func resolveWaitingTextCopy() {
        guard case .perform(let outcome)? = model.resolveWaitingTextCopy(pasteboardChangeCount: pasteboard.changeCount)
        else { return }  // still reading, nothing waiting, or dropped: nothing is written, the badge shows the row
        perform(outcome)
    }

    private func perform(_ outcome: CopyTextOutcome) {
        switch outcome {
        case .copy(let text):
            // The text goes to the pasteboard only; never into a log or a message.
            guard WorkspaceActions.copyText(text, to: pasteboard) else { return report(SearchWindowState.textFailedMessage) }
            if let id = model.selected?.id { recordOpened(id, .copyText) }  // a late copy is still for the selection
            model.showTextCopied()
            announce(SearchWindowState.Announcement.textCopied)
        case .noText:
            model.showNoText()
            announce(SearchWindowState.noTextMessage)
        case .failed:
            // ⇧⌘C shows why the row has no text; the badge ("Read text again") is what re-reads it.
            report(outcome.message ?? SearchWindowState.textFailedMessage)
        case .wait(let id):
            // Queued, maybe behind hundreds of rows from "Read Text in Existing Screenshots…": read it now, ahead of
            // them (story 36). That also takes it out of such a run, so Stop leaves it queued. The badge shows
            // "Reading text…"; the copy happens after the read's `.updated` refresh.
            prioritize(id)
        case .readFirst(let id):
            // Core recorded the wait; the copy happens after the read's refresh, under the late-copy rule.
            announce(SearchWindowState.Announcement.readingText)
            read(id)
        case .notAvailable:
            break
        }
    }

    /// Asks the runner to read row `id` now. A request the index could not store says the text could not be read; the
    /// error itself is not shown or logged. When the row is not queued (the request threw, or the runner returned
    /// false), a copy waiting for it is dropped, so a later read never copies after that.
    private func read(_ id: Int64) {
        let readText = readText
        readRequest = Task { [weak self] in
            do {
                if try await readText(id) { return }
                self?.model.cancelWaitingTextCopy(id: id)
            } catch {
                self?.model.cancelWaitingTextCopy(id: id)
                self?.report(SearchWindowState.textFailedMessage)
            }
        }
    }

    /// Moves an already queued row `id` to the front (`readText`). Its copy keeps waiting whatever the answer: the
    /// row is still queued, or was read meanwhile (the refresh copies). A run's Stop that puts the row back drops the
    /// copy through `readsCancelled(_:)`.
    private func prioritize(_ id: Int64) {
        let readText = readText
        readRequest = Task { _ = try? await readText(id) }
    }

    /// Rows whose read will not happen any more: "Stop Reading Text" put them back (`ExistingTextReading.stop()`). A
    /// Copy Text waiting for one of them is dropped, so it does not wait for ever. Other waiting copies are kept.
    func readsCancelled(_ ids: [Int64]) {
        for id in ids { model.cancelWaitingTextCopy(id: id) }
    }

    // MARK: Edit name (wave 2 ticket 07; core `SearchWindowState` decides, design §5.2)

    /// ⌘E or the ✎ button: the selected title becomes a field (it takes the focus, `SearchView`). Returns false when
    /// nothing opened (no selection).
    @discardableResult
    func editName() -> Bool {
        model.beginEditing()
    }

    /// ↩ or Save in the editor: renames the file, then shows the result: "✓ Renamed" (with a status line for a taken
    /// name), the error line in the editor, or the missing-file pill. Each result is announced.
    func saveName() {
        guard let commit = model.commitEdit() else { return }
        let rename = rename
        renameRequest = Task { [weak self] in
            let feedback: NameEditFeedback
            do {
                let result = try await rename(commit.rowID, commit.name)
                guard let self else { return }
                feedback = self.model.finishEdit(commit, renamed: result)
            } catch {
                guard let self else { return }
                feedback = self.model.finishEdit(commit, failed: error)
            }
            self?.perform(feedback)
        }
    }

    /// Esc (core's Esc order) or the Cancel button: nothing is saved.
    func cancelName() {
        model.cancelEdit()
    }

    private func perform(_ feedback: NameEditFeedback) {
        switch feedback {
        case .renamed(let announcement):
            model.showRenamed()
            announce(announcement)
        case .unchanged:
            break
        case .editorStays(let message):
            announce(message)  // the editor shows it in place of the key hint
        case .fileMissing:
            report(SearchWindowState.missingFileMessage)
        case .notShown:
            break  // cancelled or hidden while saving: no pill, no announcement
        }
    }

    // MARK: Analyze Again (wave 2 ticket 08; core `SearchWindowState` decides, design §5.3)

    /// ✦ or ⇧⌘E on the selected row. Returns what the press did; the panel beeps for ⇧⌘E when it was not queued.
    @discardableResult
    func analyzeAgain() -> AnalyzeAgainPress {
        model.setAnalyzeAgainAvailability(analyzeAgainAvailability())
        let press = model.pressAnalyzeAgain()
        switch press {
        case .enqueue(let rowID, let announcement):
            if let reason = enqueueAnalyzeAgain(rowID) {
                announce(model.analyzeAgainNotQueued(rowID: rowID, reason: reason))
                return .unavailable(announcement: reason)
            }
            announce(announcement)
        case .unavailable(let announcement):
            announce(announcement)
        case .askConsent(let card):
            announce(card.announcement)  // the card is drawn over the preview; nothing is queued or sent yet
        case .noSelection, .alreadyQueued:
            break
        }
        return press
    }

    /// Allow on the consent card (the button, or ↩). Core checks that nothing changed since the press, against the
    /// availability read now; only then is the destination granted through Settings' path and the request issued
    /// with the generation after that grant (`FileActions.analyzeAgain`, which reads the grant again). Anything else
    /// sends nothing and says "The destination changed. Analyze again." `UploadConsent.decide` still decides on the
    /// job's own snapshot right before `analyze`.
    func allowConsent() {
        switch model.allowConsent(current: analyzeAgainAvailability()) {
        case .none:
            break
        case .dropped(_, let announcement):
            announce(announcement)
        case .grant(let rowID, let request, let announcement):
            grantConsent(request)
            model.setAnalyzeAgainAvailability(analyzeAgainAvailability())
            if enqueueAnalyzeAgain(rowID) != nil {
                announce(model.analyzeAgainDropped(rowID: rowID))
            } else {
                announce(announcement)
            }
        }
    }

    /// Cancel on the consent card, or a click outside it: nothing is sent and no line is left.
    func cancelConsent() {
        model.cancelConsent()
    }

    /// The queue's Analyze Again jobs changed (the coordinator's tracker).
    func analyzeAgainJobsChanged(_ jobs: [Int64: QueueJobState]) {
        if let announcement = model.setAnalyzeAgainJobs(jobs) { announce(announcement) }
    }

    /// An Analyze Again job ended while the panel shows: the row's line, the turn-over, the announcement.
    func analyzeAgainFinished(rowID: Int64, _ result: AnalyzeAgainResult) {
        let feedback = model.finishAnalyzeAgain(rowID: rowID, result)
        if model.selected?.id == rowID { announce(feedback.announcement) }
    }

    /// A status line's button.
    func statusLineButton(_ action: SearchStatusLineAction) {
        switch action {
        case .useSuggestedName(let title): useSuggestion(title)
        case .fixSettings: if model.state.fixSettingsFromStatusLine { fixSettings() }  // not behind the consent card
        case .undo(let recordID): undoNotSaved(recordID)
        }
    }

    /// Undo on a not-saved Analyze Again line (review of PR #45): the run renamed or moved the file but its analysis
    /// was not saved. The line says whether the file is back.
    private func undoNotSaved(_ recordID: UUID) {
        guard let undo = model.undoFromStatusLine(recordID) else { return }
        let announcement: String
        do {
            announcement = model.finishUndoFromStatusLine(undo, restoredTo: try undoRecord(recordID))
        } catch {
            announcement = model.finishUndoFromStatusLine(undo, failed: UserFacingError.problem(for: error))
        }
        announce(announcement)
    }

    /// Use This Name: its own route, not the name editor's (`finishEdit` shows nothing without an open editor).
    private func useSuggestion(_ title: String) {
        guard let commit = model.useSuggestedName(title) else { return }
        let rename = renameToSuggestion
        suggestedNameRequest = Task { [weak self] in
            let feedback: NameEditFeedback
            do {
                let result = try await rename(commit.rowID, commit.title)
                guard let self else { return }
                feedback = self.model.finishUseSuggestedName(commit, renamed: result)
            } catch {
                guard let self else { return }
                feedback = self.model.finishUseSuggestedName(commit, failed: error)
            }
            self?.perform(feedback)
        }
    }

    /// A file moved or deleted after it was indexed: say so instead of failing silently; the panel stays open.
    private func fileStillExists(_ url: URL) -> Bool {
        guard FileManager.default.fileExists(atPath: url.path) else {
            report(SearchWindowState.missingFileMessage)
            return false
        }
        return true
    }

    private func report(_ message: String) {
        model.showProblem(message)
        announce(message)
    }
}
