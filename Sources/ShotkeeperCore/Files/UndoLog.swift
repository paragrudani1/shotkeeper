import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// What an `UndoRecord` did to its file, which decides how it is undone: a `.move` by the no-replace
/// `FileOrganizer.move` from `to` back to `from`; a `.trash` by `FileOrganizer.putBackFromTrash`, one
/// `renameNoReplace` from the stored Trash URL straight back to `from`: no folder is recreated, nothing is copied
/// across volumes, and `EXDEV` is reported with the file left in the Trash (clean-up ticket 07, research §3).
public enum UndoKind: String, Codable, Equatable, Sendable {
    /// A rename or move into a folder (every record before clean-up; the decode default for lines without a kind).
    case move
    /// A move to the Trash (clean-up's Move to Trash, wave 4): `to` is where the file is in the Trash.
    case trash
}

/// One rename/move the app made.
public struct UndoRecord: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var kind: UndoKind
    public var timestamp: Date
    /// Absolute path before the change.
    public var from: String
    /// Absolute path after the change.
    public var to: String
    /// Shared by every record one run wrote (a "Sort Existing Screenshots…" run, a clean-up Move to Trash), so the
    /// menu's Undo takes back the whole run (`ScreenshotProcessor.lastUndoAction()`). Nil for a single rename or move.
    /// The clean-up spec's `batch`.
    public var batch: UUID?

    public init(id: UUID = UUID(), kind: UndoKind = .move, timestamp: Date, from: String, to: String,
                batch: UUID? = nil) {
        self.id = id
        self.kind = kind
        self.timestamp = timestamp
        self.from = from
        self.to = to
        self.batch = batch
    }

    private enum CodingKeys: String, CodingKey { case id, kind, timestamp, from, to, batch }

    /// A record encoded before `kind` existed decodes as `.move`.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(id: try c.decode(UUID.self, forKey: .id),
                  kind: try c.decodeIfPresent(UndoKind.self, forKey: .kind) ?? .move,
                  timestamp: try c.decode(Date.self, forKey: .timestamp),
                  from: try c.decode(String.self, forKey: .from), to: try c.decode(String.self, forKey: .to),
                  batch: try c.decodeIfPresent(UUID.self, forKey: .batch))
    }
}

public enum UndoError: Error, Equatable, Sendable {
    case nothingToUndo
    case notFound(UUID)
    case alreadyUndone(UUID)
    /// The file is no longer where we put it (the user moved or deleted it).
    case fileNotAtDestination(String)
    /// Something now exists at the original path; we will not replace it.
    case originalPathOccupied(String)
    /// Only for a `.trash` record: the folder the file came from (the path's parent) no longer exists. Undo never
    /// recreates it (research §3); the file is still in the Trash and the record stays undoable (clean-up ticket 09).
    case folderGone(String)
    /// Only for a `.trash` record: the file couldn't be checked in or renamed back from the Trash, with `errno`
    /// (`EPERM`/`EACCES`: the Trash can't be reached, never taken as emptied; `EXDEV`: another volume). The file is
    /// still in the Trash and the record stays undoable.
    case cannotMoveBack(String, errno: Int32)
}

/// Append-only JSONL log of renames/moves. One line per event:
///   - a record: `{"kind":"move","id":…,"timestamp":…,"from":…,"to":…}` or, for a move to the Trash,
///     `{"kind":"trash",…}` with the same fields; either has `"batch":…` when one run wrote it;
///   - after an undo, `{"kind":"undo","id":…,"timestamp":…}`;
///   - when the file is gone for good (the Trash was emptied), `{"kind":"gone","id":…,"timestamp":…}` (`markGone`).
/// A line without a kind is a move. Lines written by 0.3.0 and earlier (`move`, with `batch` for a sort run, and
/// `undo`) read as before;
/// 0.3.0 skips `trash` and `gone` lines as unreadable, so it never offers a trash record.
/// Survives restarts; unreadable lines (e.g. a truncated last line after a crash) are skipped. Thread-safe.
/// Its revert never overwrites and never deletes a user file; moves to the Trash only from `FileOrganizer.trash(_:)`.
public final class UndoLog: @unchecked Sendable {
    public let fileURL: URL
    private let organizer: FileOrganizer
    private let lock = NSLock()

