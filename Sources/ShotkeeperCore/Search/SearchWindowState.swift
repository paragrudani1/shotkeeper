import Foundation

/// The type chips in the search window (spec PR 2, row 2): All · Tweet · Article · Code · Chat · Receipt · Design.
/// `ContentType.other` has no chip; those screenshots show under All.
public enum SearchChip: String, CaseIterable, Equatable, Sendable {
    case all, tweet, article, code, chat, receipt, design

    public var title: String {
        contentType?.displayName ?? "All"
    }

    /// ⌘1…⌘7 select the chips in order (All = 1).
    public var shortcutNumber: Int {
        (Self.allCases.firstIndex(of: self) ?? 0) + 1
    }

    /// The chip for ⌘`number`, nil outside 1…7.
    public static func forShortcut(_ number: Int) -> SearchChip? {
        allCases.indices.contains(number - 1) ? allCases[number - 1] : nil
    }

    /// Chip tooltip: "Show only tweet screenshots (⌘2)".
    public var help: String {
        let action = self == .all ? "Show every type" : "Show only \(title.lowercased()) screenshots"
        return "\(action) (⌘\(shortcutNumber))"
    }

    /// The content_type filter; nil for All.
    public var contentType: ContentType? {
        switch self {
        case .all: return nil
        case .tweet: return .tweet
        case .article: return .article
        case .code: return .code
        case .chat: return .chat
        case .receipt: return .receipt
        case .design: return .design
        }
    }
}

extension ContentType {
    /// "Tweet", "Article", …, "Other".
    public var displayName: String {
        switch self {
        case .tweet: return "Tweet"
        case .article: return "Article"
        case .code: return "Code"
        case .chat: return "Chat"
        case .receipt: return "Receipt"
        case .design: return "Design"
        case .other: return "Other"
        }
    }
}

/// One label/value pair in the preview's metadata grid (Source / Type / Taken / Folder).
public struct SearchMetadataRow: Equatable, Sendable {
    public var label: String
    public var value: String
    /// The tooltip; nil for none (the Folder line inside the organized folder shows its full path).
    public var help: String?
    /// What VoiceOver reads: "Folder: Screenshots, Receipts".
    public var accessibilityLabel: String

    init(label: String, value: String, help: String? = nil, spokenValue: String? = nil) {
        self.label = label
        self.value = value
        self.help = help
        accessibilityLabel = "\(label): \(spokenValue ?? value)"
    }
}

/// One search result as the window shows it. Built from an index row; all wording is here so it is tested on Linux.
public struct SearchResultItem: Equatable, Sendable, Identifiable {
    public var id: Int64
    /// Current absolute path (open, copy, reveal, drag, Quick Look).
    public var path: String
    /// The file's current name without extension: what the user sees in Finder (like the menu's recent rows).
    public var title: String
    public var description: String?
    public var tags: [String]
    /// Trimmed; nil when the model reported none.
    public var source: String?
    public var contentType: ContentType?
    public var capturedAt: Date?
    public var processedAt: Date?
    /// The screenshot's text, read on the Mac. It reaches the pasteboard only through Copy Text, never a log.
    public var recognizedText: String?
    /// nil = never read (rows indexed before migration 3).
    public var textStatus: TextStatus?
    /// Why the read failed (`textStatus == .failed`), e.g. "file missing". Never contains recognized text.
    public var textError: String?
    /// Whose title it is: the ✦ tooltip says "Your name is kept." for `.user` (wave 2 design §5.1).
    public var titleSource: TitleSource?

    public init(_ row: IndexedScreenshot) {
        id = row.id
        path = row.path
        title = URL(fileURLWithPath: row.path).deletingPathExtension().lastPathComponent
        let description = row.description?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.description = description?.isEmpty == false ? description : nil
        tags = row.tags.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let source = row.sourceAppOrSite?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.source = source?.isEmpty == false ? source : nil
        contentType = row.contentType
        capturedAt = row.capturedAt
        processedAt = row.processedAt
        recognizedText = row.recognizedText
        textStatus = row.textStatus
        textError = row.textError
        titleSource = row.titleSource
    }

    /// The time shown in the row: when it was taken, else when it was processed.
    public var date: Date? { capturedAt ?? processedAt }

    /// What the row names as the source: the app or site, else the content type ("Receipt"), else nothing.
    public var sourceLabel: String? {
        if let source { return source }
        if let contentType, contentType != .other { return contentType.displayName }
        return nil
    }

