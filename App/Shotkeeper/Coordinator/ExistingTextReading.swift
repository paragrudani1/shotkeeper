import Foundation
import Observation
import ShotkeeperCore

/// What `ExistingTextReading` needs from the coordinator.
@MainActor
protocol ExistingTextReadingHost: AnyObject {
    /// The menu's last message ("Read the text in 180 screenshots").
    var lastMessage: String? { get set }
}

/// "Read Text in Existing Screenshots…" and "Stop Reading Text" in the menu (wave 1 ticket 08), over core's
/// `ReadExistingText`. The coordinator's `TextRecognitionRunner` does the reading.
///
/// Nothing is uploaded: a run only marks rows `pending`, and the runner reads them with Vision on this Mac. No
/// consent applies (no image leaves the Mac), so this does not go through `UploadConsent`, and it works before setup
/// and while paused, like the reading of new screenshots. Recognized text never reaches this type or the menu.
@MainActor
@Observable
final class ExistingTextReading {
    /// The run in progress (the status line and "Stop Reading Text"); nil when none runs.
    private(set) var progress: ReadExistingTextProgress?
    /// How many screenshots a new run would read; the menu item is hidden at 0.
    private(set) var countToRead = 0
    @ObservationIgnored weak var host: (any ExistingTextReadingHost)?
    /// The ids Stop put back as they were: the search panel drops a Copy Text still waiting for one of them
    /// (`SearchResultActions.readsCancelled`). A backstop: a row the user asked for has already left the run.
    @ObservationIgnored var onRowsPutBack: @MainActor ([Int64]) -> Void = { _ in }
    @ObservationIgnored private var index: ScreenshotIndex?
    @ObservationIgnored private var core: ReadExistingText?
    @ObservationIgnored private var updatesTask: Task<Void, Never>?

    /// Called once the index opened. `stateFile` keeps a run's counts across a quit.
    func attach(index: ScreenshotIndex, stateFile: URL) {
        let core = ReadExistingText(index: index, stateFile: stateFile)
        self.index = index
        self.core = core
        updatesTask = Task { [weak self] in
            for await update in core.updates {
                self?.apply(update)
            }
        }
        refreshCount()
    }

    /// At launch, before the text runner starts: continues a run that was going at quit (story 41).
    func resume() async {
        do { try await core?.resume() } catch { host?.lastMessage = Self.problem(error) }
    }

    /// Re-reads how many screenshots a run would read (each time the menu opens, and after a run).
    @discardableResult
    func refreshCount() -> Int {
        countToRead = (try? index?.existingTextToReadCount()) ?? 0
        return countToRead
    }

    /// After the user confirmed the alert. Returns once the rows are queued.
    func start() async {
        guard let core else { return }
        do { try await core.start() } catch { host?.lastMessage = Self.problem(error) }
        refreshCount()
    }

    /// "Stop Reading Text". Returns once the rows not read yet are back as they were.
    func stop() async {
        guard let core else { return }
        do { onRowsPutBack(try await core.stop()) } catch { host?.lastMessage = Self.problem(error) }
    }

    private func apply(_ update: ReadExistingTextProgress) {
        guard update.phase != .reading else {
            progress = update
            return
        }
        progress = nil
        host?.lastMessage = MenuText.readExistingTextResult(update)
        refreshCount()
    }

    private static func problem(_ error: any Error) -> String {
        "Could not read the text: \(StatusText.describe(error))"
    }
}
