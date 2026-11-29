import Foundation

public enum ProcessingStatus: String, Codable, Sendable, CaseIterable {
    case pending, done, failed, skipped
    /// The file is in the Trash (clean-up, migration 5): `path` is its path there, `trashedFrom` where it was. Kept so
    /// Undo or Finder's Put Back brings the analysis back; every entry point that acts on a row requires `.done`, so
    /// a trashed row is absent from search, Recent, the counts, `lookup(byHash:)`, the text runner, Analyze Again and
    /// `recordOpened`. Stored as TEXT, so no schema change. An older build reads it as `.pending` (its fallback).
    case trashed
}

/// Where a row's on-device text recognition stands (`IndexedScreenshot.textStatus`; nil = never requested).
public enum TextStatus: String, Codable, Sendable, CaseIterable {
    /// Queued: the runner reads it (newest first, `ScreenshotIndex.newestPendingTextRow()`).
    case pending
    /// Read; the text is in `recognizedText`.
    case done
    /// Read, and the image has no text (`recognizedText` nil). Stored as `none`; not named `.none` in Swift, where
    /// `textStatus == .none` would compare against Optional's nil.
    case noText = "none"
    /// The read failed; `textError` says why.
    case failed
}

/// The text state a row had before "Read Text in Existing Screenshots…" queued it: what Stop puts back
/// (`IndexedScreenshot.textStatusBeforeRun`, column `text_status_before_run`). A row's `textStatus` NULL means "never
/// requested", so this is its own type: here nil means "not queued by a run".
public enum TextStatusBeforeRun: String, Codable, Sendable, CaseIterable {
    /// `textStatus` was nil (never requested): Stop sets it back to nil.
    case notRequested = "not_requested"
    /// `textStatus` was `.failed`: Stop sets it back to `.failed`. The reason stays in `textError` while the row is
    /// queued (a read writes over it), so it needs no copy.
    case failed
}

/// Whose title a row has (`IndexedScreenshot.titleSource`, migration 4; nil reads as `.model`).
public enum TitleSource: String, Codable, Sendable, CaseIterable {
    /// The model's title, or the original name when it was kept.
    case model
    /// A name the user typed (the toast's or the search window's Edit name). Analyze Again keeps it.
    case user
}

/// One row of the index.
public struct IndexedScreenshot: Equatable, Sendable {
    /// Assigned by the index; 0 for a row not yet saved.
    public var id: Int64
    /// Current absolute path.
    public var path: String
    public var originalFilename: String
    /// `ContentFingerprint` value.
    public var contentHash: String
    public var capturedAt: Date?
    public var processedAt: Date?
    public var title: String?
    public var titleConfidence: Double?
    public var sourceAppOrSite: String?
    public var contentType: ContentType?
    public var description: String?
    public var tags: [String]
    public var keyText: String?
    public var dateMentioned: String?
    public var producedBy: String?
    public var billedInputTokens: Int?
    public var status: ProcessingStatus
    public var lastError: String?
    /// Human-readable note, e.g. why the name was kept ("title confidence 0.31 < 0.5").
    public var note: String?
    /// The user put this file back to its original name with Undo: never process it again (migration 2).
    public var restoredByUndo: Bool
    /// The screenshot's text, read on the Mac (lines joined with "\n"); nil until read, or when it has none
    /// (migration 3). Never sent anywhere; never put in `textError`, `lastError`, `note` or a log.
    public var recognizedText: String?
    /// nil = never requested (rows indexed before migration 3 stay nil until the user asks).
    public var textStatus: TextStatus?
    /// The recognizer id plus its settings (e.g. `vision-r3-accurate-h1/96-lc0`), so a settings change can find
    /// rows to re-read.
    public var textRecognizedBy: String?
    /// Short reason for `textStatus == .failed` (e.g. "file missing"). Never contains recognized text. Kept while a
    /// failed row is queued again (`pending`), until the read writes over it.
    public var textError: String?
    /// Set while the row is `pending` because "Read Text in Existing Screenshots…" queued it: the state Stop puts
    /// back. nil for every other row, also a `pending` one queued by a new screenshot or by `requestText(id:)`.
    /// Cleared when the row is read, asked for (`requestText`), saved as a fresh entry, or put back.
    public var textStatusBeforeRun: TextStatusBeforeRun?
    /// Whether `title` is the model's or one the user typed (migration 4). nil = from before migration 4 and not
    /// renamed by the user then: read it as `.model`.
    public var titleSource: TitleSource?
    /// When the user last opened this screenshot in Shotkeeper (`ScreenshotIndex.recordOpened(id:at:)`, migration 5);
    /// nil = never, or before Shotkeeper recorded opens. A save keeps the later of the stored and the saved value
    /// unless the content hash changed (`ScreenshotIndex.columns`, `last_opened_at`).
    public var lastOpenedAt: Date?
    /// Where the file was before it was moved to the Trash: set only while `status == .trashed` (migration 5).
    public var trashedFrom: String?

    public init(id: Int64 = 0, path: String, originalFilename: String, contentHash: String, capturedAt: Date? = nil,
                processedAt: Date? = nil, title: String? = nil, titleConfidence: Double? = nil, sourceAppOrSite: String? = nil,
                contentType: ContentType? = nil, description: String? = nil, tags: [String] = [], keyText: String? = nil,
                dateMentioned: String? = nil, producedBy: String? = nil, billedInputTokens: Int? = nil,
                status: ProcessingStatus = .pending, lastError: String? = nil, note: String? = nil,
                restoredByUndo: Bool = false, recognizedText: String? = nil, textStatus: TextStatus? = nil,
                textRecognizedBy: String? = nil, textError: String? = nil,
                textStatusBeforeRun: TextStatusBeforeRun? = nil, titleSource: TitleSource? = nil,
                lastOpenedAt: Date? = nil, trashedFrom: String? = nil) {
        self.id = id
        self.path = path
        self.originalFilename = originalFilename
        self.contentHash = contentHash
        self.capturedAt = capturedAt
        self.processedAt = processedAt
        self.title = title
        self.titleConfidence = titleConfidence
        self.sourceAppOrSite = sourceAppOrSite
        self.contentType = contentType
        self.description = description
        self.tags = tags
        self.keyText = keyText
        self.dateMentioned = dateMentioned
        self.producedBy = producedBy
        self.billedInputTokens = billedInputTokens
        self.status = status
        self.lastError = lastError
        self.note = note
        self.restoredByUndo = restoredByUndo
        self.recognizedText = recognizedText
        self.textStatus = textStatus
        self.textRecognizedBy = textRecognizedBy
        self.textError = textError
        self.textStatusBeforeRun = textStatusBeforeRun
        self.titleSource = titleSource
        self.lastOpenedAt = lastOpenedAt
        self.trashedFrom = trashedFrom
    }

    /// `pending` because "Read Text in Existing Screenshots…" queued it, and not read yet: Stop puts it back.
    /// False for a row queued by a new screenshot's analysis. The index's SQL uses the same rule,
    /// `ScreenshotIndex.queuedByRunCondition`; change both together.
    public var isQueuedByReadExisting: Bool {
        textStatus == .pending && textStatusBeforeRun != nil
    }

    /// Copies the analysis fields in.
    public mutating func apply(_ analysis: ScreenshotAnalysis) {
        title = analysis.title
        titleConfidence = analysis.titleConfidence
        sourceAppOrSite = analysis.sourceAppOrSite
        contentType = analysis.contentType
        description = analysis.description
        tags = analysis.tags
        keyText = analysis.keyText
        dateMentioned = analysis.dateMentioned
        producedBy = analysis.producedBy
        billedInputTokens = analysis.billedInputTokens
    }
}

/// What one text recognition of a row found; written by
/// `ScreenshotIndex.setRecognizedText(_:recognizedBy:id:ifContentHash:ifPath:)`.
public enum TextRecognitionResult: Equatable, Sendable {
    /// The joined lines → `.done`.
    case text(String)
    /// The image has no text → `.noText`, `recognizedText` nil.
    case noText
    /// The read failed → `.failed`, `reason` in `textError`. A short reason ("file missing", an error code), never
    /// recognized text.
    case failed(reason: String)
}

/// What the search window asks the index for (see `ScreenshotIndex.search(_:limit:)`).
public struct ScreenshotQuery: Equatable, Sendable {
    /// Free text; empty = no text filter (recent first).
    public var text: String
    /// The selected type chip; nil = All.
    public var contentType: ContentType?
    /// Only these paths (a batch from the toast); nil = the whole index.
    public var paths: [String]?
    /// Only screenshots taken on these days (`COALESCE(captured_at, processed_at)`); nil = any time.
    public var date: DateFilter?
    /// Only screenshots from this app or site, in any spelling with the same `SourceKey`; nil = every source.
    public var source: SourceKey?

