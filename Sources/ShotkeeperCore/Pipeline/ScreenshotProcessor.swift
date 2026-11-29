import Foundation

public enum SkipReason: Equatable, Sendable {
    /// The file is gone (deleted or moved before we got to it).
    case missing
    case excluded(ExcludeRules.Rule)
    case paused(until: Date)
    /// Same fingerprint already processed (`done`/`skipped`) at this or another path.
    case alreadyIndexed
    /// The user restored this file's original name with Undo; Shotkeeper leaves it alone from then on.
    case restoredByUndo
    /// `UploadConsent.decide` refused: the job's backend sends screenshots off this Mac and its destination is not
    /// allowed, or the file was taken before it was (and no user request for that destination covers it:
    /// `UserUploadAuthorization`). Skipped like Pause, not held, and decided on every run, so neither a resumed queue
    /// nor a later file event uploads a screenshot taken before the consent.
    case awaitingConsent
}

public enum ProcessingOutcome: Equatable, Sendable {
    /// Analyzed and indexed. `finalURL` is where the file is now.
    case processed(finalURL: URL, renamed: Bool, moved: Bool)
    case skipped(SkipReason)
}

/// What `ScreenshotProcessor.processWithReport(_:)` did to one file: enough for the rename toast and its Undo.
public struct ProcessingReport: Equatable, Sendable {
    /// The path the screenshot had when it was handed to the processor.
    public var originalURL: URL
    public var outcome: ProcessingOutcome
    /// The undo record written for the rename/move, if any.
    public var undoRecordID: UUID?
    /// The subfolder below the organized folder the file was moved into (`["Chats", "Slack"]`), for the toast's
    /// "Sorted into …". Empty when no subfolder was used, also when the fallback put it in the organized folder itself.
    public var sortedInto: [String]
    /// The file came back from the Trash by hand (Finder's Put Back, a drag) and its trashed row was put back, with
    /// the outcome `.skipped(.alreadyIndexed)`. An open Clean Up window then says its list is out of date (clean-up
    /// ticket 10, from ticket 08's gap: `markPutBack`'s `.updated` looks like any other write to an unlisted row).
    public var putBackFromTrash: Bool

    public init(originalURL: URL, outcome: ProcessingOutcome, undoRecordID: UUID? = nil, sortedInto: [String] = [],
                putBackFromTrash: Bool = false) {
        self.originalURL = originalURL
        self.outcome = outcome
        self.undoRecordID = undoRecordID
        self.sortedInto = sortedInto
        self.putBackFromTrash = putBackFromTrash
    }
}

/// Result of a rename the user typed (the toast's and the search window's "Edit name").
public struct ManualRenameResult: Equatable, Sendable {
    public var finalURL: URL
    /// Nil when the name did not change (nothing was moved, nothing to undo).
    public var undoRecordID: UUID?
    /// The cleaned name the user asked for when another file in the folder already had it, so the file got
    /// "Name 2" instead (the search window says so, design §5.2). Nil when the file got the name asked for.
    public var takenStem: String?

    public init(finalURL: URL, undoRecordID: UUID?, takenStem: String? = nil) {
        self.finalURL = finalURL
        self.undoRecordID = undoRecordID
        self.takenStem = takenStem
    }
}

public enum ManualRenameError: Error, Equatable, Sendable {
    /// `FilenameSanitizer` left nothing usable (empty, only punctuation, or a generic "Screenshot" name).
    case unusableName(String)
}

/// Result of undoing several records at once ("Undo All").
public struct UndoBatchResult: Equatable, Sendable {
    public var restored: [UndoRecord]
    public var failed: [UUID]
    /// The undo log could not be written or flushed after files were put back (`UndoLog.BatchUndo.logError`). The
    /// files in `restored` are back and the index follows them either way; nil when the log was written.
    public var logProblem: String?
    /// Restored `.trash` records whose index row came back (`markPutBack`): the "Moved back" toast says "in search
    /// again" only when this is over 0. A rowless duplicate comes back without a row, as before.
    public var backInSearch: Int
    /// Why each failed record failed, for the records the log has (an unknown id is only in `failed`), in undo order.
    /// A `.trash` record's reason is a `MoveBackFailure` (clean-up ticket 09: Undo All reports per file).
    public var failures: [UndoFailure]

