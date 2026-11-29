import AppKit
import Foundation
import Observation
import ShotkeeperCore

/// The Clean Up window's check (wave 4 ticket 05, design §4–§6, §11): runs `ScreenshotProcessor.cleanUpPlan` off the
/// main actor with progress and Stop, and applies the user's ticks, Keep choices and selection to core's
/// `CleanUpReviewState`, which the view renders. Read-only: nothing here moves, renames, deletes or uploads a file.
/// Quick Look and Reveal in Finder here never count as opening a screenshot (spec story 22; ticket 04's
/// `recordOpened` is not called from this window). Ticket 06 adds Never opened (macOS's last-used dates and the
/// remembered age); tickets 07–09 extend this file (Move to Trash).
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
            Result {
                try processor.cleanUpPlan(scope: scope, age: age, lastUsed: lastUsed, calendar: calendar,
                                          digest: digest, progress: progress)
            }
        }
        self.work = work
        let result = await work.value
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

    /// Stop (Esc, ⌘.) while checking, and closing the window (`WindowPresenter.showCleanUp`): cancels the walk, and
    /// nothing is listed until a check finishes.
    func stop() {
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
        guard case .kept = outcome else { return beep() }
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

    /// Move to Trash… (⌘⌫) is wired by ticket 07; until then it only beeps.
    func moveToTrash() {
        guard state.canMoveToTrash else { return beep() }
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