    public init(text: String = "", contentType: ContentType? = nil, paths: [String]? = nil, date: DateFilter? = nil,
                source: SourceKey? = nil) {
        self.text = text
        self.contentType = contentType
        self.paths = paths
        self.date = date
        self.source = source
    }
}

/// One page of search results plus the counts the footer shows ("6 of 214 screenshots").
public struct ScreenshotSearchResult: Equatable, Sendable {
    /// At most `limit` rows, best match (or newest) first.
    public var rows: [IndexedScreenshot]
    /// All rows matching the query (can exceed `rows.count`).
    public var matchCount: Int
    /// All analyzed (`done`) screenshots in the index.
    public var totalCount: Int

    public init(rows: [IndexedScreenshot], matchCount: Int, totalCount: Int) {
        self.rows = rows
        self.matchCount = matchCount
        self.totalCount = totalCount
    }
}

/// One change to a row of the index, published by `ScreenshotIndex.changes()` after it is committed.
public struct IndexChange: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        /// `save(_:)` added a row.
        case inserted
        /// Any write to an existing row: `save(_:)`, `updatePath(from:to:)`, `markRestoredByUndo(path:)`,
        /// `recordOpened(id:at:)`, `markTrashed(id:trashPath:)`, `markPutBack(trashPath:originalPath:)`, ...
        case updated
        /// The row is gone: `remove(id:)`, or a stale row that a path change replaced.
        case removed
    }

    public var kind: Kind
    /// The row id: stable for the life of the row, also across path changes.
    public var id: Int64
    /// The row's path after the change; for `.removed`, the path it had.
    public var path: String

    public init(_ kind: Kind, id: Int64, path: String) {
        self.kind = kind
        self.id = id
        self.path = path
    }
}

public struct IndexStats: Equatable, Sendable {
    public var count: Int
    public var done: Int
    public var failed: Int
    public var totalBilledInputTokens: Int
}

/// SQLite index of processed screenshots with FTS5 search. Thread-safe (one connection behind a lock).
public final class ScreenshotIndex: @unchecked Sendable {
    private let db: SQLiteDatabase
    private let lock = NSLock()
    /// `changes()` subscribers. Own lock: a stream's `onTermination` may run on any thread, also during a write.
    private let subscribersLock = NSLock()
    private var subscribers: [UUID: AsyncStream<IndexChange>.Continuation] = [:]

    /// Opens (creating if needed) the index at `fileURL` and migrates it. In WAL mode.
    public convenience init(fileURL: URL) throws {
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try self.init(path: fileURL.path)
    }

    /// In-memory index (tests, previews).
    public static func inMemory() throws -> ScreenshotIndex { try ScreenshotIndex(path: ":memory:") }

    init(path: String) throws {
        db = try SQLiteDatabase(path: path)
        try db.migrate(Self.migrations)
    }

    deinit {
        for continuation in subscribersLock.withLock({ subscribers.values }) { continuation.finish() }
    }

    public var schemaVersion: Int32 { (try? lock.withLock { try db.userVersion }) ?? 0 }

    /// Every committed row change from now on, in commit order, for as long as the caller iterates (unbounded
    /// buffer, so a slow subscriber misses nothing). Each call is an independent subscription. The stream finishes
    /// when the index is deallocated. A write that throws publishes nothing.
    ///
    /// The buffer has no limit: a stream that is held but not iterated keeps every change in memory. Iterate it, or
    /// drop it (or cancel the task iterating it), which ends the subscription.
    public func changes() -> AsyncStream<IndexChange> {
        let (stream, continuation) = AsyncStream.makeStream(of: IndexChange.self)
        let id = UUID()
        subscribersLock.withLock { subscribers[id] = continuation }
        continuation.onTermination = { [weak self] _ in self?.removeSubscriber(id) }
        return stream
    }

    /// Called with `lock` held, after the write committed, so subscribers see changes in commit order.
    private func publish(_ changes: [IndexChange]) {
        guard !changes.isEmpty else { return }
        for continuation in subscribersLock.withLock({ Array(subscribers.values) }) {
            for change in changes { continuation.yield(change) }
        }
    }

    private func removeSubscriber(_ id: UUID) {
        _ = subscribersLock.withLock { subscribers.removeValue(forKey: id) }
    }

    /// Live `changes()` subscriptions (tests check that a dropped or cancelled stream unsubscribes).
    var subscriberCount: Int { subscribersLock.withLock { subscribers.count } }

    /// Inserts, or updates the row with the same path. Returns the row id.
    /// Publishes `.inserted` or `.updated`; `.updated` also when the saved row equals the stored one (no diffing).
    @discardableResult
    public func save(_ entry: IndexedScreenshot) throws -> Int64 {
        try lock.withLock {
            var existed = false
            try db.query("SELECT 1 FROM screenshots WHERE path = ? LIMIT 1", [.text(entry.path)]) { _ in existed = true }
            var id: Int64 = 0
            try db.query(Self.upsertSQL, Self.columns.map { $0.bind(entry) }) { id = $0.int64(0) }
            publish([IndexChange(existed ? .updated : .inserted, id: id, path: entry.path)])
            return id
        }
    }

    /// After a rename/move/undo. Returns false when no row had `oldPath`.
    /// A row already at `newPath` is stale (its file was deleted or moved away, since our file now lives there) and is
    /// replaced; without that the UNIQUE path would make the update fail after the file was already moved.
    @discardableResult
    public func updatePath(from oldPath: String, to newPath: String) throws -> Bool {
        try lock.withLock {
            var changes: [IndexChange] = []
            let updated = try db.transaction {
                var id: Int64?
                try db.query("SELECT id FROM screenshots WHERE path = ? LIMIT 1", [.text(oldPath)]) { id = $0.int64(0) }
                guard let id else { return false }
                if oldPath == newPath { return true }
                try db.query("DELETE FROM screenshots WHERE path = ? RETURNING id", [.text(newPath)]) {
                    changes.append(IndexChange(.removed, id: $0.int64(0), path: newPath))
                }
                try db.run("UPDATE screenshots SET path = ? WHERE id = ?", [.text(newPath), .int(id)])
                guard db.changes > 0 else { return false }
                changes.append(IndexChange(.updated, id: id, path: newPath))
                return true
            }
            publish(changes)
            return updated
        }
    }

    /// `updatePath(from:to:)` for row `id` only, and only while that row still has `oldPath`: the check and the
    /// update are one transaction. Analyze Again uses it when its write conflicts after it moved the file, so the row
    /// follows the file without a lookup-then-update gap in which another action could move the row (review of
    /// PR #45). Returns false, writing nothing, when the row is gone or has another path.
    @discardableResult
    public func updatePath(id: Int64, from oldPath: String, to newPath: String) throws -> Bool {
        try lock.withLock {
            var changes: [IndexChange] = []
            let updated = try db.transaction {
                var found = false
                try db.query("SELECT 1 FROM screenshots WHERE id = ? AND path = ? LIMIT 1",
                             [.int(id), .text(oldPath)]) { _ in found = true }
                guard found else { return false }
                if oldPath == newPath { return true }
                try db.query("DELETE FROM screenshots WHERE path = ? AND id != ? RETURNING id",
                             [.text(newPath), .int(id)]) {
                    changes.append(IndexChange(.removed, id: $0.int64(0), path: newPath))
                }
                try db.run("UPDATE screenshots SET path = ? WHERE id = ?", [.text(newPath), .int(id)])
                changes.append(IndexChange(.updated, id: id, path: newPath))
                return true
            }
            publish(changes)
            return updated
        }
    }

    /// The row with this id, wherever its file is now (ids are stable across renames and moves).
    public func lookup(id: Int64) throws -> IndexedScreenshot? {
        try select("WHERE id = ? LIMIT 1", [.int(id)]).first
    }

    public func lookup(byPath path: String) throws -> IndexedScreenshot? {
        try select("WHERE path = ? LIMIT 1", [.text(path)]).first
    }

    /// Most recently processed row with this fingerprint, trashed rows left out: a fresh copy of a screenshot whose
    /// file is in the Trash is analyzed as new, not skipped as `.alreadyIndexed` (clean-up spec, "Index schema").
    public func lookup(byHash hash: String) throws -> IndexedScreenshot? {
        try select("WHERE content_hash = ? AND status != ? ORDER BY COALESCE(processed_at, 0) DESC, id DESC LIMIT 1",
                   [.text(hash), .text(ProcessingStatus.trashed.rawValue)]).first
    }

