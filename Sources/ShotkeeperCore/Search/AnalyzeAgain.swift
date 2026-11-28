import Foundation

// Analyze Again from the search window (wave 2 tickets 08–09; spec "Analyze Again: queue", "Consent"; design §5.1,
// §5.3, §5.4, §6, §9). The app enqueues `.reanalyze(rowID:)` at the front of `ProcessingQueue` with a
// `UserUploadRequest`, and `ScreenshotProcessor.reanalyze` does the work. This file decides what the panel offers,
// when it asks first (the consent card), what each queue state and each outcome says, and what is announced. It
// decides nothing about sending: `UploadConsent.decide` does, on the job's own snapshot (CODING_STANDARDS #2).

/// Whether Analyze Again can be offered, from `BackendGate` (UI only). `available` names where it sends.
public enum AnalyzeAgainAvailability: Equatable, Sendable {
    case available(AnalyzeAgainDestination)
    /// Set up, but the selected destination has no grant: a press asks first (the consent card, ticket 09).
    case asksFirst(AnalyzeAgainConsent)
    /// The backend is not ready (setup not finished, a missing token or model): the gate's reason ("Cloudflare API
    /// token is not set"). "Analyze Again needs a model: …".
    case unavailable(reason: String)
    /// A custom endpoint whose URL has no identity (`UploadTarget.unidentifiedEndpoint`): it can never be allowed.
    case endpointUnidentified
    /// The index never opened: nothing to analyze again.
    case noIndex(reason: String)
    /// Shotkeeper is paused (wave 2 story 50: refuse while paused, with a message saying so). `until` is the Pause's
    /// end; nil = until resumed. A press shows "Not analyzed: Shotkeeper is paused…" and nothing is queued or sent.
    case paused(until: Date?)

    /// From the selected backend and its readiness (`BackendGate.readiness`): ready means set up AND allowed (or
    /// local), which is when a `UserUploadRequest` may be issued (`UserUploadRequests.request(forSelectedIn:madeIn:)`).
    /// Set up but not allowed asks first, with the question Settings asks (`BackendGate.consentRequest(for:)`) and
    /// `generation` (`UserUploadRequests.generation` now), so an Allow after any backend, endpoint or grant change
    /// grants nothing (`SearchWindowState.allowConsent(current:)`).
    ///
    /// Paused comes first, whatever the backend: the queue is paused (`queueStatus`, either Pause in the menu), or
    /// the settings' pause window covers `now` (it is set at the click, before the queue hears of it). A job already
    /// waiting when the Pause starts is dropped by the queue (`QueueJobEnd.droppedByPause`).
    ///
    /// A custom endpoint whose URL was typed but has no identity (no http(s) scheme or no host, e.g.
    /// "gpu-box.lan:8080") is `.endpointUnidentified` (design §5.3, "Not available, unidentified endpoint"). The gate
    /// checks the URL first, so such settings read `.notConfigured("Custom endpoint URL is not set")`, never
    /// `.needsConsent` (review of PR #47); an empty URL keeps the gate's reason ("needs a model").
    public init(settings: AppSettings, readiness: BackendReadiness, generation: Int, queueStatus: QueueStatus = .idle,
                now: Date = Date()) {
        if case .paused(let until) = queueStatus {
            self = .paused(until: until)
            return
        }
        if settings.excludeRules.isPaused(at: now) {
            self = .paused(until: settings.excludeRules.pausedUntil)
            return
        }
        if readiness != .ready, Self.hasIncompleteEndpoint(settings) {
            self = .endpointUnidentified
            return
        }
        switch readiness {
        case .ready:
            self = .available(AnalyzeAgainDestination(target: UploadTarget(settings: settings)))
        case .notConfigured:
            self = .unavailable(reason: BackendGate.reason(for: readiness) ?? "the model is not ready yet")
        case .needsConsent:
            if let request = BackendGate.consentRequest(for: settings) {
                self = .asksFirst(AnalyzeAgainConsent(request: request, generation: generation))
            } else {
                self = .unavailable(reason: BackendGate.consentReason)  // nothing to name: not expected
            }
        }
    }

