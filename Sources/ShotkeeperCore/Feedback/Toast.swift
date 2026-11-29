import Foundation

/// What the rename toast shows. The app renders it; all wording lives here so it is tested on Linux.
public enum ToastContent: Equatable, Sendable {
    case renamed(RenamedToast)
    case restored(RestoredToast)
    case batch(BatchToast)
    /// The summary of a clean-up Move to Trash run (`TrashText.toast`).
    case trashed(TrashToast)
    case error(ErrorToast)
}

/// One screenshot renamed (and/or moved).
public struct RenamedToast: Equatable, Sendable {
    /// Where the file was before Shotkeeper touched it.
    public var originalURL: URL
    /// Where it is now (after the pipeline, or after "Edit name").
    public var currentURL: URL
    /// Undo records to revert, oldest first: the pipeline's rename, then any "Edit name" renames.
    public var undoRecordIDs: [UUID]
    /// False when only the folder changed (rename off, move on).
    public var renamed: Bool
    /// The subfolder of the organized folder it was sorted into (`["Chats", "Slack"]`); empty when none was used.
    public var sortedInto: [String]
    /// Set when this reports Analyze Again that finished while the search panel was hidden (wave 2 design §7).
    public var analyzedAgain: AnalyzedAgainToast?

    public init(originalURL: URL, currentURL: URL, undoRecordIDs: [UUID], renamed: Bool = true,
                sortedInto: [String] = [], analyzedAgain: AnalyzedAgainToast? = nil) {
        self.originalURL = originalURL
        self.currentURL = currentURL
        self.undoRecordIDs = undoRecordIDs
        self.renamed = renamed
        self.sortedInto = sortedInto
        self.analyzedAgain = analyzedAgain
    }

    /// "Sorted into Chats › Slack" when a subfolder was used (design §7: the label carries the place; the view
    /// truncates it in the middle), else "Renamed" / "Moved". Analyze Again: "Analyzed again" or "Analyzed again, now
    /// in Receipts".
    public var label: String {
        if let analyzedAgain {
            if analyzedAgain.notSaved { return "Analysis not saved" }
            return analyzedAgain.movedInto.map { "Analyzed again, now in \($0)" } ?? "Analyzed again"
        }
        return sortedInto.isEmpty ? (renamed ? "Renamed" : "Moved") : "Sorted into \(sortedInto.joined(separator: " › "))"
    }
    /// What VoiceOver reads for the label and name: "Renamed and sorted into Receipts: Invoice from Acme."
    public var accessibilityLabel: String {
        if let analyzedAgain {
            if let kept = analyzedAgain.kept { return "\(label). \(kept)" }
            return "\(label). Renamed to \(name)."
        }
        let what: String
        if sortedInto.isEmpty {
            what = label
        } else {
            what = renamed ? "Renamed and sorted into \(sortedInto.joined(separator: " › "))" : label
        }
        return "\(what): \(name)."
    }
    /// The new name without extension (also the text the edit field starts with, fully selected).
    public var name: String { Self.stem(currentURL) }
    /// "was: <old name>", or for Analyze Again that kept the name, why ("Kept your name. Suggested: “…”").
    public var subline: String { analyzedAgain?.kept ?? "was: \(Self.stem(originalURL))" }
    public var undoTitle: String { "Undo" }
    public var editTitle: String { "Edit name" }
    public var canUndo: Bool { !undoRecordIDs.isEmpty }
    /// Edit name is offered unless Analyze Again kept the name (design §7: kept your name offers Use This Name,
    /// kept by rule offers nothing).
    public var canEditName: Bool { analyzedAgain?.kept == nil }
    /// "Use This Name" with the model's title when Analyze Again kept the user's name.
    public var suggestedTitle: String? { analyzedAgain?.suggestedTitle }
    public var useSuggestedNameTitle: String { "Use This Name" }

    /// After "Edit name" saved: the file has a new name and one more undo record. An Analyze Again toast becomes an
    /// ordinary rename confirmation (its "kept" line no longer holds).
    public func edited(to url: URL, undoRecordID: UUID?) -> RenamedToast {
        var copy = self
        copy.currentURL = url
        copy.renamed = true
        if let undoRecordID { copy.undoRecordIDs.append(undoRecordID) }
        copy.analyzedAgain = nil
        return copy
    }

    static func stem(_ url: URL) -> String { url.deletingPathExtension().lastPathComponent }
}