    /// Writes the log to disk (`FileHandle.synchronize`). A seam only so tests can make the batch undo's final
    /// flush fail.
    let synchronize: @Sendable (FileHandle) throws -> Void

    public convenience init(fileURL: URL, organizer: FileOrganizer = FileOrganizer()) {
        self.init(fileURL: fileURL, organizer: organizer, synchronize: { try $0.synchronize() })
    }

    init(fileURL: URL, organizer: FileOrganizer, synchronize: @escaping @Sendable (FileHandle) throws -> Void) {
        self.fileURL = fileURL
        self.organizer = organizer
        self.synchronize = synchronize
    }

    /// Logs a rename or move (`.move`).
    @discardableResult
    public func append(from: URL, to: URL, at timestamp: Date = Date(), batch: UUID? = nil) throws -> UndoRecord {
        try append(.move, from: from, to: to, at: timestamp, batch: batch)
    }

    /// Logs a move to the Trash (`.trash`): `to` is the file's URL in the Trash (the trash primitive's resulting URL).
    /// Undone by `FileOrganizer.putBackFromTrash` (`renameNoReplace` from `to` to `from`, nothing else).
    @discardableResult
    public func appendTrash(from: URL, to: URL, at timestamp: Date = Date(), batch: UUID? = nil) throws -> UndoRecord {
        try append(.trash, from: from, to: to, at: timestamp, batch: batch)
    }

    /// Records not undone and not marked gone, oldest first.
    public func records() throws -> [UndoRecord] {
        try lock.withLock { try state().active }
    }

    /// Puts the file back at `from`. Only when it is still at `to` and nothing exists at `from`.
    /// Returns the record so the caller can update the index (`to` → `from`). A record marked gone throws
    /// `fileNotAtDestination` without touching anything.
    @discardableResult
    public func undo(id: UUID, at timestamp: Date = Date()) throws -> UndoRecord {
        try lock.withLock {
            let state = try state()
            if state.undone.contains(id) { throw UndoError.alreadyUndone(id) }
            if let gone = state.moves.first(where: { $0.id == id }), state.gone.contains(id) {
                throw UndoError.fileNotAtDestination(gone.to)
            }
            guard let record = state.active.first(where: { $0.id == id }) else { throw UndoError.notFound(id) }
            try revert(record, moves: state.moves, at: timestamp)
            return record
        }
    }

    /// Appends a `gone` line: the record's file is gone for good (the Trash was emptied: clean-up ticket 09), so
    /// `records()` leaves it out like an undone one and the menu's Undo moves on to the record before it. Nothing on
    /// disk changes. Does nothing for a record already undone or gone; throws `notFound` for an id the log doesn't have.
    public func markGone(id: UUID, at timestamp: Date = Date()) throws {
        try lock.withLock {
            let state = try state()
            guard state.moves.contains(where: { $0.id == id }) else { throw UndoError.notFound(id) }
            guard !state.undone.contains(id), !state.gone.contains(id) else { return }
            try write(Line(kind: .gone, id: id, timestamp: timestamp, from: nil, to: nil, batch: nil))
        }
    }

    /// What `undo(ids:at:)` did. `restored` and `failed` are what happened on disk; `logError` is a problem with the
    /// log itself after files were already put back (an undo line not written, or the final flush), reported
    /// separately so the caller still updates the index for every restored file.
    public struct BatchUndo {
        public var restored: [UndoRecord]
        public var failed: [UUID]
        /// Why each id in `failed` failed, in the same order, with its record when the log has one (a gone record
        /// included: its error is `fileNotAtDestination`, as `undo(id:)` throws). Clean-up ticket 09: Undo All
        /// reports per file.
        public var failures: [Failure]
        /// The first error writing or flushing undo lines; the files in `restored` are back either way. Such a record
        /// may still look undoable after a crash, and undoing it then fails without touching anything.
        public var logError: (any Error)?