    public init(restored: [UndoRecord], failed: [UUID], logProblem: String? = nil, backInSearch: Int = 0,
                failures: [UndoFailure] = []) {
        self.restored = restored
        self.failed = failed
        self.logProblem = logProblem
        self.backInSearch = backInSearch
        self.failures = failures
    }
}

/// One screenshot through the whole pipeline:
/// skip if missing/excluded/paused/already indexed → prepare image → consent decision → analyze → rename/move when
/// allowed → undo record → Finder tags/comment → index row.
///
/// Consent (CODING_STANDARDS #2) is decided here and only here, by `UploadConsent.decide`, on the `AnalyzerSnapshot`
/// whose analyzer then gets the image: the snapshot is read once, after the image is prepared, and nothing the app
/// changes afterwards affects this job. An early check on the snapshot at the start only avoids reading and indexing
/// a file that cannot go anywhere.
///
/// The file is never lost: nothing touches it before the analysis succeeds, and renames/moves go through
/// `FileOrganizer` (no-replace). On an analyzer/preparer error the row is saved as `failed` with `lastError`, and the
/// error is rethrown so `ProcessingQueue` can decide whether to retry. A rename failure keeps the name and is noted.
/// The undo record is appended right after a successful move (before index/Finder writes) so a later failure can
/// never leave a move that cannot be undone.
///
/// Analyze Again (`reanalyze(rowID:request:)`, in `ScreenshotProcessor+Reanalyze.swift`) goes through the same
/// `consentedJob` → `send` path, so this file stays the only one that calls `.analyze(` (`scripts/lint.sh`).
public final class ScreenshotProcessor: Sendable {
    // Internal, not private, for the extensions in their own files (`+Subfolders`, `+Reanalyze`).
    let snapshot: @Sendable () -> AnalyzerSnapshot
    let imagePreparer: any ImagePreparer
    let metadataWriter: any FileMetadataWriter
    let index: ScreenshotIndex
    let organizer: FileOrganizer
    let undoLog: UndoLog
    let now: @Sendable () -> Date
    let timeZone: TimeZone

    /// - Parameters:
    ///   - snapshot: the analyzer and the settings it was built from, read together (the app keeps them in one
    ///     locked value). Read at the start of a job for its early checks, and once more right before `analyze`:
    ///     that second pair is what the job uses (consent decision, analyzer, rename/move/Finder settings).
    ///   - timeZone: for the time in screenshot names (`ScreenshotDetector.captureDate`).
    public init(snapshot: @escaping @Sendable () -> AnalyzerSnapshot,
                imagePreparer: any ImagePreparer,
                metadataWriter: any FileMetadataWriter = NoopFileMetadataWriter(),
                index: ScreenshotIndex,
                organizer: FileOrganizer = FileOrganizer(),
                undoLog: UndoLog,
                now: @escaping @Sendable () -> Date = { Date() },
                timeZone: TimeZone = .autoupdatingCurrent) {
        self.snapshot = snapshot
        self.imagePreparer = imagePreparer
        self.metadataWriter = metadataWriter
        self.index = index
        self.organizer = organizer
        self.undoLog = undoLog
        self.now = now
        self.timeZone = timeZone
    }

    /// A fixed analyzer with changing settings (tests, the CLI): the analyzer does not depend on the settings.
    public convenience init(analyzer: any ScreenshotAnalyzer, imagePreparer: any ImagePreparer,
                            metadataWriter: any FileMetadataWriter = NoopFileMetadataWriter(), index: ScreenshotIndex,
                            organizer: FileOrganizer = FileOrganizer(), undoLog: UndoLog,
                            settings: @escaping @Sendable () -> AppSettings, now: @escaping @Sendable () -> Date = { Date() },
                            timeZone: TimeZone = .autoupdatingCurrent) {
        self.init(snapshot: { AnalyzerSnapshot(analyzer: analyzer, settings: settings()) }, imagePreparer: imagePreparer,
                  metadataWriter: metadataWriter, index: index, organizer: organizer, undoLog: undoLog, now: now,
                  timeZone: timeZone)
    }

