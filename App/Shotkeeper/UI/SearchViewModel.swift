import Foundation
import Observation
import ShotkeeperCore

/// Drives the search window. The rules (chips, footer, states, esc, selection, tag click, batch view, the name
/// editor) live in core's `SearchWindowState`; this class runs the searches it asks for, debounced and off the main
/// actor, and owns the short-lived UI bits (the "✓ Copied" pill, focus requests, the saving spinner's delay).
@MainActor
@Observable
final class SearchViewModel {
    /// Query, limit, and the clock and calendar the index resolves the date filter against (the model's `now()` and
    /// `time.calendar`, so the rows and the date wording agree on what "today" is).
    typealias SearchFunction = @Sendable (ScreenshotQuery, Int, Date, Calendar) throws -> ScreenshotSearchResult
    /// The source list for the Source pill and picker (`ScreenshotIndex.sources()`), loaded each time the panel opens.
    typealias SourcesFunction = @Sendable () throws -> [SourceFacet]

    private(set) var state: SearchWindowState
    /// A short message on the preview image: "✓ Copied" after ⌘C / Copy Image, "✓ Text copied" after ⇧⌘C, or a
    /// problem (file gone, no text, text not read).
    private(set) var pill: SearchPill?
    /// Bumped when the panel is shown; the view focuses the search field.
    private(set) var focusRequest = 0
    /// Number of searches whose answer was applied (debounce check in tests).
    private(set) var searchesRun = 0
    /// Saving a name has taken longer than `NameEditorState.spinnerDelay` (set by `commitEdit()`'s timer).
    private var savingSpinnerDue = false
    /// Bumped when Analyze Again gives the selected row a new title: the view animates that change (the turn-over).
    private(set) var turnOverCount = 0

    /// Posts a VoiceOver announcement from the panel ("Date cleared", "Search cleared"). Set by the controller.
    @ObservationIgnored var announce: @MainActor (String) -> Void = { _ in }
    /// Called after a search's answer was applied (a refresh after a row's `.updated` change resolves a waiting
    /// Copy Text there). Set by `SearchResultActions`.
    @ObservationIgnored var resultsApplied: @MainActor () -> Void = {}
    @ObservationIgnored let debounce: Duration
    @ObservationIgnored let now: () -> Date
    /// Waits until the next local day while the panel is open (`Task.sleep`, whose clock keeps counting while the Mac
    /// sleeps). Injected by tests.
    @ObservationIgnored let sleep: @Sendable (Duration) async throws -> Void
    @ObservationIgnored let time: TimeLabel
    @ObservationIgnored private var searchFunction: SearchFunction
    @ObservationIgnored private let sourcesFunction: SourcesFunction
    @ObservationIgnored private var pending: Task<Void, Never>?
    /// True from `schedule` until the pending task has finished waiting and is about to search. A search that has not
    /// started yet reads the index after every change that arrives now, so an index change needs no search of its own.
    @ObservationIgnored private var pendingHasNotStarted = false
    @ObservationIgnored private var sourceLoad: Task<Void, Never>?
    @ObservationIgnored private var pillTask: Task<Void, Never>?
    @ObservationIgnored private var spinnerTask: Task<Void, Never>?
    /// Tests waiting for a search answer that makes a condition true (`waitForSearch(where:)`), by id.
    @ObservationIgnored private var searchWaiters: [UUID: SearchWaiter] = [:]
    /// Searches again when the local day changes, while the panel is open (spec story 5).
    @ObservationIgnored private var newDayTask: Task<Void, Never>?

    init(debounce: Duration = .milliseconds(150), state: SearchWindowState = SearchWindowState(),
         now: @escaping () -> Date = Date.init, time: TimeLabel = TimeLabel(calendar: .autoupdatingCurrent),
         sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
         search: @escaping SearchFunction, sources: @escaping SourcesFunction = { [] }) {
        self.debounce = debounce
        var state = state
        state.now = now()  // date wording (the Date pill, no-match sentences) uses the same clock and calendar
        state.time = time
        self.state = state
        self.now = now
        self.sleep = sleep
        self.time = time
        self.searchFunction = search
        self.sourcesFunction = sources
    }