/// What a `RenamedToast` adds when it reports Analyze Again finished while the panel was hidden (design §7).
public struct AnalyzedAgainToast: Equatable, Sendable {
    /// The index row (Use This Name renames it by id).
    public var rowID: Int64
    /// The folder it was moved into, for "Analyzed again, now in Receipts"; nil when it stayed.
    public var movedInto: String?
    /// The name was kept: "Kept your name. Suggested: “…”" or "The name stays: <reason>". Nil when renamed.
    public var kept: String?
    /// The model's title when the user's name was kept (Use This Name).
    public var suggestedTitle: String?
    /// The analysis was not saved, but this run renamed or moved the file (`.notSaved`): "Analysis not saved", with
    /// why in `kept` and Undo.
    public var notSaved: Bool

    public init(rowID: Int64, movedInto: String? = nil, kept: String? = nil, suggestedTitle: String? = nil,
                notSaved: Bool = false) {
        self.rowID = rowID
        self.notSaved = notSaved
        self.movedInto = movedInto
        self.kept = kept
        self.suggestedTitle = suggestedTitle
    }
}

extension ToastContent {
    /// The toast for an Analyze Again result while the search panel is hidden (design §7). Renamed (maybe moved):
    /// "Analyzed again" with "was: <old name>", Undo and Edit name. Kept your name: Use This Name. Kept by rule,
    /// same title, restored: "The name stays: …" with no button. Refused, dropped or failed: an error toast
    /// ("Not analyzed: …", "The destination changed. Analyze again.", "Could not analyze again: …").
    public static func analyzedAgain(rowID: Int64, _ result: AnalyzeAgainResult, time: TimeLabel = TimeLabel(),
                                     now: Date = Date()) -> ToastContent {
        let report: ReanalysisReport
        switch result {
        case .failed(let problem): return .error(ErrorToast(.analyzeAgain, problem))
        case .finished(let finished): report = finished
        }
        switch report.outcome {
        case .refused(let refusal):
            let reason = refusal.reason(time: time, now: now)
            return .error(ErrorToast(.notAnalyzed, UserFacingProblem(message: String(reason.dropLast(reason.hasSuffix(".") ? 1 : 0)))))
        case .skipped(.awaitingConsent):
            return .error(ErrorToast(.analyzeAgainDropped, UserFacingProblem(message: "the destination changed")))
        case .notSaved(let movedTo, let renamed, let moved):
            // The file is still there (review of PR #45): never "no longer there". Moved by this run: the rename
            // toast with Undo, labelled "Analysis not saved"; else an error toast that says nothing changed.
            guard let movedTo, renamed || moved else {
                return .error(ErrorToast(.notSaved, UserFacingProblem(
                    message: "the screenshot changed while it was analyzed. Nothing was updated")))
            }
            let original = report.before.map { URL(fileURLWithPath: $0.path) } ?? movedTo
            let place = SearchStatusLine.notSavedPlace(movedTo, renamed: renamed, moved: moved)
            return .renamed(RenamedToast(
                originalURL: original, currentURL: movedTo, undoRecordIDs: report.undoRecordID.map { [$0] } ?? [],
                renamed: renamed,
                analyzedAgain: AnalyzedAgainToast(rowID: rowID, kept: "The screenshot changed while it was analyzed. "
                                                      + "\(place), but its description and tags were not updated.",
                                                  notSaved: true)))
        case .updated(let finalURL, let renamed, let moved, let kept, let suggestion):
            let original = report.before.map { URL(fileURLWithPath: $0.path) } ?? finalURL
            let movedInto = moved ? finalURL.deletingLastPathComponent().lastPathComponent : nil
            let keptLine: String?
            switch kept {
            case nil where renamed: keptLine = nil
            case nil: keptLine = "The title is the same as before."
            case .yourName?: keptLine = suggestion.map { "Kept your name. Suggested: “\($0)”" } ?? "Kept your name."
            case .restoredByUndo?: keptLine = "Kept the original name because you restored it with Undo."
            case let reason?: keptLine = "The name stays: \(reason.phrase)."
            }
            return .renamed(RenamedToast(
                originalURL: original, currentURL: finalURL,
                undoRecordIDs: report.undoRecordID.map { [$0] } ?? [], renamed: renamed,
                analyzedAgain: AnalyzedAgainToast(rowID: rowID, movedInto: movedInto, kept: keptLine,
                                                  suggestedTitle: kept == .yourName ? suggestion : nil)))
        }
    }
}