    /// The custom endpoint is selected and a URL was entered, but it names no endpoint that could be allowed.
    static func hasIncompleteEndpoint(_ settings: AppSettings) -> Bool {
        settings.backend == .customEndpoint && settings.customEndpointURL != nil
            && UploadTarget(settings: settings) == .unidentifiedEndpoint
    }
}

/// The consent question captured at a press (spec: "presents the `ConsentRequest` captured at the press"), and the
/// `UserUploadRequests.generation` it was captured in.
public struct AnalyzeAgainConsent: Equatable, Sendable {
    public var request: ConsentRequest
    public var generation: Int

    public init(request: ConsentRequest, generation: Int) {
        self.request = request
        self.generation = generation
    }

    /// Where it would send, for the ✦ hint.
    public var destination: AnalyzeAgainDestination {
        switch request.destination {
        case .cloudflare: return .cloudflare
        case .openRouter: return .openRouter
        case .customEndpoint: return .customEndpoint(host: request.endpoint?.host ?? "the custom endpoint")
        }
    }
}

/// The consent card over the preview of row `rowID` (design §6). It never takes the keyboard: the search field keeps
/// it, and the panel routes ↩ (Allow) and Esc (Cancel) to the card (`SearchWindowState.consentCardKey`).
public struct AnalyzeAgainConsentCard: Equatable, Sendable {
    public var rowID: Int64
    public var consent: AnalyzeAgainConsent

    /// Settings' question word for word, plus a period: "Screenshots will be sent to your Cloudflare account."
    public var title: String { consent.request.prompt + "." }
    /// What happens to this screenshot and to new ones (design §6, spec departure 1; American spelling).
    public static let message = "Allow it to analyze this screenshot now. Shotkeeper then also sends each new "
        + "screenshot there to name it. Older screenshots are sent only when you ask."
    /// Read when the card opens (design §9).
    public var announcement: String { "\(title) Allow or Cancel." }
}

/// What Allow on the consent card does (`SearchWindowState.allowConsent(current:)`).
public enum AnalyzeAgainConsentAllow: Equatable, Sendable {
    /// No card is open (a second click, or it closed meanwhile): nothing happens.
    case none
    /// Nothing changed since the press: grant `request` through the existing granting path (Settings'
    /// `AppCoordinator.allowUploads`, `BackendGate.granting`), then issue a request with the generation after that
    /// grant and enqueue row `rowID`. The row already shows "Waiting to analyze…"; announce `announcement`.
    case grant(rowID: Int64, request: ConsentRequest, announcement: String)
    /// The backend, endpoint, grants or readiness changed while the card was open: nothing is granted or sent, and
    /// the row says "The destination changed. Analyze again.". Paused meanwhile: the row says Shotkeeper is paused
    /// instead (story 50). Announce `announcement`.
    case dropped(rowID: Int64, announcement: String)
}

/// A key while the consent card is open (design §9; `SearchWindowState.consentCardKey`).
public enum ConsentCardKey: Equatable, Sendable {
    /// ↩ (or the keypad's Enter): Allow.
    case allow
    /// Esc: Cancel.
    case cancel
    /// Tab with Full Keyboard Access, or Space on a focused card button: AppKit handles it.
    case passThrough
    /// Everything else, typing included: consumed and ignored, so the query can't change under the question.
    case ignored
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
    /// The row is already waiting or being analyzed, or the consent card is already open: nothing happens (story
    /// 63); ⇧⌘E beeps.
    case alreadyQueued
    /// Analyze Again is not available: the status line says why ("Analyze Again needs a model: …", "Analyze Again is
    /// off: …"), ⇧⌘E beeps, and this is announced. Nothing is queued or sent.
    case unavailable(announcement: String)
    /// The destination is not allowed: the consent card opens over the preview (design §6) with the question captured
    /// now. Nothing is queued or sent until Allow. Announce `card.announcement`.
    case askConsent(AnalyzeAgainConsentCard)
    /// Issue a `UserUploadRequest` for the destination selected now and enqueue `.reanalyze(rowID:)` at the front.
    /// The row already shows "Waiting to analyze…"; announce `announcement`.
    case enqueue(rowID: Int64, announcement: String)
}

