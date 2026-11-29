import Foundation

/// The confirmation before a Move to Trash run (design §7), built from the dry run. Native sheet alert: Cancel is
/// the default (↩, Esc); Move to Trash is destructive (⌘⌫, with the 0.5 s and key-repeat guard).
public struct TrashConfirmation: Equatable, Sendable {
    /// "Move 12 screenshots to the Trash?"
    public var title: String
    /// "9 extra copies and 3 screenshots you never opened, 34.2 MB."
    public var what: String
    /// The way back: Undo, never Finder's Put Back (research §1: Put Back is best-effort for batches, r. 23153124).
    public var wayBack: String
    /// One line each, only when over 0 ("1 changed since the list was made and will be left in place.", the iCloud
    /// Drive 30-day line).
    public var surprises: [String]
    /// The alert's icon: the first three files that will move (one for one file).
    public var stackPaths: [String]

    public init(title: String, what: String, wayBack: String, surprises: [String], stackPaths: [String]) {
        self.title = title
        self.what = what
        self.wayBack = wayBack
        self.surprises = surprises
        self.stackPaths = stackPaths
    }

    /// The alert's informative text: each part on its own line, as wave 2's alert does.
    public var message: String { ([what, wayBack] + surprises).joined(separator: "\n\n") }

    public static let cancel = "Cancel"
    public static let confirm = "Move to Trash"
}

/// Every ticked file would be left (design §7, "Nothing would move"): an informational alert instead.
public struct TrashNothingToMove: Equatable, Sendable {
    public var title: String { "Nothing can be moved to the Trash" }
    /// "The 3 ticked screenshots changed since the list was made." or one line per reason.
    public var message: String

    public init(message: String) { self.message = message }

    public static let checkAgain = "Check Again"
    public static let cancel = "Cancel"
}

/// The summary toast after a Move to Trash run (design §8 "Moved to the Trash"). The stack of moved files, the title,
/// a subline of up to two lines and one button, Undo All (Undo for one file); no View in Search, because the files
/// are gone from search. Shown even with "Show a toast after each rename" off.
public struct TrashToast: Equatable, Sendable {
    public var title: String
    public var subline: String
    /// Where the moved files are in the Trash, in run order (the thumbnails).
    public var trashPaths: [String]
    /// The run's undo records ("Undo All").
    public var undoRecordIDs: [UUID]

    public init(title: String, subline: String, trashPaths: [String], undoRecordIDs: [UUID]) {
        self.title = title
        self.subline = subline
        self.trashPaths = trashPaths
        self.undoRecordIDs = undoRecordIDs
    }

    /// The last three, back to front.
    public var thumbnailPaths: [String] { Array(trashPaths.suffix(3)) }
    public var undoTitle: String { undoRecordIDs.count == 1 ? "Undo" : "Undo All" }
    public var undoHelp: String { undoRecordIDs.count == 1 ? "Move it back from the Trash" : "Move them all back from the Trash" }
    public var canUndo: Bool { !undoRecordIDs.isEmpty }
}

/// The words of Move to Trash (design §5.6, §6, §7, §8, §9): reasons, confirmation, footer, toasts and the menu.
/// Pure, tested on Linux.
public enum TrashText {
    // MARK: Reasons (design §6 table: one wording everywhere)

    public static func reason(_ reason: TrashLeftReason) -> String {
        switch reason {
        case .changedSinceListed: return "changed since the list was made"
        case .missing: return "no longer there"
        case .outsideFolders: return "no longer in your folders"
        case .keptCopyMissing: return "the kept copy is gone"
        case .keptCopyDiffers: return "the kept copy is no longer identical"
        case .stillProcessing: return "Shotkeeper is still naming it"
        case .restoredByUndo: return "you restored it with Undo"
        case .noTrashOnVolume: return "its disk has no Trash"
        case .networkVolume: return "on a network disk"
        case .permission: return "Shotkeeper isn't allowed to move it"
        case .undoNotRecorded: return "Undo couldn't be recorded, so it was moved back"
        // "Drag it out", not Finder's Put Back: Put Back is best-effort for batches (research §1, r. 23153124).
        case .undoNotRecordedStillInTrash:
            return "it's in the Trash, but Undo couldn't be recorded. Drag it out of the Trash in Finder."
        case .trashedWithoutLocation: return "it's in the Trash, but Undo can't find it. Drag it out of the Trash in Finder."
        case .other(let problem): return "it couldn't be moved (\(problem))"
        }
    }