/// After Undo / Undo All.
public struct RestoredToast: Equatable, Sendable {
    /// Paths the files are back at.
    public var restoredPaths: [String]
    /// Files that could not be put back (moved, renamed, or their old name is taken).
    public var failedCount: Int
    /// "Moved back" (wave 2 design §7): the undone records came from a sort, or each only moved its file (same name,
    /// other folder).
    public var movedBack: Bool
    /// The undone records came from one sort run (they share one `UndoRecord.batch` and are `.move` records): "will
    /// not sort these files again". A sort that hit a clash ("Invoice 2.png") is still a sort, so its toast still says "Moved back".
    public var fromSort: Bool
    /// Every undone record was a move to the Trash (clean-up design §8 "Moved back"): "back where they were", and
    /// nothing about Shotkeeper leaving them alone (putting a file back from the Trash doesn't flag it).
    public var fromTrash: Bool
    /// `fromTrash`: how many came back with their search entry (`UndoBatchResult.backInSearch`); the batch subline
    /// says "in search again" only when over 0.
    public var backInSearch: Int
    /// `fromTrash`: why each file that didn't come back failed (`UndoBatchResult.failures`), for the subline's
    /// reasons (clean-up ticket 09). Empty: the general line.
    public var failures: [UndoFailure]

    public init(restoredPaths: [String], failedCount: Int = 0) {
        self.restoredPaths = restoredPaths
        self.failedCount = failedCount
        movedBack = false
        fromSort = false
        fromTrash = false
        backInSearch = 0
        failures = []
    }

    /// From the undone records: "Moved back" for a sort run, a clean-up run, or when no name changed.
    public init(restored: [UndoRecord], failedCount: Int = 0, backInSearch: Int = 0, failures: [UndoFailure] = []) {
        self.init(restoredPaths: restored.map(\.from), failedCount: failedCount)
        fromTrash = !restored.isEmpty && restored.allSatisfy { $0.kind == .trash }
        self.backInSearch = backInSearch
        self.failures = failures
        // Decided by where the records came from, not by each one's names: a sort's "Name 2" clash renamed that
        // file, yet Undo All of the sort is still "Moved back" (review of PR #41). Only a sort writes a batch of
        // `.move` records; the wording for `.trash` records is clean-up ticket 07's.
        let batches = Set(restored.map(\.batch))
        fromSort = batches.count == 1 && !batches.contains(nil) && restored.allSatisfy { $0.kind == .move }
        movedBack = fromSort || fromTrash || (!restored.isEmpty && restored.allSatisfy {
            let from = URL(fileURLWithPath: $0.from), to = URL(fileURLWithPath: $0.to)
            return from.lastPathComponent == to.lastPathComponent
                && from.deletingLastPathComponent().path != to.deletingLastPathComponent().path
        })
    }

    private var isSingle: Bool { restoredPaths.count == 1 && failedCount == 0 }
    private var total: Int { restoredPaths.count + failedCount }

    public var label: String {
        if movedBack { return "Moved back" }
        return isSingle ? "Original name restored" : "Original names restored"
    }
    public var title: String {
        if isSingle { return RenamedToast.stem(URL(fileURLWithPath: restoredPaths[0])) }
        if movedBack {
            if failedCount == 0 { return "\(MenuText.screenshots(total)) are back where they were" }
            return "\(restoredPaths.count) of \(MenuText.screenshots(total)) \(restoredPaths.count == 1 ? "is" : "are") back"
        }
        return failedCount == 0 ? "Restored \(MenuText.screenshots(total))"
            : "Restored \(restoredPaths.count) of \(MenuText.screenshots(total))"
    }
    public var subline: String {
        if fromTrash {
            if failedCount > 0 {
                // Each reason in its own words (ticket 09, design §8); the general line when a reason is unknown
                // (e.g. a record undone meanwhile), neutral because a file may still be in the Trash.
                if failures.count == failedCount, let reasons = MoveBackText.partialSubline(failures) { return reasons }
                return "\(failedCount) couldn't be moved back; any still in the Trash stay there."
            }
            if isSingle {
                let folder = URL(fileURLWithPath: restoredPaths[0]).deletingLastPathComponent().lastPathComponent
                return "Back in “\(folder)”."
            }
            return backInSearch > 0 ? "They're in search again with their titles and tags." : "They're back as they were."
        }
        if movedBack {
            if failedCount > 0 { return "\(failedCount) could not be moved back: moved, renamed or name taken" }
            if isSingle {
                let folder = URL(fileURLWithPath: restoredPaths[0]).deletingLastPathComponent().lastPathComponent
                return "Back in “\(folder)”. Shotkeeper will not move this file again."
            }
            return fromSort ? "Shotkeeper will not sort these files again" : "Shotkeeper will not move these files again"
        }
        if failedCount > 0 { return "\(failedCount) could not be restored: moved, renamed or name taken" }
        return isSingle ? "Shotkeeper will not rename this file again" : "Shotkeeper will not rename these files again"
    }
}

