import AppKit
import Foundation
import Observation
import os
import ShotkeeperCore

/// What the window asks after the dry run (design §7): the confirmation, or "Nothing can be moved to the Trash".
enum TrashQuestion: Equatable {
    case confirm(TrashConfirmation)
    case nothingToMove(TrashNothingToMove)
}

/// The answer to a `TrashQuestion`.
enum TrashAnswer: Equatable {
    case cancel
    /// Move to Trash (the confirmation's destructive button, or ⌘⌫ after the guard).
    case moveToTrash
    /// "Nothing can be moved"'s default button.
    case checkAgain
}

/// The Clean Up window's check (wave 4 ticket 05, design §4–§6, §11): runs `ScreenshotProcessor.cleanUpPlan` off the
/// main actor with progress and Stop, and applies the user's ticks, Keep choices and selection to core's
/// `CleanUpReviewState`, which the view renders. Read-only: nothing here moves, renames, deletes or uploads a file.
/// Quick Look and Reveal in Finder here never count as opening a screenshot (spec story 22; ticket 04's
/// `recordOpened` is not called from this window). Ticket 06 adds Never opened (macOS's last-used dates and the
/// remembered age); tickets 07–09 extend this file (Move to Trash).
///
/// Move to Trash (ticket 07, design §5.6, §7, §8, §10): the dry run (`moveToTrashDryRun`), the native sheet
/// alert, then the run off the main actor with progress and Stop. Core does every check and the only Trash call goes
/// through `FileOrganizer.trash` (CODING_STANDARDS #1). Closing the window doesn't stop a run; the toast reports.
///
/// Observable: the window and the snapshots read `state`.
@MainActor
@Observable
final class CleanUpCheck {
    /// Set by the check and the user's actions. Internal (not private) so snapshots can show a state without a
    /// check.
    var state = CleanUpReviewState(watchedName: nil, organizedName: nil)
    /// Quick Look's file (⌘Y, the context menu); nil when it is closed.
    var quickLookURL: URL?

    @ObservationIgnored var processor: ScreenshotProcessor?
    /// The index whose change feed marks the list out of date while the window is open (ticket 08,
    /// `FileActions+CleanUpOutOfDate.swift`); set by the coordinator with the processor.
    @ObservationIgnored var index: ScreenshotIndex?
    /// Follows the feed while the window is open. Internal for `FileActions+CleanUpOutOfDate.swift` only.
    @ObservationIgnored var changesTask: Task<Void, Never>?
    /// The scope from the settings snapshot and the watched folder; set by the coordinator.
    @ObservationIgnored var scope: @MainActor () -> CleanUpScope? = { nil }
    /// The scope the last check used: the header's tooltip reads it instead of building the scope on every render.
    private(set) var checkedScope: CleanUpScope?
    /// macOS's last-used dates for Never opened (`MetadataLastUsedDates`); tests inject a fake.
    @ObservationIgnored var lastUsed: any LastUsedDates = MetadataLastUsedDates()
    /// The remembered age (`AppSettings.cleanUpAge`) and where a new choice is saved; set by the coordinator.
    @ObservationIgnored var ageSetting: @MainActor () -> CleanUpAge = { .default }
    @ObservationIgnored var saveAge: @MainActor (CleanUpAge) -> Void = { _ in }
    /// The whole-content digest (`ContentDigest`); tests inject a slow one to close the window mid-check.
    @ObservationIgnored var digest: @Sendable (URL) throws -> UInt64 = { try ContentDigest.compute(for: $0) }
    /// VoiceOver announcements (design §11). Replaced in tests.
    @ObservationIgnored var announce: @MainActor (String) -> Void = { CleanUpCheck.post($0) }
    @ObservationIgnored var beep: @MainActor () -> Void = { NSSound.beep() }
    @ObservationIgnored var reveal: @MainActor (URL) -> Void = { WorkspaceActions.reveal($0) }
    @ObservationIgnored private var work: Task<Result<CleanUpPlan, any Error>, Never>?
    @ObservationIgnored private var generation = 0

