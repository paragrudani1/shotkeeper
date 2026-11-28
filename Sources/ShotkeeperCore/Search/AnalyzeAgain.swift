import Foundation

// Analyze Again from the search window (wave 2 ticket 08; spec "Analyze Again: queue", "Consent"; design §5.1, §5.3,
// §5.4, §9). The app enqueues `.reanalyze(rowID:)` at the front of `ProcessingQueue` with a `UserUploadRequest`, and
// `ScreenshotProcessor.reanalyze` does the work. This file decides what the panel offers, what each queue state and
// each outcome says, and what is announced. It decides nothing about sending: `UploadConsent.decide` does, on the
// job's own snapshot (CODING_STANDARDS #2).

/// Whether Analyze Again can be offered, from `BackendGate` (UI only). `available` names where it sends.
public enum AnalyzeAgainAvailability: Equatable, Sendable {
    case available(AnalyzeAgainDestination)
    /// Setup not finished, a missing token or model, or the destination not allowed: the gate's reason
    /// ("Cloudflare API token is not set"). Until ticket 09 asks for consent in the panel, "not allowed" is one of
    /// these too.
    case unavailable(reason: String)

    /// From the selected backend and its readiness (`BackendGate.readiness`): ready means set up AND allowed (or
    /// local), which is when a `UserUploadRequest` may be issued (`UserUploadRequests.request(forSelectedIn:madeIn:)`).
    public init(settings: AppSettings, readiness: BackendReadiness) {
        switch readiness {
        case .ready:
            self = .available(AnalyzeAgainDestination(target: UploadTarget(settings: settings)))
        case .needsConsent, .notConfigured:
            self = .unavailable(reason: BackendGate.reason(for: readiness) ?? "the model is not ready yet")
        }
    }
}

/// Where Analyze Again sends, for the ✦ tooltip and VoiceOver hint (design §5.1).
public enum AnalyzeAgainDestination: Equatable, Sendable {
    case thisMac
    case cloudflare
    case openRouter
    /// A custom endpoint, by its host.
    case customEndpoint(host: String)

    public init(target: UploadTarget) {
        switch target {
        case .thisMac: self = .thisMac
        case .cloudflare: self = .cloudflare
        case .openRouter: self = .openRouter
        case .customEndpoint(let identity): self = .customEndpoint(host: identity.host)
        case .unidentifiedEndpoint: self = .customEndpoint(host: "the custom endpoint")
        }
    }

    /// "your Cloudflare account", "OpenRouter", "gpu-box.lan"; nil on this Mac.
    public var shortName: String? {
        switch self {
        case .thisMac: return nil
        case .cloudflare: return "your Cloudflare account"
        case .openRouter: return "OpenRouter"
        case .customEndpoint(let host): return host
        }
    }
}

/// What a press of ✦ or ⇧⌘E does (`SearchWindowState.pressAnalyzeAgain()`).
public enum AnalyzeAgainPress: Equatable, Sendable {
    /// No selection: the key is not consumed.
    case noSelection
    /// The row is already waiting or being analyzed: nothing happens (story 63); ⇧⌘E beeps.
    case alreadyQueued
    /// Analyze Again is not available: the status line says why ("Analyze Again needs a model: …"), ⇧⌘E beeps, and
    /// this is announced. Nothing is queued or sent.
    case unavailable(announcement: String)
    /// Issue a `UserUploadRequest` for the destination selected now and enqueue `.reanalyze(rowID:)` at the front.
    /// The row already shows "Waiting to analyze…"; announce `announcement`.
    case enqueue(rowID: Int64, announcement: String)
}

/// The ✦ button for the selected row (design §5.1, §5.3).
public struct AnalyzeAgainButton: Equatable, Sendable {
    /// False while the row is queued or analyzing.
    public var isEnabled: Bool
    /// Not available (no model, not allowed): drawn disabled, but a click still shows the reason line (design §5.3,
    /// "A disabled ✦ still explains itself").
    public var looksDisabled: Bool
    public var help: String
    public var accessibilityLabel: String { "Analyze Again" }
    /// "Sends this screenshot to your Cloudflare account again", "Runs on this Mac", plus "Your name is kept.".
    public var accessibilityHint: String?
}

