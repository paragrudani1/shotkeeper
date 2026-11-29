import Foundation

/// One row of the menu's "Recent" section.
public struct RecentItem: Equatable, Sendable, Identifiable {
    public var id: Int64
    /// Current absolute path (what a click opens).
    public var path: String
    /// The file's current name without extension: what the user sees in Finder.
    public var title: String
    /// "x.com", "Slack", … when the model reported it.
    public var source: String?
    /// When it was processed (falls back to the capture time).
    public var date: Date

    public init(id: Int64, path: String, title: String, source: String?, date: Date) {
        self.id = id
        self.path = path
        self.title = title
        self.source = source
        self.date = date
    }

    /// VoiceOver name: "Tweet semiconductor flashcards, x.com, today 4:24 PM".
    public func accessibilityLabel(now: Date, time: TimeLabel = TimeLabel()) -> String {
        ([title, source].compactMap { $0?.isEmpty == false ? $0 : nil } + [time.spoken(date, now: now)])
            .joined(separator: ", ")
    }
}

public enum RecentItems {
    /// The menu shows the last 5 processed screenshots.
    public static let limit = 5

    /// Newest first, `done` rows only, at most `limit`. Input order does not matter.
    public static func make(from rows: [IndexedScreenshot], limit: Int = RecentItems.limit) -> [RecentItem] {
        rows.filter { $0.status == .done }
            .compactMap { row -> RecentItem? in
                guard let date = row.processedAt ?? row.capturedAt else { return nil }
                let stem = URL(fileURLWithPath: row.path).deletingPathExtension().lastPathComponent
                return RecentItem(id: row.id, path: row.path, title: stem, source: row.sourceAppOrSite, date: date)
            }
            .sorted { ($0.date, $0.id) > ($1.date, $1.id) }
            .prefix(max(0, limit))
            .map { $0 }
    }
}

/// The colored dot next to the menu's status line.
public enum StatusDot: String, Equatable, Sendable {
    /// Watching, idle or processing.
    case green
    /// Paused.
    case gray
    /// Offline, or held until the user fixes something ("Needs attention").
    case orange
    /// Broken: the index could not be opened, or the local model server gave up.
    case red
}

/// The two status lines at the top of the menu.
public struct MenuStatusSummary: Equatable, Sendable {
    public var dot: StatusDot
    /// "Watching Desktop"
    public var headline: String
    /// "Idle · 214 screenshots in the index", "Processing: 3 left", "Paused until 3:42 PM", …
    public var detail: String

    public init(dot: StatusDot, headline: String, detail: String) {
        self.dot = dot
        self.headline = headline
        self.detail = detail
    }
}