    /// The footer's "Checking 12 files…" shows only once the dry run has taken longer than `checkingLineDelay`.
    private(set) var showsCheckingLine = false
    /// The toast, the menu's last message and its Undo target (`FileActions.host`).
    @ObservationIgnored weak var host: (any FileActionsHost)?
    /// Shows the question as a sheet on the Clean Up window and returns the answer (`CleanUpTrashAlert`, set by
    /// `WindowPresenter.showCleanUp`). Replaced in tests. Until the window sets it, nothing is confirmed.
    @ObservationIgnored var ask: @MainActor (TrashQuestion) async -> TrashAnswer = { _ in .cancel }
    /// Undo All of a run (the footer's): `FileActions` puts the files back and shows the "Moved back" toast.
    @ObservationIgnored var undo: @MainActor ([UUID]) -> Void = { _ in }
    /// ⌘Z in the window: the menu's Undo (design §10).
    @ObservationIgnored var undoLast: @MainActor () -> Void = {}
    /// Whether a file is in iCloud Drive (the confirmation's 30-day line).
    @ObservationIgnored var isInICloud: @Sendable (URL) -> Bool = { ScreenshotProcessor.isInICloudDrive($0) }
    /// Whether a file's disk is local; files on network disks are left in place (core `isOnLocalVolume`, ticket 10).
    @ObservationIgnored var isOnLocalVolume: @Sendable (URL) -> Bool = { ScreenshotProcessor.isOnLocalVolume($0) }
    @ObservationIgnored private var trashTask: Task<TrashReport, Never>?
    /// An Undo is putting files back (`FileActions`): Undo All and Move to Trash… are off meanwhile (S2).
    let undoActivity = UndoActivity()
    /// The app is quitting (`finishForQuit`): no run starts.
    @ObservationIgnored private var isQuitting = false
    /// The window is open: after Undo All of a run it checks again by itself (design §10).
    @ObservationIgnored private(set) var isOpen = false

    static let checkingLineDelay: Duration = .milliseconds(300)
    private static let log = Logger(subsystem: "dev.shotkeeper.Shotkeeper", category: "clean-up")

    /// A row unticked while Show Only Ticked is on leaves the list after this long (design §5.4).
    static let lingerDelay: Duration = .milliseconds(500)

    // MARK: The check

    /// Window opened or Check Again (⇧⌘R): lists the scope again. Ticks and Keep choices on unchanged files stay.
    func check() async {
        work?.cancel()
        generation += 1
        let current = generation
        guard let processor, let scope = scope() else {
            state.failCheck()  // the index did not open
            return
        }
        checkedScope = scope
        state.watchedName = scope.watchedFolder.map(Self.displayName)
        state.organizedName = scope.organizedFolder.map(Self.displayName)
        state.sameFolder = scope.watchedFolder != nil && scope.watchedFolder == scope.organizedFolder
        state.setAge(ageSetting())
        state.startCheck()
        let progress: @Sendable (CleanUpProgress) -> Void = { progress in
            Task { @MainActor [weak self] in
                guard let self, self.generation == current else { return }
                self.state.report(progress)
            }
        }
        let digest = self.digest
        let (age, lastUsed, calendar) = (state.age, self.lastUsed, state.format.calendar)
        let work = Task.detached { () -> Result<CleanUpPlan, any Error> in
            // Rows of files that left the Trash some other way first (ticket 09, design §4 "On open").
            processor.reconcileTrash()
            return Result {
                try processor.cleanUpPlan(scope: scope, age: age, lastUsed: lastUsed, calendar: calendar,
                                          digest: digest, progress: progress)
            }
        }
        self.work = work
        let result = await work.value
        host?.refreshHistory()  // reconcile may have marked undo records gone
        guard generation == current else { return }  // stopped, or a newer check started
        self.work = nil
        switch result {
        case .success(let plan):
            state.finishCheck(plan)
            if let text = state.checkFinishedAnnouncement { announce(text) }
        case .failure(let error) where error is CancellationError:
            state.stopCheck()
        case .failure:
            state.failCheck()
        }
    }

    /// Stop (Esc, ⌘., the footer's Stop): ends a Move to Trash run before the next file, or the check.
    func stop() {
        if state.isMoving { return stopMoving() }
        stopCheck()
    }

    /// Closing the window (`WindowPresenter.showCleanUp`) cancels the walk, and nothing is listed until a check
    /// finishes. A Move to Trash run goes on (design §6 "Moving"): its toast reports.
    func windowClosed() {
        isOpen = false
        stopWatchingIndexChanges()
        stopCheck()
    }

    func windowOpened() {
        isOpen = true
        watchIndexChanges()
    }

    private func stopCheck() {
        guard state.isChecking else { return }
        generation += 1
        work?.cancel()
        work = nil
        state.stopCheck()
    }