    /// The row's second line: "x.com · 5 min ago".
    public func subtitle(now: Date, time: TimeLabel = TimeLabel()) -> String {
        [sourceLabel, date.map { time.relative($0, now: now) }].compactMap { $0 }.joined(separator: " · ")
    }

    /// VoiceOver name of the row: "Tweet semiconductor flashcards, x.com, today 4:24 PM".
    public func accessibilityLabel(now: Date, time: TimeLabel = TimeLabel()) -> String {
        ([title, source] + [date.map { time.spoken($0, now: now) }]).compactMap { $0 }.joined(separator: ", ")
    }

    /// Tag chips: "#receipt".
    public var hashtags: [String] { tags.map { "#\($0)" } }

    /// The preview's metadata grid. `organizedFolder` is the Settings folder: inside it, the Folder line shows the path
    /// down from it (wave 2 design §5.1).
    public func metadata(time: TimeLabel = TimeLabel(), organizedFolder: String? = nil) -> [SearchMetadataRow] {
        [
            SearchMetadataRow(label: "Source", value: source ?? "Unknown"),
            SearchMetadataRow(label: "Type", value: contentType?.displayName ?? "Unknown"),
            SearchMetadataRow(label: "Taken", value: date.map { time.dateTime($0) } ?? "Unknown"),
            folderRow(organizedFolder: organizedFolder),
        ]
    }

    /// "Screenshots › Chats › Slack" inside the organized folder (the full path in the tooltip, VoiceOver "Folder:
    /// Screenshots, Chats, Slack"); elsewhere the folder's own name, as before.
    private func folderRow(organizedFolder: String?) -> SearchMetadataRow {
        let folder = URL(fileURLWithPath: path).deletingLastPathComponent().standardizedFileURL
        if let organizedFolder {
            let organized = URL(fileURLWithPath: organizedFolder).standardizedFileURL.pathComponents
            let components = folder.pathComponents
            if organized.count > 1, components.count >= organized.count,
               Array(components.prefix(organized.count)) == organized {
                let names = components.suffix(from: organized.count - 1)
                return SearchMetadataRow(label: "Folder", value: names.joined(separator: " › "), help: folder.path,
                                         spokenValue: names.joined(separator: ", "))
            }
        }
        let name = folder.lastPathComponent
        return SearchMetadataRow(label: "Folder", value: name.isEmpty ? "/" : name)
    }
}

/// Thrown by the app's search function when the index never opened; the window shows its error state.
public struct IndexUnavailableError: Error, Equatable, Sendable {
    public var problem: UserFacingProblem
    public init(problem: UserFacingProblem) { self.problem = problem }
}

/// Title and body of a centered message in the result area (no match, error).
public struct SearchMessage: Equatable, Sendable {
    public var title: String
    public var message: String
}

/// A button in the no-match state (design §5).
public enum SearchNoMatchButton: Hashable, Sendable {
    /// Resets the chip, the date and the source, keeps the words (`clearFilters()`).
    case clearFilters
    /// Resets the words and every filter (`clearSearch()`).
    case clearSearch

    public var title: String {
        switch self {
        case .clearFilters: return "Clear filters"
        case .clearSearch: return "Clear search"
        }
    }
}

/// What Copy Text (⇧⌘C, the badge on the preview image) does for the selected result (spec "What copy does, by text
/// status"). The app only performs it.
public enum CopyTextOutcome: Equatable, Sendable {
    /// `done`: write this text to the pasteboard as plain text.
    case copy(String)
    /// Never read (`textStatus` NULL): read row `id` now, ahead of the queue (`TextRecognitionRunner.readNow`), then
    /// copy under the late-copy rule (story 36; `requestCopyText` records the wait).
    case readFirst(id: Int64)
    /// `none`: the screenshot has no text.
    case noText
    /// `failed`; `fileMissing` when the file was not at its indexed path when it was read.
    case failed(fileMissing: Bool)
    /// `pending`: copy when row `id` has been read, under the late-copy rule (`requestCopyText`).
    case wait(id: Int64)
    /// No result is selected.
    case notAvailable

    /// The problem pill and VoiceOver announcement for `noText` and `failed`; nil otherwise.
    public var message: String? {
        switch self {
        case .noText: return SearchWindowState.noTextMessage
        case .failed(let fileMissing):
            return fileMissing ? SearchWindowState.missingFileMessage : SearchWindowState.textFailedMessage
        case .copy, .readFirst, .wait, .notAvailable: return nil
        }
    }
}

