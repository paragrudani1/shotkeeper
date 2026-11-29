import Foundation

/// Why a ticked file is in a Move to Trash selection (clean-up spec "The run").
public enum TrashReason: Hashable, Sendable {
    /// An extra copy in a duplicate group; `keep` is the group's Keep copy as listed.
    case duplicate(keep: CleanUpCandidate)
    /// A screenshot in the Never opened section (ticket 06 lists them; the run takes either reason).
    case neverOpened
}

/// The ticked files, in the order the run tries them.
public struct TrashSelection: Hashable, Sendable {
    public struct Item: Hashable, Sendable {
        public var candidate: CleanUpCandidate
        public var reason: TrashReason

        public init(candidate: CleanUpCandidate, reason: TrashReason) {
            self.candidate = candidate
            self.reason = reason
        }
    }

    public var items: [Item]

    public init(items: [Item]) { self.items = items }

    public var isEmpty: Bool { items.isEmpty }
}

/// The files of a confirmed Move to Trash run: the selection and the dry run the user confirmed, minus every file
/// the list no longer has ticked by the time the run starts (a row locked by a feed change while the confirmation
/// was open: clean-up ticket 08). Only `CleanUpReviewState.startMoving(_:confirmed:)` makes one, and the app's only
/// run is `ScreenshotProcessor.moveToTrash(_:scope:isInICloud:progress:)`, which takes one: the app can't run files
/// the list has locked.
public struct ConfirmedTrashRun: Equatable, Sendable {
    public let selection: TrashSelection
    /// The confirmed dry run, holding only the files still in `selection`.
    public let dryRun: TrashReport

    init(selection: TrashSelection, dryRun: TrashReport) {
        self.selection = selection
        self.dryRun = dryRun
    }

    /// The files the run will try.
    public var total: Int { dryRun.moved.count }
}

/// Why the run left a file where it was (or, for `trashedWithoutLocation`, in the Trash without an undo record).
/// One wording everywhere: `TrashText.reason(_:)` (design §6 table).
public enum TrashLeftReason: Error, Hashable, Sendable {
    // Skipped by a check before the move: the file was not touched.
    case changedSinceListed
    case missing
    case outsideFolders
    case keptCopyMissing
    case keptCopyDiffers
    case stillProcessing
    case restoredByUndo
    // Failed: the Trash call or the undo record went wrong.
    /// Its disk has no Trash (`TrashFailure.noTrashOnVolume`); the file stays.
    case noTrashOnVolume
    /// It is on a network disk (or one whose kind can't be read), so the Trash isn't tried: Apple documents nothing
    /// about the Trash call on network volumes, and research check 4 (SMB) hasn't run (clean-up ticket 10). Not a skip:
    /// the file didn't change, so the row stays tickable.
    case networkVolume
    /// Shotkeeper isn't allowed to move it; the file stays.
    case permission
    /// The undo record could not be written, so the file was put back from the Trash.
    case undoNotRecorded
    /// The undo record could not be written and the file could not be put back either: it is in the Trash with no
    /// record, and its row follows it there (`markTrashed`).
    case undoNotRecordedStillInTrash
    /// The Trash call reported success without a location: the file is probably in the Trash and Undo can't find it.
    /// Its row is marked trashed where it was (`markTrashed` with its own path as the Trash path), so search stops
    /// offering a file that isn't there, and `reconcileTrash()` removes the row or puts it back (ticket 09).
    case trashedWithoutLocation
    /// Any other error, as a short readable phrase (`UserFacingError`); the file stays.
    case other(String)

    /// A check refused the file before anything was tried (the spec's "skipped"); false for a failed move.
    public var isSkip: Bool {
        switch self {
        case .changedSinceListed, .missing, .outsideFolders, .keptCopyMissing, .keptCopyDiffers, .stillProcessing,
             .restoredByUndo:
            return true
        case .noTrashOnVolume, .networkVolume, .permission, .undoNotRecorded, .undoNotRecordedStillInTrash, .trashedWithoutLocation,
             .other:
            return false
        }
    }

    /// The file is in the Trash although the run counts it as not moved (no undo record).
    public var isInTrash: Bool { self == .trashedWithoutLocation || self == .undoNotRecordedStillInTrash }
}

