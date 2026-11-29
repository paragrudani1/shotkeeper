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
    ///   another file has the name) → `markPutBack` there (`putBack`);
    /// - the same, with `ENOENT` at `trashed_from` (or another file there) → the row is removed
    ///   (`remove(id:ifTrashedAt:)`) (`removed`). Files moved elsewhere aren't followed;
    /// - the Trash folder missing too (an unmounted external or network disk: `/Volumes/X/.Trashes/501`), `EPERM` or
    ///   any other error at either path, or a fingerprint that can't be read → the row is kept (`kept`). Only
    ///   `ENOENT` in a Trash folder that is there means gone (review of PR 63).
    ///
    /// A row put back or removed also gets a `gone` line on its undo record(s) (`UndoLog.markGone`, `.putBack` or
    /// `.leftTrash`): the file isn't in the Trash any more, so Undo can't take it back and the menu's Undo moves to
    /// the record before it. The log is read once for the whole pass.
    ///
    /// A row whose Trash path is its own `trashed_from` is one `FileOrganizer.trash` sent to the Trash without saying
    /// where (`.trashedWithoutLocation`, ticket 07): it has no Trash path to check, so only the original path is, and
    /// a missing file there counts as gone only when its folder `lstat`s fine.
    @discardableResult
    public func reconcileTrash() -> TrashReconcileReport {
        guard let rows = try? index.entries(withStatus: .trashed, limit: Int.max) else { return TrashReconcileReport() }
        return settle(rows, alsoGone: []).report
    }

    /// The put-back rule in `process` (spec "Watcher race"): `url` is in the folder a trashed row's file came from
    /// (`trashed_from`'s folder), its fingerprint is the row's, and the file is no longer at the row's Trash path
    /// (`lstat`; any answer but "it's there" counts, so a blocked Trash never leads to an upload). Then the row is
    /// put back at `url`, its undo records get `gone` lines (`.putBack`), and `process` returns `.alreadyIndexed`
    /// without analyzing. Any name counts, so Finder's "Keep Both" name, whatever it is, isn't analyzed again (review
    /// of PR 63; Finder's naming is undocumented). A row whose `trashed_from` is `url` is tried first; another name is
    /// taken only when `url` has no row of its own, which `markPutBack` would replace. Works whether the watcher or
    /// Undo's index update comes first. A copy taken out of the Trash while the file is still there is not this case:
    /// it is analyzed as new (ticket 01's `lookup(byHash:)` rule). Reads the file only when a trashed row came from
    /// its folder (`trashedRows(inFolder:)`, on the partial index of migration 6).
    func putBackIfReturnedFromTrash(_ url: URL) -> Bool {
        guard let rows = try? index.trashedRows(inFolder: url.deletingLastPathComponent().path), !rows.isEmpty,
              let hash = try? ContentFingerprint.compute(for: url) else { return false }
        let same = rows.filter { $0.contentHash == hash }
        let ordered = same.filter { $0.trashedFrom == url.path } + same.filter { $0.trashedFrom != url.path }
        var urlHasOtherRow: Bool?
        for row in ordered {
            // Still in the Trash (or, for a row trashed without a location, still at its own path under another name).
            if row.path != url.path, organizer.itemStatus(atPath: row.path) == 0 { continue }
            if row.trashedFrom != url.path {
                if urlHasOtherRow == nil { urlHasOtherRow = (try? index.lookup(byPath: url.path)) != nil }
                if urlHasOtherRow == true { continue }
            }
            guard (try? index.markPutBack(trashPath: row.path, originalPath: url.path)) == true else { continue }
            if let from = row.trashedFrom {
                let move = TrashMove(from: from, to: row.path)
                _ = try? undoLog.markGone(at: now()) { $0.kind == .trash && TrashMove($0) == move ? .putBack : nil }
            }
            return true
        }
        return false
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
    /// found their files no longer in the Trash). `back`: the `alsoGone` ids whose row was put back, with the path.
    private func settle(_ rows: [IndexedScreenshot], alsoGone: Set<UUID>)
        -> (report: TrashReconcileReport, back: [UUID: String]) {
        var report = TrashReconcileReport()
        var gone: [TrashMove: UndoGoneReason] = [:]
        var putBackAt: [TrashMove: String] = [:]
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
            switch whereItReturned(row) {
            case .at(let path):
                if (try? index.markPutBack(trashPath: row.path, originalPath: path)) == true {
                    if let move { gone[move] = .putBack; putBackAt[move] = path }
                    report.putBack.append(row.id)
                } else {
                    report.kept.append(row.id)
                }
            case .gone:
                if (try? index.remove(id: row.id, ifTrashedAt: row.path)) == true {
                    if let move { gone[move] = .leftTrash }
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
            _ = try? undoLog.markGone(at: now()) { record in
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
    /// rule `FileOrganizer.filename` also uses). An assumption from Finder's behaviour, not an Apple document: real-Mac
    /// check 1 confirms it (clean-up wiki, ticket 09). Only reconcile uses it.
    static func keepBothNames(for url: URL) -> [String] {
        let folder = url.deletingLastPathComponent()
        let stem = url.deletingPathExtension().lastPathComponent, ext = url.pathExtension
        return (2...9).map { folder.appendingPathComponent(FileOrganizer.filename(stem: stem, ext: ext, suffix: $0)).path }
    }
}