extension RestoredToast {
    /// Every record of an Undo failed, so nothing came back: why, by the records' kind. A Trash record's file may still
    /// be in the Trash (`UndoError.cannotMoveBack`), so it isn't "moved or renamed since". For `.trash` records with
    /// known reasons the app shows `MoveBackText.errorToast` instead (ticket 09); this is its fallback.
    public static func nothingUndone(fromTrash: Bool) -> String {
        fromTrash ? "none could be moved back; any still in the Trash stay there" : "the files were moved or renamed since"
    }
}

extension ToastContent {
    /// Shown even when "Show a toast after each rename" is off. That setting is about confirmations of automatic
    /// renames; a sort the user started always shows its result (chief of staff, 2026-11-28): the sort's summary,
    /// "Could not sort: …", and "Moved back" after its Undo All or the menu's "Undo Sort". Errors are shown either
    /// way, as `AppCoordinator.handle` does for pipeline errors.
    public var showsWhenRenameToastsAreOff: Bool {
        switch self {
        case .error: return true
        case .batch(let toast): return toast.kind == .sorted
        // Clean-up: the user asked for this move and its Undo (clean-up design §8).
        case .trashed: return true
        case .restored(let toast): return toast.fromSort || toast.fromTrash
        // The user asked to analyze this one screenshot again: the answer is not an unrequested confirmation.
        case .renamed(let toast): return toast.analyzedAgain != nil
        }
    }

    /// What VoiceOver announces when the toast appears (design §9): "Moved back" after a sort undo, the title of a
    /// finished sort. Nil for the others, which VoiceOver reads from the toast itself.
    public var announcement: String? {
        switch self {
        case .restored(let toast) where toast.fromTrash: return "\(toast.label). \(toast.title)"
        case .restored(let toast) where toast.movedBack: return toast.label
        case .trashed(let toast): return "\(toast.title). \(toast.subline)"
        case .batch(let toast) where toast.kind == .sorted: return toast.title
        case .renamed(let toast) where toast.analyzedAgain != nil: return toast.accessibilityLabel
        default: return nil
        }
    }
}

