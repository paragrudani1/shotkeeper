import Foundation

/// Sizes, counts and dates in the Clean Up window. English words like the rest of the UI; dates follow `locale` and
/// `calendar`, which tests inject.
public struct CleanUpFormat: Equatable, Sendable {
    public var calendar: Calendar
    public var locale: Locale

    public init(calendar: Calendar = .current, locale: Locale = .current) {
        self.calendar = calendar
        self.locale = locale
    }

    /// "Nov 21, 2026".
    public func date(_ date: Date) -> String { format(date, template: "yMMMd") }

    /// "4:24 PM".
    public func time(_ date: Date) -> String { format(date, template: "jmm") }

    /// Finder's decimal units: "820 bytes", "245 KB", "2.4 MB", "1.21 GB".
    public static func size(_ bytes: Int64) -> String {
        let value = Double(bytes)
        if bytes < 1_000 { return bytes == 1 ? "1 byte" : "\(bytes) bytes" }
        if bytes < 1_000_000 { return "\(Int((value / 1_000).rounded())) KB" }
        if bytes < 1_000_000_000 { return "\(decimals(value / 1_000_000, 1)) MB" }
        return "\(decimals(value / 1_000_000_000, 2)) GB"
    }

    /// "1,204": grouping separators, as design §6 "Many results" shows.
    public static func count(_ value: Int) -> String {
        let digits = String(abs(value))
        var groups: [Substring] = []
        var end = digits.endIndex
        while end > digits.startIndex {
            let start = digits.index(end, offsetBy: -3, limitedBy: digits.startIndex) ?? digits.startIndex
            groups.insert(digits[start..<end], at: 0)
            end = start
        }
        return (value < 0 ? "-" : "") + groups.joined(separator: ",")
    }

    /// "1 extra copy", "9 extra copies".
    static func plural(_ value: Int, _ one: String, _ many: String) -> String {
        "\(count(value)) \(value == 1 ? one : many)"
    }

    private static func decimals(_ value: Double, _ places: Int) -> String {
        let scale = places == 1 ? 10.0 : 100.0
        let scaled = Int((value * scale).rounded())
        let whole = scaled / Int(scale)
        let fraction = String(scaled % Int(scale))
        return "\(whole).\(String(repeating: "0", count: places - fraction.count))\(fraction)"
    }

    private func format(_ date: Date, template: String) -> String {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.setLocalizedDateFormatFromTemplate(template)
        return formatter.string(from: date)
    }
}

/// The Clean Up window's words (design §4–§6, §11). Pure, tested on Linux; the app lays them out.
public enum CleanUpText {
    public static let windowTitle = "Clean Up"
    public static let menuItem = "Clean Up…"
    public static let promise = "Nothing moves until you confirm."
    public static let checkAgain = "Check Again"
    public static let checkAgainHelp = "Check the folders again (⇧⌘R)"
    public static let stop = "Stop"
    public static let duplicatesTitle = "Duplicates"
    public static let selectAll = "Select All"
    public static let selectNone = "Select None"
    public static let moveToTrash = "Move to Trash…"
    public static let moveToTrashHelp = "Move to Trash (⌘⌫)"
    public static let showOnlyTicked = "Show Only Ticked"
    public static let showAll = "Show All"
    public static let keepThisCopy = "Keep This Copy"
    public static let keepThisCopyHelp = "Keep This Copy (⌘K)"
    public static let keepPill = "Keep"
    public static let tickHelp = "Tick or untick (Space)"
    public static let quickLook = "Quick Look"
    public static let revealInFinder = "Reveal in Finder"
    public static let tick = "Tick"
    public static let untick = "Untick"
    public static let nothingTicked = "Nothing ticked"
    public static let noDuplicates = "No duplicates. Every screenshot is the only copy of itself."
    /// Show Only Ticked with nothing ticked (ticket 05 departure 6).
    public static let noTickedCopies = "No ticked copies."
    public static let neverOpenedTitle = "Never opened"
    /// Never opened header line 2 starts with this, then the age picker, then `neverOpenedTail` (design §5.3).
    public static let neverOpenedLead = "Taken more than"
    /// The age picker's VoiceOver label.
    public static let agePickerLabel = "Age"
    /// Show Only Ticked with nothing ticked in Never opened (the same rule as `noTickedCopies`).
    public static let noTickedScreenshots = "No ticked screenshots."
    public static let openSettings = "Open Settings…"

    // Notes on a copy row (design §5.2).
    public static let notInSearch = "Not in search"
    public static let searchWillShow = "Search will show this copy"
    public static let stillBeingNamed = "Still being named"
    public static let restoredWithUndo = "Restored with Undo"

    /// The Keep pill's tooltip (design §5.2).
    public static func keepHelp(_ reason: CleanUpKeepReason) -> String {
        switch reason {
        case .restoredByUndo: return "Kept: you restored this copy with Undo"
        case .hasSearchEntry: return "Kept: Shotkeeper named this copy and search shows it"
        case .inOrganizedFolder: return "Kept: it's in the organized folder"
        case .oldest: return "Kept: it's the oldest copy"
        case .firstByName: return "Kept: the copies are alike, so the first by name is kept"
        case .chosen: return "Kept: you chose this copy"
        }
    }

