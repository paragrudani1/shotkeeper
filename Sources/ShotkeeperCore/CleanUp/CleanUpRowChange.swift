import Foundation

/// The parts of an index row that the Clean Up list shows or decides on (clean-up ticket 08). The plan reads it
/// with each listed row (`CleanUpCandidate.indexRow`). For each change-feed event, the window reads it again and
/// `CleanUpReviewState.noteIndexChange(_:)` compares the two.
///
/// Left out on purpose: the recognized text and its status (the on-device text runner writes them for every row,
/// and they change no file), and the tags, description and other analysis fields (a new analysis also sets
/// `processedAt`, which is compared).
public struct CleanUpRowSnapshot: Hashable, Sendable {
    public var path: String
    public var status: ProcessingStatus
    public var restoredByUndo: Bool
    public var title: String?
    public var contentHash: String
    /// Set by `process` and by Analyze Again, so a new analysis counts as a change even when the title stays.
    public var processedAt: Date?
    /// This counts only for Never opened: opening a duplicate copy changes nothing the list shows.
    public var lastOpenedAt: Date?

    public init(path: String, status: ProcessingStatus, restoredByUndo: Bool = false, title: String? = nil,
                contentHash: String = "", processedAt: Date? = nil, lastOpenedAt: Date? = nil) {
        self.path = path
        self.status = status
        self.restoredByUndo = restoredByUndo
        self.title = title
        self.contentHash = contentHash
        self.processedAt = processedAt
        self.lastOpenedAt = lastOpenedAt
    }

    public init(_ row: IndexedScreenshot) {
        self.init(path: row.path, status: row.status, restoredByUndo: row.restoredByUndo, title: row.title,
                  contentHash: row.contentHash, processedAt: row.processedAt, lastOpenedAt: row.lastOpenedAt)
    }
}

/// A change-feed event (`ScreenshotIndex.changes()`) together with what the index says about the row now. The window
/// looks the row up when the event arrives, and `CleanUpReviewState.noteIndexChange(_:)` judges the change against
/// the list.
public struct CleanUpRowChange: Equatable, Sendable {
    public var kind: IndexChange.Kind
    public var id: Int64
    /// The row's path after the change; for `.removed`, the path it had.
    public var path: String
    /// The row as the index has it now; nil when it is gone.
    public var row: CleanUpRowSnapshot?

    public init(kind: IndexChange.Kind, id: Int64, path: String, row: CleanUpRowSnapshot?) {
        self.kind = kind
        self.id = id
        self.path = path
        self.row = row
    }

    /// - Parameter row: `ScreenshotIndex.lookup(id: change.id)` read after the event; nil when the row is gone.
    public init(_ change: IndexChange, row: IndexedScreenshot?) {
        self.init(kind: change.kind, id: change.id, path: change.path, row: row.map(CleanUpRowSnapshot.init))
    }
}
