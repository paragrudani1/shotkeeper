import Foundation

/// Why Analyze Again did not run. Nothing was sent and nothing was written.
public enum ReanalysisRefusal: Equatable, Sendable {
    /// No row with that id, no file at the row's path, or the row is trashed (its file is in the Trash).
    case missing
    /// The file matches an exclude rule.
    case excluded(ExcludeRules.Rule)
    /// Shotkeeper is paused.
    case paused(until: Date)
    /// The row is not `done` (pending, failed or skipped; a trashed row is `.missing`), before the analysis or after it: a `process` run may be
    /// working on that path, and search shows only `done` rows. Ticket 08 needs wording for it; nothing was written.
    case notDone(ProcessingStatus)
}

/// Why Analyze Again was skipped (not an error, nothing written).
public enum ReanalysisSkipReason: Equatable, Sendable {
    /// `UploadConsent.decide` refused on the job's own snapshot (see `SkipReason.awaitingConsent`).
    case awaitingConsent
}

/// Why the file kept its name after Analyze Again (the panel's wording comes from this, design §5.3).
public enum TitleKeptReason: Equatable, Sendable {
    /// The user typed the name (`TitleSource.user`); the model's title is in `suggestedTitle`.
    case yourName
    /// The user restored the name with Undo: the index is updated, the file is neither renamed nor moved.
    case restoredByUndo
    /// The new title's confidence is below `minTitleConfidence`.
    case lowConfidence
    /// Renaming is off in Settings.
    case renameOff
    /// The model gave no title, or one that gives no usable file name.
    case unusable
    /// The rename (or move) failed in `FileOrganizer`; the file stays where it was and the row's note says why.
    case renameFailed
}

/// What `ScreenshotProcessor.reanalyze(rowID:request:)` did.
public enum ReanalysisOutcome: Equatable, Sendable {
    /// Analyzed and the row updated. `finalURL` is where the file is now. `titleKept` is nil when the name follows
    /// the new title: then `renamed == false` means the new title gives the same name as before ("The title is the
    /// same as before"). `suggestedTitle` is the model's title when the user's name was kept (`.yourName`); it is
    /// not stored ("Use This Name" passes it to `rename(_:to:asSuggestedTitle: true)`).
    case updated(finalURL: URL, renamed: Bool, moved: Bool, titleKept: TitleKeptReason?, suggestedTitle: String?)
    /// Analyzed, but the result was not saved: another action (a sort, an Edit name, a Use This Name, an Undo, a
    /// `process` run) changed the row while this run wrote it, twice in a row. The row's title, description and tags
    /// are as that action left them. `movedTo` is where this run renamed or moved the file, when it did and the file
    /// is still there (the row follows it; the report's `undoRecordID` puts it back); then `renamed`/`moved` say which,
    /// against where it was. Nil, with both false, when the file is where it was (review of PR #45: this was
    /// `.refused(.missing)`, "this file is no longer there", for a file that was there).
    case notSaved(movedTo: URL?, renamed: Bool, moved: Bool)
    case refused(ReanalysisRefusal)
    case skipped(ReanalysisSkipReason)
}

/// What `ScreenshotProcessor.reanalyzeWithReport(rowID:request:)` did, with what the app shows around it (the panel's
/// turn-over and the hidden-panel toast, wave 2 ticket 08).
public struct ReanalysisReport: Equatable, Sendable {
    public var outcome: ReanalysisOutcome
    /// The row as it was when the job started (its title is the one that turns over; its path is the toast's
    /// "was:"); nil when there was no row.
    public var before: IndexedScreenshot?
    /// The undo record of this run's rename or move (the toast's Undo); nil when nothing moved. With `.notSaved`,
    /// set only when `movedTo` is (the file is still where this run put it).
    public var undoRecordID: UUID?

    public init(outcome: ReanalysisOutcome, before: IndexedScreenshot? = nil, undoRecordID: UUID? = nil) {
        self.outcome = outcome
        self.before = before
        self.undoRecordID = undoRecordID
    }
}

extension ScreenshotProcessor {
    /// The note a re-analysis adds to the row.
    static let analyzedAgainNote = "analyzed again"