/// How an Analyze Again job ended, for the panel or the hidden-panel toast.
public enum AnalyzeAgainResult: Equatable, Sendable {
    /// `ScreenshotProcessor.reanalyzeWithReport` returned (updated, refused or skipped).
    case finished(ReanalysisReport)
    /// It threw, and the queue gave up (or the error is not retried): the screenshot is unchanged.
    case failed(UserFacingProblem)
}

/// What the panel did with a result: what to announce (design §9), and whether the title turns over.
public struct AnalyzeAgainFeedback: Equatable, Sendable {
    public var announcement: String
    /// The row's title changed: the old one moves into the status line, struck through (design §2).
    public var turnsOver: Bool
}

/// Analyze Again jobs as the app sees them, from the queue's per-job states and the handler's results (the
/// coordinator owns one). A job that leaves the queue without a result failed: the queue gave up after its retries,
/// or the error is not retried; the last attempt's problem says why.
public struct AnalyzeAgainTracker: Equatable, Sendable {
    /// Queued or running Analyze Again jobs, by row id.
    public private(set) var jobs: [Int64: QueueJobState] = [:]
    /// Enqueued, but not yet in a queue update (the update may still be on its way).
    private var notSeenYet: Set<Int64> = []
    /// Finished (result delivered), while queue updates may still list the job: those entries are stale.
    private var finishedNotGone: Set<Int64> = []
    private var lastProblem: [Int64: UserFacingProblem] = [:]

    /// When a job left the queue without a result and no attempt said why.
    public static let unfinished = UserFacingProblem(message: "the analysis stopped before it finished")

    public init() {}

    /// The press was enqueued: the row shows "Waiting to analyze…" at once.
    ///
    /// A press right after a result, before the queue dropped the finished job, keeps ignoring that job's queue
    /// updates until one no longer lists it (review of PR #45). The queue publishes the drop before it lists a new job
    /// for the row, so the new job's states count from then on. If the queue ignored the press (the finished job was
    /// still running there), `notEnqueued(_:)` takes it back.
    public mutating func enqueued(_ rowID: Int64) {
        jobs[rowID] = .queued
        notSeenYet.insert(rowID)
        lastProblem[rowID] = nil
    }

    /// The queue ignored the press (`ProcessingQueue.enqueue` returned false: the same job was still running, just
    /// finishing). Nothing was queued and nothing failed: the row goes back to no job, without a failure line.
    public mutating func notEnqueued(_ rowID: Int64) {
        guard notSeenYet.contains(rowID) else { return }
        jobs[rowID] = nil
        notSeenYet.remove(rowID)
    }

    /// An attempt threw; the queue may retry it. Kept as the reason if the job then leaves the queue.
    public mutating func attemptFailed(_ rowID: Int64, _ problem: UserFacingProblem) {
        lastProblem[rowID] = problem
    }

    /// The handler delivered the result: the job is over, whatever later queue updates still say.
    public mutating func finished(_ rowID: Int64) {
        jobs[rowID] = nil
        notSeenYet.remove(rowID)
        lastProblem[rowID] = nil
        finishedNotGone.insert(rowID)
    }

    /// A queue update (`ProcessingQueue.jobStateUpdates()`). Returns the rows whose job left the queue without a
    /// result, with why they failed.
    public mutating func update(_ states: [QueueJob: QueueJobState]) -> [Int64: UserFacingProblem] {
        var listed: [Int64: QueueJobState] = [:]
        for (job, state) in states {
            if case .reanalyze(let rowID) = job { listed[rowID] = state }
        }
        finishedNotGone.formIntersection(listed.keys)
        for (rowID, state) in listed where !finishedNotGone.contains(rowID) {
            jobs[rowID] = state
            notSeenYet.remove(rowID)
        }
        var failed: [Int64: UserFacingProblem] = [:]
        for rowID in jobs.keys where listed[rowID] == nil && !notSeenYet.contains(rowID) {
            jobs[rowID] = nil
            failed[rowID] = lastProblem.removeValue(forKey: rowID) ?? Self.unfinished
        }
        return failed
    }
}