    var selected: SearchResultItem? { state.selected }
    var selectedURL: URL? { state.selected.map { URL(fileURLWithPath: $0.path) } }

    // MARK: Input

    func setText(_ text: String) {
        if state.setText(text) { schedule(after: debounce) }
    }

    /// "Search in Shotkeeper": cancels an open consent card and drops an open name edit before the text goes in
    /// (`SearchWindowState.searchFromShortcut`); nil changes nothing. The search runs at once, as nobody is typing.
    func searchFromShortcut(_ text: String?) {
        if state.searchFromShortcut(text) { schedule(after: .zero) }
    }

    func selectChip(_ chip: SearchChip) {
        if state.selectChip(chip) { schedule(after: .zero) }
    }

    func clickTag(_ tag: String) {
        if state.clickTag(tag) { schedule(after: .zero) }
    }

    func clearSearch() {
        if state.clearSearch() { schedule(after: .zero) }
        announce(SearchWindowState.Announcement.searchCleared)
    }

    /// "Clear filters" in the no-match state: resets the chip, the date and the source, keeps the words.
    func clearFilters() {
        if state.clearFilters() { schedule(after: .zero) }
        announce(SearchWindowState.Announcement.filtersCleared)
    }

    /// Esc: cancels the name editor, else closes an open picker, else clears the search, else asks to close. Returns
    /// true when the window should close (nothing was left to clear).
    func escape() -> Bool {
        switch state.escape() {
        case .cancelledConsent, .cancelledEdit, .closedPicker:
            return false
        case .clearedSearch:
            schedule(after: .zero)
            announce(SearchWindowState.Announcement.searchCleared)
            return false
        case .close:
            return true
        }
    }

    // MARK: Date filter (the Date pill and its in-panel picker)

    /// The Date pill's ✕.
    func clearDate() {
        if state.setDateFilter(nil) { schedule(after: .zero) }
        announce(SearchWindowState.Announcement.dateCleared)
    }

    /// ⌘D or a click on the Date pill.
    func toggleDatePicker() {
        state.now = now()  // the custom range starts at the last 7 days of today
        state.toggleDatePicker()
    }

    func moveDateHighlight(by delta: Int) {
        state.moveDateHighlight(by: delta)
    }

    func chooseDate(_ option: DatePickerOption) {
        if state.chooseDate(option) { schedule(after: .zero) }
    }

    /// ↩ in the picker: the highlighted row, or Apply while the custom range is shown.
    func chooseHighlightedDate() {
        if state.chooseHighlightedDate() { schedule(after: .zero) }
    }

    func setCustomRange(from: CalendarDay, through: CalendarDay) {
        state.setCustomRange(from: from, through: through)
    }

    func applyCustomRange() {
        if state.applyCustomRange() { schedule(after: .zero) }
    }

    /// ⌫ in the date list.
    func clearDateFromPicker() {
        let hadDate = state.date != nil
        if state.clearDateFromPicker() { schedule(after: .zero) }
        if hadDate { announce(SearchWindowState.Announcement.dateCleared) }
    }

    // MARK: Source filter (the Source pill and its in-panel picker)

    /// Loads the source list off the main actor (the panel opened). A newer load cancels the previous one, so an older,
    /// slower load never overwrites a newer list. A failure keeps the previous list: the search shows the index error
    /// itself.
    func reloadSources() {
        let load = sourcesFunction
        sourceLoad?.cancel()
        sourceLoad = Task { [weak self] in
            let list = await Task.detached { try? load() }.value
            guard !Task.isCancelled, let self, let list else { return }
            self.state.setSources(list)
        }
    }

    /// Awaits the in-flight source list load (tests).
    func waitForSourceLoad() async {
        await sourceLoad?.value
    }

    /// ⌘S or a click on the Source pill. Returns false when the pill is disabled (the panel beeps).
    func toggleSourcePicker() -> Bool {
        state.toggleSourcePicker()
    }

    /// A click outside an open picker, or the panel hiding.
    func closePickers() {
        state.closePickers()
    }

    func setSourceNarrowText(_ text: String) {
        state.setSourceNarrowText(text)
    }

    func moveSourceHighlight(by delta: Int) {
        state.moveSourceHighlight(by: delta)
    }