    /// Analyze Again (spec "Analyze Again (core)"): analyzes one indexed screenshot again, the only way past
    /// `.alreadyIndexed`. Keyed on the row id; the row's current path is read at every call, so a rename made while
    /// the job waited does not lose the file.
    ///
    /// Look up the row (`.refused(.missing)`, also for a trashed row; `.refused(.notDone)`) → exclude rules and Pause (`.refused`, nothing
    /// sent) → fingerprint and prepare → `UploadConsent.decide` on the snapshot read once right before `analyze`, with
    /// `request` (`.skipped(.awaitingConsent)`, nothing written) → `analyze` with the pipeline's `AnalysisContext` →
    /// look up the row again by id (a rename or Undo made meanwhile counts; gone, not `done` or no file: refused,
    /// nothing written) → apply to a copy of that row → name (restored by Undo, then the user's name, then the pipeline's rename rule) → place (the
    /// pipeline's move rule with today's settings, not for restored rows) → undo record → Finder → one conditional
    /// index write (`ScreenshotIndex.saveAnalyzedAgain`: path and analysis together, only if nobody changed the row
    /// meanwhile; else the step runs once more on the row as it is now).
    ///
    /// If fingerprinting, preparing or analyzing throws, nothing has been written: the row stays exactly as it was
    /// (still `done`, still in search) and the error is rethrown for `ProcessingQueue`'s retry rules.
    /// - Parameter request: the user's request to send this file ("Analyze Again" while its destination was selected
    ///   and allowed, `UserUploadRequests.authorization(for:)`). It lifts only "taken before the grant", never
    ///   "destination not allowed".
    public func reanalyze(rowID: Int64, request: UserUploadAuthorization? = nil) async throws -> ReanalysisOutcome {
        try await reanalyzeWithReport(rowID: rowID, request: request).outcome
    }

    /// `reanalyze(rowID:request:)`, with the row as it was before and this run's undo record (the app's turn-over and
    /// toast).
    public func reanalyzeWithReport(rowID: Int64, request: UserUploadAuthorization? = nil) async throws -> ReanalysisReport {
        // 1. The row and its file, at the path the row has now. Only `done` rows (search shows only those).
        guard let row = try index.lookup(id: rowID) else { return ReanalysisReport(outcome: .refused(.missing)) }
        func report(_ outcome: ReanalysisOutcome) -> ReanalysisReport { ReanalysisReport(outcome: outcome, before: row) }
        // A trashed row's file is in the Trash: for the user it is gone, not "being processed" (clean-up spec).
        guard row.status != .trashed else { return report(.refused(.missing)) }
        guard row.status == .done else { return report(.refused(.notDone(row.status))) }
        let url = URL(fileURLWithPath: row.path).standardizedFileURL
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else { return report(.refused(.missing)) }

        // 2. Exclude rules and Pause, as `process` checks them.
        let early = snapshot().settings
        let attributes = try? fm.attributesOfItem(atPath: url.path)
        let capturedAt = row.capturedAt ?? (attributes?[.creationDate] as? Date)
            ?? (attributes?[.modificationDate] as? Date) ?? now()
        switch early.excludeRules.exclusion(for: url, capturedAt: capturedAt, now: now()) {
        case .paused(let until)?: return report(.refused(.paused(until: until)))
        case .rule(let rule)?: return report(.refused(.excluded(rule)))
        case nil: break
        }
        // For consent, the earliest the file can claim. A renamed file has lost the time in its name, so the original
        // name and the stored capture time count too (earlier is the stricter side: it fails closed).
        var consentCapturedAt = min(UploadConsent.effectiveCaptureTime(of: url, timeZone: timeZone),
                                    UploadConsent.effectiveCaptureTime(
                                        creationDate: row.capturedAt,
                                        nameDate: ScreenshotDetector.captureDate(fromFilename: row.originalFilename,
                                                                                 timeZone: timeZone)))
        // Early out only, as in `process`; the decision that counts is the one right before `analyze`.
        guard UploadConsent.decide(settings: early, capturedAt: consentCapturedAt, userRequest: request) == .allow
        else { return report(.skipped(.awaitingConsent)) }

        // 3. Fingerprint and prepare. Nothing is written before the analysis succeeds.
        let hash = try ContentFingerprint.compute(for: url)
        let payload = try imagePreparer.prepare(url)
        // The file may have been replaced while it was prepared: judge it by the earlier of both reads of its dates.
        consentCapturedAt = min(consentCapturedAt, UploadConsent.effectiveCaptureTime(of: url, timeZone: timeZone))

        // 4. THE consent decision, on the pair this job then uses.
        guard let job = consentedJob(capturedAt: consentCapturedAt, userRequest: request)
        else { return report(.skipped(.awaitingConsent)) }

        // 5. The pipeline's context: the original name and the capture time, never recognized text.
        let context = AnalysisContext(originalFilename: row.originalFilename, capturedAt: capturedAt)
        let analysis = try await send(payload, context: context, with: job)

        // The row again, by id: while the model worked the user may have renamed the file (Edit name), undone a
        // rename, or a `process` run may have taken the path. `save` upserts by path, so writing the row read before
        // `send` would leave a second row at the old path with no file (review of PR #27). Everything below uses
        // only this fresh row; when it is gone, no longer `done`, or its file is gone, nothing is written.
        let step = UpdateStep(analysis: analysis, hash: hash, capturedAt: capturedAt, settings: job.settings)
        var written = try updateFreshRow(rowID, step: step, attemptsLeft: 2)
        written.before = row
        return written
    }