// MARK: - Wording (design §5.3, American spelling)

extension SearchStatusLine {
    /// "Waiting to analyze…" (queued), with the queue's hold when it is held.
    public static func analyzeAgainJob(_ state: QueueJobState, time: TimeLabel, now: Date) -> SearchStatusLine {
        switch state {
        case .queued:
            return SearchStatusLine(symbol: "clock", tone: .secondary, lead: "Waiting to analyze…")
        case .running:
            return SearchStatusLine(symbol: "sparkles", tone: .brand, lead: "Analyzing…", showsSpinner: true)
        case .held(.offline):
            return SearchStatusLine(symbol: "wifi.slash", tone: .warning, lead: "Waiting to analyze:",
                                    detail: "you're offline. It starts when the connection is back.")
        case .held(.needsAttention(let reason)):
            return SearchStatusLine(symbol: "exclamationmark.triangle.fill", tone: .warning, lead: "Waiting to analyze:",
                                    detail: sentenceEnd(reason),
                                    button: SearchStatusLineButton(title: "Fix Settings…", action: .fixSettings))
        case .held(.paused(let until)):
            // Not in design §5.3 (a queue pause holds the job; Pause's exclusion window refuses it instead).
            let detail = until.map { "Shotkeeper is paused until \(time.timeOrDateTime($0, now: now))." }
                ?? "Shotkeeper is paused."
            return SearchStatusLine(symbol: "pause.circle", tone: .warning, lead: "Waiting to analyze:", detail: detail)
        }
    }

    /// Interim (until ticket 09 asks for consent): Analyze Again is not available. Nothing was queued or sent.
    public static func analyzeAgainNeedsAModel(_ reason: String) -> SearchStatusLine {
        SearchStatusLine(symbol: "exclamationmark.triangle.fill", tone: .warning, lead: "Analyze Again needs a model:",
                         detail: sentenceEnd(reason),
                         button: SearchStatusLineButton(title: "Fix Settings…", action: .fixSettings))
    }

    /// The request was dropped before it ran: the backend, endpoint or grants changed (spec copy; ticket 09 owns
    /// the snapshot).
    public static let analyzeAgainDropped = SearchStatusLine(
        symbol: "exclamationmark.triangle.fill", tone: .warning, lead: "The destination changed. Analyze again.")

    /// "Could not analyze again: <readable message>. The screenshot is unchanged.", Fix Settings… only when the
    /// problem is fixed there.
    public static func analyzeAgainFailed(_ problem: UserFacingProblem) -> SearchStatusLine {
        SearchStatusLine(symbol: "exclamationmark.octagon.fill", tone: .error, lead: "Could not analyze again:",
                         detail: "\(sentenceEnd(problem.message)) The screenshot is unchanged.",
                         button: problem.needsSettings
                             ? SearchStatusLineButton(title: "Fix Settings…", action: .fixSettings) : nil)
    }

