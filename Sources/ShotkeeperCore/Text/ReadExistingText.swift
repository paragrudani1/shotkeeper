import Foundation

/// Where a "Read Text in Existing Screenshots…" run stands: the menu's status line ("Reading text: 142 left") and its
/// last message (`MenuText.readExistingTextResult`).
public struct ReadExistingTextProgress: Equatable, Sendable {
    public enum Phase: Equatable, Sendable {
        /// Rows are still waiting to be read.
        case reading
        /// Every row of the run was read or could not be read.
        case finished
        /// The user chose "Stop Reading Text"; the rows not read yet were put back.
        case stopped
    }

    public var phase: Phase
    /// Rows of this run still `pending`.
    public var left: Int
    /// Rows read, with text or without (`.done`, `.noText`).
    public var read: Int
    /// Rows that could not be read (`.failed`: a Vision error, or the file was not at its indexed path).
    public var failed: Int

    public init(phase: Phase, left: Int, read: Int, failed: Int) {
        self.phase = phase
        self.left = left
        self.read = read
        self.failed = failed
    }
}

/// "Read Text in Existing Screenshots…" (spec "Existing rows on request", stories 38–44; wave 1 ticket 08).
///
/// No upload and no consent: `start()` only marks rows `pending` in the index. The `TextRecognitionRunner` then reads
/// them with Vision on this Mac, newest first, like the text of a new screenshot, and stores the text only in the
/// index. Nothing is sent to a model, a server or a log, so `UploadConsent` does not apply (CODING_STANDARDS #2 is about
/// images sent off the Mac; none is). This type never sees recognized text: it reads only `textStatus`.
///
/// It uses the runner through the index alone: marking rows `pending` publishes changes, which wake the runner, and the
/// runner's writes publish changes, which this type counts. A failed row is counted and the run goes on (story 43).
public actor ReadExistingText {
    private let index: ScreenshotIndex
    private let stateFile: URL?
    private var waiting: Set<Int64> = []
    private var read = 0
    private var failed = 0
    private var watchTask: Task<Void, Never>?
    private let continuation: AsyncStream<ReadExistingTextProgress>.Continuation

    /// Every progress change, in order, ending with `.finished` or `.stopped` for each run. One consumer (the app);
    /// unbounded buffer.
    public nonisolated let updates: AsyncStream<ReadExistingTextProgress>

    /// The run in progress; nil when none is.
    public private(set) var progress: ReadExistingTextProgress?

    /// - Parameter stateFile: where the run's counts are kept across a quit (the app's support folder). The rows
    ///   themselves wait in the index; only "how many were read so far" needs this file. nil: counts start at zero
    ///   after a relaunch.
    public init(index: ScreenshotIndex, stateFile: URL? = nil) {
        self.index = index
        self.stateFile = stateFile
        (updates, continuation) = AsyncStream.makeStream(of: ReadExistingTextProgress.self)
    }

    /// Queues every analyzed row whose text was never requested or could not be read (newest first is the runner's
    /// order). Returns how many. While a run is going, the new rows join it.
    @discardableResult
    public func start() throws -> Int {
        let changes = index.changes() // subscribed before queueing, so no read of a queued row is missed
        if progress == nil {
            read = 0
            failed = 0
            save() // before queueing: a quit right after it must not resume with an earlier run's counts
        }
        let ids = try index.queueExistingForText()
        guard !ids.isEmpty else { return 0 }
        waiting.formUnion(ids)
        watch(changes)
        report(.reading)
        return ids.count
    }

    /// At launch, before the runner starts: continues a run that was going when the app quit (its rows are still
    /// `pending` in the index, story 41), with the counts kept in `stateFile`. Does nothing when there is none.
    public func resume() throws {
        guard progress == nil else { return }
        let changes = index.changes() // before reading the ids, so no read is missed
        let ids = try index.queuedExistingTextIDs()
        guard !ids.isEmpty else { return }
        let saved = stateFile.flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode(SavedCounts.self, from: $0) }
        read = saved?.read ?? 0
        failed = saved?.failed ?? 0
        waiting = Set(ids)
        watch(changes)
        report(.reading)
    }

    /// "Stop Reading Text": the rows not read yet go back as they were (never requested, or failed with their old
    /// reason). Rows queued by new screenshots or asked for by the user (`ScreenshotIndex.requestText`) stay
    /// `pending`; rows already read keep their text. A read in progress is not stored (its row is no longer
    /// `pending`). Returns the ids put back, so the search panel can drop a Copy Text still waiting for one of them.
    @discardableResult
    public func stop() throws -> [Int64] {
        let restored = try index.unqueueExistingText()
        guard progress != nil else { return restored }
        for id in waiting.subtracting(restored) { settle(id) } // read before Stop, its change not handled yet
        waiting = []
        report(.stopped)
        return restored
    }

    private func watch(_ changes: AsyncStream<IndexChange>) {
        guard watchTask == nil else { return } // the running watch sees every change; drop the new subscription
        watchTask = Task { [weak self] in
            for await change in changes {
                await self?.handle(change)
            }
        }
    }

    private func handle(_ change: IndexChange) {
        guard progress?.phase == .reading, waiting.contains(change.id) else { return }
        guard settle(change.id) else { return }
        report(waiting.isEmpty ? .finished : .reading)
    }

    /// Counts row `id` once it is no longer waiting. Returns false while it still is.
    @discardableResult
    private func settle(_ id: Int64) -> Bool {
        let row = try? index.lookup(id: id)
        if row?.isQueuedByReadExisting == true { return false }
        waiting.remove(id)
        switch row?.textStatus {
        case .done?, .noText?: read += 1
        case .failed?: failed += 1
        // Gone from the index, analyzed again (the processor saved a fresh entry), or asked for by the user
        // (`requestText` took it out of the run): not this run's any more, and not counted.
        case .pending?, nil: break
        }
        return true
    }

    private func report(_ phase: ReadExistingTextProgress.Phase) {
        let update = ReadExistingTextProgress(phase: phase, left: waiting.count, read: read, failed: failed)
        if phase == .reading {
            progress = update
            save() // before the update is seen, so a quit right after it keeps these counts
        } else {
            progress = nil
            watchTask?.cancel()
            watchTask = nil
            read = 0
            failed = 0
            save() // the run is over: the file never keeps counts a later run could pick up
        }
        continuation.yield(update)
    }

    /// The counts of the run in progress, so a relaunch continues them. Our own small file, replaced atomically.
    private func save() {
        guard let stateFile, let data = try? JSONEncoder().encode(SavedCounts(read: read, failed: failed)) else { return }
        try? FileManager.default.createDirectory(at: stateFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: stateFile, options: .atomic)
    }

    private struct SavedCounts: Codable {
        var read: Int
        var failed: Int
    }
}