    func chooseSource(_ row: SourcePickerRow) {
        if state.chooseSource(row) { schedule(after: .zero) }
    }

    /// ↩ in the source picker.
    func chooseHighlightedSource() {
        if state.chooseHighlightedSource() { schedule(after: .zero) }
    }

    /// The Source pill's ✕.
    func clearSource() {
        if state.setSource(nil) { schedule(after: .zero) }
        announce(SearchWindowState.Announcement.sourceCleared)
    }

    /// ⌫ in the source picker with an empty narrow field.
    func clearSourceFromPicker() {
        let hadSource = state.source != nil
        if state.clearSourceFromPicker() { schedule(after: .zero) }
        if hadSource { announce(SearchWindowState.Announcement.sourceCleared) }
    }

    /// "View in Search" on a batch toast.
    func showBatch(_ paths: [String]) {
        state.showBatch(paths)
        schedule(after: .zero)
    }

    /// Runs the current query now (panel shown), and again each time the local day changes until the panel hides.
    func refresh() {
        schedule(after: .zero)
        searchAgainAtTheNextDay()
    }

    /// A listed row changed in the index (the panel's change feed). Searches again after the debounce, so a burst of
    /// changes (ticket 08 marks many rows pending at once) runs one search. When a search is already waiting (typing,
    /// a chip, an earlier change), that search reads the index after this change, so nothing is scheduled: the typing
    /// debounce is neither cancelled nor pushed back, and the typed words are searched as they would have been.
    func refreshAfterIndexChange() {
        guard !pendingHasNotStarted else { return }
        schedule(after: debounce)
    }

    func windowHidden() {
        // Leaving a batch view: search again now, so its rows are not what the next open shows first.
        if state.windowHidden() { schedule(after: .zero) }
        newDayTask?.cancel()
        newDayTask = nil
        pillTask?.cancel()
        pill = nil
    }

    /// The organized folder from Settings, read each time the panel opens (the preview's Folder line).
    func setOrganizedFolder(_ folder: URL?) {
        state.organizedFolder = folder?.path
    }

    func requestFocus() {
        focusRequest += 1
    }

    // MARK: Selection

    func moveSelection(by delta: Int) {
        state.moveSelection(by: delta)
    }

    func select(_ index: Int) {
        state.select(index)
    }

    // MARK: Edit name (core decides; `SearchResultActions` performs the rename)

    /// ⌘E or ✎. Returns false when nothing opened (no selection, a picker open, a save running).
    func beginEditing() -> Bool {
        state.beginEditing()
    }

    func setEditingText(_ text: String) {
        state.setEditingText(text)
    }

    /// Esc (through `escape()`), the Cancel button.
    func cancelEdit() {
        state.cancelEdit()
    }