    /// The line for a finished re-analysis (design §5.3). `before` is the row as it was (its title turns over).
    public static func analyzedAgain(_ report: ReanalysisReport, time: TimeLabel, now: Date) -> SearchStatusLine {
        switch report.outcome {
        case .refused(let refusal):
            return SearchStatusLine(symbol: refusal.symbol, tone: .warning, lead: "Not analyzed:",
                                    detail: refusal.reason(time: time, now: now))
        case .skipped(.awaitingConsent):
            return analyzeAgainDropped
        case .notSaved(let movedTo, let renamed, let moved):
            return analyzeAgainNotSaved(movedTo: movedTo, renamed: renamed, moved: moved,
                                        undoRecordID: report.undoRecordID)
        case .updated(let finalURL, let renamed, let moved, let kept, let suggestion):
            let place = moved ? ", now in \(finalURL.deletingLastPathComponent().lastPathComponent)" : ""
            if renamed && kept == nil {
                let old = report.before.map { URL(fileURLWithPath: $0.path).deletingPathExtension().lastPathComponent }
                return SearchStatusLine(symbol: "sparkles", tone: .brand, lead: "Analyzed again\(place)",
                                        struckTitle: old)
            }
            switch kept {
            case .yourName?:
                guard let suggestion else {
                    return SearchStatusLine(symbol: "sparkles", tone: .brand, lead: "Analyzed again\(place). Kept your name.",
                                            detail: "The model gave no usable title.")
                }
                return SearchStatusLine(symbol: "sparkles", tone: .brand, lead: "Analyzed again\(place). Kept your name.",
                                        detail: "Suggested: “\(suggestion)”",
                                        button: SearchStatusLineButton(title: "Use This Name", isPrimary: true,
                                                                       action: .useSuggestedName(suggestion)),
                                        detailOnOwnLine: true)
            case .restoredByUndo?:
                return SearchStatusLine(symbol: "sparkles", tone: .brand, lead: "Analyzed again. Kept the original name",
                                        detail: "because you restored it with Undo. Description and tags are updated.")
            case let reason?:
                return SearchStatusLine(symbol: "sparkles", tone: .brand, lead: "Analyzed again\(place).",
                                        detail: "The name stays: \(reason.phrase).")
            case nil:
                return SearchStatusLine(symbol: "sparkles", tone: .brand, lead: "Analyzed again\(place).",
                                        detail: "The title is the same as before. Description and tags are updated.")
            }
        }
    }

    /// The analysis was not saved: the row changed twice while it was written (`.notSaved`, review of PR #45). New
    /// copy in design §5.3's form ("Not analyzed: …"): the file is there, so it does not say it is gone. When this
    /// run renamed or moved it, the line says where it is now and offers Undo with the run's undo record.
    public static func analyzeAgainNotSaved(movedTo: URL?, renamed: Bool, moved: Bool,
                                            undoRecordID: UUID?) -> SearchStatusLine {
        let changed = "the screenshot changed while it was analyzed."
        guard let movedTo, renamed || moved else {
            return SearchStatusLine(symbol: "exclamationmark.triangle.fill", tone: .warning, lead: "Not saved:",
                                    detail: "\(changed) Nothing was updated. Analyze again to try once more.")
        }
        return SearchStatusLine(symbol: "exclamationmark.triangle.fill", tone: .warning, lead: "Not saved:",
                                detail: "\(changed) \(notSavedPlace(movedTo, renamed: renamed, moved: moved)), but its "
                                    + "description and tags were not updated.",
                                button: undoRecordID.map { SearchStatusLineButton(title: "Undo", action: .undo($0)) })
    }

    /// "It was renamed to “Acme Invoice”", "It was moved to Receipts", "It was renamed to “…” and moved to Receipts".
    static func notSavedPlace(_ url: URL, renamed: Bool, moved: Bool) -> String {
        let stem = url.deletingPathExtension().lastPathComponent
        let folder = url.deletingLastPathComponent().lastPathComponent
        switch (renamed, moved) {
        case (true, true): return "It was renamed to “\(stem)” and moved to \(folder)"
        case (true, false): return "It was renamed to “\(stem)”"
        default: return "It was moved to \(folder)"
        }
    }

    /// After the not-saved line's Undo: the file is back.
    public static func analyzeAgainUndone(to url: URL) -> SearchStatusLine {
        SearchStatusLine(symbol: "arrow.uturn.backward", tone: .secondary, lead: "Undone.",
                         detail: "The file is back as “\(url.deletingPathExtension().lastPathComponent)”.")
    }

    /// The not-saved line's Undo failed: "Could not undo: <readable message>."
    public static func analyzeAgainUndoFailed(_ problem: UserFacingProblem) -> SearchStatusLine {
        SearchStatusLine(symbol: "exclamationmark.octagon.fill", tone: .error, lead: "Could not undo:",
                         detail: sentenceEnd(problem.message))
    }