    /// One re-analysis's result, applied by `update` (possibly again, on the row at its new path).
    private struct UpdateStep {
        var analysis: ScreenshotAnalysis
        var hash: String
        var capturedAt: Date
        var settings: AppSettings
        /// Where the file was before THIS run moved it, once it did (a retry after the move then reports the
        /// rename and move against it); the undo record of that move.
        var movedFrom: URL?
        var undoRecordID: UUID?
    }

    /// Looks the row up by id and runs `update` on it; refused (nothing written) when it is gone, no longer `done`,
    /// or has no file.
    private func updateFreshRow(_ rowID: Int64, step: UpdateStep, attemptsLeft: Int) throws -> ReanalysisReport {
        func refused(_ refusal: ReanalysisRefusal) -> ReanalysisReport {
            ReanalysisReport(outcome: .refused(refusal), undoRecordID: step.undoRecordID)
        }
        guard let current = try index.lookup(id: rowID) else { return refused(.missing) }
        guard current.status != .trashed else { return refused(.missing) }
        guard current.status == .done else { return refused(.notDone(current.status)) }
        guard FileManager.default.fileExists(atPath: URL(fileURLWithPath: current.path).standardizedFileURL.path)
        else { return refused(.missing) }
        return try update(current, step: step, attemptsLeft: attemptsLeft)
    }

    /// Steps 6–9 on `row`, the row as it is after `analyze`: apply, name, place, undo record, Finder, `updatePath`,
    /// `save`. The name rules read this row, so a name typed or restored while the model worked is respected.
    ///
    /// Another action can still change the row after `row` was read: a sort or its Undo All, an Edit name, a Use This
    /// Name, a `process` run. Writing `row`'s copy back would undo that, or (`save` upserts by path) leave a second row
    /// at the old path with no file (reviews of PR #41 and #42). So the write is conditional
    /// (`ScreenshotIndex.saveAnalyzedAgain`): one transaction that writes only if the row still has the path,
    /// fingerprint, title, mark and restored flag this step read. If not, nothing is written here and the whole step
    /// runs again on the row as it is now, once (`attemptsLeft`); a second conflict gives `.notSaved` (with where this
    /// run put the file, if it moved it). When this run had already moved the file and it is still there, the row
    /// follows it first (`updatePath(id:from:to:)`, only if the row still has the path this step read), so it never
    /// points at a path with no file.
    private func update(_ row: IndexedScreenshot, step: UpdateStep, attemptsLeft: Int) throws -> ReanalysisReport {
        let (analysis, hash, capturedAt, settings) = (step.analysis, step.hash, step.capturedAt, step.settings)
        let url = URL(fileURLWithPath: row.path).standardizedFileURL

        // 6. Apply to a copy of the row. A content change keeps `title_source` (unlike `process`): the user asked to
        // analyze this file again, and a name they typed stays theirs; the model's title is offered as the
        // suggestion (wiki, review of PR #27).
        var entry = row
        entry.apply(analysis)
        entry.status = .done
        entry.lastError = nil
        entry.processedAt = now()
        if hash != row.contentHash {
            entry.contentHash = hash
            entry.textStatus = .pending
            // New content to read, asked for by this analysis, not by a "Read Text in Existing Screenshots…" run:
            // Stop must leave it queued, like a fresh entry from `process`.
            entry.textStatusBeforeRun = nil
        }
        var notes: [String] = []

        // 7. Name. Restored by Undo is checked before the user's name: Undo after a hand rename leaves
        // `title_source = user` while the file is back at the model's name (wiki, review of PR #20).
        var titleKept: TitleKeptReason?
        var suggestedTitle: String?
        var stem: String?
        if row.restoredByUndo {
            titleKept = .restoredByUndo
        } else if row.titleSource == .user {
            titleKept = .yourName
            suggestedTitle = analysis.title.flatMap { title in
                settings.filenameStyle.stem(from: title, capturedAt: nil, timeZone: timeZone) == nil ? nil : title
            }
        } else if !settings.renameEnabled {
            titleKept = .renameOff
        } else if let title = analysis.title, analysis.titleConfidence >= settings.minTitleConfidence {
            stem = settings.filenameStyle.stem(from: title, capturedAt: capturedAt, timeZone: timeZone)
            if stem == nil { titleKept = .unusable }
        } else {
            titleKept = analysis.title == nil ? .unusable : .lowConfidence
        }
        if titleKept != nil && titleKept != .renameOff {
            // The file keeps its name, so the row keeps the title that goes with it.
            entry.title = row.title
            entry.titleConfidence = row.titleConfidence
        }

        // 8–9. Place, undo record, Finder, index. A restored file is not touched (index only).
        var finalURL = url
        var undoRecordID = step.undoRecordID
        if !row.restoredByUndo {
            let placed = place(url, stem: stem, into: reanalysisDestination(for: url, analysis: analysis, settings: settings),
                               notes: &notes)
            finalURL = placed.url
            if let id = placed.undoRecordID { undoRecordID = id }
            if placed.failed && stem != nil {
                titleKept = .renameFailed
                entry.title = row.title
                entry.titleConfidence = row.titleConfidence
            }
            writeFinderMetadata(analysis, to: finalURL, settings: settings, notes: &notes)
        }

        entry.note = Self.note(after: row.note, adding: notes, touchedFile: !row.restoredByUndo)
        entry.path = finalURL.path
        guard try index.saveAnalyzedAgain(entry, ifUnchangedSince: row) else {
            // Someone else changed the row meanwhile: nothing was written. If this run moved the file and it is
            // still where this run put it, the row follows it first (an Undo of that move put it back instead).
            var next = step
            if finalURL != url {
                next.movedFrom = step.movedFrom ?? url
                next.undoRecordID = undoRecordID
                if FileManager.default.fileExists(atPath: finalURL.path) {
                    try index.updatePath(id: row.id, from: url.path, to: finalURL.path)
                }
            }
            guard attemptsLeft > 1 else { return Self.notSaved(at: finalURL, step: next) }
            return try updateFreshRow(row.id, step: next, attemptsLeft: attemptsLeft - 1)
        }

        let start = step.movedFrom ?? url
        let renamed = finalURL.lastPathComponent != start.lastPathComponent
        let moved = finalURL.deletingLastPathComponent().path != start.deletingLastPathComponent().path
        return ReanalysisReport(outcome: .updated(finalURL: finalURL, renamed: renamed, moved: moved,
                                                  titleKept: titleKept, suggestedTitle: suggestedTitle),
                                // An Undo of this run's move during the write step put the file back: nothing to undo.
                                undoRecordID: renamed || moved ? undoRecordID : nil)
    }