/// The ✦ button for the selected row (design §5.1, §5.3).
public struct AnalyzeAgainButton: Equatable, Sendable {
    /// False while the row is queued or analyzing.
    public var isEnabled: Bool
    /// Not available (no model, unidentified endpoint, no index): drawn disabled, but a click still shows the
    /// reason line (design §5.3, "A disabled ✦ still explains itself").
    public var looksDisabled: Bool
    /// The consent card for this row is open (design §5.3, "Asking for consent": pressed look).
    public var isPressed: Bool = false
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

    /// A queue update with the jobs the queue ended itself (`ProcessingQueue.jobUpdates()`). Returns how each row's
    /// job ended when it left the queue without a result from the handler: dropped by a Pause (`.refused(.paused)`,
    /// story 50: nothing was sent, and nothing will be after the Pause), or failed.
    public mutating func update(_ update: QueueJobUpdate) -> [Int64: AnalyzeAgainResult] {
        var results: [Int64: AnalyzeAgainResult] = [:]
        for (job, end) in update.ended {
            guard case .reanalyze(let rowID) = job, jobs[rowID] != nil else { continue }
            jobs[rowID] = nil
            notSeenYet.remove(rowID)
            lastProblem[rowID] = nil  // a failed attempt before the Pause: the Pause is why it ended
            switch end {
            case .droppedByPause(let until):
                results[rowID] = .finished(ReanalysisReport(outcome: .refused(.paused(until: until ?? .distantFuture))))
            }
        }
        for (rowID, problem) in self.update(update.states) { results[rowID] = .failed(problem) }
        return results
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
            // Not in design §5.3, and not expected: a Pause drops Analyze Again jobs (`QueueJobEnd.droppedByPause`).
            let detail = until.map { "Shotkeeper is paused until \(time.timeOrDateTime($0, now: now))." }
                ?? "Shotkeeper is paused."
            return SearchStatusLine(symbol: "pause.circle", tone: .warning, lead: "Waiting to analyze:", detail: detail)
        }
    }

    /// The backend is not ready: "Analyze Again needs a model: <gate reason>." with Fix Settings… (design §5.3, "Not
    /// available"). Nothing was queued or sent.
    public static func analyzeAgainNeedsAModel(_ reason: String) -> SearchStatusLine {
        SearchStatusLine(symbol: "exclamationmark.triangle.fill", tone: .warning, lead: "Analyze Again needs a model:",
                         detail: sentenceEnd(reason),
                         button: SearchStatusLineButton(title: "Fix Settings…", action: .fixSettings))
    }

    /// A custom endpoint without an identity can never be allowed (design §5.3, "Not available, unidentified
    /// endpoint").
    public static let analyzeAgainEndpointUnidentified = SearchStatusLine(
        symbol: "exclamationmark.triangle.fill", tone: .warning, lead: "Analyze Again is off:",
        detail: "the custom endpoint's address is incomplete, so it can't be allowed. Check the URL in Settings › Model.",
        button: SearchStatusLineButton(title: "Fix Settings…", action: .fixSettings))

    /// The index never opened (new copy: design §5.3 has no row for it; Settings can't fix it, so no button).
    public static func analyzeAgainNoIndex(_ reason: String) -> SearchStatusLine {
        SearchStatusLine(symbol: "exclamationmark.triangle.fill", tone: .warning, lead: "Analyze Again is off:",
                         detail: sentenceEnd(reason))
    }

    /// Why Analyze Again is not available, nil when it is (or asks first).
    public static func analyzeAgainUnavailable(_ availability: AnalyzeAgainAvailability, time: TimeLabel = TimeLabel(),
                                               now: Date = Date()) -> SearchStatusLine? {
        switch availability {
        case .available, .asksFirst: return nil
        case .unavailable(let reason): return analyzeAgainNeedsAModel(reason)
        case .endpointUnidentified: return analyzeAgainEndpointUnidentified
        case .noIndex(let reason): return analyzeAgainNoIndex(reason)
        case .paused(let until): return analyzeAgainPaused(until: until, time: time, now: now)
        }
    }

    /// Shotkeeper is paused: design §5.3's "Refused, paused" line, "Not analyzed: Shotkeeper is paused until 3:42 PM.
    /// Resume from the menu bar first." ("is paused." with no end time). The same line as core's refusal.
    public static func analyzeAgainPaused(until: Date?, time: TimeLabel, now: Date) -> SearchStatusLine {
        let refusal = ReanalysisRefusal.paused(until: until ?? .distantFuture)
        return SearchStatusLine(symbol: refusal.symbol, tone: .warning, lead: "Not analyzed:",
                                detail: refusal.reason(time: time, now: now))
    }

    /// The request was dropped before it ran: the backend, endpoint or grants changed while the consent card was
    /// open or while the job waited (spec copy).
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
        let destination: AnalyzeAgainDestination
        switch analyzeAgainAvailability {
        case .available(let target):
            destination = target
        case .asksFirst(let consent):
            destination = consent.destination
        case .unavailable, .endpointUnidentified, .noIndex:
            let line = SearchStatusLine.analyzeAgainUnavailable(analyzeAgainAvailability)
            return AnalyzeAgainButton(isEnabled: true, looksDisabled: true, help: line?.text ?? "", accessibilityHint: nil)
        case .paused:
            // Design §5.3, "Refused, paused": ✦ stays enabled; a press shows the paused line.
            let line = SearchStatusLine.analyzeAgainUnavailable(analyzeAgainAvailability, time: time, now: now)
            return AnalyzeAgainButton(isEnabled: true, looksDisabled: false, help: line?.text ?? "",
                                      accessibilityHint: line?.text)
        }
        let yours = selected.titleSource == .user
        let help = destination == .thisMac ? "Analyze this screenshot again on this Mac (\(key))"
            : "Analyze this screenshot again (\(key))"
        var hint = destination.shortName.map { "Sends this screenshot to \($0) again" } ?? "Runs on this Mac"
        if case .asksFirst = analyzeAgainAvailability { hint += ". Asks first" }
        return AnalyzeAgainButton(isEnabled: true, looksDisabled: false, isPressed: consentCard?.rowID == selected.id,
                                  help: yours ? help + ". Your name is kept." : help,
                                  accessibilityHint: yours ? hint + ". Your name is kept." : hint)
    }

    /// ✦ or ⇧⌘E on the selected row. ⇧⌘E is not sent while a picker or the name editor has the keyboard
    /// (`SearchPanelController` routes keys there first); a click on ✦ while either is open closes it before the card
    /// opens. While the card is open, or the row's job is queued or running, nothing happens (`.alreadyQueued`). The
    /// app sets `analyzeAgainAvailability` from the coordinator right before (the `ConsentRequest` and generation
    /// captured at the press).
    public mutating func pressAnalyzeAgain() -> AnalyzeAgainPress {
        guard let selected else { return .noSelection }
        if analyzeAgainJobs[selected.id] != nil || consentCard != nil { return .alreadyQueued }
        switch analyzeAgainAvailability {
        case .unavailable, .endpointUnidentified, .noIndex, .paused:
            guard let line = SearchStatusLine.analyzeAgainUnavailable(analyzeAgainAvailability, time: time, now: now)
            else { return .noSelection }
            statusLines[selected.id] = line
            return .unavailable(announcement: line.text)
        case .asksFirst(let consent):
            // A click on ✦ while a picker or the editor is open: only one of card, editor, picker is open at a time.
            closePickers()
            cancelEdit()
            let card = AnalyzeAgainConsentCard(rowID: selected.id, consent: consent)
            consentCard = card
            statusLines[selected.id] = nil  // "Asking for consent": no status line (design §5.3)
            return .askConsent(card)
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

    // MARK: The consent card (design §6, §9)

    /// Allow (the button, or ↩). `current` is the availability read at this click (`AppCoordinator`'s settings,
    /// readiness and `UserUploadRequests.generation`). Only when it is still exactly the question captured at the
    /// press (same `ConsentRequest`, same generation, still not allowed) does the app grant; any change in between
    /// (backend, endpoint, OpenRouter model, grants, even X → Y → X, or the backend no longer set up) grants nothing
    /// and the row says "The destination changed. Analyze again." The card closes either way.
    /// Paused meanwhile: nothing is granted or sent either, and the row says Shotkeeper is paused (story 50).
    public mutating func allowConsent(current: AnalyzeAgainAvailability) -> AnalyzeAgainConsentAllow {
        guard let card = consentCard else { return .none }
        consentCard = nil
        if case .paused = current, let line = SearchStatusLine.analyzeAgainUnavailable(current, time: time, now: now) {
            analyzeAgainJobs[card.rowID] = nil
            statusLines[card.rowID] = line
            return .dropped(rowID: card.rowID, announcement: line.text)
        }
        guard current == .asksFirst(card.consent) else {
            return .dropped(rowID: card.rowID, announcement: analyzeAgainDropped(rowID: card.rowID))
        }
        analyzeAgainJobs[card.rowID] = .queued
        statusLines[card.rowID] = nil
        return .grant(rowID: card.rowID, request: card.consent.request, announcement: "Waiting to analyze")
    }

    /// Cancel, a click outside the card: nothing is sent and no status line is left (nothing happened). False when no
    /// card was open. Esc, a selection change and hiding the panel close it the same way.
    @discardableResult
    public mutating func cancelConsent() -> Bool {
        guard consentCard != nil else { return false }
        consentCard = nil
        return true
    }

    /// After Allow granted, the request could not be issued or the job not queued (the grant did not take, or the
    /// destination changed again): the row stops waiting and says the destination changed. Returns the announcement.
    @discardableResult
    public mutating func analyzeAgainDropped(rowID: Int64) -> String {
        analyzeAgainJobs[rowID] = nil
        statusLines[rowID] = .analyzeAgainDropped
        return SearchStatusLine.analyzeAgainDropped.text
    }

    /// A key while the consent card is open (design §9): ↩ = Allow, Esc = Cancel, Tab and Shift-Tab move Full Keyboard
    /// Access focus (Cancel → Allow), Space presses a focused card button, and everything else, typing and every ⌘ key
    /// included, is ignored. `key` is the panel key (`SearchKeyMap`), nil for any other key; `keyCode` the virtual key
    /// code; `fieldHasFocus` whether the search field holds the keyboard; `isComposing` whether an input method holds
    /// marked text there. While composing, ↩ is meant to commit the text, so it is ignored rather than taken as Allow
    /// (CODING_STANDARDS #2; re-check of PR #47). A click or Space on Allow still grants.
    public static func consentCardKey(_ key: SearchKey?, keyCode: Int, fieldHasFocus: Bool,
                                      isComposing: Bool = false) -> ConsentCardKey {
        switch key {
        case .open?: return isComposing ? .ignored : .allow
        case .close?: return .cancel
        case .space?: return fieldHasFocus ? .ignored : .passThrough
        default: return keyCode == KeyCode.tab ? .passThrough : .ignored
        }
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

    /// "Undo" on the selected row's not-saved line: what to undo. Nil unless that line offers this Undo, and while the
    /// consent card is open. The button leaves the line at once, so a second click undoes nothing.
    public mutating func undoFromStatusLine(_ recordID: UUID) -> AnalyzeAgainUndo? {
        guard consentCard == nil, let selected, var line = statusLines[selected.id], line.button?.action == .undo(recordID) else { return nil }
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

    /// "Fix Settings…" on a status line: whether Settings › Model opens. False while the consent card is open: no
    /// control behind the card acts (review of PR #47).
    public var fixSettingsFromStatusLine: Bool { consentCard == nil }

    // MARK: Use This Name

    /// "Use This Name" on the selected row's line: what to rename. Nil when the selection is not on a row with that
    /// suggestion, when its save is already running, or while the consent card is open.
    public mutating func useSuggestedName(_ title: String) -> SuggestedNameCommit? {
        guard consentCard == nil, let selected, !suggestedNameSaves.contains(selected.id),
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
