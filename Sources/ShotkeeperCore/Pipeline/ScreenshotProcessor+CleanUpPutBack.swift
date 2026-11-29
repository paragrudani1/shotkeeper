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
    /// Couldn't be checked (`EPERM` or another error, or a fingerprint that couldn't be read): the row is kept.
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
    /// Settles every `trashed` row. Runs at launch, when Clean Up opens and after an Undo found a file no longer in
    /// the Trash. Per row:
    /// - still at its Trash path → nothing (`inTrash`);
    /// - gone from the Trash, and a file with the row's fingerprint at `trashed_from` (or at Finder's "keep both"
    ///   name for it, "Invoice 2.png", when another file has the name) → `markPutBack` there (`putBack`);
    /// - gone from the Trash and `ENOENT` at `trashed_from` (or another file there) → the row is removed
    ///   (`remove(id:ifTrashedAt:)`, `.removed`) (`removed`). Files moved elsewhere aren't followed;
    /// - `EPERM` or any other error, at either path or reading the fingerprint → the row is kept (`kept`): only
    ///   `ENOENT` means gone.
    ///
    /// A row put back or removed also gets a `gone` line on its undo record(s) (`UndoLog.markGone`): the file isn't in
    /// the Trash any more, so Undo can't take it back and the menu's Undo moves to the record before it.
    ///
    /// A row whose Trash path is its own `trashed_from` is one `FileOrganizer.trash` sent to the Trash without saying
    /// where (`.trashedWithoutLocation`, ticket 07): it has no Trash path to check, so only the original path is.
    @discardableResult
    public func reconcileTrash() -> TrashReconcileReport {
        var report = TrashReconcileReport()
        guard let rows = try? index.entries(withStatus: .trashed, limit: Int.max) else { return report }
        for row in rows {
            if row.path != row.trashedFrom {
                switch organizer.itemStatus(atPath: row.path) {
                case 0: report.inTrash.append(row.id); continue
                case ENOENT: break
                default: report.kept.append(row.id); continue
                }
            }
            switch whereItReturned(row) {
            case .at(let path):
                if (try? index.markPutBack(trashPath: row.path, originalPath: path)) == true {
                    markRecordsGone(of: row)
                    report.putBack.append(row.id)
                } else {
                    report.kept.append(row.id)
                }
            case .gone:
                if (try? index.remove(id: row.id, ifTrashedAt: row.path)) == true {
                    markRecordsGone(of: row)
                    report.removed.append(row.id)
                } else {
                    report.kept.append(row.id)
                }
            case .unknown:
                report.kept.append(row.id)
            }
        }
        return report
    }

    /// The put-back rule in `process` (spec "Watcher race"): `url` is where a trashed row's file was (`trashed_from`,
    /// or Finder's "keep both" name for it), its fingerprint is the row's, and the file is no longer at the row's Trash
    /// path (`lstat`; any answer but "it's there" counts, so a blocked Trash never leads to an upload). Then the row is
    /// put back at `url`, its undo records get `gone` lines, and `process` returns `.alreadyIndexed` without
    /// analyzing. Works whether the watcher or Undo's index update comes first. A copy taken out of the Trash while
    /// the file is still there is not this case: it is analyzed as new (ticket 01's `lookup(byHash:)` rule).
    /// Reads nothing when no trashed row came from this path.
    func putBackIfReturnedFromTrash(_ url: URL) -> Bool {
        let origins = [url.path] + (Self.keepBothOriginal(of: url).map { [$0.path] } ?? [])
        guard let rows = try? index.trashedRows(trashedFrom: origins), !rows.isEmpty,
              let hash = try? ContentFingerprint.compute(for: url) else { return false }
        for row in rows where row.contentHash == hash {
            if row.path != row.trashedFrom, organizer.itemStatus(atPath: row.path) == 0 { continue }
            guard (try? index.markPutBack(trashPath: row.path, originalPath: url.path)) == true else { continue }
            markRecordsGone(of: row)
            return true
        }
        return false
    }

    /// After an Undo found `.trash` records' files no longer in the Trash (`fileNotAtDestination`): each gets a
    /// `gone` line, so the menu's Undo moves to the record before it, then `reconcileTrash()` settles the rows
    /// (removed, or put back when the user did it by hand). `.move` records are left as they were.
    func settleNoLongerInTrash(_ ids: [UUID]) {
        let wanted = Set(ids)
        for record in (try? undoLog.records()) ?? [] where wanted.contains(record.id) && record.kind == .trash {
            try? undoLog.markGone(id: record.id, at: now())
        }
        reconcileTrash()
    }

    // MARK: Private

    private enum Returned { case at(String), gone, unknown }

    /// Where a trashed row's file is now, outside the Trash: at `trashed_from` with the row's fingerprint, at a
    /// "keep both" name when another file has that name, gone (`ENOENT`, or only other files there), or unknown.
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

    /// `gone` lines for the row's undo records: `.trash` records from its `trashed_from` to its Trash path.
    private func markRecordsGone(of row: IndexedScreenshot) {
        for record in (try? undoLog.records()) ?? []
        where record.kind == .trash && record.to == row.path && record.from == row.trashedFrom {
            try? undoLog.markGone(id: record.id, at: now())
        }
    }

    /// Finder's "Keep Both" names for `url` when its name is taken: "Invoice 2.png" … "Invoice 9.png" (the suffix
    /// rule `FileOrganizer.filename` also uses). An assumption from Finder's behaviour, not an Apple document: real-Mac
    /// check 1 confirms it (clean-up wiki, ticket 09).
    static func keepBothNames(for url: URL) -> [String] {
        let folder = url.deletingLastPathComponent()
        let stem = url.deletingPathExtension().lastPathComponent, ext = url.pathExtension
        return (2...9).map { folder.appendingPathComponent(FileOrganizer.filename(stem: stem, ext: ext, suffix: $0)).path }
    }

    /// The name a "keep both" name was made from: "Invoice 2.png" → "Invoice.png" (suffixes 2–9); nil otherwise.
    static func keepBothOriginal(of url: URL) -> URL? {
        let stem = url.deletingPathExtension().lastPathComponent
        guard let space = stem.lastIndex(of: " "), let n = Int(stem[stem.index(after: space)...]), (2...9).contains(n),
              stem[stem.index(after: space)...].count == 1, space != stem.startIndex else { return nil }
        let original = FileOrganizer.filename(stem: String(stem[..<space]), ext: url.pathExtension, suffix: 1)
        return url.deletingLastPathComponent().appendingPathComponent(original)
    }
}
