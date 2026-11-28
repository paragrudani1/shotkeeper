import Foundation

/// A native alert's words: the sheet over Settings before a sort, or "Nothing to sort".
public struct SortAlert: Equatable, Sendable {
    public var title: String
    public var message: String
    /// The default button (↩): "Sort", or "OK" when there is nothing to sort.
    public var defaultButton: String
    /// "Cancel" (Esc); nil for the one-button "Nothing to sort".
    public var cancelButton: String?
    /// True for the "Sort N screenshots…?" question, false for "Nothing to sort".
    public var asksToSort: Bool { cancelButton != nil }
}

/// Wording for "Sort Existing Screenshots…" (wave 2 ticket 05, design §4 "the flow", §7, §8). Pure, tested on Linux.
/// One verb all the way: Sort Existing Screenshots… → Sort → Sorting → Sorted.
public enum SortText {
    public static let button = "Sort Existing Screenshots…"
    public static let counting = "Counting screenshots…"
    public static let stopButton = "Stop"
    /// The menu item while a sort runs, under "Process Existing Screenshots…".
    public static let stopItem = "Stop Sorting"

    /// The alert after counting (`folderName`: the organized folder as Finder shows it): the question with the
    /// plan's counts, or one of the three "Nothing to sort" answers.
    public static func alert(for plan: SortPlan, folderName: String) -> SortAlert {
        let folder = "“\(folderName)”"
        let counts = countSentences(inPlace: plan.inPlace, missing: plan.missing)
        guard plan.moves.isEmpty else {
            let count = plan.moves.count
            let rule = ruleWords(plan.rule)
            let first = count == 1
                ? "It moves into a folder \(rule) inside \(folder), with its name unchanged. Nothing is uploaded."
                : "They move into folders \(rule) inside \(folder), with their names unchanged. Nothing is uploaded."
            return SortAlert(title: "Sort \(MenuText.screenshots(count)) into subfolders?",
                             message: ([first] + (counts.isEmpty ? [] : [counts.joined(separator: "\n")]))
                                .joined(separator: "\n\n"),
                             defaultButton: "Sort", cancelButton: "Cancel")
        }
        let message: String
        if plan.missing == 0, plan.inPlace > 0 {
            message = plan.inPlace == 1
                ? "The 1 screenshot in \(folder) is already in the right folder."
                : "All \(MenuText.screenshots(plan.inPlace)) in \(folder) are already in the right folder."
        } else if counts.isEmpty {
            message = "Shotkeeper hasn't put any screenshots in \(folder) yet."
        } else {
            message = counts.joined(separator: " ")
        }
        return SortAlert(title: "Nothing to sort", message: message, defaultButton: "OK", cancelButton: nil)
    }

    /// The Settings row while it runs: "Sorting: 120 of 180 left".
    public static func progress(_ progress: SortProgress) -> String {
        "Sorting: \(progress.left) of \(progress.total) left"
    }

    /// The menu's status line while it runs: "Sorting into subfolders: 120 left".
    public static func status(left: Int) -> String {
        "Sorting into subfolders: \(left) left"
    }

    /// The toast when a run ends: "Sorted 180 screenshots" with View in Search and Undo All; nil when nothing moved
    /// (stopped after 0, or every file was gone), and an error toast when every file it tried failed.
    public static func toast(for report: SortReport) -> ToastContent? {
        guard report.moved > 0 else {
            guard !report.stopped, let first = report.failures.first else { return nil }
            return .error(ErrorToast(.sort, UserFacingProblem(message: first.reason)))
        }
        return .batch(BatchToast(kind: .sorted, renamedCount: report.moved, renamedPaths: report.movedPaths,
                                 undoRecordIDs: report.undoRecordIDs, failedCount: report.failures.count,
                                 stoppedLeft: report.stopped ? report.left : nil))
    }

    /// The menu's last message when a run ends.
    public static func result(_ report: SortReport) -> String {
        let moved = report.moved
        if report.stopped {
            guard moved > 0 else { return "Stopped sorting. No screenshots were moved." }
            return "Stopped sorting. \(MenuText.screenshots(moved)) \(moved == 1 ? "was" : "were") sorted."
        }
        let head = moved > 0 ? "Sorted \(MenuText.screenshots(moved))" : "No screenshots were sorted"
        if let first = report.failures.first {
            return "\(head). \(report.failures.count) could not be moved: \(UserFacingProblem(message: first.reason).message)."
        }
        if moved > 0 { return "\(head) into subfolders" }
        let gone = countSentences(inPlace: 0, missing: report.skipped)
        return ([head + "."] + gone).joined(separator: " ")
    }

    /// "by type" / "by app or site" / "by type, then app or site"
    static func ruleWords(_ rule: SubfolderRule) -> String {
        switch rule {
        case .off, .byType: return "by type"
        case .bySource: return "by app or site"
        case .byTypeThenSource: return "by type, then app or site"
        }
    }

    /// "34 are already in the right folder." and "6 were moved or renamed in Finder and are left alone.", each only
    /// when its count is above 0, in the singular for 1.
    static func countSentences(inPlace: Int, missing: Int) -> [String] {
        var sentences: [String] = []
        if inPlace == 1 { sentences.append("1 is already in the right folder.") }
        if inPlace > 1 { sentences.append("\(inPlace) are already in the right folder.") }
        if missing == 1 { sentences.append("1 was moved or renamed in Finder and is left alone.") }
        if missing > 1 { sentences.append("\(missing) were moved or renamed in Finder and are left alone.") }
        return sentences
    }
}