    /// Suitable as a `ProcessingQueue` handler: `{ _ = try await processor.process($0) }`.
    public func process(_ url: URL, userRequest: UserUploadAuthorization? = nil) async throws -> ProcessingOutcome {
        try await processWithReport(url, userRequest: userRequest).outcome
    }

    /// `process(_:)` plus the original path and the undo record id (for the rename toast).
    /// - Parameter userRequest: the user's request to send this file ("Process Existing Screenshots…", "Analyze
    ///   Again"), with the destination selected when they asked. It lets a file taken before that destination was
    ///   allowed be sent, only while that destination is still the job's and still allowed (`UploadConsent.decide`).
    public func processWithReport(_ url: URL, userRequest: UserUploadAuthorization? = nil) async throws -> ProcessingReport {
        let original = url.standardizedFileURL
        var placed = Placement(url: original)
        let outcome = try await process(original, userRequest: userRequest, placed: &placed)
        return ProcessingReport(originalURL: original, outcome: outcome, undoRecordID: placed.undoRecordID,
                                sortedInto: placed.sortedInto, putBackFromTrash: placed.putBackFromTrash)
    }

    private func process(_ url: URL, userRequest: UserUploadAuthorization?,
                         placed: inout Placement) async throws -> ProcessingOutcome {
        let url = url.standardizedFileURL
        let early = self.snapshot().settings
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else { return .skipped(.missing) }
        // Finder's Put Back (or a drag back, or Undo racing the watcher) of a file Clean Up moved to the Trash: its
        // row comes back and nothing is analyzed. Before the hash lookup, which skips trashed rows, and before the
        // exclusion and consent checks, which are about analyzing (clean-up ticket 09, `+CleanUpPutBack.swift`).
        switch putBackIfReturnedFromTrash(url) {
        case .putBack:
            placed.putBackFromTrash = true
            return .skipped(.alreadyIndexed)
        case .cannotTell: return .skipped(.alreadyIndexed)  // can't tell yet: never analyzed, nothing settled
        case .notFromTrash: break
        }

        let attributes = try? fm.attributesOfItem(atPath: url.path)
        // For the index, the toast and Pause: a best guess, now() when nothing can be read.
        let capturedAt = (attributes?[.creationDate] as? Date) ?? (attributes?[.modificationDate] as? Date) ?? now()
        // For consent: the earliest the file can claim, `.distantPast` when unknown (fails closed).
        var consentCapturedAt = UploadConsent.effectiveCaptureTime(of: url, timeZone: timeZone)
        switch early.excludeRules.exclusion(for: url, capturedAt: capturedAt, now: now()) {
        case .paused(let until)?: return .skipped(.paused(until: until))
        case .rule(let rule)?: return .skipped(.excluded(rule))
        case nil: break
        }
        // Early out only (no file read, no index row); the decision that counts is the one right before `analyze`.
        guard UploadConsent.decide(settings: early, capturedAt: consentCapturedAt, userRequest: userRequest) == .allow
        else { return .skipped(.awaitingConsent) }

        let rowAtPath = try index.lookup(byPath: url.path)
        if rowAtPath?.restoredByUndo == true { return .skipped(.restoredByUndo) }
        let hash = try ContentFingerprint.compute(for: url)
        if let rowAtPath, rowAtPath.contentHash == hash, rowAtPath.status.isFinal { return .skipped(.alreadyIndexed) }
        if let previous = try index.lookup(byHash: hash), previous.status.isFinal, previous.path != url.path {
            // The file we processed was moved by the user: follow it. A second copy is simply not re-analyzed.
            if !fm.fileExists(atPath: previous.path), rowAtPath == nil {
                _ = try? index.updatePath(from: previous.path, to: url.path)
            }
            return .skipped(.alreadyIndexed)
        }

        // A fresh row: also for a path whose content changed, whose title (even one the user typed) described the
        // old content, so it starts again as the model's (spec "Index schema").
        var entry = IndexedScreenshot(id: rowAtPath?.id ?? 0, path: url.path,
                                      originalFilename: rowAtPath?.originalFilename ?? url.lastPathComponent,
                                      contentHash: hash, capturedAt: capturedAt, status: .pending, titleSource: .model)
        func recordFailure(_ error: Error) {
            entry.status = .failed
            entry.lastError = String(describing: error)
            entry.processedAt = now()
            _ = try? index.save(entry)
        }

        let payload: ImagePayload
        do { payload = try imagePreparer.prepare(url) } catch {
            recordFailure(error)
            throw error
        }

        // The file may have been replaced while it was prepared: judge it by the earlier of both reads of its dates.
        consentCapturedAt = min(consentCapturedAt, UploadConsent.effectiveCaptureTime(of: url, timeZone: timeZone))
        guard let job = consentedJob(capturedAt: consentCapturedAt, userRequest: userRequest)
        else { return .skipped(.awaitingConsent) }
        let settings = job.settings

        try index.save(entry)
        let analysis: ScreenshotAnalysis
        do {
            let context = AnalysisContext(originalFilename: entry.originalFilename, capturedAt: capturedAt)
            analysis = try await send(payload, context: context, with: job)
        } catch {
            recordFailure(error)
            throw error
        }

        entry.apply(analysis)
        entry.status = .done
        // Queued for `TextRecognitionRunner`, which reads it on this Mac after this save (spec "Text recognition: when
        // it runs"); not read here, so the rename toast waits for nothing. The entry is new, so old text is cleared.
        entry.textStatus = .pending
        entry.lastError = nil
        entry.processedAt = now()
        var notes: [String] = []

        var stem: String?
        if settings.renameEnabled {
            if let title = analysis.title, analysis.titleConfidence >= settings.minTitleConfidence {
                stem = settings.filenameStyle.stem(from: title, capturedAt: capturedAt, timeZone: timeZone)
                if stem == nil { notes.append("kept name: title not usable as a filename") }
            } else if analysis.title == nil {
                notes.append("kept name: no title")
            } else {
                notes.append("kept name: title confidence \(Self.format(analysis.titleConfidence)) < \(Self.format(settings.minTitleConfidence))")
            }
        }
        placed = place(url, stem: stem, into: destination(for: analysis, settings: settings), notes: &notes)
        let finalURL = placed.url
        writeFinderMetadata(analysis, to: finalURL, settings: settings, notes: &notes)

        entry.note = notes.isEmpty ? nil : notes.joined(separator: "; ")
        if finalURL != url {
            try index.updatePath(from: url.path, to: finalURL.path)
            entry.path = finalURL.path
        }
        try index.save(entry)

        let renamed = finalURL.lastPathComponent != url.lastPathComponent
        let moved = finalURL.deletingLastPathComponent().path != url.deletingLastPathComponent().path
        return .processed(finalURL: finalURL, renamed: renamed, moved: moved)
    }