/// How far a Move to Trash run is ("Moving to the Trash: 4 of 12", the menu's "8 left").
public struct TrashProgress: Equatable, Sendable {
    public var total: Int
    /// Files handled so far: moved, skipped or failed.
    public var done: Int
    public var left: Int { max(0, total - done) }

    public init(total: Int, done: Int) {
        self.total = total
        self.done = done
    }
}

/// What `moveToTrash` did, or with `dryRun` would do (spec "Report").
public struct TrashReport: Equatable, Sendable {
    public struct Moved: Equatable, Sendable {
        /// Where the file was.
        public var from: String
        /// Where it is in the Trash; nil in a dry run.
        public var trashPath: String?
        public var size: Int64
        /// The row's title (or nil), for the one-file wording.
        public var title: String?
        /// The `trash` undo record; nil in a dry run.
        public var undoRecordID: UUID?
        /// In iCloud Drive (iCloud empties its items from the Trash after 30 days: research §1).
        public var inICloud: Bool

        public init(from: String, trashPath: String? = nil, size: Int64, title: String? = nil, undoRecordID: UUID? = nil,
                    inICloud: Bool = false) {
            self.from = from
            self.trashPath = trashPath
            self.size = size
            self.title = title
            self.undoRecordID = undoRecordID
            self.inICloud = inICloud
        }
    }

    public struct Left: Equatable, Sendable {
        /// The listed path (where the file stayed, except for `isInTrash` reasons).
        public var path: String
        public var reason: TrashLeftReason
        /// For a failed Trash call: the system error's domain and code (`FileOrganizerError.trashFailed`), never its
        /// message. The app logs it for real-Mac checks 3 and 4.
        public var errorCode: String?
        /// `undoNotRecordedStillInTrash`: where the file is in the Trash.
        public var trashPath: String?

        public init(path: String, reason: TrashLeftReason, errorCode: String? = nil, trashPath: String? = nil) {
            self.path = path
            self.reason = reason
            self.errorCode = errorCode
            self.trashPath = trashPath
        }
    }

    public var dryRun: Bool
    /// Moved to the Trash with an undo record (or, in a dry run, would be), in run order.
    public var moved: [Moved] = []
    /// Left where they were (or in the Trash without a record), in run order.
    public var left: [Left] = []
    /// Stop ended the run before every file was tried.
    public var stopped = false
    /// Files not tried because of Stop; they stay where they are.
    public var notTried: [String] = []
    /// Shared by every undo record of this run (`UndoRecord.batch`); nil in a dry run.
    public var batch: UUID?
    /// Index updates after a move that failed (`markTrashed`, `updatePath`): the error's domain and code each, never
    /// its message or a path. The file is in the Trash with its undo record either way; the app logs these.
    public var indexErrors: [String] = []

    public init(dryRun: Bool, moved: [Moved] = [], left: [Left] = [], stopped: Bool = false, notTried: [String] = [],
                batch: UUID? = nil) {
        self.dryRun = dryRun
        self.moved = moved
        self.left = left
        self.stopped = stopped
        self.notTried = notTried
        self.batch = batch
    }

    /// Every file of the selection is in exactly one of `moved`, `left` and `notTried`.
    public var total: Int { moved.count + left.count + notTried.count }

    /// The undo records, in run order ("Undo All").
    public var undoRecordIDs: [UUID] { moved.compactMap(\.undoRecordID) }
    public var bytesMoved: Int64 { moved.reduce(0) { $0 + $1.size } }
    public var iCloudCount: Int { moved.filter(\.inICloud).count }
    /// Left-in-place files per reason (skips and failures).
    public var leftCounts: [TrashLeftReason: Int] {
        left.reduce(into: [:]) { $0[$1.reason, default: 0] += 1 }
    }
}

extension ScreenshotProcessor {
    /// The dry run before the confirmation (design §7): checks every ticked file as the run would and reports what
    /// would move and what would be left, without moving or writing anything.
    public func moveToTrashDryRun(_ selection: TrashSelection, scope: @Sendable () async -> CleanUpScope?,
                                  isInICloud: @Sendable (URL) -> Bool = ScreenshotProcessor.isInICloudDrive,
                                  isOnLocalVolume: @Sendable (URL) -> Bool = ScreenshotProcessor.isOnLocalVolume)
        async -> TrashReport {
        await moveToTrash(selection, dryRun: true, scope: scope, isInICloud: isInICloud,
                          isOnLocalVolume: isOnLocalVolume)
    }