    /// `text` with a full stop at the end.
    static func sentenceEnd(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        return trimmed.hasSuffix(".") ? trimmed : trimmed + "."
    }
}

extension TitleKeptReason {
    /// After "The name stays: " (design §5.3; `renameFailed` is new copy, wiki ticket 06).
    public var phrase: String {
        switch self {
        case .yourName: return "it is the name you gave it"
        case .restoredByUndo: return "you restored it with Undo"
        case .lowConfidence: return "the new title is a low-confidence guess"
        case .renameOff: return "renaming is off in Settings"
        case .unusable: return "the model gave no usable title"
        case .renameFailed: return "it could not be renamed"
        }
    }
}

extension ReanalysisRefusal {
    var symbol: String {
        switch self {
        case .excluded: return "eye.slash"
        case .paused: return "pause.circle"
        case .missing, .notDone: return "exclamationmark.triangle.fill"
        }
    }

    /// After "Not analyzed: " (design §5.3). `.notDone` is new copy (wiki ticket 06 asked for it).
    func reason(time: TimeLabel, now: Date) -> String {
        switch self {
        case .excluded(let rule):
            let name = rule.pattern.trimmingCharacters(in: .whitespacesAndNewlines)
            let match = name.isEmpty ? "it matches one of your exclude rules" : "it matches your exclude rule “\(name)”"
            return "\(match). Screenshots that match a rule are never sent."
        case .paused(let until):
            let when = until == .distantFuture ? "is paused" : "is paused until \(time.timeOrDateTime(until, now: now))"
            return "Shotkeeper \(when). Resume from the menu bar first."
        case .missing:
            return "this file is no longer there. It was moved or deleted after it was indexed."
        case .notDone:
            return "this screenshot is being processed right now. Try again when it's done."
        }
    }
}

// MARK: - Search window state

/// "Use This Name" from a status line: rename row `rowID` to the suggestion (`ScreenshotProcessor.rename(rowID:to:
/// asSuggestedTitle: true)`). Its own route, independent of the name editor (review of PR 42).
public struct SuggestedNameCommit: Equatable, Sendable {
    public var rowID: Int64
    public var title: String
}

/// "Undo" on a not-saved line: put back row `rowID`'s file with undo record `recordID`
/// (`ScreenshotProcessor.undo(id:)`).
public struct AnalyzeAgainUndo: Equatable, Sendable {
    public var rowID: Int64
    public var recordID: UUID
}

extension SearchWindowState {
    // MARK: ✦ and ⇧⌘E

    /// The ✦ button for the selected row; nil without a selection.
    public var analyzeAgainButton: AnalyzeAgainButton? {
        guard let selected else { return nil }
        let key = SearchKeyMap.commandShortcutText(for: .analyzeAgain) ?? ""
        switch analyzeAgainJobs[selected.id] {
        case .running?:
            return AnalyzeAgainButton(isEnabled: false, looksDisabled: true, help: "Analyzing this screenshot",
                                      accessibilityHint: nil)
        case .queued?, .held?:
            return AnalyzeAgainButton(isEnabled: false, looksDisabled: true,
                                      help: "Already waiting to analyze this screenshot", accessibilityHint: nil)
        case nil:
            break
        }
        switch analyzeAgainAvailability {
        case .unavailable(let reason):
            return AnalyzeAgainButton(isEnabled: true, looksDisabled: true,
                                      help: SearchStatusLine.analyzeAgainNeedsAModel(reason).text, accessibilityHint: nil)
        case .available(let destination):
            let yours = selected.titleSource == .user
            let help = destination == .thisMac ? "Analyze this screenshot again on this Mac (\(key))"
                : "Analyze this screenshot again (\(key))"
            let hint = destination.shortName.map { "Sends this screenshot to \($0) again" } ?? "Runs on this Mac"
            return AnalyzeAgainButton(isEnabled: true, looksDisabled: false,
                                      help: yours ? help + ". Your name is kept." : help,
                                      accessibilityHint: yours ? hint + ". Your name is kept." : hint)
        }
    }

