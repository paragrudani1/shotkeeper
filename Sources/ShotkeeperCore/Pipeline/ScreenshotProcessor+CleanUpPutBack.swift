import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// What `ScreenshotProcessor.reconcileTrash()` did, by row id.
public struct TrashReconcileReport: Equatable, Sendable {
    /// The file left the Trash and is back where it was (Finder's Put Back, a drag, or Undo): the row is `done` again.
    public var putBack: [Int64] = []
    /// Gone from the Trash and from where it was (`ENOENT` on both): the row is removed and its record marked gone.
    public var removed: [Int64] = []
    /// Couldn't be checked (`EPERM` or another error, the Trash folder itself missing because its disk is unmounted,
    /// or a fingerprint that couldn't be read): the row is kept.
    public var kept: [Int64] = []
    /// Still in the Trash: nothing to do.
    public var inTrash: [Int64] = []

    public init() {}
}

/// Clean-up ticket 09: when a file Clean Up moved to the Trash left it some other way than Shotkeeper's Undo
/// (spec "When the Trash was emptied, or the user put files back by hand", research §3 "Detecting that the Trash was
/// emptied", §4). Every check is an `lstat` of a stored path (`FileOrganizer.itemStatus`) or a fingerprint of a file
/// outside the Trash: nothing here lists `~/.Trash` or a `.Trashes` folder, which TCC protects, and nothing moves,
/// renames or deletes a file. Only index rows and `gone` lines change.
extension ScreenshotProcessor {
    /// Settles every `trashed` row. Runs at launch and when Clean Up opens, off the main thread. Per row:
    /// - still at its Trash path → nothing (`inTrash`);
    /// - `ENOENT` at its Trash path while the Trash folder holding it (the path's parent) `lstat`s fine, and a file
    ///   with the row's fingerprint at `trashed_from` (or at Finder's "keep both" name for it, "Invoice 2.png", when
    ///   another file has the name), and no other row at that path → `markPutBack` there (`putBack`);
    /// - the same, with `ENOENT` at `trashed_from` (or another file there), or another row already at the path where
    ///   the file came back (that row indexes it) → the row is removed (`remove(id:ifTrashedAt:)`) (`removed`). Files
    ///   moved elsewhere aren't followed;
    /// - the Trash folder missing too (an unmounted external or network disk: `/Volumes/X/.Trashes/501`), `EPERM` or
    ///   any other error at either path, or a fingerprint that can't be read → the row is kept (`kept`). Only
    ///   `ENOENT` in a Trash folder that is there means gone (review of PR 63).
    ///
    /// A row put back or removed also gets a `gone` line on its undo record(s) (`UndoLog.markGone`, `.putBack` or
    /// `.leftTrash`): the file isn't in the Trash any more, so Undo can't take it back and the menu's Undo moves to
    /// the record before it. For a removed row the file is gone for good, so every older record of that file (its
    /// renames and moves, followed back by path) gets a `gone` line too: Undo of one could only fail "moved or renamed
    /// since", and would hide every record before it (final review of PR 65, S3). The log is read once for the whole
    /// pass.
    ///
    /// A row whose Trash path is its own `trashed_from` is one `FileOrganizer.trash` sent to the Trash without saying
    /// where (`.trashedWithoutLocation`, ticket 07): it has no Trash path to check, so only the original path is, and
    /// a missing file there counts as gone only when its folder `lstat`s fine.
    @discardableResult
    public func reconcileTrash() -> TrashReconcileReport {
        guard let rows = try? index.entries(withStatus: .trashed, limit: Int.max) else { return TrashReconcileReport() }
        return settle(rows, alsoGone: []).report
    }