/// One summary for a burst (more than 3 files within 10 s) or a "Process existing screenshots" run, or for a
/// "Sort Existing Screenshots…" run (`SortText.toast(for:)`).
public struct BatchToast: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        /// New screenshots renamed and/or moved.
        case renamed
        /// Existing screenshots sorted into subfolders, names unchanged.
        case sorted
    }

    public var kind: Kind
    /// Files renamed, or sorted for `.sorted`.
    public var renamedCount: Int
    /// Skipped by exclude rules (privacy: never sent, renamed or indexed).
    public var excludedCount: Int
    /// Current paths of the renamed (or sorted) files, in processing order ("View in Search", thumbnails).
    public var renamedPaths: [String]
    /// Undo records of the renamed files, in processing order ("Undo All").
    public var undoRecordIDs: [UUID]
    /// `.sorted`: files that could not be moved.
    public var failedCount: Int
    /// `.sorted`: files Stop left where they are; nil when the run was not stopped.
    public var stoppedLeft: Int?

    public init(kind: Kind = .renamed, renamedCount: Int = 0, excludedCount: Int = 0, renamedPaths: [String] = [],
                undoRecordIDs: [UUID] = [], failedCount: Int = 0, stoppedLeft: Int? = nil) {
        self.kind = kind
        self.renamedCount = renamedCount
        self.excludedCount = excludedCount
        self.renamedPaths = renamedPaths
        self.undoRecordIDs = undoRecordIDs
        self.failedCount = failedCount
        self.stoppedLeft = stoppedLeft
    }

    /// "Renamed 37 screenshots", "Sorted 180 screenshots"
    public var title: String {
        "\(kind == .sorted ? "Sorted" : "Renamed") \(MenuText.screenshots(renamedCount))"
    }
    /// "2 skipped by your exclude rules"; for a sort "Stopped, 120 left where they are" and/or "3 could not be
    /// moved". Nil when there is nothing to add.
    public var subline: String? {
        var parts: [String] = []
        if let stoppedLeft { parts.append("Stopped, \(stoppedLeft) left where they are") }
        if failedCount > 0 { parts.append("\(failedCount) could not be moved") }
        if excludedCount > 0 { parts.append("\(excludedCount) skipped by your exclude rules") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
    /// The newest three, for the stacked thumbnails (back to front).
    public var thumbnailPaths: [String] { Array(renamedPaths.suffix(3)) }
    public var primaryTitle: String { "View in Search" }
    public var undoTitle: String { "Undo All" }
    /// Undo All's tooltip.
    public var undoHelp: String { kind == .sorted ? "Move them all back" : "Restore the original names" }
    public var canUndo: Bool { !undoRecordIDs.isEmpty }
}

public struct ErrorToast: Equatable, Sendable {
    public enum Action: String, Equatable, Sendable {
        case rename, undo, sort
        /// A Move to Trash run moved nothing: "No screenshots were moved to the Trash: …" (clean-up design §8).
        case trash
        /// Analyze Again threw: "Could not analyze again: …".
        case analyzeAgain
        /// Analyze Again was refused: "Not analyzed: …".
        case notAnalyzed
        /// Analyze Again's request was dropped: "The destination changed. Analyze again." (spec copy).
        case analyzeAgainDropped
        /// Analyze Again's result was not saved and the file was not moved: "Not saved: …".
        case notSaved
        /// Undo couldn't put files back from the Trash (clean-up ticket 09, design §8 "Can't move back"): the
        /// problem's message is the whole title, already in sentences (`MoveBackText.errorToast`).
        case moveBack
    }

    public var action: Action
    public var problem: UserFacingProblem
    /// Files in the Trash that "Reveal in Finder" selects (design §8: name taken, folder gone); empty for no button.
    public var revealPaths: [String]

    public init(_ action: Action, _ problem: UserFacingProblem, revealPaths: [String] = []) {
        self.action = action
        self.problem = problem
        self.revealPaths = revealPaths
    }

    /// "Could not rename: Cloudflare API token is not set"
    public var title: String {
        switch action {
        case .rename: return "Could not rename: \(problem.message)"
        case .undo: return "Could not undo: \(problem.message)"
        case .sort: return "Could not sort: \(problem.message)"
        case .trash: return "No screenshots were moved to the Trash: \(problem.message)."
        case .analyzeAgain: return "Could not analyze again: \(problem.message). The screenshot is unchanged."
        case .notAnalyzed: return "Not analyzed: \(problem.message)."
        case .analyzeAgainDropped: return "The destination changed. Analyze again."
        case .notSaved: return "Not saved: \(problem.message). Analyze again to try once more."
        case .moveBack: return problem.message
        }
    }
    /// "Fix Settings…" when the fix is in Settings, else nil.
    public var fixTitle: String? { problem.needsSettings ? "Fix Settings…" : nil }
    /// "Reveal in Finder" when there are files to show in the Trash (design §8: the error toast's button slot).
    public var revealTitle: String? { revealPaths.isEmpty || fixTitle != nil ? nil : "Reveal in Finder" }
    /// The title's line limit: "Can't move back" titles are up to three sentences (design §8).
    public var titleLineLimit: Int { action == .moveBack ? 6 : 3 }
}

/// What the pipeline reports to the toast.
public enum ScreenshotEvent: Equatable, Sendable {
    case processed(ProcessingReport)
    /// A processing error worth telling the user about (see `UserFacingError.shouldNotify`).
    case failed(originalURL: URL, problem: UserFacingProblem)
}

/// Decides which toast (if any) to show for each pipeline event: one toast per rename, but ONE summary when more
/// than `burstThreshold` files arrive within `burstWindow` seconds, or for every file of an explicit "Process
/// existing screenshots" run. Renamed/moved and excluded files count; already-indexed, missing, paused,
/// kept-name and restored files do not (and show no toast on their own).
public struct ToastBatcher: Sendable {
    public static let burstWindow: TimeInterval = 10
    /// More than this many counted files within `burstWindow` → summary.
    public static let burstThreshold = 3

    private struct Counted: Sendable {
        var at: Date
        var report: ProcessingReport
    }

    private var window: [Counted] = []
    private var burst: BatchToast?
    private var lastBurstEvent: Date?
    private var run: (pending: Set<String>, toast: BatchToast)?

    public init() {}

    /// Starts an explicit run: every listed file's event goes into one summary, however slowly they arrive.
    public mutating func beginRun(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        run = (Set(urls.map { $0.standardizedFileURL.path }), BatchToast())
    }

    /// Returns the toast to show now (replacing the current one), or nil to leave the current toast alone.
    public mutating func record(_ event: ScreenshotEvent, at now: Date) -> ToastContent? {
        switch event {
        case .failed(let url, let problem):
            finishRunItem(url.standardizedFileURL.path)
            return .error(ErrorToast(.rename, problem))
        case .processed(let report):
            let counts = Self.counts(report.outcome)
            let path = report.originalURL.standardizedFileURL.path
            if var current = run, current.pending.contains(path) {
                current.pending.remove(path)
                guard counts else {
                    run = current.pending.isEmpty ? nil : current
                    return nil
                }
                Self.add(report, to: &current.toast)
                run = current.pending.isEmpty ? nil : current
                return .batch(current.toast)
            }
            guard counts else { return nil }

            if var toast = burst, let last = lastBurstEvent, now.timeIntervalSince(last) <= Self.burstWindow {
                Self.add(report, to: &toast)
                burst = toast
                lastBurstEvent = now
                return .batch(toast)
            }
            burst = nil
            window = window.filter { now.timeIntervalSince($0.at) <= Self.burstWindow } + [Counted(at: now, report: report)]
            if window.count > Self.burstThreshold {
                var toast = BatchToast()
                for item in window { Self.add(item.report, to: &toast) }
                window = []
                burst = toast
                lastBurstEvent = now
                return .batch(toast)
            }
            guard case .processed(let finalURL, let renamed, _) = report.outcome else { return nil } // excluded alone: no toast
            return .renamed(RenamedToast(originalURL: report.originalURL, currentURL: finalURL,
                                         undoRecordIDs: report.undoRecordID.map { [$0] } ?? [], renamed: renamed,
                                         sortedInto: report.sortedInto))
        }
    }

    private mutating func finishRunItem(_ path: String) {
        guard var current = run, current.pending.remove(path) != nil else { return }
        run = current.pending.isEmpty ? nil : current
    }

    private static func counts(_ outcome: ProcessingOutcome) -> Bool {
        switch outcome {
        case .processed(_, let renamed, let moved): return renamed || moved
        case .skipped(.excluded): return true
        case .skipped: return false
        }
    }

    private static func add(_ report: ProcessingReport, to toast: inout BatchToast) {
        switch report.outcome {
        case .processed(let finalURL, _, _):
            toast.renamedCount += 1
            toast.renamedPaths.append(finalURL.standardizedFileURL.path)
            if let id = report.undoRecordID { toast.undoRecordIDs.append(id) }
        case .skipped(.excluded):
            toast.excludedCount += 1
        case .skipped:
            break
        }
    }
}

/// The toast's 4-second auto-close timer. Paused while the pointer is over the toast or while the user edits the
/// name; on resume it continues with what was left, but with at least `minimumAfterResume` so the toast does not
/// vanish the instant the pointer leaves.
public struct ToastCountdown: Equatable, Sendable {
    public static let defaultDuration: TimeInterval = 4
    public static let minimumAfterResume: TimeInterval = 1.5

    public let duration: TimeInterval
    private var remainingWhenPaused: TimeInterval
    /// Set while running: the moment it would reach zero.
    private var deadline: Date?

    public init(duration: TimeInterval = ToastCountdown.defaultDuration, startingAt now: Date) {
        self.duration = duration
        remainingWhenPaused = duration
        deadline = now.addingTimeInterval(duration)
    }

    public var isRunning: Bool { deadline != nil }

    public func remaining(at now: Date) -> TimeInterval {
        guard let deadline else { return remainingWhenPaused }
        return max(0, deadline.timeIntervalSince(now))
    }

    /// 1 = full bar, 0 = closing.
    public func fraction(at now: Date) -> Double {
        duration > 0 ? remaining(at: now) / duration : 0
    }

    public func isExpired(at now: Date) -> Bool { isRunning && remaining(at: now) <= 0 }

    public mutating func pause(at now: Date) {
        guard isRunning else { return }
        remainingWhenPaused = remaining(at: now)
        deadline = nil
    }

    public mutating func resume(at now: Date) {
        guard !isRunning else { return }
        let left = max(remainingWhenPaused, min(Self.minimumAfterResume, duration))
        remainingWhenPaused = left
        deadline = now.addingTimeInterval(left)
    }
}