/// Menu wording. Pure; the app passes in its state.
public enum MenuText {
    /// - Parameters:
    ///   - watchedFolderName: last path component of the watched folder, nil while unknown.
    ///   - indexedCount: screenshots in the index (`IndexStats.done`), nil when unknown.
    ///   - failure: a hard failure (index not opened, local server gave up); wins over the queue status.
    ///   - notWatchingReason: set while the folder is not watched because no backend is usable yet
    ///     (`BackendGate.statusReason`); wins over the queue status, which is idle then.
    ///   - skippingForConsent: watching, but the selected backend's destination is not allowed, so new screenshots
    ///     are skipped (`SkipReason.awaitingConsent`).
    ///   - readingTextLeft: rows left in a "Read Text in Existing Screenshots…" run (`ReadExistingTextProgress.left`),
    ///     nil when none runs. Shown instead of "Idle" only: processing, Pause, offline and problems keep their line.
    ///   - sortingLeft: files left in a "Sort Existing Screenshots…" run (`SortProgress.left`), nil when none runs.
    ///     Shown instead of "Idle" only, like `readingTextLeft`, and before it: it is the run the user just started.
    ///   - trashingLeft: files left in a clean-up Move to Trash run (`TrashProgress.left`), nil when none runs:
    ///     "Moving to the Trash: 8 left" (clean-up design §9), instead of "Idle" only, before the other runs.
    public static func status(queue: QueueStatus, watchedFolderName: String?, indexedCount: Int?, failure: String? = nil,
                              notWatchingReason: String? = nil, skippingForConsent: Bool = false,
                              readingTextLeft: Int? = nil, sortingLeft: Int? = nil, trashingLeft: Int? = nil,
                              now: Date, time: TimeLabel = TimeLabel()) -> MenuStatusSummary {
        let headline = watchedFolderName.map { "Watching \($0)" } ?? "Watching for screenshots"
        if let failure { return MenuStatusSummary(dot: .red, headline: "Not working", detail: failure) }
        if let notWatchingReason {
            return MenuStatusSummary(dot: .orange, headline: "Not watching yet", detail: notWatchingReason)
        }
        if skippingForConsent {
            return MenuStatusSummary(dot: .orange, headline: headline, detail: skippingForConsentText)
        }
        switch queue {
        case .idle:
            if let trashingLeft {
                return MenuStatusSummary(dot: .green, headline: headline, detail: TrashText.status(left: trashingLeft))
            }
            if let sortingLeft {
                return MenuStatusSummary(dot: .green, headline: headline, detail: SortText.status(left: sortingLeft))
            }
            if let readingTextLeft {
                return MenuStatusSummary(dot: .green, headline: headline, detail: readingText(left: readingTextLeft))
            }
            let detail = indexedCount.map { "Idle · \(screenshots($0)) in the index" } ?? "Idle"
            return MenuStatusSummary(dot: .green, headline: headline, detail: detail)
        case .processing(_, let remaining):
            return MenuStatusSummary(dot: .green, headline: headline, detail: "Processing: \(remaining + 1) left")
        case .paused(let until?):
            let detail = until <= now ? "Resuming…" : "Paused until \(time.timeOrDateTime(until, now: now))"
            return MenuStatusSummary(dot: .gray, headline: headline, detail: detail)
        case .paused(nil):
            return MenuStatusSummary(dot: .gray, headline: headline, detail: "Paused")
        case .offline:
            return MenuStatusSummary(dot: .orange, headline: headline, detail: "Offline: waiting for the model backend")
        case .error(let message):
            return MenuStatusSummary(dot: .orange, headline: headline, detail: "Needs attention: \(message)")
        }
    }

    public static let skippingForConsentText = "Skipping new screenshots: sending them is not allowed yet"

    /// "Downloading Inkling 2 Mini · 4.1 of 9.1 GB". `fraction` is clamped to 0...1.
    public static func download(fraction: Double, totalGB: Double, modelName: String = "Inkling 2 Mini") -> String {
        let done = min(max(fraction, 0), 1) * totalGB
        return "Downloading \(modelName) · \(oneDecimal(done)) of \(oneDecimal(totalGB)) GB"
    }

    /// "Undo: Tweet semiconductor flashcards" for the latest undoable rename, or "Undo" (shown disabled) when
    /// there is nothing to undo. A move-only record (same name, other folder: a sort move, or a move with the name
    /// kept) reads "Undo Move: Invoice from Acme", so the label doesn't suggest a rename that never happened (wave 2
    /// design §8). A record that renamed, or renamed and moved, keeps "Undo:". A move to the Trash reads "Undo Move to
    /// Trash: Invoice from Acme", named by the file's own name (in the Trash it may have a suffix; clean-up design §9).
    public static func undoItem(for record: UndoRecord?) -> String {
        guard let record else { return "Undo" }
        let from = URL(fileURLWithPath: record.from)
        if record.kind == .trash { return "Undo Move to Trash: \(from.deletingPathExtension().lastPathComponent)" }
        let to = URL(fileURLWithPath: record.to)
        let title = to.deletingPathExtension().lastPathComponent
        let moveOnly = from.lastPathComponent == to.lastPathComponent
            && from.deletingLastPathComponent().path != to.deletingLastPathComponent().path
        return moveOnly ? "Undo Move: \(title)" : "Undo: \(title)"
    }