    /// The run after the user confirmed `dryRun` (design §7: "the counts in the alert are what will move";
    /// CODING_STANDARDS #1 (a): only a file the user confirmed). Tries exactly the files the dry run would have moved
    /// (`dryRun.moved`), each checked again first. A file the dry run left is never tried, even if it has become
    /// eligible since (Shotkeeper finished naming it, its kept copy came back): it goes to `left` with the dry run's
    /// reason, in selection order, so the summaries count every ticked file (moved + left + not tried). A ticked file
    /// the dry run has no word on is left as `changedSinceListed`. Progress counts only the files tried.
    ///
    /// The app runs `run.selection` against `run.dryRun`; `CleanUpReviewState.startMoving(_:confirmed:)` has already
    /// dropped the files the list locked or unticked since the dry run (ticket 08).
    public func moveToTrash(_ run: ConfirmedTrashRun, scope: @Sendable () async -> CleanUpScope?,
                            isInICloud: @Sendable (URL) -> Bool = ScreenshotProcessor.isInICloudDrive,
                            isOnLocalVolume: @Sendable (URL) -> Bool = ScreenshotProcessor.isOnLocalVolume,
                            progress: (TrashProgress) -> Void = { _ in }) async -> TrashReport {
        await moveToTrash(run.selection, confirmed: run.dryRun, scope: scope, isInICloud: isInICloud,
                          isOnLocalVolume: isOnLocalVolume, progress: progress)
    }

    /// `moveToTrash(_:scope:...)` without the list's last check. Internal: tests drive it with a hand-made selection.
    func moveToTrash(_ selection: TrashSelection, confirmed dryRun: TrashReport,
                     scope: @Sendable () async -> CleanUpScope?,
                     isInICloud: @Sendable (URL) -> Bool = ScreenshotProcessor.isInICloudDrive,
                     isOnLocalVolume: @Sendable (URL) -> Bool = ScreenshotProcessor.isOnLocalVolume,
                     progress: (TrashProgress) -> Void = { _ in }) async -> TrashReport {
        await run(selection, dryRun: false, confirmed: dryRun, scope: scope, isInICloud: isInICloud,
                  isOnLocalVolume: isOnLocalVolume, progress: progress)
    }

    /// Moves the ticked files to the Trash, one by one, or with `dryRun` checks them and reports what would happen
    /// without moving or writing anything (clean-up spec "The run"). Internal: the app reaches the real run only
    /// through `moveToTrash(_ run: ConfirmedTrashRun, ...)`, so it can't try a file the confirmation didn't count or
    /// the list has locked since; tests call this one to drive the checks directly.
    ///
    /// Per file, in order, with Stop (task cancellation) checked between files:
    /// 1. **Checks** against the scope at that moment (`scope()`, read per file) and the disk, first failure wins:
    ///    still at the listed path (`missing`); in scope, which `lstat`s the file, so a symbolic link put in its place
    ///    is refused (`FileOrganizer.trash` would move the link, not the file: review of PR 49) (`outsideFolders`);
    ///    fingerprint equal to the listed one (`changedSinceListed`); its row, if it has one, still the listed row,
    ///    `done` (`stillProcessing`) and not restored (`restoredByUndo`); for a duplicate, the Keep copy still there,
    ///    a regular file in scope and not in this selection (`keptCopyMissing`) and byte-identical, streamed
    ///    (`keptCopyDiffers`): the digest only grouped them. A never-opened file has no kept copy: it gets the checks
    ///    before that, and must have its listed row (`changedSinceListed`). Whether it was opened since listing is not
    ///    checked again (the spec's list of checks has no such check; the user ticked it and confirmed).
    ///    Then, not a check of the list: a file not on a local disk is left as `networkVolume` (ticket 10).
    /// 2. **Move:** `organizer.trash` (the only Trash call, CODING_STANDARDS #1). An error leaves the file where it
    ///    was: `noTrashOnVolume`, `permission`, `other`; never deleted.
    /// 3. **Undo record right after the move** (`appendTrash`, one batch for the run). If it can't be written, the file
    ///    is put back with `FileOrganizer.putBackFromTrash` (no-replace) and counted as failed.
    /// 4. **Index:** a `done` row is marked trashed (`markTrashed`), or, for a duplicate whose Keep copy has no row,
    ///    follows the kept copy (`updatePath`, spec "Rows of binned duplicates"). A rowless file: nothing.
    ///
    /// Nothing here analyzes or uploads: consent, Pause, exclusion rules and the queue are not involved.
    /// - Parameters:
    ///   - scope: where Clean Up may act now (the settings snapshot and the watched folder); nil refuses every file
    ///     as outside the folders. Read once per file, so a folder changed during the run takes effect at once.
    ///   - isInICloud: whether a file is in iCloud Drive (the confirmation's 30-day line); `Self.isInICloudDrive`.
    ///   - isOnLocalVolume: whether a file's disk is local; a file on any other disk is left as `networkVolume`
    ///     after the checks, in the dry run too. `Self.isOnLocalVolume`.
    ///   - progress: after each file, on the caller's task.
    func moveToTrash(_ selection: TrashSelection, dryRun: Bool,
                     scope: @Sendable () async -> CleanUpScope?,
                     isInICloud: @Sendable (URL) -> Bool = ScreenshotProcessor.isInICloudDrive,
                     isOnLocalVolume: @Sendable (URL) -> Bool = ScreenshotProcessor.isOnLocalVolume,
                     progress: (TrashProgress) -> Void = { _ in }) async -> TrashReport {
        await run(selection, dryRun: dryRun, confirmed: nil, scope: scope, isInICloud: isInICloud,
                  isOnLocalVolume: isOnLocalVolume, progress: progress)
    }