    public func recent(limit: Int = 50) throws -> [IndexedScreenshot] {
        try select("ORDER BY COALESCE(processed_at, captured_at, 0) DESC, id DESC LIMIT ?", [.int(Int64(limit))])
    }

    /// The newest `done` rows, most recently processed first (the menu's "Recent" list).
    public func recentProcessed(limit: Int = 5) throws -> [IndexedScreenshot] {
        try select("WHERE status = 'done' ORDER BY COALESCE(processed_at, captured_at, 0) DESC, id DESC LIMIT ?",
                   [.int(Int64(limit))])
    }

    /// Flags the row at `path` as restored by Undo. Returns false when no row has that path.
    @discardableResult
    public func markRestoredByUndo(path: String) throws -> Bool {
        try lock.withLock {
            var changes: [IndexChange] = []
            try db.query("UPDATE screenshots SET restored_by_undo = 1 WHERE path = ? RETURNING id", [.text(path)]) {
                changes.append(IndexChange(.updated, id: $0.int64(0), path: path))
            }
            publish(changes)
            return !changes.isEmpty
        }
    }

    /// A manual rename's title write (`ScreenshotProcessor.rename`): sets the row at `path` to `title` and `source`,
    /// and appends `note` to its note ("a; b"; a nil `note` leaves the note as it is), in one statement. Not a
    /// read-modify-`save`: a text read or a Stop of "Read Text in Existing Screenshots…" between the read and the save
    /// would be undone by writing the old text columns back. A typed name passes `.user` and `renamedByUserNote`
    /// (migration 4's backfill finds `"; renamed by the user"` at the end of a note: keep that form); "Use This Name"
    /// passes the model's title, `.model` and nil. Returns false when no row has that path; publishes `.updated`
    /// otherwise.
    @discardableResult
    public func recordTitle(path: String, title: String, source: TitleSource, note: String?) throws -> Bool {
        try lock.withLock {
            var changes: [IndexChange] = []
            let note: SQLiteValue = .optional(note)
            try db.query("""
                UPDATE screenshots SET title = ?, title_source = ?,
                    note = CASE WHEN ? IS NULL THEN note WHEN note IS NULL THEN ? ELSE note || '; ' || ? END
                WHERE path = ? RETURNING id
                """, [.text(title), .text(source.rawValue), note, note, note, .text(path)]) {
                changes.append(IndexChange(.updated, id: $0.int64(0), path: path))
            }
            publish(changes)
            return !changes.isEmpty
        }
    }

    /// A manual rename's index write when the file moved (`ScreenshotProcessor.rename`): the row at `oldPath` gets
    /// `newPath`, `title`, `source` and `note` (appended as in `recordTitle`) in ONE transaction, so a search can never
    /// read the new path with the old title (wave 2 ticket 07 open item, fixed in ticket 08: a refresh between two
    /// writes cleared the pending rename and lost the "no longer matches" line). A stale row already at `newPath` is
    /// replaced, as `updatePath` does. Returns false when no row had `oldPath`. Publishes the replaced row's
    /// `.removed` and one `.updated` for the row.
    @discardableResult
    public func recordRename(from oldPath: String, to newPath: String, title: String, source: TitleSource,
                             note: String?) throws -> Bool {
        try lock.withLock {
            var changes: [IndexChange] = []
            let updated = try db.transaction {
                var id: Int64?
                try db.query("SELECT id FROM screenshots WHERE path = ? LIMIT 1", [.text(oldPath)]) { id = $0.int64(0) }
                guard let id else { return false }
                if oldPath != newPath {
                    try db.query("DELETE FROM screenshots WHERE path = ? RETURNING id", [.text(newPath)]) {
                        changes.append(IndexChange(.removed, id: $0.int64(0), path: newPath))
                    }
                }
                let note: SQLiteValue = .optional(note)
                try db.run("""
                    UPDATE screenshots SET path = ?, title = ?, title_source = ?,
                        note = CASE WHEN ? IS NULL THEN note WHEN note IS NULL THEN ? ELSE note || '; ' || ? END
                    WHERE id = ?
                    """, [.text(newPath), .text(title), .text(source.rawValue), note, note, note, .int(id)])
                guard db.changes > 0 else { return false }
                changes.append(IndexChange(.updated, id: id, path: newPath))
                return true
            }
            publish(changes)
            return updated
        }
    }

    // MARK: Clean-up (wave 4): opens and the Trash

    /// The user opened row `id` in Shotkeeper at `date`: sets `last_opened_at` to the later of the stored value and
    /// `date`. Only a `done` row (a trashed, pending, failed or skipped one is left alone). Returns whether the row was
    /// a `done` row and publishes `.updated` then, even when the stored date was already later and stays.
    @discardableResult
    public func recordOpened(id: Int64, at date: Date) throws -> Bool {
        try lock.withLock {
            var changes: [IndexChange] = []
            try db.query("""
                UPDATE screenshots SET last_opened_at = MAX(COALESCE(last_opened_at, ?), ?)
                WHERE id = ? AND status = ? RETURNING path
                """, [.optional(date), .optional(date), .int(id), .text(ProcessingStatus.done.rawValue)]) {
                changes.append(IndexChange(.updated, id: id, path: $0.text(0) ?? ""))
            }
            publish(changes)
            return !changes.isEmpty
        }
    }

    /// Row `id`'s file was moved to the Trash at `trashPath`: in one statement, `trashed_from` = its path, `path` =
    /// `trashPath`, `status` = `trashed`. Only a `done` row; returns false, writing nothing, otherwise (gone, or not
    /// `done`). A stale row already at `trashPath` (its file left the Trash, e.g. by Finder's Put Back, before
    /// reconcile ran) is replaced, as `updatePath` does: the file there now is this one. Publishes that row's
    /// `.removed`, then `.updated`.
    @discardableResult
    public func markTrashed(id: Int64, trashPath: String) throws -> Bool {
        try lock.withLock {
            var changes: [IndexChange] = []
            let updated = try db.transaction {
                var found = false
                try db.query("SELECT 1 FROM screenshots WHERE id = ? AND status = ? LIMIT 1",
                             [.int(id), .text(ProcessingStatus.done.rawValue)]) { _ in found = true }
                guard found else { return false }
                try db.query("DELETE FROM screenshots WHERE path = ? AND id != ? RETURNING id",
                             [.text(trashPath), .int(id)]) {
                    changes.append(IndexChange(.removed, id: $0.int64(0), path: trashPath))
                }
                try db.run("UPDATE screenshots SET trashed_from = path, path = ?, status = ? WHERE id = ?",
                           [.text(trashPath), .text(ProcessingStatus.trashed.rawValue), .int(id)])
                changes.append(IndexChange(.updated, id: id, path: trashPath))
                return true
            }
            publish(changes)
            return updated
        }
    }

    /// The trashed row at `trashPath` is back at `originalPath` (Undo, or Finder's Put Back seen by `process` or
    /// reconcile): `status` = `done`, `path` = `originalPath`, `trashed_from` cleared, in one transaction. Call it after
    /// the file is at `originalPath` and the caller has checked it is this row's file (hash, or Finder's "keep both"
    /// name): a stale row already there is replaced, as `updatePath` does, so a wrong call would drop the row of a
    /// file that took that name (review of PR 50). Returns false,
    /// writing nothing, when no trashed row has `trashPath`. Publishes the stale row's `.removed`, then `.updated`.
    @discardableResult
    public func markPutBack(trashPath: String, originalPath: String) throws -> Bool {
        try lock.withLock {
            var changes: [IndexChange] = []
            let updated = try db.transaction {
                var id: Int64?
                try db.query("SELECT id FROM screenshots WHERE path = ? AND status = ? LIMIT 1",
                             [.text(trashPath), .text(ProcessingStatus.trashed.rawValue)]) { id = $0.int64(0) }
                guard let id else { return false }
                try db.query("DELETE FROM screenshots WHERE path = ? AND id != ? RETURNING id",
                             [.text(originalPath), .int(id)]) {
                    changes.append(IndexChange(.removed, id: $0.int64(0), path: originalPath))
                }
                try db.run("UPDATE screenshots SET path = ?, status = ?, trashed_from = NULL WHERE id = ?",
                           [.text(originalPath), .text(ProcessingStatus.done.rawValue), .int(id)])
                changes.append(IndexChange(.updated, id: id, path: originalPath))
                return true
            }
            publish(changes)
            return updated
        }
    }