    // MARK: Shared by `process` and `reanalyze`

    /// An analyzer + settings pair that `UploadConsent.decide` allowed for one file. Only `consentedJob` makes one
    /// (fileprivate init), so `send` cannot be reached without the decision.
    struct ConsentedJob {
        let analyzer: any ScreenshotAnalyzer
        let settings: AppSettings

        fileprivate init(_ snapshot: AnalyzerSnapshot) {
            analyzer = snapshot.analyzer
            settings = snapshot.settings
        }
    }

    /// THE consent decision (CODING_STANDARDS #2): reads the pair this job uses once, right before `analyze`, and
    /// decides on it. nil when `UploadConsent.decide` refuses. The caller then uses only the returned pair (its
    /// analyzer for `send`, its settings for rename, move and Finder), so a later settings change cannot reach it.
    func consentedJob(capturedAt consentCapturedAt: Date, userRequest: UserUploadAuthorization?) -> ConsentedJob? {
        let job = self.snapshot()
        guard UploadConsent.decide(settings: job.settings, capturedAt: consentCapturedAt,
                                   userRequest: userRequest) == .allow else { return nil }
        return ConsentedJob(job)
    }

    /// The one place an image goes to a model (`scripts/lint.sh` rule `analyze`), to the consented pair's analyzer.
    func send(_ payload: ImagePayload, context: AnalysisContext, with job: ConsentedJob) async throws -> ScreenshotAnalysis {
        try await job.analyzer.analyze(payload, context: context)
    }