    /// `confirmed`: the dry run the user confirmed; only its `moved` files are tried (nil: every file).
    private func run(_ selection: TrashSelection, dryRun: Bool, confirmed: TrashReport?,
                     scope: @Sendable () async -> CleanUpScope?, isInICloud: @Sendable (URL) -> Bool,
                     isOnLocalVolume: @Sendable (URL) -> Bool,
                     progress: (TrashProgress) -> Void) async -> TrashReport {
        var report = TrashReport(dryRun: dryRun, batch: dryRun ? nil : UUID())
        let selected = Set(selection.items.map(\.candidate.path))
        let approved = confirmed.map { Set($0.moved.map(\.from)) }
        let leftAtConfirmation = Dictionary((confirmed?.left ?? []).map { ($0.path, $0) }, uniquingKeysWith: { a, _ in a })
        func path(_ item: TrashSelection.Item) -> String { item.candidate.url.standardizedFileURL.path }
        let total = approved.map { approved in selection.items.filter { approved.contains(path($0)) }.count }
            ?? selection.items.count
        var done = 0
        for item in selection.items {
            if let approved, !approved.contains(path(item)) {
                // Left at confirmation: never tried, whatever changed since.
                report.left.append(leftAtConfirmation[path(item)] ?? .init(path: path(item), reason: .changedSinceListed))
                continue
            }
            if report.stopped || Task.isCancelled {
                report.stopped = true
                report.notTried.append(item.candidate.path)
                continue
            }
            let currentScope = await scope()
            trashOne(item, scope: currentScope, selected: selected, isInICloud: isInICloud,
                     isOnLocalVolume: isOnLocalVolume, into: &report)
            done += 1
            progress(TrashProgress(total: total, done: done))
        }
        return report
    }

    /// iCloud Drive, including a Desktop and Documents synced to it: `URLResourceValues.isUbiquitousItem` ("true if
    /// this item is in iCloud storage", Apple's `URLResourceKey.isUbiquitousItemKey`). Darwin only; false on Linux.
    /// Real-Mac check 5 confirms it for an iCloud Desktop.
    public static func isInICloudDrive(_ url: URL) -> Bool {
        #if canImport(Darwin)
        return (try? url.resourceValues(forKeys: [.isUbiquitousItemKey]))?.isUbiquitousItem == true
        #else
        return false
        #endif
    }