    /// Deletes row `id` from the index. Index data only: never touches a file. Returns false when there is no such
    /// row; publishes `.removed` otherwise. Internal (final review of PR 65): reconcile uses the conditional
    /// `remove(id:ifTrashedAt:)`, so a row put back meanwhile is never dropped; only tests call this one.
    @discardableResult
    func remove(id: Int64) throws -> Bool {
        try lock.withLock {
            var changes: [IndexChange] = []
            try db.query("DELETE FROM screenshots WHERE id = ? RETURNING path", [.int(id)]) {
                changes.append(IndexChange(.removed, id: id, path: $0.text(0) ?? ""))
            }
            publish(changes)
            return !changes.isEmpty
        }
    }

    /// Reconcile's removal (clean-up ticket 09): deletes row `id` only while it is still `trashed` at `trashPath`, in
    /// one statement, so a row that Undo, Finder's Put Back (`process`) or another reconcile put back after the caller
    /// read it is never dropped. Index data only. Returns false when no row matched; publishes `.removed` otherwise.
    @discardableResult
    public func remove(id: Int64, ifTrashedAt trashPath: String) throws -> Bool {
        try lock.withLock {
            var changes: [IndexChange] = []
            try db.query("DELETE FROM screenshots WHERE id = ? AND path = ? AND status = ? RETURNING path",
                         [.int(id), .text(trashPath), .text(ProcessingStatus.trashed.rawValue)]) {
                changes.append(IndexChange(.removed, id: id, path: $0.text(0) ?? trashPath))
            }
            publish(changes)
            return !changes.isEmpty
        }
    }

    /// Whether any row is `trashed` (the put-back rule in `process` reads a file's fingerprint only then). Answered
    /// from the partial index `screenshots_trashed_from` (migration 6), which holds only trashed rows, so it costs
    /// next to nothing per processed file. Reads only.
    func hasTrashedRows() throws -> Bool {
        var found = false
        try lock.withLock { try db.query(Self.anyTrashedQuery, []) { _ in found = true } }
        return found
    }

    /// `hasTrashedRows()`'s query. `status` is a literal, not a parameter: SQLite uses a partial index only when the
    /// query's WHERE contains the index's own (https://www.sqlite.org/partialindex.html, §2).
    static let anyTrashedQuery = "SELECT 1 FROM screenshots WHERE status = 'trashed' LIMIT 1"

    /// `trashed` rows with fingerprint `hash`, whatever folder they came from, newest first (the put-back rule in
    /// `process`; final review of PR 65: a file dragged out of the Trash into another folder is still a put-back).
    /// On the `content_hash` index. Reads only.
    func trashedRows(withHash hash: String) throws -> [IndexedScreenshot] {
        try select("WHERE content_hash = ? AND status = 'trashed' ORDER BY id DESC", [.text(hash)])
    }

    /// Columns Analyze Again writes (`saveAnalyzedAgain`): the analysis, its bookkeeping and the fingerprint. Not the
    /// text columns (the text runner's and "Read Text in Existing Screenshots…"'s), not `title_source` or
    /// `restored_by_undo` (Edit name's, Use This Name's and Undo's), not `original_filename` or `captured_at`, not
    /// `last_opened_at` or `trashed_from` (clean-up's).
    static let analyzedAgainColumns: Set<String> = [
        "content_hash", "processed_at", "title", "title_confidence", "source_app_or_site", "content_type",
        "description", "tags", "key_text", "date_mentioned", "produced_by", "billed_input_tokens", "status",
        "last_error", "note",
    ]

    /// Analyze Again's write (`ScreenshotProcessor.reanalyze`), conditional like the text runner's: writes `entry`'s
    /// `analyzedAgainColumns` (plus `text_status = pending` and a cleared `text_status_before_run` when the content
    /// hash changed) and moves the row to `entry.path`, in one transaction, only if row `read.id` still has what the
    /// re-analysis read and decided on: the same `path`, `content_hash`, `title`, `title_source` (nil = `model`) and
    /// `restored_by_undo`, and `status = done`. Returns false and writes nothing otherwise: a sort, a Stop's or an
    /// Undo's move, an Edit name, a Use This Name or a `process` run got there first (review open item, ticket 08).
    /// A text read or a "Read Text in Existing Screenshots…" Stop meanwhile is not a conflict: those columns are not
    /// written, so neither is undone.
    ///
    /// A stale row already at `entry.path` (when it differs) is replaced, as `updatePath` does. Publishes `.updated`
    /// (and the stale row's `.removed`) only when it wrote.
    @discardableResult
    public func saveAnalyzedAgain(_ entry: IndexedScreenshot, ifUnchangedSince read: IndexedScreenshot) throws -> Bool {
        let hashChanged = entry.contentHash != read.contentHash
        let columns = Self.columns.filter { Self.analyzedAgainColumns.contains($0.name) }
        var assignments = columns.map { "\($0.name) = ?" } + ["path = ?"]
        var bindings = columns.map { $0.bind(entry) } + [.text(entry.path)]
        if hashChanged {
            assignments += ["text_status = ?", "text_status_before_run = NULL"]
            bindings.append(.text(TextStatus.pending.rawValue))
        }
        let condition: [SQLiteValue] = [
            .int(read.id), .text(read.path), .text(read.contentHash), .optional(read.title),
            .text((read.titleSource ?? .model).rawValue), .int(read.restoredByUndo ? 1 : 0),
            .text(ProcessingStatus.done.rawValue),
        ]
        return try lock.withLock {
            var changes: [IndexChange] = []
            let wrote = try db.transaction {
                var unchanged = false
                try db.query("""
                    SELECT 1 FROM screenshots WHERE id = ? AND path = ? AND content_hash = ? AND title IS ?
                        AND COALESCE(title_source, 'model') = ? AND restored_by_undo = ? AND status = ?
                    """, condition) { _ in unchanged = true }
                guard unchanged else { return false }
                if entry.path != read.path {
                    try db.query("DELETE FROM screenshots WHERE path = ? AND id != ? RETURNING id",
                                 [.text(entry.path), .int(read.id)]) {
                        changes.append(IndexChange(.removed, id: $0.int64(0), path: entry.path))
                    }
                }
                try db.run("UPDATE screenshots SET \(assignments.joined(separator: ", ")) WHERE id = ?",
                           bindings + [.int(read.id)])
                changes.append(IndexChange(.updated, id: read.id, path: entry.path))
                return true
            }
            publish(changes)
            return wrote
        }
    }

    /// The note a manual rename adds.
    static let renamedByUserNote = "renamed by the user"

    /// The conditional text write (spec "Text recognition: when it runs"): sets the text columns of row `id` only if
    /// its `content_hash` still equals `contentHash` (the one read before recognizing), its `path` still equals `path`
    /// (the file that was read) and its `textStatus` is still `.pending`. Returns whether it applied; publishes
    /// `.updated` only then. A stale hash means the file changed during the read and the processor saved the row
    /// again, so the late result is dropped (story 45). A changed path means the file was renamed or moved back by
    /// Undo during the read: a "file missing" or Vision error from the old path must not stick, so the row stays
    /// `pending` and is read again at its new path.
    ///
    /// Sets `textStatus` from `result` (`.done`, `.noText`, `.failed`), `recognizedText` (nil unless `.text`),
    /// `textError` (nil unless `.failed`) and `textRecognizedBy`, and clears `textStatusBeforeRun` (the row is read,
    /// so it is no longer a run's to put back); nothing else, so the analysis and `status` stay.
    /// Privacy: the recognized text goes only into `recognized_text`. A failure reason must never contain it, and
    /// nothing here logs it.
    @discardableResult
    public func setRecognizedText(_ result: TextRecognitionResult, recognizedBy: String, id: Int64,
                                  ifContentHash contentHash: String, ifPath path: String) throws -> Bool {
        let (status, text, error): (TextStatus, String?, String?) = switch result {
        case .text(let text): (.done, text, nil)
        case .noText: (.noText, nil, nil)
        case .failed(let reason): (.failed, nil, reason)
        }
        return try lock.withLock {
            var changes: [IndexChange] = []
            try db.query("""
                UPDATE screenshots SET text_status = ?, recognized_text = ?, text_error = ?, text_recognized_by = ?,
                    text_status_before_run = NULL
                WHERE id = ? AND content_hash = ? AND path = ? AND text_status = ? RETURNING path
                """, [.text(status.rawValue), .optional(text), .optional(error), .text(recognizedBy), .int(id),
                      .text(contentHash), .text(path), .text(TextStatus.pending.rawValue)]) {
                changes.append(IndexChange(.updated, id: id, path: $0.text(0) ?? ""))
            }
            publish(changes)
            return !changes.isEmpty
        }
    }

