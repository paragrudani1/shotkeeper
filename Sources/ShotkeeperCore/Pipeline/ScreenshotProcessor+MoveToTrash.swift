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
    /// Shotkeeper isn't allowed to move it; the file stays.
    case permission
    /// The undo record could not be written, so the file was put back from the Trash.
    case undoNotRecorded
    /// The undo record could not be written and the file could not be put back either: it is in the Trash with no
    /// record, and its row follows it there (`markTrashed`).
    case undoNotRecordedStillInTrash
    /// The Trash call reported success without a location: the file is probably in the Trash and Undo can't find it.
    case trashedWithoutLocation
    /// Any other error, as a short readable phrase (`UserFacingError`); the file stays.
    case other(String)

    /// A check refused the file before anything was tried (the spec's "skipped"); false for a failed move.
    public var isSkip: Bool {
        switch self {
        case .changedSinceListed, .missing, .outsideFolders, .keptCopyMissing, .keptCopyDiffers, .stillProcessing,
             .restoredByUndo:
            return true
        case .noTrashOnVolume, .permission, .undoNotRecorded, .undoNotRecordedStillInTrash, .trashedWithoutLocation,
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

    public init(dryRun: Bool, moved: [Moved] = [], left: [Left] = [], stopped: Bool = false, notTried: [String] = [],
                batch: UUID? = nil) {
        self.dryRun = dryRun
        self.moved = moved
        self.left = left
        self.stopped = stopped
        self.notTried = notTried
        self.batch = batch
    }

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
    /// Moves the ticked files to the Trash, one by one, or with `dryRun` checks them and reports what would happen
    /// without moving or writing anything (clean-up spec "The run"; the confirmation and the dry-run test use it).
    ///
    /// Per file, in order, with Stop (task cancellation) checked between files:
    /// 1. **Checks** against the scope at that moment (`scope()`, read per file) and the disk, first failure wins:
    ///    still at the listed path (`missing`); in scope, which `lstat`s the file, so a symbolic link put in its place
    ///    is refused (`FileOrganizer.trash` would move the link, not the file: review of PR 49) (`outsideFolders`);
    ///    fingerprint equal to the listed one (`changedSinceListed`); its row, if it has one, still the listed row,
    ///    `done` (`stillProcessing`) and not restored (`restoredByUndo`); for a duplicate, the Keep copy still there,
    ///    a regular file in scope and not in this selection (`keptCopyMissing`) and byte-identical, streamed
    ///    (`keptCopyDiffers`): the digest only grouped them.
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
    ///   - progress: after each file, on the caller's task.
    public func moveToTrash(_ selection: TrashSelection, dryRun: Bool,
                            scope: @Sendable () async -> CleanUpScope?,
                            isInICloud: @Sendable (URL) -> Bool = ScreenshotProcessor.isInICloudDrive,
                            progress: (TrashProgress) -> Void = { _ in }) async -> TrashReport {
        var report = TrashReport(dryRun: dryRun, batch: dryRun ? nil : UUID())
        let selected = Set(selection.items.map(\.candidate.path))
        for (offset, item) in selection.items.enumerated() {
            if Task.isCancelled {
                report.stopped = true
                report.notTried = selection.items[offset...].map(\.candidate.path)
                break
            }
            let currentScope = await scope()
            trashOne(item, scope: currentScope, selected: selected, isInICloud: isInICloud, into: &report)
            progress(TrashProgress(total: selection.items.count, done: offset + 1))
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

    private func trashOne(_ item: TrashSelection.Item, scope: CleanUpScope?, selected: Set<String>,
                          isInICloud: (URL) -> Bool, into report: inout TrashReport) {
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
                if let row { _ = try? index.markTrashed(id: row.id, trashPath: trashURL.path) }  // the row follows it
                report.left.append(.init(path: url.path, reason: .undoNotRecordedStillInTrash, trashPath: trashURL.path))
            }
            return
        }

        if let row {
            if case .duplicate(let keep) = item.reason, currentRow(of: keep) == nil {
                // The user kept a rowless copy and this was the copy with the row: search keeps the screenshot at the
                // kept path. Undo of this record puts the file back as a rowless copy, as it was.
                _ = try? index.updatePath(id: row.id, from: row.path, to: keep.url.standardizedFileURL.path)
            } else {
                _ = try? index.markTrashed(id: row.id, trashPath: trashURL.path)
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
        if let row {
            guard row.status == .done else { return .failure(.stillProcessing) }
            guard !row.restoredByUndo else { return .failure(.restoredByUndo) }
        }
        if case .duplicate(let keep) = item.reason {
            let keepURL = keep.url.standardizedFileURL
            guard keepURL.path != url.path, !selected.contains(keepURL.path), FileOrganizer.exists(keepURL) else {
                return .failure(.keptCopyMissing)
            }
            guard scope.location(of: keepURL, hasRow: currentRow(of: keep) != nil) != nil else { return .failure(.keptCopyMissing) }
            guard (try? ContentDigest.identical(url, keepURL)) == true else { return .failure(.keptCopyDiffers) }
        }
        return .success(row)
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