    /// ↩ or Save: what to rename. The spinner shows only if the result takes over 0.3 s (design §5.2).
    func commitEdit() -> NameEditCommit? {
        guard let commit = state.commitEdit() else { return nil }
        savingSpinnerDue = false
        spinnerTask?.cancel()
        spinnerTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(NameEditorState.spinnerDelay))
            guard !Task.isCancelled else { return }
            self?.savingSpinnerDue = true
        }
        return commit
    }

    func finishEdit(_ commit: NameEditCommit, renamed result: ManualRenameResult) -> NameEditFeedback {
        stopSavingSpinner()
        return state.finishEdit(commit, renamed: result)
    }

    func finishEdit(_ commit: NameEditCommit, failed error: any Error) -> NameEditFeedback {
        stopSavingSpinner()
        return state.finishEdit(commit, failed: error)
    }

    /// A name is being saved and it has taken longer than 0.3 s: the editor and the row show a spinner.
    var showsSavingSpinner: Bool {
        savingSpinnerDue && state.nameEditor?.isSaving == true
    }

    private func stopSavingSpinner() {
        spinnerTask?.cancel()
        savingSpinnerDue = false
    }

    // MARK: Analyze Again (core decides; `SearchResultActions` performs, wave 2 ticket 08)

    func setAnalyzeAgainAvailability(_ availability: AnalyzeAgainAvailability) {
        guard state.analyzeAgainAvailability != availability else { return }
        state.analyzeAgainAvailability = availability
    }

    func pressAnalyzeAgain() -> AnalyzeAgainPress {
        state.pressAnalyzeAgain()
    }

    func analyzeAgainNotQueued(rowID: Int64, reason: String) -> String {
        state.analyzeAgainNotQueued(rowID: rowID, reason: reason)
    }

    // MARK: The consent card (wave 2 ticket 09; core decides, design §6)

    /// Allow: what to grant, or the drop when anything changed since the press (`current` is read at this click).
    func allowConsent(current: AnalyzeAgainAvailability) -> AnalyzeAgainConsentAllow {
        state.allowConsent(current: current)
    }

    /// Cancel, or a click outside the card. False when no card was open.
    @discardableResult
    func cancelConsent() -> Bool {
        state.cancelConsent()
    }

    /// Allow granted, but the request could not be issued or queued: "The destination changed. Analyze again."
    func analyzeAgainDropped(rowID: Int64) -> String {
        state.analyzeAgainDropped(rowID: rowID)
    }

    /// The queue's Analyze Again jobs; returns what to announce for the selected row.
    func setAnalyzeAgainJobs(_ jobs: [Int64: QueueJobState]) -> String? {
        state.setAnalyzeAgainJobs(jobs)
    }

    func finishAnalyzeAgain(rowID: Int64, _ result: AnalyzeAgainResult) -> AnalyzeAgainFeedback {
        let feedback = state.finishAnalyzeAgain(rowID: rowID, result)
        if feedback.turnsOver, state.selected?.id == rowID { turnOverCount += 1 }
        return feedback
    }

    func undoFromStatusLine(_ recordID: UUID) -> AnalyzeAgainUndo? {
        state.undoFromStatusLine(recordID)
    }

    func finishUndoFromStatusLine(_ undo: AnalyzeAgainUndo, restoredTo url: URL) -> String {
        state.finishUndoFromStatusLine(undo, restoredTo: url)
    }

    func finishUndoFromStatusLine(_ undo: AnalyzeAgainUndo, failed problem: UserFacingProblem) -> String {
        state.finishUndoFromStatusLine(undo, failed: problem)
    }

    func useSuggestedName(_ title: String) -> SuggestedNameCommit? {
        state.useSuggestedName(title)
    }

    func finishUseSuggestedName(_ commit: SuggestedNameCommit, renamed result: ManualRenameResult) -> NameEditFeedback {
        state.finishUseSuggestedName(commit, renamed: result)
    }

    func finishUseSuggestedName(_ commit: SuggestedNameCommit, failed error: any Error) -> NameEditFeedback {
        state.finishUseSuggestedName(commit, failed: error)
    }

    // MARK: Copy Text (core decides; `SearchResultActions` performs)

    func requestCopyText(pasteboardChangeCount: Int) -> CopyTextOutcome {
        state.requestCopyText(pasteboardChangeCount: pasteboardChangeCount)
    }

    func clickCopyTextBadge(pasteboardChangeCount: Int) -> CopyTextBadgeClick {
        state.clickCopyTextBadge(pasteboardChangeCount: pasteboardChangeCount)
    }

    func resolveWaitingTextCopy(pasteboardChangeCount: Int) -> LateTextCopy? {
        state.resolveWaitingTextCopy(pasteboardChangeCount: pasteboardChangeCount)
    }

    func cancelWaitingTextCopy(id: Int64) {
        state.cancelWaitingTextCopy(id: id)
    }

    // MARK: Feedback

    func showCopied() {
        showPill(.copied, for: SearchWindowState.copiedPillDuration)
    }

    /// "✓ Text copied", with the "✓ Copied" timing.
    func showTextCopied() {
        showPill(.textCopied, for: SearchWindowState.copiedPillDuration)
    }

    /// "No text found in this screenshot.": not a failure, so it has its own symbol.
    func showNoText() {
        showPill(.noText, for: SearchWindowState.problemPillDuration)
    }

    func showProblem(_ message: String) {
        showPill(.problem(message), for: SearchWindowState.problemPillDuration)
    }

    /// "✓ Renamed", with the "✓ Copied" timing.
    func showRenamed() {
        showPill(.renamed, for: SearchWindowState.renamedPillDuration)
    }

    private func showPill(_ newPill: SearchPill, for seconds: TimeInterval) {
        pillTask?.cancel()
        pill = newPill
        pillTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            self?.pill = nil
        }
    }

    /// Awaits the in-flight debounced search (tests).
    func waitForPendingSearch() async {
        await pending?.value
    }

    /// Returns when the state meets `condition`, now or after a later search answer (tests: a change-feed refresh
    /// has no task to await). Event-based: re-checked after each applied answer; `timeout` is only a backstop.
    /// Returns false when it timed out.
    @discardableResult
    func waitForSearch(timeout: Duration = .seconds(60),
                       where condition: @escaping @MainActor (SearchWindowState) -> Bool) async -> Bool {
        if condition(state) { return true }
        let id = UUID()
        return await withCheckedContinuation { continuation in
            let timeoutTask = Task { [weak self] in
                try? await Task.sleep(for: timeout)
                guard !Task.isCancelled else { return }
                self?.searchWaiters.removeValue(forKey: id)?.continuation.resume(returning: false)
            }
            searchWaiters[id] = SearchWaiter(condition: condition, continuation: continuation, timeout: timeoutTask)
        }
    }

    private func resumeSearchWaiters() {
        for (id, waiter) in searchWaiters where waiter.condition(state) {
            searchWaiters.removeValue(forKey: id)
            waiter.timeout.cancel()  // the backstop is no longer needed
            waiter.continuation.resume(returning: true)
        }
    }

    // MARK: Private

    /// Spec story 5: "today" is resolved when a search runs, so an open panel searches again at the start of the next
    /// local day, by the model's clock and calendar (the ones the search and the date wording use). A clock or time zone
    /// change while the panel is open is not followed; the next search (typing, any filter, reopening) catches up.
    private func searchAgainAtTheNextDay() {
        newDayTask?.cancel()
        let current = now()
        let wait = CalendarDay.nextDayStart(after: current, calendar: time.calendar).timeIntervalSince(current)
        let sleep = self.sleep
        newDayTask = Task { [weak self] in
            do { try await sleep(.seconds(max(0, wait))) } catch { return }
            guard !Task.isCancelled, let self else { return }
            self.schedule(after: .zero)
            self.searchAgainAtTheNextDay()
        }
    }

    private func schedule(after delay: Duration) {
        pending?.cancel()
        state.now = now()  // the index resolves "today" when the search runs; the wording follows the same day
        let query = state.query
        let limit = state.resultLimit
        let (searchNow, calendar) = (state.now, time.calendar)
        let search = searchFunction
        pendingHasNotStarted = true
        pending = Task { [weak self] in
            if delay > .zero {
                try? await Task.sleep(for: delay)
            }
            // Main actor: not cancelled here means no newer `schedule` replaced this task, so the flag is this task's.
            guard !Task.isCancelled else { return }
            self?.pendingHasNotStarted = false
            let outcome = await Task.detached { () -> SearchOutcome in
                do { return .found(try search(query, limit, searchNow, calendar)) } catch { return .failed(error) }
            }.value
            guard !Task.isCancelled, let self else { return }
            let applied: Bool
            switch outcome {
            case .found(let result): applied = self.state.apply(result, for: query)
            case .failed(let error): applied = self.state.fail(error, for: query)
            }
            if applied {
                self.searchesRun += 1
                // A renamed row that left the results moved the selection: say so (design §5.2).
                if let announcement = self.state.takeAnnouncement() { self.announce(announcement) }
                self.resultsApplied()
                self.resumeSearchWaiters()
            }
        }
    }

    private struct SearchWaiter {
        let condition: @MainActor (SearchWindowState) -> Bool
        let continuation: CheckedContinuation<Bool, Never>
        let timeout: Task<Void, Never>
    }

    private enum SearchOutcome: Sendable {
        case found(ScreenshotSearchResult)
        case failed(any Error)  // Error is Sendable
    }
}

/// The message shown on the preview image.
enum SearchPill: Equatable {
    case copied
    /// "✓ Renamed" (Edit name saved).
    case renamed
    /// "✓ Text copied" (Copy Text).
    case textCopied
    /// "No text found in this screenshot." (`text.viewfinder`, not the warning symbol: nothing went wrong).
    case noText
    case problem(String)
}
