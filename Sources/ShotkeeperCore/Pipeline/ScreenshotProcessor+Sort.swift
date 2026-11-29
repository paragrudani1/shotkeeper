import Foundation

/// What "Sort Existing Screenshots…" would do (wave 2 spec "Sorting existing screenshots", step 1): the files to
/// move into their rule folder, and how many are already there or can't be found. Read from the index and a
/// file-existence check only: nothing is analyzed or uploaded, so consent and Pause don't apply.
public struct SortPlan: Equatable, Sendable {
    public struct Move: Equatable, Sendable {
        public var rowID: Int64
        /// Where the index says the file is, and where the plan saw it.
        public var from: URL
        /// Its rule folder below the organized folder (`["Chats", "Slack"]`).
        public var subfolder: [String]

        public init(rowID: Int64, from: URL, subfolder: [String]) {
            self.rowID = rowID
            self.from = from
            self.subfolder = subfolder
        }
    }

    /// Nil when there is nothing to sort into: moving is off, no organized folder, or the rule is Off.
    public var organizedFolder: URL?
    public var rule: SubfolderRule
    /// Oldest row first.
    public var moves: [Move]
    /// Already in their rule folder.
    public var inPlace: Int
    /// Not at their indexed path: moved or renamed in Finder (the index can't follow moves inside the organized
    /// folder, which isn't watched), so they are left alone.
    public var missing: Int

    public init(organizedFolder: URL?, rule: SubfolderRule, moves: [Move] = [], inPlace: Int = 0, missing: Int = 0) {
        self.organizedFolder = organizedFolder
        self.rule = rule
        self.moves = moves
        self.inPlace = inPlace
        self.missing = missing
    }
}

/// "Sort Existing Screenshots…" (wave 2 ticket 05). Moves only files that are still where Shotkeeper put them,
/// inside the organized folder, with their names unchanged (spec decision 5).
extension ScreenshotProcessor {
    /// Step 1: candidates are `done` rows not restored by Undo whose path is inside the organized folder (its root or
    /// any depth below). A row whose file is not at its path is **missing**; one already in its rule folder is **in
    /// place**; the rest move. The rule folder comes from the stored `content_type` and `source_app_or_site` through
    /// the same router as new screenshots (`destination(contentType:source:settings:)`).
    /// - Parameter watchedFolder: the folder Shotkeeper watches. When it lies inside the organized folder, files in it
    ///   are the watched folder's, not sorted ones (left where they were processed, e.g. while moving was off), and
    ///   are not candidates (spec "Out of Scope": sorting screenshots in the watched folder). When it IS the organized
    ///   folder, every file there counts as the organized folder's: the two can't be told apart.
    public func sortPlan(settings: AppSettings, watchedFolder: URL? = nil) throws -> SortPlan {
        let rule = settings.subfolderRule
        guard rule != .off, settings.moveEnabled, let root = settings.organizedFolder?.standardizedFileURL else {
            return SortPlan(organizedFolder: nil, rule: rule)
        }
        var plan = SortPlan(organizedFolder: root, rule: rule)
        let facets = rule.usesSource ? try index.sources() : []
        var listings: [String: [String]] = [:]  // nothing is created while planning, so each listing is read once
        let folderNames: (URL) -> [String] = { folder in
            if let names = listings[folder.path] { return names }
            let names = Self.folderNames(in: folder)
            listings[folder.path] = names
            return names
        }
        let watched = watchedFolder?.standardizedFileURL
        let skipsWatched = watched.map { Self.isInside($0.path, folder: root) } ?? false
        let fm = FileManager.default
        for row in try index.entries(withStatus: .done, limit: Int.max)
        where !row.restoredByUndo && Self.isInside(row.path, folder: root)
            && !(skipsWatched && watched.map { Self.isInside(row.path, folder: $0) } == true) {
            let url = URL(fileURLWithPath: row.path).standardizedFileURL
            guard fm.fileExists(atPath: url.path) else {
                plan.missing += 1
                continue
            }
            guard let destination = destination(contentType: row.contentType ?? .other, source: row.sourceAppOrSite,
                                                settings: settings, facets: facets, folderNames: folderNames)
            else { continue }
            if url.deletingLastPathComponent().path == Self.folder(root, destination.subfolder).standardizedFileURL.path {
                plan.inPlace += 1
            } else {
                plan.moves.append(SortPlan.Move(rowID: row.id, from: url, subfolder: destination.subfolder))
            }
        }
        return plan
    }
}

