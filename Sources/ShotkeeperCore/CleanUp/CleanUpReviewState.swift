import Foundation

/// A section of the Clean Up list.
public enum CleanUpSection: Hashable, Sendable, CaseIterable {
    case duplicates
    /// Old screenshots never opened (ticket 06): nothing pre-ticked.
    case neverOpened
}

/// The Clean Up window's state (clean-up spec "App side", design §2–§6, §11): the check's phase, the plan, the Keep
/// copy per group, the ticks, Show Only Ticked and the selection. The SwiftUI view only renders it, as
/// `SearchWindowState` does for search. Pure; nothing here reads or moves a file.
///
/// Rules:
/// - Duplicate extras that may be ticked are pre-ticked; the Keep copy never is. Exactly one Keep per group.
/// - Nothing in Never opened is pre-ticked. Changing the age re-lists that section only (from the plan's pool, no new
///   check) and keeps ticks on files still listed.
/// - Keeping another copy swaps the two copies' states (design §2): the new Keep loses its tick and the old Keep takes
///   the tick the new one had (when it may be ticked at all), so the footer count doesn't jump.
/// - Check Again keeps ticks and Keep choices on files still listed and unchanged (same path and fingerprint).
/// - The list goes out of date (ticket 08, design §6): a listed row that changes in the index, or that a dry run or
///   run left because it changed, is unticked and locked until Check Again, with "Changed since the list was made"; a
///   changed duplicate locks its whole group. Changes that touch no listed row only say "Files changed since this
///   list was made".
public struct CleanUpReviewState: Equatable, Sendable {
    public enum Phase: Equatable, Sendable {
        /// The check runs; nil until the first progress report.
        case checking(CleanUpProgress?)
        /// Stop during the check: nothing is listed until a check finishes.
        case checkStopped
        case listed(CleanUpPlan)
        /// The index could not be read.
        case indexError
    }

    /// What fills the window between header and footer (design §6).
    public enum Body: Equatable, Sendable {
        case checking(CleanUpProgress?)
        case checkStopped
        case noFolders
        /// Neither folder could be listed.
        case foldersUnavailable(title: String, message: String)
        case indexEmpty
        case indexError
        case list
    }

    /// A note on a copy row (design §5.2).
    public enum Note: Hashable, Sendable {
        case notInSearch
        case searchWillShow
        case stillBeingNamed
        case restoredWithUndo
        /// The last Move to Trash run left this file (design §6 "Finished"): "Left in place: <reason>".
        case leftInPlace(TrashLeftReason)
        /// The row changed while the list was open (ticket 08, design §6 "List out of date"); its checkbox is locked.
        case changedSinceListed

        public var text: String {
            switch self {
            case .notInSearch: return CleanUpText.notInSearch
            case .searchWillShow: return CleanUpText.searchWillShow
            case .stillBeingNamed: return CleanUpText.stillBeingNamed
            case .restoredWithUndo: return CleanUpText.restoredWithUndo
            case .leftInPlace(let reason): return TrashText.leftInPlaceNote(reason)
            case .changedSinceListed: return CleanUpText.changedSinceListed
            }
        }

        /// "Search will show this copy" is brand text; "Left in place: …" and "Changed since the list was made" are
        /// warning text; the others are secondary.
        public var isBrand: Bool { self == .searchWillShow }
        public var isWarning: Bool {
            switch self {
            case .leftInPlace, .changedSinceListed: return true
            case .notInSearch, .searchWillShow, .stillBeingNamed, .restoredWithUndo: return false
            }
        }
    }

    /// The Move to Trash run (ticket 07; design §5.6, §6 "Moving" and "Finished", §7).
    public enum TrashRun: Equatable, Sendable {
        case none
        /// The dry run before the confirmation, over `count` ticked files ("Checking 12 files…" after 0.3 s).
        case checking(count: Int)
        /// Files are moving: the list is dimmed and disabled; the footer has progress and Stop.
        case moving(TrashProgress)
        /// The run ended: its footer line and Undo All stay until the user ticks something or checks again.
        case finished(TrashReport)
        /// Undo All of the run (or the menu's Undo of it) put `count` files back: "12 screenshots are back where they
        /// were." It stays through the check the window runs next (design §10).
        case movedBack(count: Int)
    }

    /// The footer's right-hand button (design §5.6).
    public enum FooterButton: Equatable, Sendable {
        case moveToTrash
        case stop
        case undoAll
        case none
    }

    /// One copy in a duplicate group, as the row shows it.
    public struct CopyRow: Hashable, Sendable, Identifiable {
        public var id: String { path }
        public var path: String
        /// File name with extension.
        public var name: String
        /// "Desktop", "Screenshots › Receipts".
        public var folder: String
        /// The folder's full path (tooltip).
        public var folderHelp: String
        /// "Nov 21, 2026".
        public var date: String
        public var isKeep: Bool
        /// The Keep pill's tooltip; nil when not the Keep copy.
        public var keepHelp: String?
        public var isTicked: Bool
        /// The checkbox is enabled (false for a Keep, still-being-named or restored copy, and in a changed group).
        public var canTick: Bool
        /// Keep This Copy applies: not the Keep copy, and the group hasn't changed since the list was made.
        public var canKeep: Bool
        public var note: Note?
        public var isSelected: Bool
        public var accessibilityLabel: String
    }

    /// A row in Never opened (design §5.3): thumbnail, title, folder, date taken, size.
    public struct NeverOpenedRow: Hashable, Sendable, Identifiable {
        public var id: String { path }
        public var path: String
        public var title: String
        /// "Screenshots › Travel".
        public var folder: String
        /// The folder's full path (tooltip).
        public var folderHelp: String
        /// The date taken: "Jul 2, 2026".
        public var date: String
        /// "1.1 MB".
        public var size: String
        public var isTicked: Bool
        /// The checkbox is enabled: false once the screenshot changed since the list was made (ticket 08).
        public var canTick: Bool
        public var isSelected: Bool
        /// "Left in place: <reason>" after a Move to Trash run left this file (design §6 "Finished"), "Changed since
        /// the list was made" (ticket 08); else nil.
        public var note: Note?
        public var accessibilityLabel: String
    }