    /// Whether a file's volume is on a local device: `URLResourceValues.volumeIsLocal` (Apple's
    /// `URLResourceKey.volumeIsLocalKey`, "whether the volume is stored on a local device",
    /// https://developer.apple.com/documentation/foundation/urlresourcekey/volumeislocalkey). False when it can't be
    /// read, so an unknown disk is left alone too. Apple documents nothing about the Trash call on network volumes
    /// (`docs/research/trash-and-last-used.md` §1, "Silent"), and research check 4 (SMB: throws, file stays) can't run
    /// before 0.4.0 ships, so Move to Trash leaves files on network disks in place (clean-up ticket 10). Darwin only;
    /// true on Linux, where tests inject the answer.
    public static func isOnLocalVolume(_ url: URL) -> Bool {
        #if canImport(Darwin)
        return (try? url.resourceValues(forKeys: [.volumeIsLocalKey]))?.volumeIsLocal == true
        #else
        return true
        #endif
    }

    private func trashOne(_ item: TrashSelection.Item, scope: CleanUpScope?, selected: Set<String>,
                          isInICloud: (URL) -> Bool, isOnLocalVolume: (URL) -> Bool, into report: inout TrashReport) {
        let candidate = item.candidate
        let url = candidate.url.standardizedFileURL
        let row: IndexedScreenshot?
        switch check(item, url: url, scope: scope, selected: selected) {
        case .failure(let reason):
            report.left.append(.init(path: url.path, reason: reason))
            return
        case .success(let checkedRow):
            row = checkedRow
        }
        // After the checks, so a file that also changed says so; before the dry run's answer, so the confirmation
        // counts it ("1 is on a network disk and will be left in place").
        guard isOnLocalVolume(url) else {
            report.left.append(.init(path: url.path, reason: .networkVolume))
            return
        }
        let inICloud = isInICloud(url)
        if report.dryRun {
            report.moved.append(.init(from: url.path, size: candidate.size, title: row?.title ?? candidate.title,
                                      inICloud: inICloud))
            return
        }

        let trashURL: URL
        do {
            trashURL = try organizer.trash(url)
        } catch FileOrganizerError.trashFailed(_, let failure, let code) {
            let reason: TrashLeftReason
            switch failure {
            case .noTrashOnVolume: reason = .noTrashOnVolume
            case .permission: reason = .permission
            case .other: reason = .other(UserFacingError.message(for: FileOrganizerError.trashFailed(
                path: url.path, reason: failure, code: code)))
            }
            report.left.append(.init(path: url.path, reason: reason, errorCode: code))
            return
        } catch FileOrganizerError.trashedWithoutLocation {
            // No Trash path to give the row: it is marked trashed in place (path = trashed_from), out of search, for
            // `reconcileTrash()` and the put-back rule in `process` to settle (ticket 09; it used to stay `done` at a
            // path where nothing is).
            if let row { updateIndex(&report) { _ = try index.markTrashed(id: row.id, trashPath: url.path) } }
            report.left.append(.init(path: url.path, reason: .trashedWithoutLocation))
            return
        } catch FileOrganizerError.sourceMissing {
            report.left.append(.init(path: url.path, reason: .missing))  // gone between the check and the move
            return
        } catch {
            report.left.append(.init(path: url.path, reason: .other(UserFacingError.message(for: error)),
                                     errorCode: FileOrganizer.errorCode(error)))
            return
        }

        let record: UndoRecord
        do {
            record = try undoLog.appendTrash(from: url, to: trashURL, at: now(), batch: report.batch)
        } catch {
            // Never leave a move to the Trash that cannot be undone: put the file back (no-replace).
            do {
                try organizer.putBackFromTrash(trashURL, to: url)
                report.left.append(.init(path: url.path, reason: .undoNotRecorded))
            } catch {
                if let row { updateIndex(&report) { _ = try index.markTrashed(id: row.id, trashPath: trashURL.path) } }
                report.left.append(.init(path: url.path, reason: .undoNotRecordedStillInTrash, trashPath: trashURL.path))
            }
            return
        }

        if let row {
            if case .duplicate(let keep) = item.reason, currentRow(of: keep) == nil {
                // The user kept a rowless copy and this was the copy with the row: search keeps the screenshot at the
                // kept path. Undo of this record puts the file back as a rowless copy, as it was.
                updateIndex(&report) {
                    _ = try index.updatePath(id: row.id, from: row.path, to: keep.url.standardizedFileURL.path)
                }
            } else {
                updateIndex(&report) { _ = try index.markTrashed(id: row.id, trashPath: trashURL.path) }
            }
        }
        report.moved.append(.init(from: url.path, trashPath: trashURL.path, size: candidate.size,
                                  title: row?.title ?? candidate.title, undoRecordID: record.id, inICloud: inICloud))
    }