    /// The row note for a file the run left: "Left in place: changed since the list was made" (warning text).
    public static func leftInPlaceNote(_ reason: TrashLeftReason) -> String {
        reason.isInTrash ? "In the Trash: \(TrashText.reason(reason))" : "Left in place: \(TrashText.reason(reason))"
    }

    // MARK: Confirmation (design §7)

    /// - Parameters:
    ///   - copies, neverOpened: how many of the files that will move are extra copies and never-opened screenshots.
    ///   - oneName: the one file's title (or file name without extension) when exactly one will move.
    ///   - oneKeptFolder: for one extra copy, its kept copy's folder ("Screenshots › Receipts").
    public static func confirmation(_ report: TrashReport, copies: Int, neverOpened: Int, oneName: String?,
                                    oneKeptFolder: String?) -> TrashConfirmation {
        let count = report.moved.count
        let size = CleanUpFormat.size(report.bytesMoved)
        let title = count == 1 && oneName != nil ? "Move “\(oneName!)” to the Trash?"
            : "Move \(MenuText.screenshots(count)) to the Trash?"
        let what: String
        if count == 1 {
            what = oneKeptFolder.map { "\(size). The kept copy stays in “\($0)”." } ?? "\(size)."
        } else if neverOpened == 0 {
            what = "\(CleanUpFormat.plural(copies, "extra copy", "extra copies")), \(size). "
                + "The kept copy in each group stays where it is."
        } else if copies == 0 {
            what = "\(neverOpenedPhrase(neverOpened)), \(size)."
        } else {
            what = "\(CleanUpFormat.plural(copies, "extra copy", "extra copies")) and \(neverOpenedPhrase(neverOpened)), "
                + "\(size)."
        }
        let wayBack = count == 1
            ? "Undo in the Shotkeeper menu puts it back where it was, with its name and tags, while it's in the Trash. "
                + "Shotkeeper never empties the Trash."
            : "Undo in the Shotkeeper menu puts them back where they were, with their names and tags, while they're in "
                + "the Trash. Shotkeeper never empties the Trash."
        var surprises = leftLines(report.leftCounts, willBeLeft: true)
        if report.iCloudCount > 0 {
            let n = report.iCloudCount
            surprises.append("\(CleanUpFormat.count(n)) \(n == 1 ? "is" : "are") in iCloud Drive, which deletes "
                             + "\(n == 1 ? "it" : "them") from the Trash after 30 days.")
        }
        return TrashConfirmation(title: title, what: what, wayBack: wayBack, surprises: surprises,
                                 stackPaths: Array(report.moved.prefix(3).map(\.from)))
    }

    /// Every ticked file would be left: "The 3 ticked screenshots changed since the list was made.", or one line per
    /// reason.
    public static func nothingToMove(_ report: TrashReport) -> TrashNothingToMove {
        let counts = report.leftCounts
        if counts.count == 1, let (reason, n) = counts.first {
            let subject = n == 1 ? "The ticked screenshot" : "The \(CleanUpFormat.count(n)) ticked screenshots"
            return TrashNothingToMove(message: "\(subject) \(predicate(reason, count: n))")
        }
        return TrashNothingToMove(message: ordered(counts).map { "\(CleanUpFormat.count($0.1)) \(predicate($0.0, count: $0.1))" }
            .joined(separator: "\n"))
    }