    /// Header line 1 (design §5.1).
    public static func looksIn(watched: String?, organized: String?, same: Bool) -> String {
        switch (watched, organized) {
        case let (watched?, _) where same: return "Looks in \(watched), with its subfolders."
        case let (watched?, organized?): return "Looks in \(watched) and in \(organized), with its subfolders."
        case let (watched?, nil): return "Looks in \(watched). No organized folder is set."
        case let (nil, organized?): return "Looks in \(organized), with its subfolders. No watched folder is set."
        case (nil, nil): return "No watched or organized folder is set."
        }
    }

    // MARK: Checking (design §6)

    public static func lookingThrough(_ names: [String]) -> String {
        names.isEmpty ? "Looking through your folders…" : "Looking through \(names.joined(separator: " and "))…"
    }

    public static func filesSoFar(_ files: Int) -> String {
        "\(CleanUpFormat.plural(files, "file", "files")) so far"
    }

    public static func comparing(total: Int) -> String {
        "Comparing \(CleanUpFormat.plural(total, "possible copy", "possible copies"))…"
    }

    public static func comparingProgress(done: Int, total: Int) -> String {
        "\(CleanUpFormat.count(done)) of \(CleanUpFormat.count(total))"
    }

    public static func checkingOpens(total: Int) -> String {
        "Checking \(CleanUpFormat.plural(total, "screenshot", "screenshots")) for opens…"
    }

    public static let checkStoppedTitle = "Check stopped"
    public static let checkStoppedMessage = "Nothing is listed until a check finishes."
    public static let noFoldersTitle = "Choose a folder to clean up"
    public static let noFoldersMessage =
        "Clean Up looks in the watched folder and the organized folder. Neither is set."
    public static let chooseFolders = "Choose Folders in Settings…"
    public static let indexEmptyTitle = "Nothing to clean up yet"
    public static let indexEmptyMessage = "Clean Up looks for copies and forgotten screenshots among the ones "
        + "Shotkeeper has named. It hasn't named any yet."
    public static let processExisting = "Process Existing Screenshots…"
    public static let indexErrorTitle = "The screenshot index could not be opened"
    public static let indexErrorMessage =
        "Without it, Clean Up can't tell which screenshots Shotkeeper knows, so nothing is listed."

    /// Neither folder could be listed (design §6: both missing; the same block when one is missing and the other
    /// unreadable or unset).
    public static func foldersUnavailableTitle(missing: Bool) -> String {
        missing ? "Can't find your folders" : "Can't open your folders"
    }

    public static func foldersUnavailableMessage(missing: [String], unreadable: [String]) -> String {
        var parts: [String] = []
        if !missing.isEmpty {
            parts.append(missing.count == 1 ? "\(missing[0]) is missing." : "\(list(missing)) are missing.")
        }
        if !unreadable.isEmpty {
            parts.append("Shotkeeper can't open \(list(unreadable)).")
        }
        return (parts + ["Choose them again in Settings."]).joined(separator: " ")
    }

    /// The warning banner for one folder that could not be listed while the other was (design §6).
    public static func missingBanner(_ name: String) -> String {
        "Can't find “\(name)”, so its screenshots aren't listed. Choose it again in Settings."
    }

    public static func unreadableBanner(_ name: String) -> String {
        "Shotkeeper can't open “\(name)”, so its screenshots aren't listed. Allow access in Finder (Get Info › "
            + "Sharing & Permissions), or choose another folder."
    }

    // MARK: Out of date (ticket 08, design §6)

    /// The note on a row that changed while the list was open (warning text).
    public static let changedSinceListed = "Changed since the list was made"

    /// "3 screenshots changed since this list was made. They're unticked and can't be ticked until you check again."
    /// The design gives only the plural; the singular follows it.
    public static func changedBanner(_ count: Int) -> String {
        count == 1
            ? "1 screenshot changed since this list was made. It's unticked and can't be ticked until you check again."
            : "\(CleanUpFormat.count(count)) screenshots changed since this list was made. They're unticked and "
                + "can't be ticked until you check again."
    }

    /// Changes that touch no listed row: nothing is unticked.
    public static let otherChangesBanner = "Files changed since this list was made. Check again to include them."

    // MARK: Lists

    /// Duplicates header line 2: "9 extra copies in 4 groups, 21.4 MB. One copy in each group is kept."
    public static func duplicatesSummary(extraCopies: Int, groups: Int, bytes: Int64) -> String {
        "\(CleanUpFormat.plural(extraCopies, "extra copy", "extra copies")) in "
            + "\(CleanUpFormat.plural(groups, "group", "groups")), \(CleanUpFormat.size(bytes)). "
            + "One copy in each group is kept."
    }