    /// A duplicate group's title row and its copies (Keep first).
    public struct GroupRow: Hashable, Sendable, Identifiable {
        public var id: String
        public var title: String
        /// The kept copy's path, for the group's one thumbnail (design departure 1).
        public var thumbnailPath: String
        /// "3 copies, 2.4 MB each".
        public var copiesText: String
        public var accessibilityLabel: String
        public var copies: [CopyRow]
    }

    /// What Space did (design §11: beep, and VoiceOver says why, on a row that can't be ticked).
    public enum TickOutcome: Equatable, Sendable {
        case ticked, unticked, isKeep, stillBeingNamed, restoredByUndo, notListed
        /// The row (or its duplicate group) changed since the list was made: locked until Check Again.
        case changedSinceListed

        public var changed: Bool { self == .ticked || self == .unticked }
    }

    public enum KeepOutcome: Equatable, Sendable {
        /// `previous` was the Keep copy and now has `previousTicked`.
        case kept(previous: String, previousTicked: Bool)
        case alreadyKept
        case notListed
        /// The group changed since the list was made: locked until Check Again.
        case changedSinceListed
    }

    public private(set) var phase: Phase = .checking(nil)
    public private(set) var trashRun: TrashRun = .none
    public private(set) var showOnlyTicked = false
    /// The selected file row's path (never a header or group title).
    public private(set) var selection: String?
    /// The watched and organized folders as Settings shows them ("Desktop", "Screenshots").
    public var watchedName: String?
    public var organizedName: String?
    /// The watched folder is the organized folder: one name in the header.
    public var sameFolder: Bool
    public var format: CleanUpFormat
    /// Never opened lists screenshots taken more than this long ago (`AppSettings.cleanUpAge`).
    public private(set) var age: CleanUpAge

    private var keepByGroup: [String: String] = [:]
    private var chosenKeeps: Set<String> = []
    private var ticked: Set<String> = []
    /// Ticked paths in the order they were ticked, for the footer stack.
    private var tickOrder: [String] = []
    /// Unticked while Show Only Ticked is on: still shown until `dropLingering()` (design §5.4: after 0.5 s).
    private var lingering: Set<String> = []
    private var candidates: [String: (group: String, candidate: CleanUpCandidate)] = [:]
    /// The Never opened rows listed at the current age.
    private var neverOpenedByPath: [String: CleanUpCandidate] = [:]
    /// Ticks and Keep choices from the last list, for Check Again: keyed by path and fingerprint.
    private var rememberedTicks: [String: Bool] = [:]
    private var rememberedKeeps: Set<String> = []
    /// Files the last run left, with why (the row note); cleared by the next check.
    private var leftReasons: [String: TrashLeftReason] = [:]
    /// Ticket 08. Listed files that changed themselves since the list was made (either section, also Never opened
    /// files the age hides); cleared by the next check.
    private var changedPaths: Set<String> = []
    /// Duplicate groups with a changed copy: every copy is unticked and locked.
    private var lockedGroups: Set<String> = []
    /// A change touched no listed row (a new screenshot, a scope setting): "Files changed since this list was made".
    private var otherChanges = false
    /// The tick each locked row had when it was locked, so Check Again keeps the ticks of a changed group's unchanged
    /// copies.
    private var tickedBeforeLock: [String: Bool] = [:]
    /// Feed events that arrived during the check, judged against its list when it finishes.
    private var pendingChanges: [CleanUpRowChange] = []
    /// Rows of files the Move to Trash run tries (while moving) or moved: the run's own index writes (`markTrashed`,
    /// a row following its kept copy) are not changes made elsewhere.
    private var ownRunRowIDs: Set<Int64> = []
    /// Feed events for the run's rows while it moves: held, then judged once the run says which files it moved. Only
    /// the moved files' events are the run's own; a file it left may have changed elsewhere meanwhile.
    private var heldRunChanges: [CleanUpRowChange] = []