    /// The menu's Undo for what ⌘Z takes back, in the clean-up design's "Undo <action>: <object>" grammar (§9): a
    /// clean-up run as a whole, "Undo Move to Trash: 12 screenshots" (one file left: "Undo Move to Trash: <title>"); a
    /// sort run as a whole, "Undo Sort: 180 screenshots"; else the single record's label.
    public static func undoItem(action: UndoAction?) -> String {
        guard let action, let newest = action.records.last else { return "Undo" }
        switch newest.kind {
        case .trash:
            return action.records.count == 1 ? undoItem(for: newest)
                : "Undo Move to Trash: \(screenshots(action.records.count))"
        case .move:
            return action.isBatch ? "Undo Sort: \(screenshots(action.records.count))" : undoItem(for: newest)
        }
    }

    // MARK: Read Text in Existing Screenshots (design §5)

    public static let readExistingTextItem = "Read Text in Existing Screenshots…"
    public static let stopReadingTextItem = "Stop Reading Text"

    /// The alert before a run. "Read Text" is the default button.
    public struct Confirm: Equatable, Sendable {
        public var title: String
        public var message: String
        public var confirmButton: String
        public var cancelButton: String
    }

    /// "Read the text in 180 screenshots?"
    public static func readExistingTextConfirm(count: Int) -> Confirm {
        Confirm(title: "Read the text in \(screenshots(count))?",
                message: "Shotkeeper reads them on this Mac, newest first. The text never leaves your Mac. "
                    + "You can stop at any time from the menu.",
                confirmButton: "Read Text", cancelButton: "Cancel")
    }

    /// The status line while a run goes on: "Reading text: 142 left".
    public static func readingText(left: Int) -> String {
        "Reading text: \(left) left"
    }

    /// The menu's last message when a run ends; nil while it runs. Design §5 gives the first three; "The text in 2
    /// screenshots could not be read." (nothing read, some failed), "Finished reading text." (every row left the run
    /// before it was read: the user asked for it in search, or it was analyzed again) and the singular forms are
    /// added here.
    public static func readExistingTextResult(_ progress: ReadExistingTextProgress) -> String? {
        switch progress.phase {
        case .reading:
            return nil
        case .finished where progress.read == 0 && progress.failed == 0:
            return "Finished reading text."
        case .finished where progress.read == 0 && progress.failed > 0:
            return "The text in \(screenshots(progress.failed)) could not be read."
        case .finished:
            let read = "Read the text in \(screenshots(progress.read))"
            return progress.failed == 0 ? "\(read)." : "\(read). \(progress.failed) could not be read."
        case .stopped:
            return "Stopped reading text. \(screenshots(progress.read)) \(progress.read == 1 ? "was" : "were") read."
        }
    }

    /// "1 screenshot", "214 screenshots".
    public static func screenshots(_ count: Int) -> String {
        count == 1 ? "1 screenshot" : "\(count) screenshots"
    }

    private static func oneDecimal(_ value: Double) -> String {
        let tenths = Int((value * 10).rounded())
        return "\(tenths / 10).\(tenths % 10)"
    }
}

/// The last user-facing message in the menu. It disappears after `lifetime` or as soon as the next action
/// succeeds, so the menu never shows stale text.
public struct ExpiringMessage: Equatable, Sendable {
    public static let lifetime: TimeInterval = 30

    public private(set) var text: String?
    public private(set) var expiresAt: Date?

    public init() {}

    public mutating func set(_ text: String?, at now: Date) {
        self.text = text
        expiresAt = text == nil ? nil : now.addingTimeInterval(Self.lifetime)
    }

    /// The text if it has not expired at `now`.
    public func visibleText(at now: Date) -> String? {
        guard let text, let expiresAt, now < expiresAt else { return nil }
        return text
    }

    /// Drops the text once it has expired. Returns true when something was cleared.
    @discardableResult
    public mutating func expire(at now: Date) -> Bool {
        guard text != nil, visibleText(at: now) == nil else { return false }
        set(nil, at: now)
        return true
    }

    /// A later action succeeded: the old message no longer describes the current state.
    public mutating func clearAfterSuccess() {
        text = nil
        expiresAt = nil
    }
}