    /// Finder tags and comment from the analysis, when Settings asks for them. A failure is noted.
    func writeFinderMetadata(_ analysis: ScreenshotAnalysis, to url: URL, settings: AppSettings, notes: inout [String]) {
        guard settings.writeFinderMetadata else { return }
        do {
            try FinderMetadata.apply(tags: analysis.tags, comment: analysis.description, to: url, using: metadataWriter)
        } catch {
            notes.append("Finder metadata not written (\(error))")
        }
    }

    // MARK: Undo

    /// Undo the most recent rename/move, point the index back at the original path, and flag the file so it is
    /// never processed again. A `.trash` record puts the row back instead, unflagged (`recordUndone`).
    /// A `.trash` record whose file is no longer in the Trash (`fileNotAtDestination`) gets a `gone` line and its row
    /// is settled (clean-up ticket 09); when the file turns out to be back where it was (put back by hand), it throws
    /// `alreadyBack` instead.
    @discardableResult
    public func undoLast() throws -> UndoRecord {
        let target = lastUndoable()
        do {
            let record = try undoLog.undoLast(at: now())
            recordUndone(record)
            return record
        } catch UndoError.fileNotAtDestination(let path) {
            guard let target, target.kind == .trash else { throw UndoError.fileNotAtDestination(path) }
            if let back = settleNoLongerInTrash([(target.id, path)])[target.id] { throw UndoError.alreadyBack(back) }
            throw UndoError.fileNotAtDestination(path)
        }
    }

    /// Throws the record's `UndoError`; for a `.trash` record, in the order of research §3 (`MoveBackFailure`). One
    /// no longer in the Trash gets a `gone` line, so the menu's Undo moves to the record before it, and its row is
    /// settled; when the file turns out to be back where it was, it throws `alreadyBack`. The other errors keep the
    /// record undoable and the file in the Trash.
    @discardableResult
    public func undo(id: UUID) throws -> UndoRecord {
        do {
            let record = try undoLog.undo(id: id, at: now())
            recordUndone(record)
            return record
        } catch UndoError.fileNotAtDestination(let path) {
            if let back = settleNoLongerInTrash([(id, path)])[id] { throw UndoError.alreadyBack(back) }
            throw UndoError.fileNotAtDestination(path)
        }
    }

    /// Undoes `ids` newest first (the reverse of the given order), so a rename made on top of an earlier one is
    /// undone before it. Keeps going after a failure; the failed ids are returned, each with its reason
    /// (`failures`). `.trash` records no longer in the Trash get `gone` lines and their rows are settled, as in
    /// `undo(id:)` (only those rows, not a whole `reconcileTrash()`: the app calls this on the main actor); one found
    /// back where it was is reported `.alreadyBack`.
    /// The log is read once for the whole list (`UndoLog.undo(ids:at:)`). Every file that is back gets its index
    /// update (`recordUndone`), even when the log could not be written or flushed afterwards (`logProblem`).
    public func undo(ids: [UUID]) -> UndoBatchResult {
        let batch: UndoLog.BatchUndo
        do {
            batch = try undoLog.undo(ids: ids.reversed(), at: now())
        } catch {
            return UndoBatchResult(restored: [], failed: ids.reversed())  // the log could not be read: nothing moved
        }
        let backInSearch = batch.restored.filter { recordUndone($0) }.count
        var failures = batch.failures.compactMap { failure in
            failure.record.map { UndoFailure(record: $0, reason: $0.kind == .trash ? MoveBackFailure(failure.error) : nil) }
        }
        let gone = failures.filter { $0.reason == .noLongerInTrash }.map { ($0.record.id, $0.record.to) }
        if !gone.isEmpty {
            let back = settleNoLongerInTrash(gone)
            for i in failures.indices where back[failures[i].record.id] != nil { failures[i].reason = .alreadyBack }
        }
        return UndoBatchResult(restored: batch.restored, failed: batch.failed,
                               logProblem: batch.logError.map { String(describing: $0) }, backInSearch: backInSearch,
                               failures: failures)
    }