    /// ✦ or ⇧⌘E on the selected row. Ignored while a picker or the name editor is open (`SearchPanelController`
    /// doesn't call it then).
    public mutating func pressAnalyzeAgain() -> AnalyzeAgainPress {
        guard let selected else { return .noSelection }
        if analyzeAgainJobs[selected.id] != nil { return .alreadyQueued }
        switch analyzeAgainAvailability {
        case .unavailable(let reason):
            let line = SearchStatusLine.analyzeAgainNeedsAModel(reason)
            statusLines[selected.id] = line
            return .unavailable(announcement: line.text)
        case .available:
            analyzeAgainJobs[selected.id] = .queued
            statusLines[selected.id] = nil
            return .enqueue(rowID: selected.id, announcement: "Waiting to analyze")
        }
    }

    /// The press was not enqueued after all: no request could be issued because the destination is no longer allowed
    /// (or changed) at the click. The row says why; nothing was queued or sent.
    public mutating func analyzeAgainNotQueued(rowID: Int64, reason: String) -> String {
        analyzeAgainJobs[rowID] = nil
        let line = SearchStatusLine.analyzeAgainNeedsAModel(reason)
        statusLines[rowID] = line
        return line.text
    }

    /// The queue's Analyze Again jobs (`AnalyzeAgainTracker.jobs`). Returns what to announce for the selected row:
    /// "Analyzing" when its job starts (design §9), nil otherwise.
    public mutating func setAnalyzeAgainJobs(_ jobs: [Int64: QueueJobState]) -> String? {
        let before = selected.flatMap { analyzeAgainJobs[$0.id] }
        analyzeAgainJobs = jobs
        guard let id = selected?.id, let state = jobs[id], state != before else { return nil }
        switch state {
        case .running: return "Analyzing"
        case .queued: return before == nil ? "Waiting to analyze" : nil
        case .held: return SearchStatusLine.analyzeAgainJob(state, time: time, now: now).text
        }
    }

    /// A result for row `rowID` (the panel is showing). The row's line says what happened; a new name shows at once
    /// (the change feed's refresh brings the rest: description, tags, type, source).
    public mutating func finishAnalyzeAgain(rowID: Int64, _ result: AnalyzeAgainResult) -> AnalyzeAgainFeedback {
        analyzeAgainJobs[rowID] = nil
        let line: SearchStatusLine
        var turnsOver = false
        var announcement: String?
        switch result {
        case .failed(let problem):
            line = .analyzeAgainFailed(problem)
        case .finished(let report):
            line = .analyzedAgain(report, time: time, now: now)
            if case .notSaved(let movedTo?, _, _) = report.outcome,
               let index = items.firstIndex(where: { $0.id == rowID }) {
                // Not saved, but the file has its new name or folder: the row shows it there (and Undo finds it).
                items[index].path = movedTo.path
                items[index].title = movedTo.deletingPathExtension().lastPathComponent
            }
            if case .updated(let finalURL, let renamed, _, let kept, let suggestion) = report.outcome {
                let stem = finalURL.deletingPathExtension().lastPathComponent
                if let index = items.firstIndex(where: { $0.id == rowID }) {
                    items[index].path = finalURL.path
                    turnsOver = renamed && kept == nil && items[index].title != stem
                    items[index].title = stem
                }
                if renamed && kept == nil {
                    announcement = "Analyzed again. Renamed to \(stem)."
                } else if kept == .yourName, let suggestion {
                    announcement = "Analyzed again. Kept your name. Suggested name: \(suggestion)."
                }
            }
        }
        statusLines[rowID] = line
        return AnalyzeAgainFeedback(announcement: announcement ?? line.text, turnsOver: turnsOver)
    }

    /// The selected row's title is dimmed to 45% while it is analyzed (design §5.3).
    public func isAnalyzing(_ id: Int64) -> Bool {
        analyzeAgainJobs[id] == .running
    }

    // MARK: Undo on a not-saved line