/// How far a sort run is: "Sorting: 120 of 180 left".
public struct SortProgress: Equatable, Sendable {
    public var total: Int
    /// Files handled so far: moved, skipped or failed.
    public var done: Int
    public var left: Int { max(0, total - done) }

    public init(total: Int, done: Int) {
        self.total = total
        self.done = done
    }
}

/// What a sort run did (spec: "moved, skipped and failed counts and the undo record ids").
public struct SortReport: Equatable, Sendable {
    public struct Failure: Equatable, Sendable {
        /// Where the file is: it stayed there, or, when it could not be moved back, where it went.
        public var path: String
        /// Readable reason without a path ("“Receipts” is a file, not a folder").
        public var reason: String

        public init(path: String, reason: String) {
            self.path = path
            self.reason = reason
        }
    }

    /// Where the moved files are now, in run order ("View in Search").
    public var movedPaths: [String] = []
    /// Their undo records, in run order ("Undo All"); all share one `UndoRecord.batch`.
    public var undoRecordIDs: [UUID] = []
    /// Not at the planned path any more when their turn came (moved or renamed in Finder): left alone, not failed.
    public var skipped = 0
    public var failures: [Failure] = []
    /// Stop ended the run before every file was tried.
    public var stopped = false
    /// Files not tried because of Stop; they stay where they are.
    public var left = 0

    public var moved: Int { movedPaths.count }

    public init(movedPaths: [String] = [], undoRecordIDs: [UUID] = [], skipped: Int = 0, failures: [Failure] = [],
                stopped: Bool = false, left: Int = 0) {
        self.movedPaths = movedPaths
        self.undoRecordIDs = undoRecordIDs
        self.skipped = skipped
        self.failures = failures
        self.stopped = stopped
        self.left = left
    }
}

extension ScreenshotProcessor {
    /// Step 2: moves each planned file into its rule folder with `FileOrganizer.organize(url, stem: nil, into:)`,
    /// so the name never changes and a clash gives "Name 2". Per file, in order: check it is still at the planned
    /// path (and still that row's, not restored meanwhile), else skip it as missing; make the subfolder; move; write
    /// the undo record (one batch for the run); `index.updatePath`. If the undo record can't be written, the file is
    /// moved back (no-replace) and counted as failed, as `rename(_:to:)` does. Cancelling the task (Stop) ends the
    /// run between two files: each file is either moved with its undo record and row, or untouched.
    /// - Parameter progress: called after each file, on the caller's task.
    public func sort(_ plan: SortPlan, progress: (SortProgress) -> Void = { _ in }) async -> SortReport {
        var report = SortReport()
        guard let root = plan.organizedFolder else { return report }
        let batch = UUID()
        for (offset, move) in plan.moves.enumerated() {
            if Task.isCancelled {
                report.stopped = true
                report.left = plan.moves.count - offset
                break
            }
            sortOne(move, root: root, batch: batch, into: &report)
            progress(SortProgress(total: plan.moves.count, done: offset + 1))
        }
        return report
    }

