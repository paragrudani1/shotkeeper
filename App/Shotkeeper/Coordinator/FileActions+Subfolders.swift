import Foundation
import Observation
import ShotkeeperCore

/// "Sort Existing Screenshots…" (wave 2 ticket 05, design §4): count, ask, sort with progress and Stop, then the
/// summary toast and the menu's last message. Core does the work (`ScreenshotProcessor.sortPlan` / `sort`): every
/// move goes through `FileOrganizer` with an undo record, all in one batch, so Undo All and the menu's "Undo Sort"
/// take the whole run back. Nothing is analyzed or uploaded, so consent and Pause don't apply.
///
/// Observable: Settings shows the counting spinner, the alert and the progress row; the menu shows the status line
/// and "Stop Sorting".
@MainActor
@Observable
final class SortExistingRun {
    enum Phase: Equatable {
        case idle
        /// The plan is being read; `showsSpinner` turns on after `spinnerDelay`.
        case counting
        case sorting(SortProgress)
    }

    /// The alert waiting for an answer: the plan it asks about and its words.
    struct Question: Equatable {
        var plan: SortPlan
        var alert: SortAlert
    }

    /// Set by the run. Internal (not private) so snapshots can show a run without sorting files.
    var phase: Phase = .idle
    /// "Counting screenshots…" with a spinner, only once counting has taken longer than `spinnerDelay` (design §4).
    private(set) var showsSpinner = false
    /// The sheet alert over Settings: "Sort 180 screenshots into subfolders?" or "Nothing to sort".
    var question: Question?

    /// The run's progress for the menu ("Sorting into subfolders: 120 left") and Settings; nil when none runs.
    var progress: SortProgress? {
        if case .sorting(let progress) = phase { return progress }
        return nil
    }

    static let spinnerDelay: Duration = .milliseconds(300)

    @ObservationIgnored var processor: ScreenshotProcessor?
    /// The folder Shotkeeper watches (or would watch): files in it are not sorted when it lies inside the organized
    /// folder (`ScreenshotProcessor.sortPlan(settings:watchedFolder:)`). Set by the coordinator.
    @ObservationIgnored var watchedFolder: @MainActor () -> URL? = { nil }
    @ObservationIgnored weak var host: (any FileActionsHost)?
    @ObservationIgnored private var task: Task<SortReport, Never>?
    @ObservationIgnored private var isQuitting = false

    /// "Sort Existing Screenshots…": reads the plan off the main actor, then asks (`question`).
    func count(settings: AppSettings, folderName: String) async {
        guard phase == .idle, let processor else {
            if processor == nil { host?.lastMessage = "Could not sort: \(FileActions.indexNotOpen.message)." }
            return
        }
        phase = .counting
        let spinner = Task { [weak self] in
            try? await Task.sleep(for: Self.spinnerDelay)
            guard !Task.isCancelled, let self, self.phase == .counting else { return }
            self.showsSpinner = true
        }
        let watched = watchedFolder()
        let result = await Task.detached { () -> Result<SortPlan, any Error> in
            Result { try processor.sortPlan(settings: settings, watchedFolder: watched) }
        }.value
        spinner.cancel()
        showsSpinner = false
        phase = .idle
        switch result {
        case .success(let plan):
            question = Question(plan: plan, alert: SortText.alert(for: plan, folderName: folderName))
        case .failure(let error):
            host?.lastMessage = "Could not sort: \(UserFacingError.message(for: error))."
        }
    }

    /// The alert's "Sort": moves the files one by one, then shows the toast and the menu's last message.
    func start(_ plan: SortPlan) async {
        guard phase == .idle, let processor, !plan.moves.isEmpty, !isQuitting else { return }
        phase = .sorting(SortProgress(total: plan.moves.count, done: 0))
        // Off the main actor; `self` is held only until the run ends (the coordinator keeps it for the app's life).
        let task = Task.detached {
            await processor.sort(plan) { progress in
                Task { @MainActor in self.advance(to: progress) }
            }
        }
        self.task = task
        let report = await task.value
        self.task = nil
        phase = .idle
        host?.refreshHistory()
        host?.lastMessage = SortText.result(report)
        if let toast = SortText.toast(for: report) { host?.showToast(toast) }
    }

    /// "Stop" in Settings and "Stop Sorting" in the menu: the run ends before the next file. Every file is then
    /// either moved with its undo record, or untouched.
    func stop() {
        task?.cancel()
    }

    /// Quitting (final review of PR 65, S4): the run stops after the file in hand, which has its undo record, and this
    /// returns when it has ended. No run starts afterwards.
    func finishForQuit() async {
        isQuitting = true
        task?.cancel()
        _ = await task?.value
    }

    /// Progress arrives in order from one task, but each hop to the main actor is its own task: never go back.
    private func advance(to progress: SortProgress) {
        guard case .sorting(let current) = phase, progress.done > current.done else { return }
        phase = .sorting(progress)
    }
}