    /// "1 changed since the list was made and will be left in place." per reason, in the design's order.
    static func leftLines(_ counts: [TrashLeftReason: Int], willBeLeft: Bool) -> [String] {
        ordered(counts).map { reason, n in
            let count = CleanUpFormat.count(n)
            switch reason {
            case .keptCopyMissing:
                return "The kept copy of \(count) is gone, so \(n == 1 ? "its copy" : "their copies") will be left in place."
            case .missing:
                return "\(count) \(n == 1 ? "is" : "are") no longer there."
            case .noTrashOnVolume:
                return "\(count) \(n == 1 ? "is" : "are") on a disk without a Trash and will be left in place."
            case .networkVolume:
                return "\(count) \(n == 1 ? "is" : "are") on a network disk and will be left in place."
            default:
                return "\(count) will be left in place: \(TrashText.reason(reason))."
            }
        }
    }

    /// "changed since the list was made." / "is no longer there." (subject first).
    private static func predicate(_ reason: TrashLeftReason, count n: Int) -> String {
        switch reason {
        case .changedSinceListed: return "changed since the list was made."
        case .missing: return n == 1 ? "is no longer there." : "are no longer there."
        case .outsideFolders: return n == 1 ? "is no longer in your folders." : "are no longer in your folders."
        case .keptCopyMissing: return n == 1 ? "has lost its kept copy." : "have lost their kept copies."
        case .keptCopyDiffers: return n == 1 ? "is no longer identical to its kept copy." : "are no longer identical to their kept copies."
        case .stillProcessing: return n == 1 ? "is still being named." : "are still being named."
        case .restoredByUndo: return n == 1 ? "was restored with Undo." : "were restored with Undo."
        case .networkVolume: return n == 1 ? "is on a network disk." : "are on a network disk."
        default: return "can't be moved: \(TrashText.reason(reason))."
        }
    }

    private static let order: [TrashLeftReason] = [
        .changedSinceListed, .noTrashOnVolume, .networkVolume, .keptCopyMissing, .keptCopyDiffers, .missing, .outsideFolders,
        .stillProcessing, .restoredByUndo, .permission, .undoNotRecorded, .undoNotRecordedStillInTrash,
        .trashedWithoutLocation,
    ]

    private static func ordered(_ counts: [TrashLeftReason: Int]) -> [(TrashLeftReason, Int)] {
        let known = order.compactMap { reason in counts[reason].map { (reason, $0) } }
        let others = counts.filter { !order.contains($0.key) }.sorted { "\($0.key)" < "\($1.key)" }.map { ($0.key, $0.value) }
        return known + others
    }

    private static func neverOpenedPhrase(_ n: Int) -> String {
        n == 1 ? "1 screenshot you never opened" : "\(CleanUpFormat.count(n)) screenshots you never opened"
    }

    // MARK: Footer (design §5.6)

    /// "Checking 12 files…" (after 0.3 s of the dry run).
    public static func checking(_ count: Int) -> String { "Checking \(CleanUpFormat.plural(count, "file", "files"))…" }

    /// "Moving to the Trash: 4 of 12".
    public static func moving(_ progress: TrashProgress) -> String {
        "Moving to the Trash: \(CleanUpFormat.count(progress.done)) of \(CleanUpFormat.count(progress.total))"
    }

    /// "Moved 12 screenshots to the Trash." / "… 1 was left in place." / "… Stopped, 8 were not moved." Every ticked
    /// file is counted once: moved, left in place, in the Trash without Undo, or not moved because of Stop.
    public static func done(_ report: TrashReport) -> String {
        var line = "Moved \(MenuText.screenshots(report.moved.count)) to the Trash."
        let leftInPlace = report.left.filter { !$0.reason.isInTrash }.count
        let inTrash = report.left.count - leftInPlace
        if leftInPlace > 0 {
            line += " \(CleanUpFormat.count(leftInPlace)) \(leftInPlace == 1 ? "was" : "were") left in place."
        }
        if inTrash > 0 { line += " \(inTrashLine(inTrash))" }
        if report.stopped {
            let n = report.notTried.count
            line += " Stopped, \(CleanUpFormat.count(n)) \(n == 1 ? "was" : "were") not moved."
        }
        return line
    }

    /// "1 is in the Trash, but Undo can't find it. Drag it out of the Trash in Finder."
    static func inTrashLine(_ n: Int) -> String {
        "\(CleanUpFormat.count(n)) \(n == 1 ? "is" : "are") in the Trash, but Undo can't find \(n == 1 ? "it" : "them"). "
            + "Drag \(n == 1 ? "it" : "them") out of the Trash in Finder."
    }