    /// Step 8's move rule: the pipeline's (`destination(for:settings:)`), except that with the subfolder rule Off a file
    /// already inside the organized folder stays in its folder (nil: renamed in place). The spec's step 8 would move a
    /// sorted file back to the organized folder's root, but "Out of Scope" says nothing moves files out of subfolders
    /// when sorting is turned off other than Undo; the safer reading wins (wiki, PR 48 final review).
    func reanalysisDestination(for url: URL, analysis: ScreenshotAnalysis, settings: AppSettings) -> Destination? {
        guard let target = destination(for: analysis, settings: settings) else { return nil }
        if settings.subfolderRule == .off, Self.isInside(url.path, folder: target.organizedFolder) { return nil }
        return target
    }

    /// The last conflict's report: what this run did to the file. `finalURL` is where the last attempt left it. Moved
    /// when an attempt moved it (`movedFrom`) and it is still at `finalURL` (an Undo of that move put it back: then
    /// there is nothing to undo).
    private static func notSaved(at finalURL: URL, step: UpdateStep) -> ReanalysisReport {
        guard let start = step.movedFrom, finalURL != start, FileManager.default.fileExists(atPath: finalURL.path)
        else { return ReanalysisReport(outcome: .notSaved(movedTo: nil, renamed: false, moved: false)) }
        let renamed = finalURL.lastPathComponent != start.lastPathComponent
        let moved = finalURL.deletingLastPathComponent().path != start.deletingLastPathComponent().path
        return ReanalysisReport(outcome: .notSaved(movedTo: finalURL, renamed: renamed, moved: moved),
                                undoRecordID: step.undoRecordID)
    }

    /// The row's note after a re-analysis: earlier parts, minus the ones this run makes stale, then this run's
    /// notes, then one "analyzed again". Stale: an earlier run's "kept name: …" (it described the old analysis or a
    /// rename that is tried again; "kept name: rename failed (…)" too, from `place`) and, when this run wrote Finder
    /// metadata again, an earlier "Finder metadata not written (…)" (`writeFinderMetadata`). Other parts, such as
    /// "renamed by the user" or "undo record not written", describe things that still hold and stay.
    static func note(after earlier: String?, adding notes: [String], touchedFile: Bool) -> String {
        let stalePrefixes = ["kept name:"] + (touchedFile ? ["Finder metadata not written"] : [])
        let kept = (earlier?.components(separatedBy: "; ") ?? []).filter { part in
            part != analyzedAgainNote && !stalePrefixes.contains { part.hasPrefix($0) }
        }
        return (kept + notes + [analyzedAgainNote]).joined(separator: "; ")
    }
}