    /// "Undo" on the selected row's not-saved line: what to undo. Nil unless that line offers this Undo. The button
    /// leaves the line at once, so a second click undoes nothing.
    public mutating func undoFromStatusLine(_ recordID: UUID) -> AnalyzeAgainUndo? {
        guard let selected, var line = statusLines[selected.id], line.button?.action == .undo(recordID) else { return nil }
        line.button = nil
        statusLines[selected.id] = line
        return AnalyzeAgainUndo(rowID: selected.id, recordID: recordID)
    }

    /// The Undo put the file back at `url`: the row shows it there at once (the change feed's refresh brings the
    /// rest). Returns what to announce.
    public mutating func finishUndoFromStatusLine(_ undo: AnalyzeAgainUndo, restoredTo url: URL) -> String {
        let url = url.standardizedFileURL
        if let index = items.firstIndex(where: { $0.id == undo.rowID }) {
            items[index].path = url.path
            items[index].title = url.deletingPathExtension().lastPathComponent
        }
        let line = SearchStatusLine.analyzeAgainUndone(to: url)
        statusLines[undo.rowID] = line
        return line.text
    }

    /// The Undo failed (the file was moved or renamed since, or its old name is taken). Returns what to announce.
    public mutating func finishUndoFromStatusLine(_ undo: AnalyzeAgainUndo, failed problem: UserFacingProblem) -> String {
        let line = SearchStatusLine.analyzeAgainUndoFailed(problem)
        statusLines[undo.rowID] = line
        return line.text
    }

    // MARK: Use This Name

    /// "Use This Name" on the selected row's line: what to rename. Nil when the selection is not on a row with that
    /// suggestion, or its save is already running.
    public mutating func useSuggestedName(_ title: String) -> SuggestedNameCommit? {
        guard let selected, !suggestedNameSaves.contains(selected.id),
              statusLines[selected.id]?.button?.action == .useSuggestedName(title) else { return nil }
        suggestedNameSaves.insert(selected.id)
        return SuggestedNameCommit(rowID: selected.id, title: title)
    }

    /// Use This Name worked: the ordinary Edit name success ("✓ Renamed", status line cleared, or the clash line), and
    /// the selection follows the row after the refresh, with or without an open editor (review of PR 42: `finishEdit`
    /// shows nothing when no editor is open). `.unchanged` when the file already had that name (the mark is cleared).
    public mutating func finishUseSuggestedName(_ commit: SuggestedNameCommit,
                                                renamed result: ManualRenameResult) -> NameEditFeedback {
        suggestedNameSaves.remove(commit.rowID)
        let final = result.finalURL.standardizedFileURL
        let finalStem = final.deletingPathExtension().lastPathComponent
        statusLines[commit.rowID] = result.takenStem.map { SearchStatusLine.renamed(to: finalStem, taken: $0) }
        guard let index = items.firstIndex(where: { $0.id == commit.rowID }) else {
            return result.undoRecordID == nil ? .unchanged : .renamed(announcement: "Renamed to \(finalStem)")
        }
        items[index].titleSource = .model
        let moved = items[index].path != final.path
        items[index].path = final.path
        items[index].title = finalStem
        guard result.undoRecordID != nil || moved else { return .unchanged }
        if selected?.id == commit.rowID { pendingRename = PendingRename(rowID: commit.rowID, finalPath: final.path) }
        return .renamed(announcement: "Renamed to \(finalStem)")
    }

    /// Use This Name threw: the missing-file pill for a file that is gone, else "Could not rename: …" on the line.
    public mutating func finishUseSuggestedName(_ commit: SuggestedNameCommit, failed error: any Error) -> NameEditFeedback {
        suggestedNameSaves.remove(commit.rowID)
        if case FileOrganizerError.sourceMissing = error { return .fileMissing }
        let message = SearchStatusLine.sentenceEnd("Could not rename: \(UserFacingError.problem(for: error).message)")
        statusLines[commit.rowID] = SearchStatusLine(symbol: "exclamationmark.octagon.fill", tone: .error, lead: message)
        return .editorStays(message: message)
    }
}