    // MARK: Opens (clean-up ticket 04)

    /// The user did `action` with row `rowID` in Shotkeeper, and it succeeded: when the action counts as an open
    /// (`ScreenshotAction.countsAsOpen`), the row's `last_opened_at` becomes now (the injected clock), or stays when
    /// it is already later (`ScreenshotIndex.recordOpened(id:at:)`, `done` rows only). The one entry point the app
    /// calls (search panel, menu Recent rows, `FileActions`); the Clean Up window never calls it.
    /// Returns whether an open was recorded. An index error is not reported: the action itself worked, and the open
    /// only keeps the screenshot out of "Never opened".
    @discardableResult
    public func recordOpened(rowID: Int64, after action: ScreenshotAction) -> Bool {
        guard action.countsAsOpen else { return false }
        return (try? index.recordOpened(id: rowID, at: now())) ?? false
    }

    /// `recordOpened(rowID:after:)` for the row at `url` (the toast's Edit name, which knows only the file).
    @discardableResult
    public func recordOpened(at url: URL, after action: ScreenshotAction) -> Bool {
        guard action.countsAsOpen, let row = try? index.lookup(byPath: url.standardizedFileURL.path) else { return false }
        return recordOpened(rowID: row.id, after: action)
    }

    /// The most recent rename/move that can still be undone (for "Undo: <title>" in the menu).
    public func lastUndoable() -> UndoRecord? {
        (try? undoLog.records())?.last
    }

    /// Renames `url` to a name the user typed, with the pipeline's rules: `FilenameSanitizer`, the casing from
    /// Settings, the original extension, no-replace "Name 2.png" collisions via `FileOrganizer`. No date is added:
    /// the user's text is kept with or without one (the field starts with the current name, date included). Writes
    /// an undo record and moves the index row, whose title becomes the new name (so search finds it) and is marked
    /// `.user`, so Analyze Again keeps it. The toast's and the search window's Edit name both come here.
    /// - Parameter asSuggestedTitle: true only for "Use This Name", which renames to the title the model suggested
    ///   when Analyze Again kept the user's name. The row's title becomes `proposedName` as given (the model's
    ///   title, as `process` stores it) and is marked `.model`: the one path that clears the user's mark (spec
    ///   "Use suggested name"). The suggestion is not stored, so the caller says so. When the file already has that
    ///   name, nothing moves but the mark is still cleared.
    public func rename(_ url: URL, to proposedName: String, asSuggestedTitle: Bool = false) throws -> ManualRenameResult {
        let url = url.standardizedFileURL
        let style = snapshot().settings.filenameStyle
        guard let stem = style.stem(from: proposedName, capturedAt: nil, timeZone: timeZone) else {
            throw ManualRenameError.unusableName(proposedName)
        }
        let unchanged = ManualRenameResult(finalURL: url, undoRecordID: nil)
        if stem == url.deletingPathExtension().lastPathComponent {
            if asSuggestedTitle { recordTitle(proposedName, source: .model, note: nil, at: url.path) }
            return unchanged
        }
        let finalURL = try organizer.organize(url, stem: stem, into: nil)
        guard finalURL != url else {
            if asSuggestedTitle { recordTitle(proposedName, source: .model, note: nil, at: url.path) }
            return unchanged
        }
        let record: UndoRecord
        do {
            record = try undoLog.append(from: url, to: finalURL, at: now())
        } catch {
            // Never leave a rename that cannot be undone: put the file back (no-replace) and report the failure.
            try? organizer.move(finalURL, to: url)
            throw error
        }
        // Path, title and mark in one index write: a search between two writes saw the new path with the old title
        // (wave 2 ticket 07's open item).
        if asSuggestedTitle {
            _ = try? index.recordRename(from: url.path, to: finalURL.path, title: proposedName, source: .model, note: nil)
        } else {
            _ = try? index.recordRename(from: url.path, to: finalURL.path, title: stem, source: .user,
                                        note: ScreenshotIndex.renamedByUserNote)
        }
        let finalStem = finalURL.deletingPathExtension().lastPathComponent
        return ManualRenameResult(finalURL: finalURL, undoRecordID: record.id, takenStem: finalStem == stem ? nil : stem)
    }