    /// One file of `sort`. Internal so tests can run a sort step at an exact moment (Analyze Again racing a sort).
    func sortOne(_ move: SortPlan.Move, root: URL, batch: UUID, into report: inout SortReport) {
        let source = move.from.standardizedFileURL
        guard FileManager.default.fileExists(atPath: source.path), let row = try? index.lookup(id: move.rowID),
              row.path == source.path, row.status == .done, !row.restoredByUndo else {
            report.skipped += 1
            return
        }
        func fail(_ reason: String, at path: String? = nil) {
            report.failures.append(.init(path: path ?? source.path, reason: reason))
        }

        let finalURL: URL
        do {
            let folder = try makeSubfolder(Destination(organizedFolder: root, subfolder: move.subfolder))
            finalURL = try organizer.organize(source, stem: nil, into: folder)
        } catch FileOrganizerError.sourceMissing {
            report.skipped += 1  // gone between the check and the move
            return
        } catch {
            return fail(UserFacingError.message(for: error))
        }
        guard finalURL != source else { return }  // already there

        let record: UndoRecord
        do {
            record = try undoLog.append(from: source, to: finalURL, at: now(), batch: batch)
        } catch {
            // Never leave a move that cannot be undone: put the file back (no-replace).
            do { try organizer.move(finalURL, to: source) } catch {
                _ = try? index.updatePath(from: source.path, to: finalURL.path)  // could not: the row follows the file
                return fail(Self.undoRecordNotWritten, at: finalURL.path)
            }
            return fail(Self.undoRecordNotWritten)
        }
        // The row was checked just before the move; if it changed since (an Analyze Again saving it), that run's
        // conditional write follows the file. Nothing for the user to act on, so not reported.
        _ = try? index.updatePath(from: source.path, to: finalURL.path)
        report.movedPaths.append(finalURL.path)
        report.undoRecordIDs.append(record.id)
    }

    static let undoRecordNotWritten = "the undo record could not be written"
}

/// What the menu's Undo (⌘Z) takes back: the newest record, or, when that record belongs to a batch (a sort run, a
/// clean-up Move to Trash), every record of that batch that is still undoable ("Undo Sort: 180 screenshots", "Undo Move
/// to Trash: 12 screenshots"; clean-up spec "batch"). Records undone or marked gone are not in it.
public struct UndoAction: Equatable, Sendable {
    /// Oldest first.
    public var records: [UndoRecord]

    public init(records: [UndoRecord]) { self.records = records }

    /// The newest record belongs to a batch: a sort run when its `kind` is `.move` (only a sort writes move batches),
    /// a clean-up run when it is `.trash`.
    public var isBatch: Bool { records.last?.batch != nil }

    /// The newest record's kind (one run writes one kind), which names the action in the menu (`MenuText.undoItem`).
    public var kind: UndoKind? { records.last?.kind }
}

extension ScreenshotProcessor {
    /// The menu's Undo target, nil when nothing can be undone.
    public func lastUndoAction() -> UndoAction? {
        guard let active = try? undoLog.records(), let newest = active.last else { return nil }
        guard let batch = newest.batch else { return UndoAction(records: [newest]) }
        return UndoAction(records: active.filter { $0.batch == batch })
    }

    /// The kinds of the undoable records among `ids` (read before an Undo, so a failure can be worded by kind).
    public func undoKinds(of ids: [UUID]) -> Set<UndoKind> {
        let wanted = Set(ids)
        return Set(((try? undoLog.records()) ?? []).filter { wanted.contains($0.id) }.map(\.kind))
    }

    /// The menu's Undo: the newest record (throws its `UndoError`, as `undoLast()`), or its whole batch newest first
    /// in one action (`undo(ids:)`: reads the log once, keeps going after a failure and returns the failed ids).
    /// The index side of a `.trash` record is clean-up ticket 07's (`undo` branches on kind there).
    public func undoLastAction() throws -> UndoBatchResult {
        guard let action = lastUndoAction() else { throw UndoError.nothingToUndo }
        guard action.isBatch else { return UndoBatchResult(restored: [try undo(id: action.records[0].id)], failed: []) }
        return undo(ids: action.records.map(\.id))
    }
}