    public init(watchedName: String?, organizedName: String?, sameFolder: Bool = false,
                format: CleanUpFormat = CleanUpFormat(), age: CleanUpAge = .default) {
        self.watchedName = watchedName
        self.organizedName = organizedName
        self.sameFolder = sameFolder
        self.format = format
        self.age = age
    }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.phase == rhs.phase && lhs.showOnlyTicked == rhs.showOnlyTicked && lhs.selection == rhs.selection
            && lhs.watchedName == rhs.watchedName && lhs.organizedName == rhs.organizedName
            && lhs.sameFolder == rhs.sameFolder && lhs.format == rhs.format && lhs.keepByGroup == rhs.keepByGroup
            && lhs.chosenKeeps == rhs.chosenKeeps && lhs.ticked == rhs.ticked && lhs.tickOrder == rhs.tickOrder
            && lhs.lingering == rhs.lingering && lhs.trashRun == rhs.trashRun && lhs.leftReasons == rhs.leftReasons
            && lhs.age == rhs.age && lhs.changedPaths == rhs.changedPaths && lhs.lockedGroups == rhs.lockedGroups
            && lhs.otherChanges == rhs.otherChanges && lhs.pendingChanges == rhs.pendingChanges
            && lhs.heldRunChanges == rhs.heldRunChanges
    }

    public var plan: CleanUpPlan? {
        if case .listed(let plan) = phase { return plan }
        return nil
    }

    public var isChecking: Bool {
        if case .checking = phase { return true }
        return false
    }

    // MARK: The check

    /// The check starts (window opened, Check Again). The current ticks and Keep choices are remembered, except on
    /// files that changed since the list was made: those get the new list's defaults. A changed group's unchanged
    /// copies keep the ticks they had before the group was locked. The out-of-date flags are cleared.
    public mutating func startCheck() {
        if let plan {
            rememberedTicks = [:]
            rememberedKeeps = []
            for group in plan.duplicateGroups {
                for copy in group.copies where !changedPaths.contains(copy.path) {
                    if keepByGroup[group.id] == copy.path {
                        if chosenKeeps.contains(group.id) { rememberedKeeps.insert(Self.memoryKey(copy)) }
                    } else if copy.canBeTicked {
                        let wasTicked = tickedBeforeLock[copy.path] ?? ticked.contains(copy.path)
                        rememberedTicks[Self.memoryKey(copy)] = wasTicked
                    }
                }
            }
            for candidate in plan.neverOpened where !changedPaths.contains(candidate.path) {
                rememberedTicks[Self.memoryKey(candidate)] = ticked.contains(candidate.path)
            }
        }
        phase = .checking(nil)
        showOnlyTicked = false
        lingering = []
        leftReasons = [:]
        clearLocks()
        otherChanges = false
        pendingChanges = []
        ownRunRowIDs = []
        heldRunChanges = []
        if case .movedBack = trashRun {} else { trashRun = .none }
    }

    public mutating func report(_ progress: CleanUpProgress) {
        guard isChecking else { return }
        phase = .checking(progress)
    }

    /// Stop while checking.
    public mutating func stopCheck() {
        guard isChecking else { return }
        phase = .checkStopped
        clearList()
    }

    public mutating func failCheck() {
        phase = .indexError
        clearList()
    }

    /// The check finished: list `plan`, with ticks and Keep choices kept on unchanged files.
    public mutating func finishCheck(_ plan: CleanUpPlan) {
        let previousSelection = selection
        clearList()
        var plan = plan
        if plan.age != age { plan.setAge(age, calendar: format.calendar) }
        phase = .listed(plan)
        for group in plan.duplicateGroups {
            var keep = group.defaultKeep.path
            if let chosen = group.copies.first(where: { rememberedKeeps.contains(Self.memoryKey($0)) }) {
                keep = chosen.path
                chosenKeeps.insert(group.id)
            }
            keepByGroup[group.id] = keep
            for copy in group.copies {
                candidates[copy.path] = (group.id, copy)
                if copy.path != keep, copy.canBeTicked, rememberedTicks[Self.memoryKey(copy)] ?? true {
                    tick(copy.path)
                }
            }
        }
        for candidate in plan.neverOpened {
            neverOpenedByPath[candidate.path] = candidate
            if rememberedTicks[Self.memoryKey(candidate)] == true { tick(candidate.path) }
        }
        if let previousSelection, candidate(previousSelection) != nil { selection = previousSelection }
        // Changes published while the check ran: the list may have read the row before or after them.
        let pending = pendingChanges
        pendingChanges = []
        for change in pending { noteIndexChange(change) }
    }

    /// The age picker (design §5.3): re-lists Never opened from the listed plan's pool, at once and without reading
    /// any file, and keeps ticks on files still listed. Duplicates are untouched. Before a list it only sets the age
    /// the next list uses.
    public mutating func setAge(_ age: CleanUpAge) {
        self.age = age
        guard var plan, plan.age != age else { return }
        plan.setAge(age, calendar: format.calendar)
        phase = .listed(plan)
        let listed = Set(plan.neverOpened.map(\.path))
        for path in neverOpenedByPath.keys where !listed.contains(path) {
            untick(path)
            lingering.remove(path)
        }
        neverOpenedByPath = Dictionary(uniqueKeysWithValues: plan.neverOpened.map { ($0.path, $0) })
        if let selection, !visibleRowPaths.contains(selection) { self.selection = nil }
    }

    /// The VoiceOver announcement when a check finishes.
    public var checkFinishedAnnouncement: String? {
        guard let plan else { return nil }
        return CleanUpText.checkFinished(duplicateCopies: plan.duplicateGroups.reduce(0) { $0 + $1.copies.count - 1 },
                                         neverOpened: plan.neverOpened.count)
    }

    // MARK: What the window shows

    public var body: Body {
        switch phase {
        case .checking(let progress): return .checking(progress)
        case .checkStopped: return .checkStopped
        case .indexError: return .indexError
        case .listed(let plan):
            if plan.watched == .notSet, plan.organized == .notSet { return .noFolders }
            if plan.watched != .listed, plan.organized != .listed {
                let missing = folderNames(plan, .missing)
                return .foldersUnavailable(
                    title: CleanUpText.foldersUnavailableTitle(missing: !missing.isEmpty),
                    message: CleanUpText.foldersUnavailableMessage(missing: missing,
                                                                   unreadable: folderNames(plan, .unreadable)))
            }
            return plan.knownScreenshots == 0 ? .indexEmpty : .list
        }
    }

    /// Header line 1 (design §5.1).
    public var headerLine: String {
        CleanUpText.looksIn(watched: watchedName, organized: sameFolder ? nil : organizedName, same: sameFolder)
    }

    /// Header line 2: the promise, then "3,512 files checked at 4:24 PM." when thousands of files were checked, and
    /// the counts skipped while listing (design §6).
    public var headerDetail: String {
        var parts = [CleanUpText.promise]
        if let plan, body == .list {
            if plan.filesChecked >= Self.manyFiles {
                parts.append(CleanUpText.checkedLine(files: plan.filesChecked, at: format.time(plan.checkedAt)))
            }
            if plan.skipped.unreadable > 0 { parts.append(CleanUpText.unreadableLine(plan.skipped.unreadable)) }
            if plan.skipped.stillProcessing > 0 {
                parts.append(CleanUpText.stillProcessingLine(plan.skipped.stillProcessing))
            }
        }
        return parts.joined(separator: " ")
    }

    /// From this many files checked, the header says how many and when (design §6 "Many results").
    public static let manyFiles = 1_000

    /// Warning banners for a folder that could not be listed while the other was.
    public var banners: [String] {
        guard let plan, body == .list else { return [] }
        var banners: [String] = []
        for (state, name) in [(plan.watched, watchedName), (plan.organized, sameFolder ? nil : organizedName)] {
            guard let name else { continue }
            if state == .missing { banners.append(CleanUpText.missingBanner(name)) }
            if state == .unreadable { banners.append(CleanUpText.unreadableBanner(name)) }
        }
        return banners
    }

    /// The out-of-date banner (design §6), nil while the list is current: "3 screenshots changed since this list was
    /// made. They're unticked and can't be ticked until you check again." while listed rows are locked, else "Files
    /// changed since this list was made. Check again to include them." The app announces it when it changes.
    public var outOfDateBanner: String? {
        guard body == .list else { return nil }
        let locked = lockedCount
        if locked > 0 { return CleanUpText.changedBanner(locked) }
        // Changed rows that have left the list since (a run took their group) still make the list out of date.
        return otherChanges || !changedPaths.isEmpty ? CleanUpText.otherChangesBanner : nil
    }

    /// Listed rows locked because they (or their duplicate group) changed since the list was made.
    public var lockedCount: Int {
        guard let plan else { return 0 }
        return plan.duplicateGroups.reduce(0) { $0 + (lockedGroups.contains($1.id) ? $1.copies.count : 0) }
            + plan.neverOpened.filter { changedPaths.contains($0.path) }.count
    }

    /// The row at `path` (or its duplicate group) changed since the list was made: unticked and locked.
    public func isLocked(_ path: String) -> Bool {
        if let group = candidates[path]?.group { return lockedGroups.contains(group) }
        return neverOpenedByPath[path] != nil && changedPaths.contains(path)
    }

    /// "Looking through Desktop and Screenshots…".
    public var checkingTitle: String {
        CleanUpText.lookingThrough([watchedName, sameFolder ? nil : organizedName].compactMap { $0 })
    }

    /// Duplicates header line 2, nil when there are none (design §6: the line and the Select buttons are hidden).
    public var duplicatesSummary: String? {
        guard let plan, !plan.duplicateGroups.isEmpty else { return nil }
        let extras = plan.duplicateGroups.reduce(0) { $0 + $1.copies.count - 1 }
        let bytes = plan.duplicateGroups.reduce(Int64(0)) { $0 + Int64($1.copies.count - 1) * $1.size }
        return CleanUpText.duplicatesSummary(extraCopies: extras, groups: plan.duplicateGroups.count, bytes: bytes)
    }

    /// The groups to show, with Show Only Ticked applied: a group shows when one of its extras is ticked (or was
    /// just unticked), with its title and Keep row, so the user sees what stays.
    public var groups: [GroupRow] {
        guard let plan else { return [] }
        return plan.duplicateGroups.compactMap { group in
            let keep = keepByGroup[group.id] ?? group.defaultKeep.path
            let ordered = group.copies.filter { $0.path == keep } + group.copies.filter { $0.path != keep }
            let visible = ordered.filter { copy in
                !showOnlyTicked || copy.path == keep || ticked.contains(copy.path) || lingering.contains(copy.path)
            }
            guard visible.count > 1 else { return nil }
            let title = group.copies.first(where: \.isDone)?.title
                ?? (group.defaultKeep.url.deletingPathExtension().lastPathComponent)
            let reason = chosenKeeps.contains(group.id) ? .chosen
                : (keep == group.defaultKeep.path ? group.keepReason : .chosen)
            let doneTicked = group.copies.contains { $0.isDone && ticked.contains($0.path) }
            return GroupRow(id: group.id, title: title, thumbnailPath: keep,
                            copiesText: CleanUpText.groupCopies(group.copies.count, size: group.size),
                            accessibilityLabel: CleanUpText.groupLabel(title: title, copies: group.copies.count,
                                                                       size: group.size),
                            copies: visible.map { row($0, isKeep: $0.path == keep, keepReason: reason,
                                                      doneTicked: doneTicked) })
        }
    }

    /// Never opened header line 2 after the age picker: "ago and never opened. 38 screenshots, 52.1 MB." (the counts
    /// only when something is listed).
    public var neverOpenedSummary: String {
        let listed = plan?.neverOpened ?? []
        return CleanUpText.neverOpenedTail(count: listed.count, bytes: listed.reduce(Int64(0)) { $0 + $1.size })
    }

    /// Select All and Select None show only while Never opened lists something (design §6, as for Duplicates).
    public var showsNeverOpenedSelectButtons: Bool { !(plan?.neverOpened.isEmpty ?? true) }

    /// The section's note (design §5.3): since when Shotkeeper counts opens, and that macOS doesn't record every
    /// open. Said once here, not per row (design departure 2).
    public var neverOpenedNote: String {
        guard let since = plan?.opensRecordedSince else { return CleanUpText.opensNote(since: nil, today: false) }
        let today = plan.map { format.calendar.isDate(since, inSameDayAs: $0.checkedAt) } ?? false
        return CleanUpText.opensNote(since: format.date(since), today: today)
    }

    /// Under the header when nothing is listed: "Every screenshot taken more than 3 months ago has been opened at
    /// least once." (or, with Show Only Ticked, "No ticked screenshots."); nil when rows show.
    public var neverOpenedEmptyText: String? {
        guard neverOpenedRows.isEmpty else { return nil }
        return showOnlyTicked ? CleanUpText.noTickedScreenshots : CleanUpText.noNeverOpened(age)
    }

    /// The Never opened rows to show, oldest first, with Show Only Ticked applied.
    public var neverOpenedRows: [NeverOpenedRow] {
        guard let plan else { return [] }
        return plan.neverOpened.filter { !showOnlyTicked || ticked.contains($0.path) || lingering.contains($0.path) }
            .map(neverOpenedRow)
    }

    /// File rows in display order (↑/↓ walk these; headers and group titles are skipped).
    public var visibleRowPaths: [String] { groups.flatMap { $0.copies.map(\.path) } + neverOpenedRows.map(\.path) }

    public var tickedCount: Int { ticked.count }
    public var tickedBytes: Int64 { ticked.reduce(Int64(0)) { $0 + (candidate($1)?.size ?? 0) } }

    /// Footer: "12 ticked, 34.2 MB" / "Nothing ticked".
    public var footerText: String { CleanUpText.ticked(tickedCount, bytes: tickedBytes) }

    /// The footer stack: up to three of the most recently ticked files, the newest last (on top).
    public var stackPaths: [String] { Array(tickOrder.suffix(3)) }

    /// "Showing the 12 ticked screenshots." while Show Only Ticked is on.
    public var showingTickedLine: String? { showOnlyTicked ? CleanUpText.showingTicked(tickedCount) : nil }

    /// The footer's Show Only Ticked / Show All button shows while something is ticked or the filter is on.
    public var showsTickedToggle: Bool { tickedCount > 0 || showOnlyTicked }

    /// Move to Trash… (and ⌘⌫): something is ticked in a listed plan, and no dry run or run is going.
    public var canMoveToTrash: Bool {
        guard body == .list, tickedCount > 0 else { return false }
        switch trashRun {
        case .checking, .moving: return false
        case .none, .finished, .movedBack: return true
        }
    }

    /// Files are moving: the list is dimmed to 50% and disabled (design §6 "Moving").
    public var isMoving: Bool { if case .moving = trashRun { true } else { false } }

    /// The run's progress, for the footer and the menu ("Moving to the Trash: 8 left"); nil when none runs.
    public var trashProgress: TrashProgress? { if case .moving(let progress) = trashRun { progress } else { nil } }

    /// The footer's left text: the run's line while one is checking (the app shows it after 0.3 s), moving, done or
    /// moved back; else "12 ticked, 34.2 MB" (`footerText`).
    public var footerStatus: String {
        switch trashRun {
        case .none: return footerText
        case .checking(let count): return TrashText.checking(count)
        case .moving(let progress): return TrashText.moving(progress)
        case .finished(let report): return TrashText.done(report)
        case .movedBack(let count): return TrashText.backWhereTheyWere(count)
        }
    }

    public var footerButton: FooterButton {
        switch trashRun {
        case .none, .checking: return .moveToTrash
        case .moving: return .stop
        case .finished(let report): return report.undoRecordIDs.isEmpty ? .moveToTrash : .undoAll
        case .movedBack: return .none
        }
    }

    /// The finished run's undo records (the footer's Undo All); empty otherwise.
    public var finishedUndoRecordIDs: [UUID] {
        if case .finished(let report) = trashRun { report.undoRecordIDs } else { [] }
    }

    /// The ticked files in list order, each with its reason: a duplicate carries its group's current Keep copy; a
    /// file in Never opened has no kept copy (`.neverOpened`). Both go through the same dry run and run.
    public var trashSelection: TrashSelection {
        guard let plan else { return TrashSelection(items: []) }
        var items: [TrashSelection.Item] = []
        for group in plan.duplicateGroups {
            guard let keepPath = keepByGroup[group.id], let keep = group.copies.first(where: { $0.path == keepPath })
            else { continue }
            for copy in group.copies where copy.path != keepPath && ticked.contains(copy.path) {
                items.append(TrashSelection.Item(candidate: copy, reason: .duplicate(keep: keep)))
            }
        }
        for candidate in plan.neverOpened where ticked.contains(candidate.path) {
            items.append(TrashSelection.Item(candidate: candidate, reason: .neverOpened))
        }
        return TrashSelection(items: items)
    }

    public func canSelectAll(_ section: CleanUpSection) -> Bool {
        tickable(in: section).contains { !ticked.contains($0) }
    }

    public func canSelectNone(_ section: CleanUpSection) -> Bool {
        tickable(in: section).contains { ticked.contains($0) }
    }

    /// The section of the selected row (⌘A, ⇧⌘A); nil when nothing is selected.
    public var selectedSection: CleanUpSection? { selection.flatMap(section) }

    /// The section listing `path`, nil when it isn't listed.
    public func section(_ path: String) -> CleanUpSection? {
        if candidates[path] != nil { return .duplicates }
        return neverOpenedByPath[path] != nil ? .neverOpened : nil
    }

    public func isTicked(_ path: String) -> Bool { ticked.contains(path) }

    /// The file listed at `path` in either section, nil when it isn't listed.
    public func candidate(_ path: String) -> CleanUpCandidate? { candidates[path]?.candidate ?? neverOpenedByPath[path] }

    // MARK: The list goes out of date (ticket 08)

    /// An index change-feed event while the window is open (spec "App side": the out-of-date flag; design §6).
    ///
    /// - An event for a listed row (by row id, or at a listed path: a rowless copy that gets a row) marks it changed
    ///   when the row now differs from the one read for the list (`CleanUpCandidate.indexRow`): another path (renamed,
    ///   moved, in the Trash, put back elsewhere), another status, restored by Undo, another title or content, a new
    ///   analysis; for Never opened, also an open. A removed row, or a row that is gone, is a change too. A listed
    ///   row with no snapshot changes on every event. The row is unticked and locked; a duplicate locks its group.
    /// - Not changes: the recognized text (the on-device text runner writes it for every row), and an open of a
    ///   duplicate copy (whether it was opened decides nothing in Duplicates).
    /// - An event for no listed row sets the "other changes" flag only when it can add to a list: a new row, or a
    ///   `done` row analyzed since the check began (a screenshot named since, or named again). Nothing is unticked.
    /// - While a run moves, events for the rows it tries wait for its end (`finishMoving(_:)`): those of the files it
    ///   moved are its own writes and are ignored, the others are judged then. During a check, events wait for its
    ///   list.
    public mutating func noteIndexChange(_ change: CleanUpRowChange) {
        switch phase {
        case .checking:
            pendingChanges.append(change)
            return
        case .listed(let plan):
            if ownRunRowIDs.contains(change.id) {
                if isMoving { heldRunChanges.append(change) }
                return
            }
            let touched = listedCandidates(for: change, in: plan)
            guard !touched.isEmpty else {
                if Self.mayAddToList(change, checkedAt: plan.checkedAt) { otherChanges = true }
                return
            }
            for (candidate, neverOpened) in touched
            where Self.isChange(change, of: candidate, neverOpened: neverOpened) {
                lock(candidate.path)
            }
        case .checkStopped, .indexError:
            return
        }
    }

    /// A change that touches no listed row, such as a setting that changes where Clean Up looks: "Files changed since
    /// this list was made. Check again to include them." Nothing is unticked. During a check it shows once the list
    /// does.
    public mutating func noteOtherChange() {
        switch phase {
        case .checking, .listed: otherChanges = true
        case .checkStopped, .indexError: break
        }
    }

    /// The dry run before the confirmation, or the run, found ticked files that changed since the list was made
    /// (`TrashLeftReason.isSkip`: changed, gone, out of the folders, kept copy gone or different, still being named,
    /// restored with Undo): they are unticked and locked like a feed change. A failed move (no Trash, permission)
    /// stays tickable, so it can be tried again.
    public mutating func noteChanged(by report: TrashReport) {
        for left in report.left where left.reason.isSkip { lock(left.path) }
    }

    // MARK: Move to Trash

    /// Move to Trash… pressed: the dry run starts.
    public mutating func beginTrashCheck() {
        guard canMoveToTrash else { return }
        trashRun = .checking(count: tickedCount)
    }

    /// The dry run ended without a run (Cancel, or nothing could move).
    public mutating func endTrashCheck() {
        if case .checking = trashRun { trashRun = .none }
    }

    /// The confirmation for a dry run (design §7), or nil when nothing would move (`nothingToMove(for:)`).
    public func confirmation(for report: TrashReport) -> TrashConfirmation? {
        guard !report.moved.isEmpty else { return nil }
        let paths = report.moved.map(\.from)
        let copies = paths.filter { candidates[$0] != nil }.count
        var oneName: String?
        var oneKeptFolder: String?
        if paths.count == 1, let listed = candidate(paths[0]) {
            oneName = listed.title ?? listed.url.deletingPathExtension().lastPathComponent
            if let group = candidates[paths[0]]?.group, let keepPath = keepByGroup[group],
               let keep = candidates[keepPath]?.candidate {
                oneKeptFolder = folder(keep)
            }
        } else if paths.count == 1 {
            oneName = report.moved[0].title ?? URL(fileURLWithPath: paths[0]).deletingPathExtension().lastPathComponent
        }
        return TrashText.confirmation(report, copies: copies, neverOpened: paths.count - copies, oneName: oneName,
                                      oneKeptFolder: oneKeptFolder)
    }

    public func nothingToMove(for report: TrashReport) -> TrashNothingToMove { TrashText.nothingToMove(report) }

    /// Move to Trash confirmed (`ask` returned): the run starts with the files of `selection` that are still listed,
    /// ticked and not locked, and only those the confirmed dry run approved. A feed event can lock a row while the dry
    /// run or the confirmation is open (an open of a never-opened file, a new title or analysis), and the run's own
    /// checks don't see those: such a file is never tried (ticket 08, CODING_STANDARDS #1 (a)). Nil, and nothing
    /// starts, when no file is left to try. The app gets its only run from here
    /// (`ScreenshotProcessor.moveToTrash(_ run:...)`).
    public mutating func startMoving(_ selection: TrashSelection, confirmed dryRun: TrashReport) -> ConfirmedTrashRun? {
        guard case .listed = phase, !isMoving else { return nil }
        func stillTicked(_ path: String) -> Bool { ticked.contains(path) && !isLocked(path) }
        let items = selection.items.filter { stillTicked($0.candidate.path) }
        let paths = Set(items.map { $0.candidate.url.standardizedFileURL.path })
        var report = dryRun
        report.moved = dryRun.moved.filter { paths.contains($0.from) }
        report.left = dryRun.left.filter { paths.contains($0.path) }
        guard !report.moved.isEmpty else { return nil }
        let run = ConfirmedTrashRun(selection: TrashSelection(items: items), dryRun: report)
        startMoving(total: run.total)
        ownRunRowIDs = Set(items.compactMap(\.candidate.rowID))
        return run
    }

    /// The run's footer and menu from now on: `total` files will be tried. The ticked rows' index writes during the
    /// run are the run's own, not changes made elsewhere. The app starts a run with `startMoving(_:confirmed:)`;
    /// snapshots call this one.
    public mutating func startMoving(total: Int) {
        trashRun = .moving(TrashProgress(total: total, done: 0))
        lingering = []
        ownRunRowIDs = Set(ticked.compactMap { candidate($0)?.rowID })
        heldRunChanges = []
    }

    /// Progress from the run; never goes back.
    public mutating func report(_ progress: TrashProgress) {
        guard case .moving(let current) = trashRun, progress.done > current.done else { return }
        trashRun = .moving(progress)
    }

    /// The run ended (design §6 "Finished"): moved rows leave the list, and a group with only its kept copy left
    /// leaves too. A moved never-opened file leaves Never opened at every age (`CleanUpPlan.removeNeverOpened`), so
    /// changing the age after the run doesn't list it again. Files left in place stay, unticked, with "Left in place:
    /// <reason>"; those a check refused because they changed (`noteChanged(by:)`) are also locked until Check Again.
    /// Feed events held during the run are judged last, except the moved files' own: a file the run left (a failed
    /// move) that was renamed or analyzed again meanwhile is locked too.
    public mutating func finishMoving(_ report: TrashReport) {
        trashRun = .finished(report)
        // A file in the Trash without an undo record is gone from its folder too: it leaves the list like a moved one.
        let moved = Set(report.moved.map(\.from) + report.left.filter(\.reason.isInTrash).map(\.path))
        // Only the moved files' rows stay the run's own; a file left in place can change elsewhere like any other.
        ownRunRowIDs = Set(moved.compactMap { candidate($0)?.rowID })
        for left in report.left where !left.reason.isInTrash {
            leftReasons[left.path] = left.reason
            untick(left.path)
        }
        defer {
            noteChanged(by: report)
            let held = heldRunChanges
            heldRunChanges = []
            for change in held { noteIndexChange(change) }
        }
        guard let plan, !moved.isEmpty else { return }
        var next = plan
        next.duplicateGroups = plan.duplicateGroups.compactMap { group in
            var group = group
            group.copies.removeAll { moved.contains($0.path) }
            return group.copies.count > 1 ? group : nil
        }
        let kept = Set(next.duplicateGroups.map(\.id))
        for (path, entry) in candidates where moved.contains(path) || !kept.contains(entry.group) {
            candidates[path] = nil
            untick(path)
        }
        keepByGroup = keepByGroup.filter { kept.contains($0.key) }
        chosenKeeps = chosenKeeps.filter { kept.contains($0) }
        next.removeNeverOpened(paths: moved)
        for path in moved where neverOpenedByPath[path] != nil {
            neverOpenedByPath[path] = nil
            untick(path)
        }
        if let selection, candidate(selection) == nil { self.selection = nil }
        phase = .listed(next)
    }

    /// Undo All of the run (toast, footer, ⌘Z) put `count` files back. The app checks again next (design §10).
    public mutating func noteMovedBack(count: Int) {
        trashRun = .movedBack(count: count)
    }

    // MARK: Actions

    /// Space, or a click on the checkbox.
    @discardableResult
    public mutating func toggleTick(_ path: String) -> TickOutcome {
        if isLocked(path) { return .changedSinceListed }
        if let (group, copy) = candidates[path].map({ ($0.group, $0.candidate) }) {
            if keepByGroup[group] == path { return .isKeep }
            switch copy.rowState {
            case .stillBeingNamed: return .stillBeingNamed
            case .restoredByUndo: return .restoredByUndo
            case .rowless, .indexed: break
            }
        } else if neverOpenedByPath[path] == nil {
            return .notListed
        }
        clearRunLine()
        if ticked.contains(path) {
            untick(path)
            if showOnlyTicked { lingering.insert(path) }
            return .unticked
        }
        tick(path)
        lingering.remove(path)
        return .ticked
    }

    /// The VoiceOver line for a tick outcome (design §11).
    public func announcement(for outcome: TickOutcome) -> String? {
        switch outcome {
        case .ticked, .unticked:
            return CleanUpText.tickAnnouncement(isTicked: outcome == .ticked, count: tickedCount, bytes: tickedBytes)
        case .isKeep: return CleanUpText.spaceOnKeep
        case .stillBeingNamed: return CleanUpText.spaceOnStillBeingNamed
        case .restoredByUndo: return CleanUpText.spaceOnRestored
        case .changedSinceListed: return CleanUpText.spaceOnChanged
        case .notListed: return nil
        }
    }

    /// Keep This Copy (⌘K, the row's button, the context menu): swaps the states of the new and the old Keep.
    @discardableResult
    public mutating func keep(_ path: String) -> KeepOutcome {
        guard let group = candidates[path]?.group, let previous = keepByGroup[group] else { return .notListed }
        guard !lockedGroups.contains(group) else { return .changedSinceListed }
        guard previous != path else { return .alreadyKept }
        let newWasTicked = ticked.contains(path)
        untick(path)
        keepByGroup[group] = path
        chosenKeeps.insert(group)
        let previousCanTick = candidates[previous]?.candidate.canBeTicked ?? false
        if newWasTicked, previousCanTick { tick(previous) } else { untick(previous) }
        return .kept(previous: previous, previousTicked: ticked.contains(previous))
    }

    /// "Keeping the copy in Desktop. The copy in Screenshots, Receipts is ticked."
    public func announcement(for outcome: KeepOutcome, kept path: String) -> String? {
        if outcome == .changedSinceListed { return CleanUpText.spaceOnChanged }
        guard case .kept(let previous, let previousTicked) = outcome, let kept = candidates[path]?.candidate,
              let old = candidates[previous]?.candidate else { return nil }
        return CleanUpText.keepAnnouncement(kept: spokenFolder(kept), previous: spokenFolder(old),
                                            previousTicked: previousTicked)
    }

    /// Select All: ticks every file in `section` that may be ticked (in Duplicates, every extra copy; Keep is
    /// untouched).
    public mutating func selectAll(_ section: CleanUpSection) {
        clearRunLine()
        for path in tickable(in: section) where !ticked.contains(path) { tick(path) }
        lingering = []
    }

    /// Select None: unticks every file in `section`.
    public mutating func selectNone(_ section: CleanUpSection) {
        clearRunLine()
        for path in tickable(in: section) where ticked.contains(path) {
            untick(path)
            if showOnlyTicked { lingering.insert(path) }
        }
    }

    /// Show Only Ticked / Show All (⌘T).
    public mutating func toggleShowOnlyTicked() {
        showOnlyTicked.toggle()
        lingering = []
    }

    /// Rows unticked while Show Only Ticked is on leave the list (the app calls this 0.5 s later).
    public mutating func dropLingering() {
        lingering = []
        if let selection, !visibleRowPaths.contains(selection) { self.selection = nil }
    }

    /// A click on a row, or nil to clear.
    public mutating func select(_ path: String?) {
        selection = path.flatMap { visibleRowPaths.contains($0) ? $0 : nil }
    }

    /// ↑ (−1) / ↓ (+1) through the visible file rows; from no selection, ↓ selects the first and ↑ the last.
    public mutating func moveSelection(by delta: Int) {
        let rows = visibleRowPaths
        guard !rows.isEmpty else { return }
        guard let selection, let index = rows.firstIndex(of: selection) else {
            self.selection = delta >= 0 ? rows.first : rows.last
            return
        }
        self.selection = rows[min(max(index + delta, 0), rows.count - 1)]
    }

    // MARK: Private

    /// The done or moved-back line stays until the user ticks something (design §5.6).
    private mutating func clearRunLine() {
        switch trashRun {
        case .finished, .movedBack: trashRun = .none
        case .none, .checking, .moving: break
        }
    }

    private mutating func clearList() {
        keepByGroup = [:]
        chosenKeeps = []
        ticked = []
        tickOrder = []
        lingering = []
        candidates = [:]
        neverOpenedByPath = [:]
        selection = nil
        clearLocks()
    }

    private mutating func clearLocks() {
        changedPaths = []
        lockedGroups = []
        tickedBeforeLock = [:]
    }

    /// Marks a listed file changed: unticked and locked, with its whole duplicate group.
    private mutating func lock(_ path: String) {
        changedPaths.insert(path)
        if let group = candidates[path]?.group {
            guard lockedGroups.insert(group).inserted,
                  let copies = plan?.duplicateGroups.first(where: { $0.id == group })?.copies else { return }
            for copy in copies { lockRow(copy.path) }
        } else if neverOpenedByPath[path] != nil {
            lockRow(path)
        }
    }

    private mutating func lockRow(_ path: String) {
        if tickedBeforeLock[path] == nil { tickedBeforeLock[path] = ticked.contains(path) }
        untick(path)
        lingering.remove(path)
    }

    /// The listed files an event is about: the row id, or the path (a rowless copy that gets a row, a stale row at a
    /// listed path). Never opened includes the files the age hides, so they show locked after an age change.
    private func listedCandidates(for change: CleanUpRowChange, in plan: CleanUpPlan)
        -> [(candidate: CleanUpCandidate, neverOpened: Bool)] {
        let paths = Set([change.path, change.row?.path].compactMap { $0 })
        func matches(_ candidate: CleanUpCandidate) -> Bool {
            candidate.rowID == change.id || paths.contains(candidate.path)
                || candidate.indexRow.map { paths.contains($0.path) } == true
        }
        return plan.duplicateGroups.flatMap { $0.copies.filter(matches).map { ($0, false) } }
            + plan.neverOpenedPool.filter(matches).map { ($0, true) }
    }

    private static func isChange(_ change: CleanUpRowChange, of candidate: CleanUpCandidate,
                                 neverOpened: Bool) -> Bool {
        guard change.kind == .updated, candidate.rowID == change.id, var now = change.row,
              var listed = candidate.indexRow else { return true }
        if !neverOpened {
            now.lastOpenedAt = nil
            listed.lastOpenedAt = nil
        }
        return now != listed
    }

    /// An event for no listed row can add to a list only as a new row or a row named since the check began.
    private static func mayAddToList(_ change: CleanUpRowChange, checkedAt: Date) -> Bool {
        switch change.kind {
        case .inserted: return true
        case .removed: return false
        case .updated:
            guard let row = change.row, row.status == .done, let processed = row.processedAt else { return false }
            return processed > checkedAt
        }
    }

    private mutating func tick(_ path: String) {
        guard ticked.insert(path).inserted else { return }
        tickOrder.append(path)
    }

    private mutating func untick(_ path: String) {
        guard ticked.remove(path) != nil else { return }
        tickOrder.removeAll { $0 == path }
    }

    private func tickable(in section: CleanUpSection) -> [String] {
        guard let plan else { return [] }
        switch section {
        case .duplicates:
            return plan.duplicateGroups.flatMap { group in
                lockedGroups.contains(group.id) ? []
                    : group.copies.filter { $0.canBeTicked && $0.path != keepByGroup[group.id] }.map(\.path)
            }
        case .neverOpened:
            return plan.neverOpened.map(\.path).filter { !changedPaths.contains($0) }
        }
    }

    private func folderNames(_ plan: CleanUpPlan, _ state: CleanUpPlan.FolderState) -> [String] {
        var names: [String] = []
        if plan.watched == state, let watchedName { names.append(watchedName) }
        if plan.organized == state, !sameFolder, let organizedName { names.append(organizedName) }
        return names
    }

    private func row(_ copy: CleanUpCandidate, isKeep: Bool, keepReason: CleanUpKeepReason,
                     doneTicked: Bool) -> CopyRow {
        let note: Note?
        switch copy.rowState {
        case .rowless: note = isKeep && doneTicked ? .searchWillShow : .notInSearch
        case .indexed: note = nil
        case .restoredByUndo: note = isKeep ? nil : .restoredWithUndo
        case .stillBeingNamed: note = .stillBeingNamed
        }
        let locked = isLocked(copy.path)
        let left = leftReasons[copy.path].map(Note.leftInPlace) ?? (locked ? .changedSinceListed : nil)
        let isTicked = ticked.contains(copy.path)
        let date = format.date(copy.capturedAt)
        var label = [copy.url.lastPathComponent, "in \(spokenFolder(copy))", date,
                     isKeep ? "kept" : (isTicked ? "ticked" : "not ticked")]
        if let note = left ?? note { label.append(note.text.lowercased()) }
        return CopyRow(path: copy.path, name: copy.url.lastPathComponent, folder: folder(copy),
                       folderHelp: copy.url.deletingLastPathComponent().path, date: date, isKeep: isKeep,
                       keepHelp: isKeep ? CleanUpText.keepHelp(keepReason) : nil, isTicked: isTicked,
                       canTick: !isKeep && copy.canBeTicked && !locked, canKeep: !isKeep && !locked,
                       note: left ?? note, isSelected: selection == copy.path,
                       accessibilityLabel: label.joined(separator: ", "))
    }

    private func neverOpenedRow(_ candidate: CleanUpCandidate) -> NeverOpenedRow {
        let title = candidate.title ?? candidate.url.deletingPathExtension().lastPathComponent
        let date = format.date(candidate.capturedAt)
        let size = CleanUpFormat.size(candidate.size)
        let isTicked = ticked.contains(candidate.path)
        let locked = isLocked(candidate.path)
        let note = leftReasons[candidate.path].map(Note.leftInPlace) ?? (locked ? .changedSinceListed : nil)
        var label = [title, "taken \(date)", spokenFolder(candidate), size, isTicked ? "ticked" : "not ticked"]
        if let note { label.append(note.text.lowercased()) }
        return NeverOpenedRow(path: candidate.path, title: title, folder: folder(candidate),
                              folderHelp: candidate.url.deletingLastPathComponent().path, date: date, size: size,
                              isTicked: isTicked, canTick: !locked, isSelected: selection == candidate.path, note: note,
                              accessibilityLabel: label.joined(separator: ", "))
    }

    private func folderComponents(_ copy: CleanUpCandidate) -> [String] {
        switch copy.location {
        case .watched: return [watchedName ?? "Watched folder"]
        case .organized(let subfolder): return [organizedName ?? "Organized folder"] + subfolder
        }
    }

    /// "Screenshots › Receipts".
    private func folder(_ copy: CleanUpCandidate) -> String { folderComponents(copy).joined(separator: " › ") }

    /// "Screenshots, Receipts" (VoiceOver).
    private func spokenFolder(_ copy: CleanUpCandidate) -> String { folderComponents(copy).joined(separator: ", ") }

    private static func memoryKey(_ copy: CleanUpCandidate) -> String { copy.path + "\n" + copy.fingerprint }
}