/// The Copy Text badge on the preview image (design §2 "The one bold choice", §5). Hidden (nil) for `none` and without
/// a selection. A never-read row shows Copy Text, like a ready one.
public enum CopyTextBadge: Equatable, Sendable {
    /// `done`: "Copy Text ⇧⌘C".
    case copyText
    /// `pending`: a spinner and "Reading text…".
    case reading
    /// `failed`: a warning symbol and "Read text again".
    case readAgain

    public var title: String {
        switch self {
        case .copyText: return "Copy Text"
        case .reading: return "Reading text…"
        case .readAgain: return "Read text again"
        }
    }

    /// The keycap at the badge's end; only on Copy Text (⇧⌘C on a failed row shows the error, it doesn't re-read).
    public var shortcut: String? {
        self == .copyText ? SearchKeyMap.commandShortcutText(for: .copyText) : nil
    }

    public var help: String {
        switch self {
        case .copyText: return "Copy the text in this screenshot" + SearchKeyMap.shortcutHint(for: .copyText)
        case .reading: return "Reading the text. It's copied when it's ready."
        case .readAgain: return "The text could not be read. Read it again."
        }
    }

    public var accessibilityLabel: String {
        switch self {
        case .copyText: return "Copy Text"
        case .reading: return "Reading text"
        case .readAgain: return "Read text again"
        }
    }

    public var accessibilityHint: String? {
        self == .readAgain ? "The text could not be read last time." : nil
    }
}

/// What a click on the Copy Text badge does (`SearchWindowState.clickCopyTextBadge`, design §5).
public enum CopyTextBadgeClick: Equatable, Sendable {
    /// "Read text again" on a failed row: read row `id` again now, ahead of the queue
    /// (`TextRecognitionRunner.readNow`). Nothing is copied, then or after the read.
    case readAgain(id: Int64)
    /// Every other badge: what ⇧⌘C does (`requestCopyText`).
    case copyText(CopyTextOutcome)
}

/// A Copy Text request waiting for row `id` to be read: the pasteboard's `changeCount` at the key press (late-copy
/// rule, story 37).
public struct WaitingTextCopy: Equatable, Sendable {
    public var id: Int64
    public var pasteboardChangeCount: Int

    public init(id: Int64, pasteboardChangeCount: Int) {
        self.id = id
        self.pasteboardChangeCount = pasteboardChangeCount
    }
}

/// What a waiting Copy Text request does after a refresh (`SearchWindowState.resolveWaitingTextCopy`).
public enum LateTextCopy: Equatable, Sendable {
    /// The row is still being read.
    case waiting
    /// The clipboard changed since the key press: nothing is written. The text stays in the index.
    case dropped
    /// The row was read and the panel still shows it: perform `.copy`, `.noText` or `.failed`.
    case perform(CopyTextOutcome)
}

/// Everything the search window shows and how it reacts to input, without AppKit. The app renders it and runs the
/// searches it asks for: when a mutating call returns true, run `query` with `resultLimit` and hand the outcome to
/// `apply(_:for:)` or `fail(_:for:)`.
public struct SearchWindowState: Equatable, Sendable {
    /// What the result area shows.
    public enum Phase: Equatable, Sendable {
        /// Before the first answer arrives.
        case loading
        case results
        /// The query (text, chip or batch) matches nothing, but the index has screenshots.
        case noMatch(SearchMessage)
        /// The index holds no analyzed screenshots.
        case emptyIndex
        /// The index did not open, or the search failed. Never shown as the empty state.
        case error(SearchMessage)
    }

    public enum EscapeOutcome: Equatable, Sendable {
        /// The consent card was closed as Cancel; nothing was sent and nothing else changed (wave 2 design §9).
        case cancelledConsent
        /// The name editor was closed without saving; nothing else changed (wave 2 design §9: Esc order).
        case cancelledEdit
        /// An open picker was closed; nothing else changed.
        case closedPicker
        /// The text, chip, date and source were cleared; run the search again.
        case clearedSearch
        /// Nothing to clear: close the window.
        case close
    }