    // MARK: Rows

    func select(_ path: String?) { state.select(path) }

    func moveSelection(by delta: Int) { state.moveSelection(by: delta) }

    /// A click on a checkbox, Space, the context menu's Tick / Untick.
    func toggleTick(_ path: String) {
        let outcome = state.toggleTick(path)
        if !outcome.changed { beep() }
        if let text = state.announcement(for: outcome) { announce(text) }
        if outcome == .unticked, state.showOnlyTicked { dropLingeringLater() }
    }

    /// Space: the selected row; a beep when nothing is selected.
    func toggleSelected() {
        guard let path = state.selection else { return beep() }
        toggleTick(path)
    }

    /// Keep This Copy (⌘K, the row's button, the context menu).
    func keep(_ path: String) {
        let outcome = state.keep(path)
        switch outcome {
        case .kept: break
        case .alreadyKept, .notListed, .changedSinceListed: beep()
        }
        if let text = state.announcement(for: outcome, kept: path) { announce(text) }
    }

    /// ⌘K: the selected row; a beep when nothing is selected or it is already the Keep copy.
    func keepSelected() {
        guard let path = state.selection else { return beep() }
        keep(path)
    }

    func selectAll(_ section: CleanUpSection) { state.selectAll(section) }

    /// The Never opened age picker: re-lists that section from the listed plan (no new check) and remembers the
    /// choice in Settings.
    func setAge(_ age: CleanUpAge) {
        guard age != state.age else { return }
        state.setAge(age)
        saveAge(age)
    }

    func selectNone(_ section: CleanUpSection) {
        state.selectNone(section)
        if state.showOnlyTicked { dropLingeringLater() }
    }

    /// ⌘A / ⇧⌘A: the selected row's section; a beep when nothing is selected.
    func selectAllInSelectedSection(_ all: Bool) {
        guard let section = state.selectedSection else { return beep() }
        if all { selectAll(section) } else { selectNone(section) }
    }

    /// Show Only Ticked / Show All (⌘T).
    func toggleShowOnlyTicked() { state.toggleShowOnlyTicked() }

    /// Quick Look (⌘Y, the context menu): opens the file, or closes Quick Look when it shows. Not an open.
    func quickLook(_ path: String? = nil) {
        if quickLookURL != nil, path == nil {
            quickLookURL = nil
            return
        }
        guard let path = path ?? state.selection else { return beep() }
        quickLookURL = URL(fileURLWithPath: path)
    }

    /// Reveal in Finder (⌘R, the context menu). Not an open.
    func revealInFinder(_ path: String? = nil) {
        guard let path = path ?? state.selection else { return beep() }
        reveal(URL(fileURLWithPath: path))
    }

    // MARK: Move to Trash

    /// Move to Trash… (the footer's button, ⌘⌫; a beep at 0 ticked or while a run goes on).
    func moveToTrash() {
        guard state.canMoveToTrash, processor != nil, !undoActivity.isRunning else { return beep() }
        Task { await confirmAndMove() }
    }

    /// The dry run, the question, and on Move to Trash the run (design §7). Every ticked file is checked again by
    /// the run itself, so a change between the question and the run is still caught. A row the feed locked while the
    /// dry run or the question was open is dropped before the run (core `startMoving(_:confirmed:)`, ticket 08).
    func confirmAndMove() async {
        guard state.canMoveToTrash, let processor, !undoActivity.isRunning else { return beep() }
        let selection = state.trashSelection
        state.beginTrashCheck()
        let line = Task { [weak self] in
            try? await Task.sleep(for: Self.checkingLineDelay)
            guard !Task.isCancelled, let self, case .checking = self.state.trashRun else { return }
            self.showsCheckingLine = true
        }
        let scope = scopeNow, iCloud = isInICloud, local = isOnLocalVolume
        let dryRun = await Task.detached {
            await processor.moveToTrashDryRun(selection, scope: scope, isInICloud: iCloud, isOnLocalVolume: local)
        }.value
        line.cancel()
        showsCheckingLine = false
        // Ticked files the dry run found changed are unticked and locked now (ticket 08), whatever the answer.
        state.noteChanged(by: dryRun)
        let question: TrashQuestion = state.confirmation(for: dryRun).map { .confirm($0) }
            ?? .nothingToMove(state.nothingToMove(for: dryRun))
        let answer = await ask(question)
        state.endTrashCheck()
        switch (question, answer) {
        case (.confirm, .moveToTrash): await move(selection, confirmed: dryRun)
        case (.nothingToMove, .checkAgain): await check()
        default: break
        }
    }