        public struct Failure {
            public var id: UUID
            public var record: UndoRecord?
            public var error: any Error
        }
    }

    /// Undoes `ids` in the given order with the same no-replace revert as `undo(id:)`, reading the log once (Undo
    /// All of a 1,000-file sort read it 1,000 times: 25 s on the Linux test box, ticket 05). Keeps going after a
    /// failure. Each undo line is written right after its move; the log is flushed to disk once at the end, so a
    /// crash in between can only leave a record that looks undoable while its file is already back, and undoing it
    /// then fails with `fileNotAtDestination` without touching anything.
    ///
    /// Throws only when the log cannot be read, before anything moved. Once a file is back, its record is in
    /// `restored` even if its undo line or the flush failed (`logError`, best effort): the index must follow the file.
    public func undo(ids: [UUID], at timestamp: Date = Date()) throws -> BatchUndo {
        try lock.withLock {
            let state = try state()
            let active = Dictionary(state.active.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            var done = state.undone
            var result = BatchUndo(restored: [], failed: [], failures: [], logError: nil)
            func fail(_ id: UUID, _ record: UndoRecord?, _ error: any Error) {
                result.failed.append(id)
                result.failures.append(.init(id: id, record: record, error: error))
            }
            for id in ids {
                guard !done.contains(id), let record = active[id] else {  // undone, gone or unknown
                    if done.contains(id) { fail(id, nil, UndoError.alreadyUndone(id)) }
                    else if let gone = state.moves.first(where: { $0.id == id }), state.gone.contains(id) {
                        fail(id, gone, UndoError.fileNotAtDestination(gone.to))
                    } else { fail(id, nil, UndoError.notFound(id)) }
                    continue
                }
                do {
                    try moveBack(record, moves: state.moves)
                } catch {
                    fail(id, record, error)
                    continue
                }
                done.insert(id)
                result.restored.append(record)
                do { try markUndone(record, at: timestamp, flush: false) } catch { result.logError = result.logError ?? error }
            }
            if !result.restored.isEmpty {
                do { try flush() } catch { result.logError = result.logError ?? error }
            }
            return result
        }
    }

    @discardableResult
    public func undoLast(at timestamp: Date = Date()) throws -> UndoRecord {
        try lock.withLock {
            let state = try state()
            guard let record = state.active.last else { throw UndoError.nothingToUndo }
            try revert(record, moves: state.moves, at: timestamp)
            return record
        }
    }

    // MARK: - Private

    private struct Line: Codable {
        enum Kind: String, Codable { case move, trash, undo, gone }
        var kind: Kind?  // always written; a line without one reads as a move
        var id: UUID
        var timestamp: Date
        var from: String?
        var to: String?
        var batch: UUID?  // absent in lines written before ticket 05, and in single moves
    }

    private func append(_ kind: UndoKind, from: URL, to: URL, at timestamp: Date, batch: UUID?) throws -> UndoRecord {
        let record = UndoRecord(kind: kind, timestamp: timestamp, from: from.standardizedFileURL.path,
                                to: to.standardizedFileURL.path, batch: batch)
        let lineKind: Line.Kind = switch kind {
        case .move: .move
        case .trash: .trash
        }
        try lock.withLock {
            try write(Line(kind: lineKind, id: record.id, timestamp: timestamp, from: record.from, to: record.to,
                           batch: batch))
        }
        return record
    }

    private func revert(_ record: UndoRecord, moves: [UndoRecord], at timestamp: Date) throws {
        try moveBack(record, moves: moves)
        try markUndone(record, at: timestamp, flush: true)
    }

    /// The no-replace move from `to` back to `from` (for a `.trash` record: the rename back from the Trash); nothing
    /// is written to the log.
    private func moveBack(_ record: UndoRecord, moves: [UndoRecord]) throws {
        // A later move put another file at the same path (ours was deleted or moved away in between): the file
        // there now is not the one this record moved, so it must not be "put back".
        if let position = moves.firstIndex(where: { $0.id == record.id }),
           moves[(position + 1)...].contains(where: { $0.to == record.to }) {
            throw UndoError.fileNotAtDestination(record.to)
        }
        let to = URL(fileURLWithPath: record.to), from = URL(fileURLWithPath: record.from)
        do {
            switch record.kind {
            case .move:
                let fm = FileManager.default
                guard fm.fileExists(atPath: record.to) else { throw UndoError.fileNotAtDestination(record.to) }
                guard !fm.fileExists(atPath: record.from) else { throw UndoError.originalPathOccupied(record.from) }
                try organizer.move(to, to: from)
            case .trash:
                // No `fileExists` checks first: it answers false for `EPERM` too, and only `ENOENT` may mean "gone".
                // `putBackFromTrash` checks in the research's order (source, folder, name taken, the rest).
                try organizer.putBackFromTrash(to, to: from)
            }
        } catch FileOrganizerError.destinationExists {
            throw UndoError.originalPathOccupied(record.from)  // appeared between the check and the rename
        } catch FileOrganizerError.sourceMissing {
            throw UndoError.fileNotAtDestination(record.to)
        } catch FileOrganizerError.io(_, _, let errno) where record.kind == .trash && (errno == ENOENT || errno == ENOTDIR) {
            throw UndoError.folderGone(record.from)
        } catch FileOrganizerError.io(_, _, let errno) where record.kind == .trash {
            throw UndoError.cannotMoveBack(record.from, errno: errno)
        }
    }

    private func markUndone(_ record: UndoRecord, at timestamp: Date, flush: Bool) throws {
        try write(Line(kind: .undo, id: record.id, timestamp: timestamp, from: nil, to: nil, batch: nil), flush: flush)
    }

    /// `moves`: every record in log order, of either kind (undone and gone ones included); `active`: those neither
    /// undone nor gone.
    private func state() throws -> (active: [UndoRecord], undone: Set<UUID>, gone: Set<UUID>, moves: [UndoRecord]) {
        guard let data = FileManager.default.contents(atPath: fileURL.path) else { return ([], [], [], []) }
        let decoder = Self.decoder
        var moves: [UndoRecord] = []
        var undone = Set<UUID>()
        var gone = Set<UUID>()
        for line in data.split(separator: UInt8(ascii: "\n")) {
            guard let entry = try? decoder.decode(Line.self, from: Data(line)) else { continue }
            let kind: UndoKind
            switch entry.kind ?? .move {
            case .move: kind = .move
            case .trash: kind = .trash
            case .undo: undone.insert(entry.id); continue
            case .gone: gone.insert(entry.id); continue
            }
            if let from = entry.from, let to = entry.to {
                moves.append(UndoRecord(id: entry.id, kind: kind, timestamp: entry.timestamp, from: from, to: to,
                                        batch: entry.batch))
            }
        }
        return (moves.filter { !undone.contains($0.id) && !gone.contains($0.id) }, undone, gone, moves)
    }

    private func write(_ line: Line, flush: Bool = true) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        if !fm.fileExists(atPath: fileURL.path) { _ = fm.createFile(atPath: fileURL.path, contents: nil) }
        let handle = try FileHandle(forUpdating: fileURL)
        defer { try? handle.close() }
        let end = try handle.seekToEnd()
        var data = Data()
        if end > 0 {
            // A crash may have left a partial last line; start ours on a fresh line so it stays readable.
            try handle.seek(toOffset: end - 1)
            if try handle.read(upToCount: 1) != Data([UInt8(ascii: "\n")]) { data.append(UInt8(ascii: "\n")) }
            try handle.seekToEnd()
        }
        data.append(try Self.encoder.encode(line))
        data.append(UInt8(ascii: "\n"))
        try handle.write(contentsOf: data)
        if flush { try synchronize(handle) }
    }

    private func flush() throws {
        let handle = try FileHandle(forUpdating: fileURL)
        defer { try? handle.close() }
        try synchronize(handle)
    }

    private static var encoder: JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return e
    }

    private static var decoder: JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }
}