    /// After Undo All of a clean-up batch: "12 screenshots are back where they were."
    public static func backWhereTheyWere(_ count: Int) -> String {
        count == 1 ? "1 screenshot is back where it was." : "\(MenuText.screenshots(count)) are back where they were."
    }

    public static let stop = "Stop"
    public static let undoAll = "Undo All"
    public static let undoAllHelp = "Move them all back from the Trash (⌘Z)"

    // MARK: Menu (design §9)

    /// The status line while a run moves files: "Moving to the Trash: 8 left".
    public static func status(left: Int) -> String { "Moving to the Trash: \(CleanUpFormat.count(left)) left" }
    public static let stopItem = "Stop Moving to Trash"

    // MARK: VoiceOver (design §11)

    public static let movingAnnouncement = "Moving to the Trash"

    // MARK: Toasts (design §8)

    /// The summary toast, or an error toast when nothing moved; nil only for a dry run.
    public static func toast(_ report: TrashReport) -> ToastContent? {
        guard !report.dryRun else { return nil }
        let moved = report.moved
        guard !moved.isEmpty else {
            let counts = report.leftCounts
            let message: String
            if report.stopped, report.left.isEmpty {
                message = "stopped before the first file"
            } else if report.stopped {
                let n = report.left.count, rest = report.notTried.count
                message = "\(CleanUpFormat.count(n)) \(n == 1 ? "was" : "were") left in place, and Stop came before "
                    + "the other \(CleanUpFormat.count(rest))"
            } else if counts.count == 1, let (reason, n) = counts.first {
                message = reason == .noTrashOnVolume && n == report.left.count
                    ? "\(n == 1 ? "its" : "their") disk has no Trash"
                    : "\(CleanUpFormat.count(n)) \(predicate(reason, count: n).dropLast())"
            } else {
                message = "\(CleanUpFormat.count(report.left.count)) were left in place. Clean Up shows why"
            }
            return .error(ErrorToast(.trash, UserFacingProblem(message: message)))
        }
        let title: String
        let subline: String
        if moved.count == 1, report.left.isEmpty, !report.stopped {
            let from = URL(fileURLWithPath: moved[0].from)
            let name = moved[0].title ?? from.deletingPathExtension().lastPathComponent
            title = "Moved “\(name)” to the Trash"
            subline = "Undo puts it back in “\(from.deletingLastPathComponent().lastPathComponent)”"
        } else {
            title = "Moved \(MenuText.screenshots(moved.count)) to the Trash"
            let inTrash = report.left.filter { $0.reason.isInTrash }
            let leftInPlace = report.left.filter { !$0.reason.isInTrash }
            // Every ticked file is counted once: moved (the title), stopped, left in place, in the Trash without Undo.
            var parts: [String] = []
            if report.stopped {
                let n = report.notTried.count
                parts.append("Stopped. \(CleanUpFormat.count(n)) \(n == 1 ? "was" : "were") not moved.")
            }
            if !leftInPlace.isEmpty {
                let n = leftInPlace.count
                let reasons = Set(leftInPlace.map(\.reason))
                parts.append(reasons.count == 1
                    ? "\(CleanUpFormat.count(n)) \(n == 1 ? "was" : "were") left in place: \(TrashText.reason(reasons.first!))"
                    : "\(CleanUpFormat.count(n)) were left in place. Clean Up shows why.")
            }
            if !inTrash.isEmpty { parts.append(inTrashLine(inTrash.count)) }
            subline = parts.isEmpty
                ? (moved.count == 1 ? "Undo puts it back where it was" : "Undo puts them back where they were")
                : parts.enumerated().map { $0 < parts.count - 1 && !$1.hasSuffix(".") ? $1 + "." : $1 }
                    .joined(separator: " ")
        }
        return .trashed(TrashToast(title: title, subline: subline, trashPaths: moved.compactMap(\.trashPath),
                                   undoRecordIDs: report.undoRecordIDs))
    }
}