    /// Queues row `id` for reading on request (ticket 07: Copy Text on a never-read row, "Read text again"): sets
    /// `textStatus` to `.pending` if the row is analyzed (`done`) and was never read (NULL) or `failed`. A row already
    /// `pending` stays so; if "Read Text in Existing Screenshots…" queued it, it leaves that run (`textStatusBeforeRun`
    /// cleared), so Stop no longer puts back a row the user asked for (ticket 08). `textError` is kept until the read
    /// writes over it. Returns whether the row is `pending` now; publishes `.updated` only when it changed the row, so
    /// an open search shows "Reading text…" and the run counts the row out.
    @discardableResult
    public func requestText(id: Int64) throws -> Bool {
        try lock.withLock {
            var changes: [IndexChange] = []
            try db.query("""
                UPDATE screenshots SET text_status = ?, text_status_before_run = NULL
                WHERE id = ? AND status = ?
                    AND (text_status IS NULL OR text_status = ? OR \(Self.queuedByRunCondition))
                RETURNING path
                """, [.text(TextStatus.pending.rawValue), .int(id), .text(ProcessingStatus.done.rawValue),
                      .text(TextStatus.failed.rawValue)] + Self.queuedByRunBindings) {
                changes.append(IndexChange(.updated, id: id, path: $0.text(0) ?? ""))
            }
            publish(changes)
            if !changes.isEmpty { return true }
            var pending = false
            try db.query("SELECT 1 FROM screenshots WHERE id = ? AND text_status = ?",
                         [.int(id), .text(TextStatus.pending.rawValue)]) { _ in pending = true }
            return pending
        }
    }

    /// Row `id` while its `textStatus` is `.pending`; nil otherwise (read meanwhile, gone, or never queued).
    public func pendingTextRow(id: Int64) throws -> IndexedScreenshot? {
        try select("WHERE id = ? AND text_status = ?", [.int(id), .text(TextStatus.pending.rawValue)]).first
    }

    /// The text runner's next row: the newest with `textStatus == .pending`, by `COALESCE(captured_at, processed_at)`
    /// (when it was taken, else when it was processed), then newest id. Nil when nothing waits.
    /// Trashed rows are skipped (their file is in the Trash; clean-up spec, "Index schema").
    public func newestPendingTextRow() throws -> IndexedScreenshot? {
        try select("""
            WHERE text_status = ? AND status != ? ORDER BY \(Self.takenAt("screenshots")) DESC, id DESC LIMIT 1
            """, [.text(TextStatus.pending.rawValue), .text(ProcessingStatus.trashed.rawValue)]).first
    }

    // MARK: Read Text in Existing Screenshots (wave 1 ticket 08)

    /// The rows "Read Text in Existing Screenshots…" would read (spec "Existing rows on request"): analyzed (`done`)
    /// rows whose text was never requested (`textStatus` nil) or could not be read (`.failed`).
    public func existingTextToReadCount() throws -> Int {
        try lock.withLock {
            var count = 0
            try db.query("SELECT COUNT(*) FROM screenshots WHERE \(Self.existingTextToReadCondition)",
                         Self.existingTextToReadBindings) {
                count = Int($0.int64(0))
            }
            return count
        }
    }

    /// Marks the rows `existingTextToReadCount()` counts `pending`, so the text runner reads them (newest first, like
    /// every `pending` row). Returns their ids; publishes `.updated` for each (that wakes the runner).
    ///
    /// The state to go back to on Stop is kept in the row, so it survives a quit: `text_status_before_run` is
    /// `not_requested` or `failed` (`TextStatusBeforeRun`); a failed row keeps its reason in `text_error`.
    /// `text_recognized_by` is left as it was. The runner's conditional write clears the column when the row is read,
    /// `requestText(id:)` when the user asks for the row, and the processor's fresh entry for a re-analyzed file; such
    /// rows stay `pending` on Stop.
    @discardableResult
    public func queueExistingForText() throws -> [Int64] {
        try lock.withLock {
            var changes: [IndexChange] = []
            try db.query("""
                UPDATE screenshots SET text_status = ?,
                    text_status_before_run = CASE WHEN text_status IS NULL THEN ? ELSE ? END
                WHERE \(Self.existingTextToReadCondition) RETURNING id, path
                """, [.text(TextStatus.pending.rawValue), .text(TextStatusBeforeRun.notRequested.rawValue),
                      .text(TextStatusBeforeRun.failed.rawValue)] + Self.existingTextToReadBindings) {
                changes.append(IndexChange(.updated, id: $0.int64(0), path: $0.text(1) ?? ""))
            }
            publish(changes)
            return changes.map(\.id)
        }
    }

    /// Stop: rows still `pending` from `queueExistingForText()` go back to never requested (nil, no reason) or
    /// `.failed` with the reason they kept. Rows already read, rows the user asked for, and rows queued by new
    /// screenshots are not touched. Returns their ids; publishes `.updated` for each. A read in progress for one of
    /// them is then refused by the conditional write.
    @discardableResult
    public func unqueueExistingText() throws -> [Int64] {
        try lock.withLock {
            var changes: [IndexChange] = []
            try db.query("""
                UPDATE screenshots SET
                    text_status = CASE WHEN text_status_before_run = ? THEN ? ELSE NULL END,
                    text_error = CASE WHEN text_status_before_run = ? THEN text_error ELSE NULL END,
                    text_status_before_run = NULL
                WHERE \(Self.queuedByRunCondition) RETURNING id, path
                """, [.text(TextStatusBeforeRun.failed.rawValue), .text(TextStatus.failed.rawValue),
                      .text(TextStatusBeforeRun.failed.rawValue)] + Self.queuedByRunBindings) {
                changes.append(IndexChange(.updated, id: $0.int64(0), path: $0.text(1) ?? ""))
            }
            publish(changes)
            return changes.map(\.id)
        }
    }

    /// Ids of the rows still `pending` from `queueExistingForText()` (a run to continue after a relaunch).
    public func queuedExistingTextIDs() throws -> [Int64] {
        try lock.withLock {
            var ids: [Int64] = []
            try db.query("SELECT id FROM screenshots WHERE \(Self.queuedByRunCondition)", Self.queuedByRunBindings) {
                ids.append($0.int64(0))
            }
            return ids
        }
    }

    /// The rows "Read Text in Existing Screenshots…" reads; bind `existingTextToReadBindings` for its `?`s.
    private static let existingTextToReadCondition = "status = ? AND (text_status IS NULL OR text_status = ?)"
    private static var existingTextToReadBindings: [SQLiteValue] {
        [.text(ProcessingStatus.done.rawValue), .text(TextStatus.failed.rawValue)]
    }

    /// The one SQL copy of the "queued by a run" rule: `pending` because "Read Text in Existing Screenshots…" queued it,
    /// and not read yet (`IndexedScreenshot.isQueuedByReadExisting` on a loaded row). Bind `queuedByRunBindings` for
    /// its `?`.
    private static let queuedByRunCondition = "(text_status = ? AND text_status_before_run IS NOT NULL)"
    private static var queuedByRunBindings: [SQLiteValue] { [.text(TextStatus.pending.rawValue)] }

    /// E.g. pending/failed rows to re-enqueue at launch.
    public func entries(withStatus status: ProcessingStatus, limit: Int = 500) throws -> [IndexedScreenshot] {
        try select("WHERE status = ? ORDER BY id LIMIT ?", [.text(status.rawValue), .int(Int64(limit))])
    }

    /// Free-text search. Each term is prefix-matched and all terms must match (AND), each in any FTS column, the
    /// recognized text included. Ranked by bm25 with title > tags > description > source > key text > recognized text
    /// (`ftsColumns`). An empty (or punctuation-only) query returns `recent(limit:)`.
    public func search(_ text: String, limit: Int = 50) throws -> [IndexedScreenshot] {
        guard let match = Self.ftsQuery(text) else { return try recent(limit: limit) }
        return try lock.withLock {
            var rows: [IndexedScreenshot] = []
            try db.query("""
                SELECT \(Self.selectColumns("s")) FROM screenshots_fts
                JOIN screenshots s ON s.id = screenshots_fts.rowid
                WHERE screenshots_fts MATCH ?
                ORDER BY bm25(screenshots_fts, \(Self.bm25Weights)), s.id DESC
                LIMIT ?
                """, [.text(match), .int(Int64(limit))]) { rows.append(Self.row($0)) }
            return rows
        }
    }