    /// Never opened header line 2 after the picker: "ago and never opened. 38 screenshots, 52.1 MB." Without
    /// counts when nothing is listed (the empty line says it).
    public static func neverOpenedTail(count: Int, bytes: Int64) -> String {
        let lead = "ago and never opened."
        guard count > 0 else { return lead }
        return "\(lead) \(CleanUpFormat.plural(count, "screenshot", "screenshots")), \(CleanUpFormat.size(bytes))."
    }

    /// Never opened with nothing listed (design §6).
    public static func noNeverOpened(_ age: CleanUpAge) -> String {
        "Every screenshot taken more than \(age.title) ago has been opened at least once."
    }

    /// The Never opened note (design §5.3): since when Shotkeeper counts opens, and that macOS's record is partial.
    /// It is also the one place that says macOS may have no record of a file (design departure 2).
    /// - Parameters:
    ///   - since: `opensRecordedSince` as a date ("Nov 28, 2026"), nil when it isn't set.
    ///   - today: `since` is the day of the check.
    public static func opensNote(since: String?, today: Bool) -> String {
        let macOS = "macOS, which records opens from Finder but not from every app."
        guard let since else { return "Shotkeeper relies on \(macOS)" }
        let start = today ? "Shotkeeper started counting opens today." : "Shotkeeper has counted opens since \(since)."
        return "\(start) Before that, it relies on \(macOS)"
    }

    /// The group title row's right side: "3 copies, 2.4 MB each".
    public static func groupCopies(_ count: Int, size: Int64) -> String {
        "\(CleanUpFormat.plural(count, "copy", "copies")), \(CleanUpFormat.size(size)) each"
    }

    /// Footer: "12 ticked, 34.2 MB" / "Nothing ticked".
    public static func ticked(_ count: Int, bytes: Int64) -> String {
        count == 0 ? nothingTicked : "\(CleanUpFormat.count(count)) ticked, \(CleanUpFormat.size(bytes))"
    }

    /// Above the list with Show Only Ticked on: "Showing the 12 ticked screenshots."
    public static func showingTicked(_ count: Int) -> String {
        count == 1 ? "Showing the 1 ticked screenshot." : "Showing the \(CleanUpFormat.count(count)) ticked screenshots."
    }

    /// Header line 2 additions (design §6 "Many results", "Skipped while listing"), each only when it applies.
    public static func checkedLine(files: Int, at time: String) -> String {
        "\(CleanUpFormat.plural(files, "file", "files")) checked at \(time)."
    }

    public static func unreadableLine(_ count: Int) -> String {
        count == 1 ? "1 file couldn't be read and isn't listed."
            : "\(CleanUpFormat.count(count)) files couldn't be read and aren't listed."
    }

    public static func stillProcessingLine(_ count: Int) -> String {
        count == 1 ? "1 is still being named and isn't listed."
            : "\(CleanUpFormat.count(count)) are still being named and aren't listed."
    }

    // MARK: VoiceOver (design §11)

    /// "Found 9 duplicate copies and 38 screenshots never opened." / "Nothing to clean up."
    public static func checkFinished(duplicateCopies: Int, neverOpened: Int) -> String {
        var found: [String] = []
        if duplicateCopies > 0 {
            found.append(CleanUpFormat.plural(duplicateCopies, "duplicate copy", "duplicate copies"))
        }
        if neverOpened > 0 {
            found.append("\(CleanUpFormat.plural(neverOpened, "screenshot", "screenshots")) never opened")
        }
        return found.isEmpty ? "Nothing to clean up." : "Found \(found.joined(separator: " and "))."
    }

    public static func tickAnnouncement(isTicked: Bool, count: Int, bytes: Int64) -> String {
        let total = count == 0 ? "Nothing ticked." : "\(ticked(count, bytes: bytes))."
        return "\(isTicked ? "Ticked" : "Unticked"). \(total)"
    }

    public static let spaceOnKeep = "This copy is kept. Keep another copy to tick this one."
    public static let spaceOnStillBeingNamed = "Shotkeeper is still naming this copy, so it can't be ticked."
    public static let spaceOnRestored = "You restored this copy with Undo, so Shotkeeper leaves it alone."
    /// Space or Keep on a locked row (design §11: "VoiceOver says why").
    public static let spaceOnChanged = "This screenshot changed since the list was made. Check again to tick it."

    /// "Keeping the copy in Desktop. The copy in Screenshots, Receipts is ticked."
    public static func keepAnnouncement(kept: String, previous: String, previousTicked: Bool) -> String {
        "Keeping the copy in \(kept). The copy in \(previous) is \(previousTicked ? "ticked" : "not ticked")."
    }

    public static func groupLabel(title: String, copies: Int, size: Int64) -> String {
        "Duplicate group, \(title), \(CleanUpFormat.plural(copies, "identical copy", "identical copies")), "
            + "\(CleanUpFormat.size(size)) each"
    }

    private static func list(_ names: [String]) -> String {
        names.count <= 1 ? names.joined() : names.dropLast().joined(separator: ", ") + " and " + names.last!
    }
}