    /// `rename(_:to:asSuggestedTitle:)` for index row `rowID`, at the path the index has for it NOW (search window:
    /// a sort may have moved the file after the panel's last refresh; review of PR 42). No row: the file is reported
    /// missing (`FileOrganizerError.sourceMissing`), as for a row whose file is gone.
    public func rename(rowID: Int64, to proposedName: String, asSuggestedTitle: Bool = false) throws -> ManualRenameResult {
        guard let row = try index.lookup(id: rowID) else { throw FileOrganizerError.sourceMissing("row \(rowID)") }
        return try rename(URL(fileURLWithPath: row.path), to: proposedName, asSuggestedTitle: asSuggestedTitle)
    }

    /// Sets the title of the row at `path` and whose it is, appending `note` (index only; no row, nothing to do).
    /// One targeted write, not lookup + save: a save would write back text columns read before a text read or a
    /// Stop of "Read Text in Existing Screenshots…" that happened meanwhile.
    private func recordTitle(_ title: String, source: TitleSource, note: String?, at path: String) {
        _ = try? index.recordTitle(path: path, title: title, source: source, note: note)
    }

    /// After an undo, by the record's kind (clean-up spec "`ScreenshotProcessor.undo` branches on kind"):
    /// - `.move`: `recordRestored`, which flags the file `restored_by_undo`;
    /// - `.trash`: `markPutBack` (status `done`, path back, `trashed_from` cleared, `.updated`). **Not** flagged:
    ///   putting a file back means "as it was", and this record never renamed it. A rowless copy (or one whose row
    ///   followed the kept copy) gets no row, as before.
    /// - Returns: for `.trash`, whether a row came back.
    @discardableResult
    private func recordUndone(_ record: UndoRecord) -> Bool {
        switch record.kind {
        case .move:
            recordRestored(record)
            return false
        case .trash:
            if (try? index.markPutBack(trashPath: record.to, originalPath: record.from)) == true { return true }
            // The watcher saw the file come back first and `process`'s put-back rule already restored the row.
            return (try? index.lookup(byPath: record.from))?.status == .done
        }
    }

    /// After an undo: the index follows the file back, and the file is flagged so neither the watcher (which sees
    /// the restored name appear) nor "Process existing" nor a later launch processes it again.
    private func recordRestored(_ record: UndoRecord) {
        _ = try? index.updatePath(from: record.to, to: record.from)
        if (try? index.markRestoredByUndo(path: record.from)) == true { return }
        // No row (e.g. the index was reset): add a minimal one so the flag still persists.
        let url = URL(fileURLWithPath: record.from)
        guard let hash = try? ContentFingerprint.compute(for: url) else { return }
        _ = try? index.save(IndexedScreenshot(path: record.from, originalFilename: url.lastPathComponent,
                                              contentHash: hash, processedAt: now(), status: .skipped,
                                              restoredByUndo: true))
    }

    private static func format(_ value: Double) -> String {
        String(format: "%.2f", value)
    }
}

extension ProcessingStatus {
    /// Rows that should not be processed again.
    var isFinal: Bool { self == .done || self == .skipped }
}