    /// The search window's query: free text (same rules as `search(_:limit:)`), an optional content-type chip, an
    /// optional set of paths (a batch from the toast's "View in Search"), an optional date filter and an optional
    /// source, all combined with AND. Only `done` rows (analyzed screenshots) are considered, so `totalCount` matches the menu's
    /// "214 screenshots in the index". The date filter is resolved here, against `now` and `calendar`, so "today" is
    /// today on every call (spec story 5).
    /// The source is resolved to the raw spellings in the index with that key; a key with no rows left finds nothing.
    /// Text → bm25 rank; no text → most recently processed first, or with a date or source filter newest taken first
    /// (the date the rows show, so the list and its labels agree).
    public func search(_ query: ScreenshotQuery, limit: Int = 50, now: Date = Date(),
                       calendar: Calendar = .current) throws -> ScreenshotSearchResult {
        try lock.withLock {
            let spellings = try query.source.map(sourceSpellings) ?? []
            let sql = Self.searchSQL(query, sourceSpellings: spellings, now: now, calendar: calendar)
            var result = ScreenshotSearchResult(rows: [], matchCount: 0, totalCount: 0)
            try db.query(sql.select, sql.bindings + [.int(Int64(max(0, limit)))]) { result.rows.append(Self.row($0)) }
            try db.query(sql.count, sql.bindings) { result.matchCount = Int($0.int64(0)) }
            try db.query("SELECT COUNT(*) FROM screenshots WHERE status = 'done'") { result.totalCount = Int($0.int64(0)) }
            return result
        }
    }

    /// The raw `source_app_or_site` values whose `SourceKey` is `key` (any status, so a row analyzed later still
    /// matches). Reads only the `screenshots_source_app_or_site` index. Call with the lock held.
    private func sourceSpellings(_ key: SourceKey) throws -> [String] {
        var spellings: [String] = []
        try db.query("SELECT DISTINCT source_app_or_site FROM screenshots WHERE source_app_or_site IS NOT NULL") {
            if let raw = $0.text(0), SourceKey(raw) == key { spellings.append(raw) }
        }
        return spellings
    }

    /// The statements `search(_:limit:now:calendar:)` runs: `select` ends in `LIMIT ?` (bind the limit after
    /// `bindings`), `count` takes `bindings` alone. `sourceSpellings` are the raw values `query.source` stands for.
    /// Internal so a test can check their query plan.
    static func searchSQL(_ query: ScreenshotQuery, sourceSpellings: [String] = [], now: Date,
                          calendar: Calendar) -> (select: String, count: String, bindings: [SQLiteValue]) {
        var conditions = ["s.status = 'done'"]
        var bindings: [SQLiteValue] = []
        let match = ftsQuery(query.text)
        if let match {
            conditions.append("screenshots_fts MATCH ?")
            bindings.append(.text(match))
        }
        if let type = query.contentType {
            conditions.append("s.content_type = ?")
            bindings.append(.text(type.rawValue))
        }
        if let paths = query.paths {
            // One JSON-array binding instead of one `?` per path: a batch can hold hundreds of files.
            // json_each: https://www.sqlite.org/json1.html#jeach (built into SQLite since 3.38).
            conditions.append("s.path IN (SELECT value FROM json_each(?))")
            bindings.append(.text(jsonArray(paths)))
        }
        if query.source != nil {
            // The spellings of the chosen source, the same pattern as the batch paths (spec "Filtering by source").
            conditions.append("s.source_app_or_site IN (SELECT value FROM json_each(?))")
            bindings.append(.text(jsonArray(sourceSpellings)))
        }
        if let date = query.date {
            // The date the result row and the preview's "Taken" show (`SearchResultItem.date`). The same expression
            // as the `screenshots_taken_at` index (migration 3), so SQLite can use it.
            let days = date.interval(now: now, calendar: calendar)
            conditions.append("\(takenAt()) >= ? AND \(takenAt()) < ?")
            bindings += [.optional(days.lowerBound), .optional(days.upperBound)]
        }
        let from = match == nil
            ? "FROM screenshots s"
            : "FROM screenshots_fts JOIN screenshots s ON s.id = screenshots_fts.rowid"
        let whereClause = "WHERE " + conditions.joined(separator: " AND ")
        let order = match != nil ? "ORDER BY bm25(screenshots_fts, \(bm25Weights)), s.id DESC"
            : query.date != nil || query.source != nil ? "ORDER BY \(takenAt()) DESC, s.id DESC"
            : "ORDER BY COALESCE(s.processed_at, s.captured_at, 0) DESC, s.id DESC"
        return ("SELECT \(selectColumns("s")) \(from) \(whereClause) \(order) LIMIT ?",
                "SELECT COUNT(*) \(from) \(whereClause)", bindings)
    }

    /// A JSON array of strings: the `tags` column and the `json_each` bindings.
    private static func jsonArray(_ values: [String]) -> String {
        (try? JSONEncoder().encode(values)).flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
    }

    /// When a screenshot was taken, else when it was processed: what the date filter, the result rows and the text
    /// runner's order use. `alias` is the table name or alias the columns are qualified with.
    private static func takenAt(_ alias: String = "s") -> String {
        "COALESCE(\(alias).captured_at, \(alias).processed_at)"
    }

    /// The source list for the source filter: one `SourceFacet` per `SourceKey` over all analyzed (`done`) rows,
    /// highest count first, then by name. Rows without a source are left out. Counts cover the whole index, not a query
    /// (wave 1 spec, "Filter model"). Groups by raw value in SQL, then merges the groups by key in Swift.
    public func sources() throws -> [SourceFacet] {
        try lock.withLock {
            var spellings: [(raw: String, count: Int)] = []
            try db.query("""
                SELECT source_app_or_site, COUNT(*) FROM screenshots
                WHERE status = 'done' AND source_app_or_site IS NOT NULL GROUP BY source_app_or_site
                """) { spellings.append(($0.text(0) ?? "", Int($0.int64(1)))) }
            return SourceFacet.merge(spellings)
        }
    }

    public func stats() throws -> IndexStats {
        try lock.withLock {
            var stats = IndexStats(count: 0, done: 0, failed: 0, totalBilledInputTokens: 0)
            try db.query("""
                SELECT COUNT(*), COALESCE(SUM(status = 'done'), 0), COALESCE(SUM(status = 'failed'), 0),
                       COALESCE(SUM(billed_input_tokens), 0) FROM screenshots
                """) {
                stats = IndexStats(count: Int($0.int64(0)), done: Int($0.int64(1)), failed: Int($0.int64(2)),
                                   totalBilledInputTokens: Int($0.int64(3)))
            }
            return stats
        }
    }

