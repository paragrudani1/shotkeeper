import Foundation

/// One rename/move the app made.
public struct UndoRecord: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var timestamp: Date
    /// Absolute path before the change.
    public var from: String
    /// Absolute path after the change.
    public var to: String
    /// Shared by every record one run wrote ("Sort Existing Screenshots…"), so the menu's Undo takes back the whole
    /// run (`ScreenshotProcessor.lastUndoAction()`). Nil for a single rename or move. The clean-up spec's `batch`.
    public var batch: UUID?

    public init(id: UUID = UUID(), timestamp: Date, from: String, to: String, batch: UUID? = nil) {
        self.id = id
        self.timestamp = timestamp
        self.from = from
        self.to = to
        self.batch = batch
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
}

/// Append-only JSONL log of renames/moves. One line per event:
///   `{"kind":"move","id":…,"timestamp":…,"from":…,"to":…}` (plus `"batch":…` when one run wrote it) and, after an
///   undo, `{"kind":"undo","id":…,"timestamp":…}`.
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

    @discardableResult
    public func append(from: URL, to: URL, at timestamp: Date = Date(), batch: UUID? = nil) throws -> UndoRecord {
        let record = UndoRecord(timestamp: timestamp, from: from.standardizedFileURL.path, to: to.standardizedFileURL.path,
                                batch: batch)
        try lock.withLock {
            try write(Line(kind: .move, id: record.id, timestamp: timestamp, from: record.from, to: record.to,
                           batch: batch))
        }
        return record
    }

    /// Moves that have not been undone, oldest first.
    public func records() throws -> [UndoRecord] {
        try lock.withLock { try state().active }
    }

    /// Puts the file back at `from`. Only when it is still at `to` and nothing exists at `from`.
    /// Returns the record so the caller can update the index (`to` → `from`).
    @discardableResult
    public func undo(id: UUID, at timestamp: Date = Date()) throws -> UndoRecord {
        try lock.withLock {
            let state = try state()
            if state.undone.contains(id) { throw UndoError.alreadyUndone(id) }
            guard let record = state.active.first(where: { $0.id == id }) else { throw UndoError.notFound(id) }
            try revert(record, moves: state.moves, at: timestamp)
            return record
        }
    }

    /// What `undo(ids:at:)` did. `restored` and `failed` are what happened on disk; `logError` is a problem with the
    /// log itself after files were already put back (an undo line not written, or the final flush), reported
    /// separately so the caller still updates the index for every restored file.
    public struct BatchUndo {
        public var restored: [UndoRecord]
        public var failed: [UUID]
        /// The first error writing or flushing undo lines; the files in `restored` are back either way. Such a record
        /// may still look undoable after a crash, and undoing it then fails without touching anything.
        public var logError: (any Error)?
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
            var result = BatchUndo(restored: [], failed: [], logError: nil)
            for id in ids {
                guard !done.contains(id), let record = active[id] else {
                    result.failed.append(id)
                    continue
                }
                do {
                    try moveBack(record, moves: state.moves)
                } catch {
                    result.failed.append(id)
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
        enum Kind: String, Codable { case move, undo }
        var kind: Kind
        var id: UUID
        var timestamp: Date
        var from: String?
        var to: String?
        var batch: UUID?  // absent in lines written before ticket 05, and in single moves
    }

    private func revert(_ record: UndoRecord, moves: [UndoRecord], at timestamp: Date) throws {
        try moveBack(record, moves: moves)
        try markUndone(record, at: timestamp, flush: true)
    }

    /// The no-replace move from `to` back to `from`; nothing is written to the log.
    private func moveBack(_ record: UndoRecord, moves: [UndoRecord]) throws {
        // A later move put another file at the same path (ours was deleted or moved away in between): the file
        // there now is not the one this record moved, so it must not be "put back".
        if let position = moves.firstIndex(where: { $0.id == record.id }),
           moves[(position + 1)...].contains(where: { $0.to == record.to }) {
            throw UndoError.fileNotAtDestination(record.to)
        }
        let fm = FileManager.default
        guard fm.fileExists(atPath: record.to) else { throw UndoError.fileNotAtDestination(record.to) }
        guard !fm.fileExists(atPath: record.from) else { throw UndoError.originalPathOccupied(record.from) }
        do {
            try organizer.move(URL(fileURLWithPath: record.to), to: URL(fileURLWithPath: record.from))
        } catch FileOrganizerError.destinationExists {
            throw UndoError.originalPathOccupied(record.from)  // appeared between the check and the rename
        }
    }

    private func markUndone(_ record: UndoRecord, at timestamp: Date, flush: Bool) throws {
        try write(Line(kind: .undo, id: record.id, timestamp: timestamp, from: nil, to: nil, batch: nil), flush: flush)
    }

    /// `moves`: every move in log order (undone ones included); `active`: those not undone.
    private func state() throws -> (active: [UndoRecord], undone: Set<UUID>, moves: [UndoRecord]) {
        guard let data = FileManager.default.contents(atPath: fileURL.path) else { return ([], [], []) }
        let decoder = Self.decoder
        var moves: [UndoRecord] = []
        var undone = Set<UUID>()
        for line in data.split(separator: UInt8(ascii: "\n")) {
            guard let entry = try? decoder.decode(Line.self, from: Data(line)) else { continue }
            switch entry.kind {
            case .move:
                if let from = entry.from, let to = entry.to {
                    moves.append(UndoRecord(id: entry.id, timestamp: entry.timestamp, from: from, to: to,
                                            batch: entry.batch))
                }
            case .undo:
                undone.insert(entry.id)
            }
        }
        return (moves.filter { !undone.contains($0.id) }, undone, moves)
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