    /// Rows asked for per search (a batch asks for all its files, up to `maxResults`).
    public static let pageSize = 100
    public static let maxResults = 1000
    /// How long "✓ Copied" stays on the image.
    public static let copiedPillDuration: TimeInterval = 1.4
    /// How long a problem message (file gone, copy failed) stays on the image.
    public static let problemPillDuration: TimeInterval = 3
    /// Open, Copy or Reveal on a file that was moved or deleted after it was indexed.
    public static let missingFileMessage = "This file is no longer there. It was moved or deleted after it was indexed."
    /// Copy Image could not read the image data.
    public static let copyFailedMessage = "The image could not be copied."
    /// Copy Text on a row whose text status is `none`.
    public static let noTextMessage = "No text found in this screenshot."
    /// Copy Text on a row whose text could not be read (`failed`, other than a missing file).
    public static let textFailedMessage = "The text could not be read."
    /// `textError` of a row whose file was not at its indexed path when the runner read it (the spec's reason).
    static let fileMissingReason = TextRecognitionRunner.fileMissingReason

    /// VoiceOver announcements when something is cleared (design §5). Choosing a value announces nothing: VoiceOver
    /// reads the pill's new value.
    public enum Announcement {
        /// The Date pill's ✕, or ⌫ in the date picker.
        public static let dateCleared = "Date cleared"
        /// The Source pill's ✕, or ⌫ in the source picker's empty narrow field.
        public static let sourceCleared = "Source cleared"
        /// The "Clear filters" button.
        public static let filtersCleared = "Filters cleared"
        /// Esc that clears, or the "Clear search" button.
        public static let searchCleared = "Search cleared"
        /// Copy Text wrote the text to the pasteboard (the pill reads "✓ Text copied").
        public static let textCopied = "Text copied"
        /// Copy Text on a never-read row: it is being read and is copied when ready (design §5).
        public static let readingText = "Reading text"
    }

    public private(set) var text = ""
    public private(set) var chip: SearchChip = .all
    /// The date filter (⌘D, the Date pill); nil = any time.
    public private(set) var date: DateFilter?
    /// The open date picker; nil while closed (`toggleDatePicker()`).
    public internal(set) var datePicker: DatePickerState?
    /// The source filter (⌘S, the Source pill); nil = every source.
    public private(set) var source: SourceKey?
    /// The chosen source's name, kept while the source has no rows left (design §7, "Chosen source gone").
    public private(set) var sourceName: String?
    /// The source list the app loads each time the panel opens (`setSources(_:)`); nil until it has loaded.
    public private(set) var sources: [SourceFacet]?
    /// The open source picker; nil while closed (`toggleSourcePicker()`).
    public internal(set) var sourcePicker: SourcePickerState?
    /// Set by the batch toast's "View in Search"; any edit of the text or a filter leaves the batch.
    public private(set) var batchPaths: [String]?
    public internal(set) var items: [SearchResultItem] = []
    public internal(set) var selectedIndex: Int?
    public private(set) var matchCount = 0
    public private(set) var totalCount: Int?
    public private(set) var failure: SearchMessage?
    /// True after ↑/↓ or a click on a row, false after typing: Space then opens Quick Look instead of typing.
    public private(set) var isBrowsing = false
    /// A Copy Text request waiting for its row to be read (`requestCopyText`); dropped when the selection moves on.
    public private(set) var waitingTextCopy: WaitingTextCopy?
    /// The open name editor (⌘E, the ✎ button); nil while closed (`beginEditing()`, `NameEditor.swift`).
    public internal(set) var nameEditor: NameEditorState?
    /// The open consent card (✦ or ⇧⌘E on a destination that is not allowed, wave 2 ticket 09); nil while closed.
    /// `pressAnalyzeAgain()`, `allowConsent(current:)`, `cancelConsent()`.
    public internal(set) var consentCard: AnalyzeAgainConsentCard?
    /// The status line under each row's title, by row id (`statusLine`). Cleared when the panel hides.
    public internal(set) var statusLines: [Int64: SearchStatusLine] = [:]
    /// A rename saved from the panel whose refresh has not arrived yet (`apply` then keeps or moves the selection).
    var pendingRename: PendingRename?
    /// A VoiceOver announcement the state made on its own (a renamed row left the results); `takeAnnouncement()`.
    var pendingAnnouncement: String?
    /// Whether Analyze Again can be offered now, and where it sends (wave 2 ticket 08; the app sets it from
    /// `BackendGate` each time the panel opens and when the backend changes). UI only: `UploadConsent.decide` decides.
    public var analyzeAgainAvailability: AnalyzeAgainAvailability = .unavailable(reason: "the model is not ready yet")
    /// Analyze Again jobs still in the queue, by row id (`AnalyzeAgainTracker.jobs`, set by `setAnalyzeAgainJobs`).
    public internal(set) var analyzeAgainJobs: [Int64: QueueJobState] = [:]
    /// Use This Name saves waiting for their result (by row id), so a second press does nothing meanwhile.
    var suggestedNameSaves: Set<Int64> = []
    /// The organized folder (Settings), for the preview's Folder line ("Screenshots › Receipts"). The app sets it
    /// each time the panel opens.
    public var organizedFolder: String?
    private var lastApplied: ScreenshotQuery?
    /// The clock and calendar for date wording (the Date pill, no-match sentences). The app sets `now` before each
    /// search, the moment the index resolves "today" for that search.
    public var now: Date
    public var time: TimeLabel