    /// The put-back rule in `process` (spec "Watcher race", stories 37 and 41): `url`'s fingerprint is a trashed
    /// row's, whatever folder that row's file came from, and the file is no longer at the row's Trash path (`lstat`;
    /// any answer but "it's there" counts, so a blocked Trash never leads to an upload). Then the row is put back at
    /// `url`, its undo records get `gone` lines (`.putBack`), and `process` returns `.alreadyIndexed` without
    /// analyzing, renaming or moving it: the file stays where the user put it, as a restored row does (story 41).
    /// Any name and any folder count: Finder's "Keep Both" name, whatever it is (review of PR 63), and a file dragged
    /// out of the Trash into another folder, e.g. `Organized/X.png` onto the watched Desktop (final review of PR 65,
    /// which found it analyzed and uploaded again). A row whose `trashed_from` is `url` is tried first, then rows
    /// from `url`'s folder, then the rest, newest first; a row from another path is taken only when `url` has no
    /// row of its own, which `markPutBack` would replace. Works whether the watcher or Undo's index update comes
    /// first.
    ///
    /// A copy taken out of the Trash while the file is still there is not this case: it is analyzed as new (ticket
    /// 01's `lookup(byHash:)` rule, spec "Out of scope"). A twin with the same fingerprint (a rowless duplicate) that
    /// comes out after the indexed file left the Trash can't be told from it, so it takes the row: nothing is
    /// uploaded, and the analysis was of identical content. Reads the file only when some row is trashed
    /// (`hasTrashedRows()`, on the partial index of migration 6).
    ///
    /// A candidate whose Trash path can't be read (`FileOrganizer.trashItemStatus` `.unreachable`: its disk unmounted,
    /// `EPERM`) is never taken as out of the Trash: `.cannotTell`, and `process` skips the file without analyzing it
    /// or touching the row and records, so a copy can't settle a file still in an unplugged disk's Trash (re-check of
    /// PR 65's final-review fixes; PR 63's "only `ENOENT` in a Trash folder that is there means gone").
    func putBackIfReturnedFromTrash(_ url: URL) -> TrashReturn {
        guard (try? index.hasTrashedRows()) == true, let hash = try? ContentFingerprint.compute(for: url),
              let rows = try? index.trashedRows(withHash: hash), !rows.isEmpty else { return .notFromTrash }
        let folder = url.deletingLastPathComponent().path
        func rank(_ row: IndexedScreenshot) -> Int {
            if row.trashedFrom == url.path { return 0 }
            return row.trashedFrom.map { URL(fileURLWithPath: $0).deletingLastPathComponent().path } == folder ? 1 : 2
        }
        let ordered = rows.enumerated().sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }
            .map(\.element)
        var urlHasOtherRow: Bool?
        for row in ordered {
            if row.trashedFrom != url.path, row.path != url.path {
                if urlHasOtherRow == nil { urlHasOtherRow = (try? index.lookup(byPath: url.path)) != nil }
                if urlHasOtherRow == true { continue }
            }
            // Still in the Trash (or, for a row trashed without a location, still at its own path under another name).
            if row.path != url.path {
                switch organizer.trashItemStatus(atPath: row.path) {
                case .there: continue
                case .gone: break
                case .unreachable: return .cannotTell
                }
            }
            guard (try? index.markPutBack(trashPath: row.path, originalPath: url.path)) == true else { continue }
            if let from = row.trashedFrom {
                let move = TrashMove(from: from, to: row.path)
                _ = try? undoLog.markGone(at: now()) { $0.kind == .trash && TrashMove($0) == move ? .putBack : nil }
            }
            return .putBack
        }
        return .notFromTrash
    }

    /// What `putBackIfReturnedFromTrash` found for a file.
    enum TrashReturn: Equatable {
        /// No trashed row matches it (or every match is still in the Trash): process it as usual.
        case notFromTrash
        /// A trashed row came back at this file's path; nothing to analyze.
        case putBack
        /// A matching row's Trash path can't be read: skip the file, change nothing, try again on its next event.
        case cannotTell
    }

    /// After an Undo found `.trash` records' files no longer in the Trash (`fileNotAtDestination`, with the Trash path
    /// it looked at): settles only those records' rows (put back when the user did it by hand, else removed), and
    /// gives every one a `gone` line, so the menu's Undo moves to the record before it, in one read of the log.
    /// Returns the ids found back where they were, with that path, for `alreadyBack`. Only these rows: the app's
    /// Undo runs on the main actor, and a whole reconcile there cost O(rows × log) (review of PR 63).
    @discardableResult
    func settleNoLongerInTrash(_ records: [(id: UUID, trashPath: String)]) -> [UUID: String] {
        var rows: [IndexedScreenshot] = []
        for (_, trashPath) in records {
            guard let row = try? index.lookup(byPath: trashPath), row.status == .trashed,
                  !rows.contains(where: { $0.id == row.id }) else { continue }
            rows.append(row)
        }
        return settle(rows, alsoGone: Set(records.map(\.id))).back
    }

    // MARK: Private

    /// A `.trash` record's or a trashed row's two paths: where the file was, and where it went in the Trash.
    private struct TrashMove: Hashable {
        var from: String, to: String
        init(from: String, to: String) { (self.from, self.to) = (from, to) }
        init(_ record: UndoRecord) { (from, to) = (record.from, record.to) }
    }

    /// Settles `rows` (reconcile's rules, above), then writes every `gone` line in one `markGone` pass: `.putBack`
    /// for the records of rows put back, `.leftTrash` for those of rows removed and for the `alsoGone` ids (Undo
    /// found their files no longer in the Trash), and for the older records of files gone for good (`goneForGood`).
    /// `back`: the `alsoGone` ids whose row was put back, with the path.
    private func settle(_ rows: [IndexedScreenshot], alsoGone: Set<UUID>)
        -> (report: TrashReconcileReport, back: [UUID: String]) {
        var report = TrashReconcileReport()
        var gone: [TrashMove: UndoGoneReason] = [:]
        var putBackAt: [TrashMove: String] = [:]
        var goneForGood: [(from: String, to: String)] = []
        for row in rows {
            if row.path == row.trashedFrom {
                // Trashed without a location: no Trash path; a missing file needs a reachable folder to count as gone.
                if case .unreachable = organizer.trashItemStatus(atPath: row.path) { report.kept.append(row.id); continue }
            } else {
                switch organizer.trashItemStatus(atPath: row.path) {
                case .there: report.inTrash.append(row.id); continue
                case .gone: break
                case .unreachable: report.kept.append(row.id); continue
                }
            }
            let move = row.trashedFrom.map { TrashMove(from: $0, to: row.path) }
            var returned = whereItReturned(row)
            // Not found outside the Trash: its older records can only fail too (S3). Not when another row has it (N2).
            var isGoneForGood = false
            if case .gone = returned { isGoneForGood = true }
            if case .at(let path) = returned {
                // Another row already has that path (e.g. a copy taken out while this file was still in the Trash,
                // analyzed as new): `markPutBack` would replace it, so the file counts as indexed by that row and this
                // one is settled as gone, as `process` never puts back over another row (final review of PR 65, N2).
                switch Result(catching: { try index.lookup(byPath: path) }) {
                case .success(let other?) where other.id != row.id: returned = .gone
                case .success: break
                case .failure: returned = .unknown
                }
            }
            switch returned {
            case .at(let path):
                if (try? index.markPutBack(trashPath: row.path, originalPath: path)) == true {
                    if let move { gone[move] = .putBack; putBackAt[move] = path }
                    report.putBack.append(row.id)
                } else {
                    report.kept.append(row.id)
                }
            case .gone:
                if (try? index.remove(id: row.id, ifTrashedAt: row.path)) == true {
                    if let move {
                        gone[move] = .leftTrash
                        if isGoneForGood { goneForGood.append((move.from, move.to)) }
                    }
                    report.removed.append(row.id)
                } else {
                    report.kept.append(row.id)
                }
            case .unknown:
                report.kept.append(row.id)
            }
        }
        var back: [UUID: String] = [:]
        if !gone.isEmpty || !alsoGone.isEmpty {
            _ = try? undoLog.markGone(at: now(), goneForGood: goneForGood) { record in
                guard record.kind == .trash else { return nil }
                let move = TrashMove(record)
                if let why = gone[move] {
                    if alsoGone.contains(record.id), let path = putBackAt[move] { back[record.id] = path }
                    return why
                }
                return alsoGone.contains(record.id) ? .leftTrash : nil
            }
        }
        return (report, back)
    }

    private enum Returned { case at(String), gone, unknown }

    /// Where a trashed row's file is now, outside the Trash: at `trashed_from` with the row's fingerprint, at a
    /// "keep both" name when another file has that name, gone (`ENOENT`, or only other files there), or unknown.
    /// The "keep both" names stay here: reconcile never lists a folder, so a name is the only way it finds such a file
    /// outside the watched folder (`process` needs no name: it takes any file in the folder with the fingerprint).
    private func whereItReturned(_ row: IndexedScreenshot) -> Returned {
        guard let from = row.trashedFrom else { return .gone }
        switch matches(row, at: from) {
        case .yes: return .at(from)
        case .unknown: return .unknown
        case .absent: return .gone
        case .no: break
        }
        // Another file has its name: Finder's Put Back may have kept both.
        var unknown = false
        for path in Self.keepBothNames(for: URL(fileURLWithPath: from)) {
            switch matches(row, at: path) {
            case .yes: return .at(path)
            case .unknown: unknown = true
            case .absent, .no: continue
            }
        }
        return unknown ? .unknown : .gone
    }

    private enum Match { case yes, no, absent, unknown }

    private func matches(_ row: IndexedScreenshot, at path: String) -> Match {
        switch organizer.itemStatus(atPath: path) {
        case 0:
            guard let hash = try? ContentFingerprint.compute(for: URL(fileURLWithPath: path)) else { return .unknown }
            return hash == row.contentHash ? .yes : .no
        case ENOENT, ENOTDIR: return .absent
        default: return .unknown
        }
    }

    /// Finder's "Keep Both" names for `url` when its name is taken: "Invoice 2.png" … "Invoice 9.png" (the suffix
    /// rule `FileOrganizer.filename` also uses). An assumption from Finder's behavior, not an Apple document: real-Mac
    /// check 1 confirms it (clean-up wiki, ticket 09). Only reconcile uses it.
    static func keepBothNames(for url: URL) -> [String] {
        let folder = url.deletingLastPathComponent()
        let stem = url.deletingPathExtension().lastPathComponent, ext = url.pathExtension
        return (2...9).map { folder.appendingPathComponent(FileOrganizer.filename(stem: stem, ext: ext, suffix: $0)).path }
    }
}
