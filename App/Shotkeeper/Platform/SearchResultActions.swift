import AppKit
import ShotkeeperCore

/// The search panel's action set: what the buttons and keys do to the selected result. `SearchPanelController` maps
/// keys (core `SearchKeyMap`) to these; `SearchView` calls them through `SearchViewActions`. A new result action
/// (copy text, rename, re-analyse, move to Bin) goes here, so it does not touch the panel's window and Quick Look code.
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
    /// Where Copy Image and Copy Text write (tests use a private one).
    var pasteboard: NSPasteboard = .general

    init(model: SearchViewModel) {
        self.model = model
        model.resultsApplied = { [weak self] in self?.resolveWaitingTextCopy() }
    }

    func open(_ url: URL) {
        guard fileStillExists(url) else { return }
        WorkspaceActions.open(url)
        hidePanel()
    }

    func reveal(_ url: URL) {
        guard fileStillExists(url) else { return }
        WorkspaceActions.reveal(url)
        hidePanel()
    }

    func copy(_ url: URL) {
        guard fileStillExists(url) else { return }
        guard WorkspaceActions.copyImage(url, to: pasteboard) else {
            report(SearchWindowState.copyFailedMessage)
            return
        }
        model.showCopied()
        announce("Copied")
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