    public init(now: Date = Date(), time: TimeLabel = TimeLabel()) {
        self.now = now
        self.time = time
    }

    // MARK: Derived

    public var query: ScreenshotQuery {
        ScreenshotQuery(text: text, contentType: chip.contentType, paths: batchPaths, date: date, source: source)
    }

    public var resultLimit: Int {
        min(Self.maxResults, max(Self.pageSize, batchPaths?.count ?? 0))
    }

    /// Text, a chip, a date or a source narrows the results (the footer then says "6 of 214 screenshots").
    public var hasFilter: Bool {
        ScreenshotIndex.ftsQuery(text) != nil || hasNarrowingFilter
    }

    /// A chip, a date or a source is set (what "Clear filters" resets).
    private var hasNarrowingFilter: Bool {
        chip != .all || hasDateOrSource
    }

    /// The filters that change the no-match wording and buttons (design §5): a chip alone keeps the approved states.
    private var hasDateOrSource: Bool { date != nil || source != nil }

    /// The clear (x) button in the field.
    public var showsClearButton: Bool { !text.isEmpty }

    public var selected: SearchResultItem? {
        guard let selectedIndex, items.indices.contains(selectedIndex) else { return nil }
        return items[selectedIndex]
    }

    public var phase: Phase {
        if let failure { return .error(failure) }
        guard let totalCount, lastApplied != nil else { return .loading }
        if totalCount == 0 { return .emptyIndex }
        if items.isEmpty { return .noMatch(noMatchMessage) }
        return .results
    }

    /// Left side of the footer: "Recent · 214 screenshots", "6 of 214 screenshots", "This batch · 37 screenshots".
    public var footerText: String {
        guard failure == nil, let totalCount, lastApplied != nil else { return "" }
        if hasFilter { return "\(matchCount) of \(MenuText.screenshots(totalCount))" }
        if batchPaths != nil { return "This batch · \(MenuText.screenshots(matchCount))" }
        return "Recent · \(MenuText.screenshots(totalCount))"
    }

    /// Space opens Quick Look when there is a selection and the user is not typing a query (the field is empty, or
    /// the last thing they did was move the selection). Otherwise Space types a space. ⌘Y always opens it.
    public var spaceOpensQuickLook: Bool {
        selected != nil && (text.isEmpty || isBrowsing)
    }

    // MARK: Copy Text (design §5, "Copy Text: badge, pills, announcements")