    /// The run: one file at a time off the main actor, the list dimmed, progress in the footer and the menu. Only the
    /// files the confirmed dry run counted, and that the list hasn't locked or unticked since, are tried (core
    /// `startMoving(_:confirmed:)` and `moveToTrash(_ run:...)`); the others the dry run left are reported with the
    /// reason the confirmation gave.
    private func move(_ selection: TrashSelection, confirmed dryRun: TrashReport) async {
        // Not after the confirmation if an Undo started or the app began quitting while the question was open.
        guard !isQuitting, !undoActivity.isRunning else { return }
        guard let processor, let run = state.startMoving(selection, confirmed: dryRun) else { return }
        announce(TrashText.movingAnnouncement)
        let scope = scopeNow, iCloud = isInICloud, local = isOnLocalVolume
        // Off the main actor; `self` is held only until the run ends (the coordinator keeps it for the app's life).
        let task = Task.detached {
            await processor.moveToTrash(run, scope: scope, isInICloud: iCloud, isOnLocalVolume: local) { progress in
                Task { @MainActor in self.state.report(progress) }
            }
        }
        trashTask = task
        let report = await task.value
        trashTask = nil
        state.finishMoving(report)
        Self.logFailures(report)
        host?.refreshHistory()
        if let toast = TrashText.toast(report) {
            host?.showToast(toast)
            switch toast {
            case .trashed(let trashed): host?.lastMessage = trashed.title
            case .error(let error): host?.lastMessage = error.title
            default: break
            }
        }
    }

    /// Stop Moving to Trash (the menu), Stop (the footer, Esc, ⌘.): the run ends before the next file. Every file is
    /// then either in the Trash with its undo record, or untouched.
    func stopMoving() {
        trashTask?.cancel()
    }

    /// Quitting (final review of PR 65, S4): a run stops after the file in hand, which core gives its undo record in
    /// the same synchronous step as the move, and this returns when the run has ended. No run starts afterwards.
    func finishForQuit() async {
        isQuitting = true
        trashTask?.cancel()
        _ = await trashTask?.value
    }

    /// The footer's Undo All after a run. Beeps while another Undo is putting files back.
    func undoAll() {
        let ids = state.finishedUndoRecordIDs
        guard !ids.isEmpty, !undoActivity.isRunning else { return beep() }
        undo(ids)
    }

    /// Files of a clean-up run are back (toast, footer, menu, ⌘Z). With the window open, the footer says so and the
    /// window checks again by itself: the files belong in the list again (design §10).
    func movedBack(count: Int) {
        guard count > 0, isOpen, !state.isMoving else { return }
        state.noteMovedBack(count: count)
        Task { await check() }
    }

    /// The scope at the moment each file is checked (spec "Scope is checked twice"), read on the main actor.
    private var scopeNow: @Sendable () async -> CleanUpScope? {
        { [weak self] in
            guard let self else { return nil }
            return await self.currentScope()
        }
    }

    private func currentScope() -> CleanUpScope? { scope() }

    /// "No Trash on this volume" is assumed to arrive as Cocoa `featureUnsupported`; Apple documents no code. The
    /// real domain and code of every failed Trash call go to the unified log (never the message or the path), so
    /// real-Mac checks 3 and 4 can confirm it: `log show --predicate 'subsystem == "dev.shotkeeper.Shotkeeper"'`.
    private static func logFailures(_ report: TrashReport) {
        for left in report.left {
            guard let code = left.errorCode else { continue }
            log.notice("Move to Trash left a file: \(String(describing: left.reason), privacy: .public); error \(code, privacy: .public)")
        }
        // The file is in the Trash with its undo record; only its index row didn't follow (ticket 09's reconcile).
        for code in report.indexErrors {
            log.debug("Move to Trash: the index row didn't follow a file; error \(code, privacy: .public)")
        }
    }

    // MARK: Private

    private func dropLingeringLater() {
        Task { [weak self] in
            try? await Task.sleep(for: Self.lingerDelay)
            self?.state.dropLingering()
        }
    }

    /// The folder as Finder and Settings show it ("Desktop").
    static func displayName(_ url: URL) -> String {
        FileManager.default.displayName(atPath: url.path)
    }

    private static func post(_ text: String) {
        NSAccessibility.post(element: NSApplication.shared, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }
}