    /// Builds a safe FTS5 MATCH expression: every whitespace-separated term becomes a quoted string (quotes doubled)
    /// with a prefix `*`, joined by AND. Terms without any letter or digit are dropped. Nil when nothing is left.
    /// FTS5 syntax: https://www.sqlite.org/fts5.html#full_text_query_syntax (strings, prefix queries, AND).
    public static func ftsQuery(_ text: String) -> String? {
        let terms = text.split(whereSeparator: { $0.isWhitespace }).filter {
            $0.unicodeScalars.contains { CharacterSet.alphanumerics.contains($0) }
        }
        guard !terms.isEmpty else { return nil }
        return terms.map { "\"\($0.replacingOccurrences(of: "\"", with: "\"\""))\"*" }.joined(separator: " AND ")
    }

    // MARK: - Schema

    /// The `screenshots_fts` columns in FTS order, each with its bm25 weight: the one list the FTS table, its triggers
    /// (migration 3 on) and `bm25Weights` come from, so they cannot drift apart. Kept apart from `columns` because
    /// FTS order and weights are not column properties.
    ///
    /// 2026-11-28 (wave 1, ticket 01): recognized text joins the match at the lowest weight, so a title hit counts 20x
    /// a hit only in the text (spec "FTS match and ranking"). Changing this list needs a new migration that rebuilds
    /// FTS with it; migration 3 must then get its own frozen copy of today's list (shipped steps never change).
    static let ftsColumns: [(name: String, weight: Double)] = [
        ("title", 10), ("tags", 6), ("description", 3), ("key_text", 1), ("source_app_or_site", 2),
        ("recognized_text", 0.5),
    ]

    /// `bm25()` weights in `ftsColumns` order: "10.0, 6.0, 3.0, 1.0, 2.0, 0.5".
    static let bm25Weights = ftsColumns.map { String($0.weight) }.joined(separator: ", ")

    /// Every column except `id`, in table order. The one place a column is declared: `CREATE TABLE` (migration 1),
    /// `ALTER TABLE ... ADD COLUMN` (later migrations), the upsert, its bindings and the row read all come from here.
    ///
    /// Adding a column (2026-11-28): append one entry with the next `addedIn` version, add
    /// `SQLiteMigration(version: n, statements: addColumns("new_column"))` to `migrations`, and append `(n, ["new_column"])`
    /// to the test's `shippedColumns`. The migration line names its columns, so two PRs that both take version n add
    /// different lines at the same spot and git reports a conflict; keeping both lines fails the versions test, and a
    /// column moved to the wrong migration fails the `addedIn` and `shippedColumns` tests. The second PR to merge
    /// renumbers. Never edit or reorder a shipped entry: existing databases were created from it.
    static let columns: [IndexColumn] = [
        // `path` first: it is the upsert key.
        IndexColumn("path", "TEXT NOT NULL UNIQUE", bind: { .text($0.path) }, read: { $0.path = $1.text ?? "" }),
        IndexColumn("original_filename", "TEXT NOT NULL",
                    bind: { .text($0.originalFilename) }, read: { $0.originalFilename = $1.text ?? "" }),
        IndexColumn("content_hash", "TEXT NOT NULL", bind: { .text($0.contentHash) }, read: { $0.contentHash = $1.text ?? "" }),
        IndexColumn("captured_at", "REAL", bind: { .optional($0.capturedAt) }, read: { $0.capturedAt = $1.date }),
        IndexColumn("processed_at", "REAL", bind: { .optional($0.processedAt) }, read: { $0.processedAt = $1.date }),
        IndexColumn("title", "TEXT", bind: { .optional($0.title) }, read: { $0.title = $1.text }),
        IndexColumn("title_confidence", "REAL",
                    bind: { .optional($0.titleConfidence) }, read: { $0.titleConfidence = $1.double }),
        IndexColumn("source_app_or_site", "TEXT",
                    bind: { .optional($0.sourceAppOrSite) }, read: { $0.sourceAppOrSite = $1.text }),
        IndexColumn("content_type", "TEXT", bind: { .optional($0.contentType?.rawValue) },
                    read: { $0.contentType = $1.text.flatMap(ContentType.init(rawValue:)) }),
        IndexColumn("description", "TEXT", bind: { .optional($0.description) }, read: { $0.description = $1.text }),
        IndexColumn("tags", "TEXT NOT NULL DEFAULT '[]'", bind: { .text(jsonArray($0.tags)) },
                    read: { $0.tags = $1.text.flatMap { try? JSONDecoder().decode([String].self, from: Data($0.utf8)) } ?? [] }),
        IndexColumn("key_text", "TEXT", bind: { .optional($0.keyText) }, read: { $0.keyText = $1.text }),
        IndexColumn("date_mentioned", "TEXT", bind: { .optional($0.dateMentioned) }, read: { $0.dateMentioned = $1.text }),
        IndexColumn("produced_by", "TEXT", bind: { .optional($0.producedBy) }, read: { $0.producedBy = $1.text }),
        IndexColumn("billed_input_tokens", "INTEGER",
                    bind: { .optional($0.billedInputTokens) }, read: { $0.billedInputTokens = $1.int }),
        IndexColumn("status", "TEXT NOT NULL DEFAULT 'pending'", bind: { .text($0.status.rawValue) },
                    read: { $0.status = $1.text.flatMap(ProcessingStatus.init(rawValue:)) ?? .pending }),
        IndexColumn("last_error", "TEXT", bind: { .optional($0.lastError) }, read: { $0.lastError = $1.text }),
        IndexColumn("note", "TEXT", bind: { .optional($0.note) }, read: { $0.note = $1.text }),
        // 2026-11-21 (UI polish PR 1): a file the user restored with Undo is never processed again, even after a
        // restart or when its content fingerprint changes.
        IndexColumn("restored_by_undo", "INTEGER NOT NULL DEFAULT 0", addedIn: 2,
                    bind: { .int($0.restoredByUndo ? 1 : 0) }, read: { $0.restoredByUndo = ($1.int ?? 0) != 0 }),
        // 2026-11-28 (wave 1, ticket 01): on-device text recognition. Rows from before get NULLs (not requested).
        IndexColumn("recognized_text", "TEXT", addedIn: 3,
                    bind: { .optional($0.recognizedText) }, read: { $0.recognizedText = $1.text }),
        IndexColumn("text_status", "TEXT", addedIn: 3, bind: { .optional($0.textStatus?.rawValue) },
                    read: { $0.textStatus = $1.text.flatMap(TextStatus.init(rawValue:)) }),
        IndexColumn("text_recognized_by", "TEXT", addedIn: 3,
                    bind: { .optional($0.textRecognizedBy) }, read: { $0.textRecognizedBy = $1.text }),
        IndexColumn("text_error", "TEXT", addedIn: 3,
                    bind: { .optional($0.textError) }, read: { $0.textError = $1.text }),
        // 2026-11-28 (wave 1, ticket 08): what "Read Text in Existing Screenshots…" puts back on Stop. Added to
        // migration 3 before it shipped (Parag's decision; wiki "search-filters-and-text", ticket 08).
        IndexColumn("text_status_before_run", "TEXT", addedIn: 3, bind: { .optional($0.textStatusBeforeRun?.rawValue) },
                    read: { $0.textStatusBeforeRun = $1.text.flatMap(TextStatusBeforeRun.init(rawValue:)) }),
        // 2026-11-28 (wave 2, ticket 02): whose title the row has. NULL = the model's (rows from before, see
        // migration 4's backfill).
        IndexColumn("title_source", "TEXT", addedIn: 4, bind: { .optional($0.titleSource?.rawValue) },
                    read: { $0.titleSource = $1.text.flatMap(TitleSource.init(rawValue:)) }),
        // 2026-11-28 (clean-up, ticket 01): when the user last opened the screenshot in Shotkeeper. The first column
        // with its own upsert rule: a save never erases an open (a stale copy of the row saved by `process` or
        // `reanalyze` after a `recordOpened`), so it keeps the later of the stored and the saved value. A save that
        // changes `content_hash` takes the saved value: `process` makes a fresh entry (nil) for changed content, and
        // the open was of a different image. In an upsert's SET, unqualified names are the stored row's values
        // (https://www.sqlite.org/lang_upsert.html); SQLite's two-argument MAX returns NULL if either is NULL
        // (https://www.sqlite.org/lang_corefunc.html#max_scalar), hence the COALESCEs.
        IndexColumn("last_opened_at", "REAL", addedIn: 5, bind: { .optional($0.lastOpenedAt) },
                    read: { $0.lastOpenedAt = $1.date },
                    upsert: """
                        CASE WHEN content_hash IS NOT excluded.content_hash THEN excluded.last_opened_at \
                        ELSE MAX(COALESCE(last_opened_at, excluded.last_opened_at), \
                        COALESCE(excluded.last_opened_at, last_opened_at)) END
                        """),
        // 2026-11-28 (clean-up, ticket 01): the original path of a row whose file is in the Trash (`.trashed`).
        IndexColumn("trashed_from", "TEXT", addedIn: 5,
                    bind: { .optional($0.trashedFrom) }, read: { $0.trashedFrom = $1.text }),
    ]

    /// Applied in order by `SQLiteDatabase.migrate`; `user_version` is the last one applied. Versions are 1, 2, 3, ...
    /// with no gaps (tested). Shipped steps are history: never change what they produce.
    static let migrations: [SQLiteMigration] = [
        SQLiteMigration(version: 1, statements: [
            "CREATE TABLE screenshots (\n    id INTEGER PRIMARY KEY,\n"
                + columns(addedIn: 1).map { "    \($0.name) \($0.definition)" }.joined(separator: ",\n") + "\n)",
            "CREATE INDEX screenshots_content_hash ON screenshots(content_hash)",
            "CREATE INDEX screenshots_processed_at ON screenshots(processed_at)",
            """
            CREATE VIRTUAL TABLE screenshots_fts USING fts5(
                title, tags, description, key_text, source_app_or_site,
                content='screenshots', content_rowid='id', tokenize='unicode61 remove_diacritics 2'
            )
            """,
            """
            CREATE TRIGGER screenshots_ai AFTER INSERT ON screenshots BEGIN
                INSERT INTO screenshots_fts(rowid, title, tags, description, key_text, source_app_or_site)
                VALUES (new.id, new.title, new.tags, new.description, new.key_text, new.source_app_or_site);
            END
            """,
            """
            CREATE TRIGGER screenshots_ad AFTER DELETE ON screenshots BEGIN
                INSERT INTO screenshots_fts(screenshots_fts, rowid, title, tags, description, key_text, source_app_or_site)
                VALUES ('delete', old.id, old.title, old.tags, old.description, old.key_text, old.source_app_or_site);
            END
            """,
            """
            CREATE TRIGGER screenshots_au AFTER UPDATE OF title, tags, description, key_text, source_app_or_site ON screenshots BEGIN
                INSERT INTO screenshots_fts(screenshots_fts, rowid, title, tags, description, key_text, source_app_or_site)
                VALUES ('delete', old.id, old.title, old.tags, old.description, old.key_text, old.source_app_or_site);
                INSERT INTO screenshots_fts(rowid, title, tags, description, key_text, source_app_or_site)
                VALUES (new.id, new.title, new.tags, new.description, new.key_text, new.source_app_or_site);
            END
            """,
        ]),
        SQLiteMigration(version: 2, statements: addColumns("restored_by_undo")),
        SQLiteMigration(version: 3, statements:
            addColumns("recognized_text", "text_status", "text_recognized_by", "text_error", "text_status_before_run")
                + rebuildFTS(ftsColumns.map(\.name)) + [
            // Story 23: the date filter's condition, matched exactly by the expression (SQLite uses an expression index
            // only for the identical expression: https://www.sqlite.org/expridx.html).
            "CREATE INDEX screenshots_taken_at ON screenshots(COALESCE(captured_at, processed_at))",
            "CREATE INDEX screenshots_source_app_or_site ON screenshots(source_app_or_site)",
            // The text runner's queue: only `pending` rows are in it (https://www.sqlite.org/partialindex.html).
            "CREATE INDEX screenshots_text_pending ON screenshots(text_status) WHERE text_status = 'pending'",
        ]),
        // Wave 2 (spec "Index schema"): names typed in the toast before this migration count as the user's. They are
        // found by the note `rename(_:to:)` has appended at the end since `02e6420`: the whole note, or its last `; `
        // part (GLOB is case-sensitive). Not anywhere in the note: `process` notes can quote an error that contains the
        // model's title. Every other row stays NULL (= the model's). `title_source` is not an FTS column.
        SQLiteMigration(version: 4, statements: addColumns("title_source") + [
            "UPDATE screenshots SET title_source = 'user' WHERE note = 'renamed by the user' OR note GLOB '*; renamed by the user'",
        ]),
        // Clean-up (wave 4, spec "Index schema and change feed"): opens and the Trash. Existing rows get NULL for both
        // (never opened in Shotkeeper; not in the Trash). The `trashed` status is a value, not a column.
        SQLiteMigration(version: 5, statements: addColumns("last_opened_at", "trashed_from")),
        // Clean-up ticket 09 (review of PR 63): `process` asks whether any row is trashed for every file it sees
        // (`hasTrashedRows()`; until the final review of PR 65 it looked them up by `trashed_from`'s folder). Only
        // trashed rows are in it, so it stays small (https://www.sqlite.org/partialindex.html). Its WHERE must stay
        // the literal in `anyTrashedQuery`. No columns.
        SQLiteMigration(version: 6, statements: [
            "CREATE INDEX screenshots_trashed_from ON screenshots(trashed_from) WHERE status = 'trashed'",
        ]),
    ]

    /// Upsert by path; returns the row id.
    private static let upsertSQL = """
        INSERT INTO screenshots (\(columns.map(\.name).joined(separator: ", ")))
        VALUES (\(Array(repeating: "?", count: columns.count).joined(separator: ", ")))
        ON CONFLICT(path) DO UPDATE SET \(columns.dropFirst().map { "\($0.name) = \($0.upsert)" }.joined(separator: ", "))
        RETURNING id
        """

    static func columns(addedIn version: Int32) -> [IndexColumn] { columns.filter { $0.addedIn == version } }

    /// `ALTER TABLE` statements adding the named `columns` entries, in that order (SQLite appends them, so the
    /// table order is the order of the migrations). Tests check each name's `addedIn` is the migration it is in.
    static func addColumns(_ names: String...) -> [String] {
        names.map { name in
            guard let column = columns.first(where: { $0.name == name }) else {
                preconditionFailure("addColumns: no column named \(name) in ScreenshotIndex.columns")
            }
            return "ALTER TABLE screenshots ADD COLUMN \(column.name) \(column.definition)"
        }
    }

    /// Replaces `screenshots_fts` and its three triggers with ones over `ftsColumns`, then refills it from
    /// `screenshots`. An FTS5 table cannot gain a column, so it is dropped and created again. The `'rebuild'` command
    /// discards the full-text index and rebuilds it from the external content table (https://www.sqlite.org/fts5.html,
    /// "The 'rebuild' Command"). The triggers follow
    /// "External Content Tables" on the same page (an update deletes the old values, then inserts the new ones).
    static func rebuildFTS(_ ftsColumns: [String]) -> [String] {
        let list = ftsColumns.joined(separator: ", ")
        let old = ftsColumns.map { "old.\($0)" }.joined(separator: ", ")
        let new = ftsColumns.map { "new.\($0)" }.joined(separator: ", ")
        return [
            "DROP TRIGGER screenshots_ai",
            "DROP TRIGGER screenshots_ad",
            "DROP TRIGGER screenshots_au",
            "DROP TABLE screenshots_fts",
            """
            CREATE VIRTUAL TABLE screenshots_fts USING fts5(
                \(list),
                content='screenshots', content_rowid='id', tokenize='unicode61 remove_diacritics 2'
            )
            """,
            """
            CREATE TRIGGER screenshots_ai AFTER INSERT ON screenshots BEGIN
                INSERT INTO screenshots_fts(rowid, \(list)) VALUES (new.id, \(new));
            END
            """,
            """
            CREATE TRIGGER screenshots_ad AFTER DELETE ON screenshots BEGIN
                INSERT INTO screenshots_fts(screenshots_fts, rowid, \(list)) VALUES ('delete', old.id, \(old));
            END
            """,
            """
            CREATE TRIGGER screenshots_au AFTER UPDATE OF \(list) ON screenshots BEGIN
                INSERT INTO screenshots_fts(screenshots_fts, rowid, \(list)) VALUES ('delete', old.id, \(old));
                INSERT INTO screenshots_fts(rowid, \(list)) VALUES (new.id, \(new));
            END
            """,
            "INSERT INTO screenshots_fts(screenshots_fts) VALUES ('rebuild')",
        ]
    }

    /// `id` then every column, so `row(_:)` finds each value at the position its column has in this list.
    private static func selectColumns(_ alias: String) -> String {
        (["id"] + columns.map(\.name)).map { "\(alias).\($0)" }.joined(separator: ", ")
    }

    private static func row(_ s: SQLiteStatement) -> IndexedScreenshot {
        var entry = IndexedScreenshot(id: s.int64(0), path: "", originalFilename: "", contentHash: "")
        for (offset, column) in columns.enumerated() {
            column.read(&entry, SQLiteColumnValue(statement: s, index: Int32(offset + 1)))
        }
        return entry
    }

    private func select(_ clause: String, _ bindings: [SQLiteValue]) throws -> [IndexedScreenshot] {
        try lock.withLock {
            var rows: [IndexedScreenshot] = []
            try db.query("SELECT \(Self.selectColumns("screenshots")) FROM screenshots \(clause)", bindings) {
                rows.append(Self.row($0))
            }
            return rows
        }
    }
}