    /// What ⇧⌘C or the badge does for the selection now.
    public var copyTextOutcome: CopyTextOutcome {
        guard let selected else { return .notAvailable }
        switch selected.textStatus {
        case nil: return .readFirst(id: selected.id)
        case .pending?: return .wait(id: selected.id)
        case .noText?: return .noText
        case .failed?: return .failed(fileMissing: selected.textError == Self.fileMissingReason)
        case .done?:
            guard let text = selected.recognizedText,
                  !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return .noText }
            return .copy(text)
        }
    }

    /// The badge on the preview image for the selection.
    public var copyTextBadge: CopyTextBadge? {
        switch copyTextOutcome {
        case .copy: return .copyText
        case .wait: return .reading
        case .failed: return .readAgain
        // Never read: looks the same as a ready one; the press just takes a moment longer (design §5).
        case .readFirst: return .copyText
        case .noText, .notAvailable: return nil
        }
    }

    /// ⇧⌘C (and the badge, except "Read text again"). Returns `copyTextOutcome`; when it is `.wait` or `.readFirst`,
    /// remembers the request with the pasteboard's `changeCount` now, replacing an earlier one (only the last waiting
    /// request counts). On a failed row it only returns why; it doesn't re-read (design §5).
    public mutating func requestCopyText(pasteboardChangeCount: Int) -> CopyTextOutcome {
        let outcome = copyTextOutcome
        switch outcome {
        case .wait(let id), .readFirst(let id):
            waitingTextCopy = WaitingTextCopy(id: id, pasteboardChangeCount: pasteboardChangeCount)
        case .copy, .noText, .failed, .notAvailable:
            break
        }
        return outcome
    }

    /// A click on the badge. "Read text again" (a failed row) re-reads without copying; every other badge does what
    /// ⇧⌘C does.
    public mutating func clickCopyTextBadge(pasteboardChangeCount: Int) -> CopyTextBadgeClick {
        if case .failed = copyTextOutcome, let id = selected?.id { return .readAgain(id: id) }
        return .copyText(requestCopyText(pasteboardChangeCount: pasteboardChangeCount))
    }

    /// After a refresh (the row's `.updated` change): the late-copy rule. The request is performed only if the panel
    /// still shows its row (moving on drops it at once) and the pasteboard's `changeCount` is unchanged since the key
    /// press. Nil when nothing waits.
    public mutating func resolveWaitingTextCopy(pasteboardChangeCount: Int) -> LateTextCopy? {
        guard let waiting = waitingTextCopy else { return nil }
        let outcome = copyTextOutcome
        switch outcome {
        case .wait(let id) where id == waiting.id, .readFirst(let id) where id == waiting.id:
            return .waiting  // being read, or about to be: a refresh can land before the runner's mark
        case .copy, .noText, .failed:
            waitingTextCopy = nil
            return waiting.pasteboardChangeCount == pasteboardChangeCount ? .perform(outcome) : .dropped
        case .wait, .readFirst, .notAvailable:
            waitingTextCopy = nil  // not the row asked for
            return .dropped
        }
    }

    /// The read of row `id` will not happen (the request threw, or the runner did not queue the row): a copy waiting
    /// for that row is dropped, so a later read of it never copies after the user was told the text could not be read.
    /// A copy waiting for another row is kept.
    public mutating func cancelWaitingTextCopy(id: Int64) {
        if waitingTextCopy?.id == id { waitingTextCopy = nil }
    }

    /// The selection is no longer the row a copy waits for (↑/↓, a click, a new query, the panel hidden).
    mutating func dropWaitingTextCopyIfMovedOn() {
        if let waiting = waitingTextCopy, selected?.id != waiting.id { waitingTextCopy = nil }
    }

    // MARK: Date pill (design §5, "Filter pills")

    /// "Date" when off, else the value: "Last 7 days", "Oct 3 – 17".
    public var datePillTitle: String {
        date?.label(now: now, time: time) ?? "Date"
    }

    /// VoiceOver value: "any time", "last 7 days". The label is "Date".
    public var datePillValue: String {
        date?.spokenValue(now: now, time: time) ?? "any time"
    }

    public var datePillHelp: String {
        (date == nil ? "Filter by the day it was taken" : "Change the date") + SearchKeyMap.shortcutHint(for: .dateFilter)
    }

    // MARK: No match (design §5, "No-match states")

    /// The buttons under the no-match message, in order. A date or a source offers "Clear filters" (it keeps the
    /// words), plus "Clear search" when words are typed. Without either the approved states keep their one button.
    public var noMatchButtons: [SearchNoMatchButton] {
        guard hasDateOrSource else { return [.clearSearch] }
        return hasText ? [.clearFilters, .clearSearch] : [.clearFilters]
    }

    /// Tooltip of a no-match button.
    public func help(for button: SearchNoMatchButton) -> String {
        switch button {
        case .clearFilters: return hasText ? "Show every screenshot that matches the words" : "Show every screenshot"
        case .clearSearch: return "Clear the words and every filter"
        }
    }

    private var hasText: Bool { ScreenshotIndex.ftsQuery(text) != nil }

    /// "Receipt screenshots from Stripe taken in the last 30 days": the screenshots the filters allow. One pattern for
    /// every combination: an optional type, then "from <source>", then "taken …".
    private var filterPhrase: String {
        let kind = chip == .all ? "screenshots" : "\(chip.title) screenshots"
        return [kind, sourceName.map { "from \($0)" }, date?.takenPhrase(now: now, time: time)].compactMap { $0 }
            .joined(separator: " ")
    }

    private var noMatchMessage: SearchMessage {
        let hint = "Try other words from the title, from the text in the image, or a tag."
        if hasText {
            let terms = text.trimmingCharacters(in: .whitespacesAndNewlines)
            let message = hasDateOrSource ? "Your filters limit this search to \(filterPhrase)." : hint
            return SearchMessage(title: "No screenshots match “\(terms)”", message: message)
        }
        if hasDateOrSource {
            return SearchMessage(title: "No \(filterPhrase)", message: "Clear filters to see every screenshot.")
        }
        if chip != .all {
            return SearchMessage(title: "No \(chip.title) screenshots", message: "Choose All to see every screenshot.")
        }
        if batchPaths != nil {
            return SearchMessage(title: "These screenshots are no longer in the index",
                                 message: "They were moved, renamed or restored since. Clear the search to see recent screenshots.")
        }
        return SearchMessage(title: "No screenshots", message: hint)
    }

    // MARK: Input (each returns true when the query changed and a search must run)

    @discardableResult
    public mutating func setText(_ newText: String) -> Bool {
        guard newText != text else { return false }
        leaveEdit()
        text = newText
        batchPaths = nil
        isBrowsing = false
        return true
    }

    /// "Search in Shotkeeper" (wave 3 ticket 04) with its text, already through `ShortcutSearchText.fieldText(from:)`.
    /// The user asked for a new search, so an open consent card is cancelled first (Cancel: nothing is sent, no status
    /// line), because the query can't change under its question (wave 2 design §9), and an open name editor is left
    /// unsaved (wave 2 decision 14), even when the text is the one already in the field. nil changes nothing: the
    /// panel opens as it was left. Returns true when the query changed and a search must run.
    @discardableResult
    public mutating func searchFromShortcut(_ newText: String?) -> Bool {
        guard let newText else { return false }
        cancelConsent()
        leaveEdit()
        return setText(newText)
    }

    @discardableResult
    public mutating func selectChip(_ newChip: SearchChip) -> Bool {
        guard newChip != chip || batchPaths != nil else { return false }
        leaveEdit()
        chip = newChip
        batchPaths = nil
        return true
    }

    /// The date filter (picker, the pill's ✕, ⌫ in the picker); nil clears it. Any change leaves a batch view.
    @discardableResult
    public mutating func setDateFilter(_ newDate: DateFilter?) -> Bool {
        guard newDate != date || batchPaths != nil else { return false }
        leaveEdit()
        date = newDate
        batchPaths = nil
        return true
    }

    /// The source filter (picker, the pill's ✕, ⌫ in the picker); nil clears it. Any change leaves a batch view.
    /// The same key with another spelling is no change, but its name is kept for the pill.
    @discardableResult
    public mutating func setSource(_ newSource: SourceFacet?) -> Bool {
        let changed = newSource?.key != source || batchPaths != nil
        if changed { leaveEdit() }
        source = newSource?.key
        sourceName = newSource?.displayName
        batchPaths = nil
        return changed
    }

    /// The source list loaded for this opening of the panel. When it still has the chosen source, its name follows
    /// the list (the most common spelling can change); when it doesn't, the source stays chosen under its old name.
    public mutating func setSources(_ list: [SourceFacet]) {
        sources = list
        if let source, let current = list.first(where: { $0.key == source }) { sourceName = current.displayName }
        refreshSourcePicker()
    }

    /// The "Clear filters" button: resets the chip, the date and the source, keeps the typed words, leaves a batch
    /// view.
    @discardableResult
    public mutating func clearFilters() -> Bool {
        let changed = hasNarrowingFilter || batchPaths != nil
        leaveEdit()
        chip = .all
        date = nil
        clearSourceValue()
        batchPaths = nil
        return changed
    }

    private mutating func clearSourceValue() {
        source = nil
        sourceName = nil
    }

    /// A tag chip in the preview: the tag goes into the field, and the chip, the date and the source are reset, so the
    /// tag is searched across all screenshots (story 20).
    @discardableResult
    public mutating func clickTag(_ tag: String) -> Bool {
        let plain = tag.hasPrefix("#") ? String(tag.dropFirst()) : tag
        let changed = plain != text || hasNarrowingFilter || batchPaths != nil
        leaveEdit()
        resetSearch()
        text = plain
        return changed
    }

    /// The "Clear search" button: clears the text, every filter and a batch.
    @discardableResult
    public mutating func clearSearch() -> Bool {
        let changed = !text.isEmpty || hasNarrowingFilter || batchPaths != nil
        leaveEdit()
        resetSearch()
        return changed
    }

    /// Esc cancels the consent card first, then the name editor, then closes an open picker, then clears the search
    /// (text, chip, date and source), and closes the window only when there is nothing to clear (wave 1 design §6,
    /// wave 2 design §9).
    public mutating func escape() -> EscapeOutcome {
        if cancelConsent() { return .cancelledConsent }
        if nameEditor != nil {
            cancelEdit()
            return .cancelledEdit
        }
        if isPickerOpen {
            closePickers()
            return .closedPicker
        }
        guard !text.isEmpty || hasNarrowingFilter else { return .close }
        resetSearch()
        return .clearedSearch
    }

    private mutating func resetSearch() {
        text = ""
        chip = .all
        date = nil
        clearSourceValue()
        batchPaths = nil
        isBrowsing = false
    }

    /// "View in Search" on a batch toast: show those files (newest first), with an empty text and no filter.
    @discardableResult
    public mutating func showBatch(_ paths: [String]) -> Bool {
        leaveEdit()
        resetSearch()
        batchPaths = paths
        return true
    }

    /// The window was hidden: a batch view does not survive it (the next open shows recent screenshots). The text
    /// and the filters stay (story 18). Returns true when the query changed.
    @discardableResult
    public mutating func windowHidden() -> Bool {
        isBrowsing = false
        closePickers()
        leaveEdit()  // leaving the panel while editing saves nothing (wave 2 decision 14)
        consentCard = nil  // hiding the panel is Cancel: nothing is sent (wave 2 design §6)
        statusLines = [:]  // the toast reports what finishes while the panel is hidden (wave 2 design §2)
        waitingTextCopy = nil  // the panel no longer shows the row
        guard batchPaths != nil else { return false }
        batchPaths = nil
        return true
    }

    // MARK: Selection

    /// ↑/↓: moves and clamps to the list; with no selection, ↓ picks the first row and ↑ the last.
    public mutating func moveSelection(by delta: Int) {
        guard !items.isEmpty else { selectedIndex = nil; return }
        let current = selectedIndex ?? (delta > 0 ? -1 : items.count)
        selectedIndex = min(max(current + delta, 0), items.count - 1)
        isBrowsing = true
        selectionMayHaveMoved()
    }

    /// A click on a row.
    public mutating func select(_ index: Int) {
        guard items.indices.contains(index) else { return }
        selectedIndex = index
        isBrowsing = true
        selectionMayHaveMoved()
    }

    // MARK: Results

    /// A search finished. Ignored (returns false) when `query` is no longer the current one. A new query selects
    /// the best match; the same query run again (window reopened, a change-feed refresh) keeps the selected row, by
    /// row id, wherever it moved in the ranking (a renamed row has a new path). A row renamed from the panel that no
    /// longer matches moves the selection to the next row and says so (wave 2 design §5.2).
    @discardableResult
    public mutating func apply(_ result: ScreenshotSearchResult, for query: ScreenshotQuery) -> Bool {
        guard query == self.query else { return false }
        let previous = lastApplied == query ? selected : nil
        let previousIndex = selectedIndex
        items = result.rows.map(SearchResultItem.init)
        matchCount = result.matchCount
        totalCount = result.totalCount
        failure = nil
        lastApplied = query
        if items.isEmpty {
            selectedIndex = nil
        } else {
            selectedIndex = previous.flatMap { previous in items.firstIndex { $0.id == previous.id } } ?? 0
        }
        if previous != nil { followPendingRename(previousIndex: previousIndex) }
        selectionMayHaveMoved()
        return true
    }

    /// A search threw. `IndexUnavailableError` (the index never opened) and other errors get readable text.
    @discardableResult
    public mutating func fail(_ error: any Error, for query: ScreenshotQuery) -> Bool {
        guard query == self.query else { return false }
        items = []
        selectedIndex = nil
        waitingTextCopy = nil
        leaveEdit()
        consentCard = nil
        matchCount = 0
        lastApplied = query
        if let unavailable = error as? IndexUnavailableError {
            failure = SearchMessage(
                title: "The screenshot index could not be opened",
                message: "\(unavailable.problem.sentence) Your screenshots are not affected. Quit and reopen Shotkeeper to try again.")
        } else {
            failure = SearchMessage(
                title: "Search failed",
                message: "\(UserFacingError.problem(for: error).sentence) Try again, or quit and reopen Shotkeeper.")
        }
        return true
    }
}