    /// Step 1 of the run for one file. Returns the file's current `done` row (nil for a rowless file), or why it is
    /// left. Reads only: `lstat`, the fingerprint, the index, and for a duplicate both files' bytes.
    private func check(_ item: TrashSelection.Item, url: URL, scope: CleanUpScope?,
                       selected: Set<String>) -> Result<IndexedScreenshot?, TrashLeftReason> {
        let candidate = item.candidate
        guard FileOrganizer.exists(url) else { return .failure(.missing) }
        let row = currentRow(of: candidate)
        guard let scope, scope.location(of: url, hasRow: row != nil) != nil else { return .failure(.outsideFolders) }
        guard let fingerprint = try? ContentFingerprint.compute(for: url), fingerprint == candidate.fingerprint else {
            return .failure(.changedSinceListed)
        }
        // The listed row is gone (or moved to another file): the list no longer describes this file.
        if candidate.rowID != nil, row == nil { return .failure(.changedSinceListed) }
        // Never opened lists only indexed screenshots (spec "Old": "Files without an index row are not in this
        // list"), so a never-opened item without its listed row is not one the list offered.
        if case .neverOpened = item.reason, candidate.rowID == nil { return .failure(.changedSinceListed) }
        if let row {
            guard row.status == .done else { return .failure(.stillProcessing) }
            guard !row.restoredByUndo else { return .failure(.restoredByUndo) }
        }
        if case .duplicate(let keep) = item.reason {
            let keepURL = keep.url.standardizedFileURL
            guard keepURL.path != url.path, !selected.contains(keepURL.path), FileOrganizer.exists(keepURL),
                  !Self.isSameFile(url, keepURL) else {
                return .failure(.keptCopyMissing)
            }
            guard scope.location(of: keepURL, hasRow: currentRow(of: keep) != nil) != nil else { return .failure(.keptCopyMissing) }
            guard (try? ContentDigest.identical(url, keepURL)) == true else { return .failure(.keptCopyDiffers) }
        }
        return .success(row)
    }

    /// Whether two paths are the same file now: the same symlink-resolved path (a folder replaced by a link after
    /// listing), or the same volume and file number (a hard link). Then the "kept copy" is the file being trashed.
    static func isSameFile(_ a: URL, _ b: URL) -> Bool {
        if CleanUpScope.resolved(a).path == CleanUpScope.resolved(b).path { return true }
        func id(_ url: URL) -> [UInt64]? {
            guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
                  let volume = (attributes[.systemNumber] as? NSNumber)?.uint64Value,
                  let file = (attributes[.systemFileNumber] as? NSNumber)?.uint64Value else { return nil }
            return [volume, file]
        }
        guard let left = id(a), let right = id(b) else { return false }
        return left == right
    }

    /// An index update after a move: a failure leaves the file in the Trash with its undo record, so the run goes on;
    /// the error's domain and code go to `indexErrors` for the app's log.
    private func updateIndex(_ report: inout TrashReport, _ update: () throws -> Void) {
        do { try update() } catch { report.indexErrors.append(FileOrganizer.errorCode(error)) }
    }

    /// The candidate's row now: the listed row by id while it is still at the candidate's path (listing matched rows
    /// by symlink-resolved path, so the id is the reliable key), else whatever row is at its path (a row that appeared
    /// since listing, e.g. `process` picked the copy up).
    private func currentRow(of candidate: CleanUpCandidate) -> IndexedScreenshot? {
        let path = candidate.url.standardizedFileURL.path
        if let id = candidate.rowID {
            guard let row = try? index.lookup(id: id) else { return nil }
            let resolved = { (p: String) in CleanUpScope.resolved(URL(fileURLWithPath: p)).path }
            return row.path == path || resolved(row.path) == resolved(path) ? row : nil
        }
        return try? index.lookup(byPath: path)
    }
}