/// One column of `screenshots` (not `id`): its SQL, how a row is bound to it and how it is read back.
/// The list is `ScreenshotIndex.columns`.
struct IndexColumn: Sendable {
    let name: String
    /// Type and constraints, as in `CREATE TABLE` / `ADD COLUMN`.
    let definition: String
    /// The migration that adds it (1 = the original `CREATE TABLE`).
    let addedIn: Int32
    let bind: @Sendable (IndexedScreenshot) -> SQLiteValue
    let read: @Sendable (inout IndexedScreenshot, SQLiteColumnValue) -> Void
    /// The value the upsert's `ON CONFLICT DO UPDATE SET` gives the column when a row with that path exists:
    /// `excluded.<name>` (the saved value) unless the column has its own merge rule. Unqualified names are the stored
    /// row's values, all read before any is set.
    let upsert: String

    init(_ name: String, _ definition: String, addedIn: Int32 = 1,
         bind: @escaping @Sendable (IndexedScreenshot) -> SQLiteValue,
         read: @escaping @Sendable (inout IndexedScreenshot, SQLiteColumnValue) -> Void,
         upsert: String? = nil) {
        self.name = name
        self.definition = definition
        self.addedIn = addedIn
        self.bind = bind
        self.read = read
        self.upsert = upsert ?? "excluded.\(name)"
    }
}
