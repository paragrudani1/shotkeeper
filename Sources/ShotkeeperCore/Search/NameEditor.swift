import Foundation

// Edit name in the search window (wave 2 spec "Rename by hand from the search window", design §5.2, §9). The rename
// itself is `ScreenshotProcessor.rename(_:to:)`, run by the app (`FileActions+Retitle`); this decides when the editor
// is open, what saving asks for, and what each result shows.

/// The open name editor: the selected title turned into a field.
public struct NameEditorState: Equatable, Sendable {
    /// The row being renamed; the editor closes when the selection leaves it.
    public var rowID: Int64
    /// The field's text. It starts as the file's name without its extension.
    public var text: String
    /// The error line in place of the key hint ("Choose a name with letters or numbers."); nil shows the hint.
    public var problem: String?
    /// Between ↩ / Save and the result: Save and the field are disabled.
    public var isSaving = false

    /// The editor shows a spinner in place of the key hint only when saving takes longer than this (design §5.2).
    public static let spinnerDelay: TimeInterval = 0.3
    /// The key hint at the start of the editor's hint row (the toast's wording, without its middle dot).
    public static let keyHint = "↩ Save  esc Cancel"
}

/// What saving asks the app to do: rename the file at `path` to what the user typed.
public struct NameEditCommit: Equatable, Sendable {
    public var rowID: Int64
    public var path: String
    public var name: String
}

/// What the panel shows after a save (design §5.2). The editor and the status line are already updated in the state.
public enum NameEditFeedback: Equatable, Sendable {
    /// The file has the new name: the "✓ Renamed" pill, and this announcement ("Renamed to Invoice from Acme 2").
    case renamed(announcement: String)
    /// The name was already the file's name: the editor closed, nothing was renamed.
    case unchanged
    /// The editor stays open with this error line, which is also announced.
    case editorStays(message: String)
    /// The file was moved or deleted since it was indexed: the editor closed, and the existing missing-file pill
    /// (`SearchWindowState.missingFileMessage`) shows and is announced.
    case fileMissing
    /// The editor was cancelled or the panel hidden while saving: nothing is shown or announced (a renamed row
    /// still shows its new name).
    case notShown
}

/// A rename saved from the panel, until the change feed's refresh shows the row at `finalPath` (or without it).
struct PendingRename: Equatable, Sendable {
    var rowID: Int64
    var finalPath: String
}

/// Something happening to a result row, shown at the row's end (design §5.4).
public enum SearchRowActivity: Equatable, Sendable {
    /// Its name is being saved: a 12 pt spinner (after 0.3 s).
    case renaming
    /// Analyze Again is waiting in the queue: `clock`, in the warning color when the queue is held.
    case waitingToAnalyze(held: Bool)
    /// Analyze Again is running: a 12 pt spinner.
    case analyzing

    /// What VoiceOver appends to the row's label.
    public var spokenSuffix: String {
        switch self {
        case .renaming: return ", renaming"
        case .waitingToAnalyze: return ", waiting to analyze"
        case .analyzing: return ", analyzing"
        }
    }
}

extension SearchWindowState {
    /// The ✎ button's tooltip; the key comes from `SearchKeyMap`, as the Copy Text badge's does.
    public static var editNameHelp: String {
        "Edit name (\(SearchKeyMap.commandShortcutText(for: .editName) ?? ""))"
    }

    /// The ✦ button's tooltip (design §5.1) when no row is selected; `analyzeAgainButton` has the row's variants.
    public static var analyzeAgainHelp: String {
        "Analyze this screenshot again (\(SearchKeyMap.commandShortcutText(for: .analyzeAgain) ?? ""))"
    }

    /// The editor's error line for a name the sanitizer leaves nothing of (spec copy).
    public static let unusableNameMessage = "Choose a name with letters or numbers."
    /// How long "✓ Renamed" stays on the image (the "✓ Copied" timing).
    public static let renamedPillDuration = copiedPillDuration

    // MARK: Editor

    /// The field's text while the editor is open.
    public var editingText: String? { nameEditor?.text }

    public var isEditingName: Bool { nameEditor != nil }

    /// ⌘E or the ✎ button: the selected title becomes a field holding the file's name without its extension. Returns
    /// false (nothing opens) without a selection, while a picker is open (the two are never open together), while
    /// a name is being saved, or while the consent card is open (a control behind it must not act: with Full
    /// Keyboard Access, ✎ then ↩ would otherwise be Allow; review of PR #47).
    @discardableResult
    public mutating func beginEditing() -> Bool {
        guard let selected, !isPickerOpen, consentCard == nil, nameEditor?.isSaving != true else { return false }
        nameEditor = NameEditorState(rowID: selected.id, text: selected.title)
        return true
    }

    /// Typing in the field. A shown error line gives way to the key hint again. Ignored while saving.
    public mutating func setEditingText(_ text: String) {
        guard var editor = nameEditor, !editor.isSaving, editor.text != text else { return }
        editor.text = text
        editor.problem = nil
        nameEditor = editor
    }

    /// Esc, the Cancel button: the title comes back unchanged and nothing is saved.
    public mutating func cancelEdit() {
        nameEditor = nil
    }

    /// The user did something else in the panel (a search, a chip, a filter, a tag, a batch, hiding it): an open
    /// editor is cancelled, and a rename waiting for its refresh no longer moves the selection.
    mutating func leaveEdit() {
        nameEditor = nil
        pendingRename = nil
    }

    /// ↩ or Save: what to rename, and the editor shows that it is saving. Nil when no editor is open or a save is
    /// already running. The path is the row's current one, not the one it had when the editor opened: a refresh
    /// while editing (another rename, Analyze Again in ticket 08) may have moved the file.
    public mutating func commitEdit() -> NameEditCommit? {
        guard var editor = nameEditor, !editor.isSaving,
              let item = items.first(where: { $0.id == editor.rowID }) else { return nil }
        editor.isSaving = true
        nameEditor = editor
        return NameEditCommit(rowID: editor.rowID, path: item.path, name: editor.text)
    }

    /// The editor of `commit` is still open and saving (it was not cancelled meanwhile, e.g. by hiding the panel).
    private func isSaving(_ commit: NameEditCommit) -> Bool {
        nameEditor?.rowID == commit.rowID && nameEditor?.isSaving == true
    }

    // MARK: Results (design §5.2)

    /// The rename of `commit` worked. The row shows its new name at once, the editor closes, and the selection
    /// stays on the row after the change feed's refresh (`apply`). A name that was taken leaves a status line. When
    /// the editor was cancelled or hidden meanwhile, only the row's name changes (`.notShown`).
    public mutating func finishEdit(_ commit: NameEditCommit, renamed result: ManualRenameResult) -> NameEditFeedback {
        let shown = isSaving(commit)
        if shown { nameEditor = nil }
        let final = result.finalURL.standardizedFileURL
        let finalStem = final.deletingPathExtension().lastPathComponent
        let index = items.firstIndex(where: { $0.id == commit.rowID })
        // The app renames the row's path in the index at save time (`ScreenshotProcessor.rename(rowID:to:)`), so a
        // file a sort moved since the last refresh comes back at its new path: no undo record means no rename.
        guard final.path != URL(fileURLWithPath: commit.path).standardizedFileURL.path, result.undoRecordID != nil else {
            if let index { items[index].path = final.path }
            return shown ? .unchanged : .notShown
        }
        if let index {
            items[index].path = final.path
            items[index].title = finalStem
            items[index].titleSource = .user
        }
        guard shown else { return .notShown }
        statusLines[commit.rowID] = result.takenStem.map { SearchStatusLine.renamed(to: finalStem, taken: $0) }
        pendingRename = PendingRename(rowID: commit.rowID, finalPath: final.path)
        return .renamed(announcement: "Renamed to \(finalStem)")
    }

    /// The rename of `commit` threw. Spec "Errors": an unusable name and other errors keep the editor open with a
    /// readable line (never `String(describing:)`); a missing file closes it. `.notShown` when the editor is gone.
    public mutating func finishEdit(_ commit: NameEditCommit, failed error: any Error) -> NameEditFeedback {
        guard isSaving(commit) else { return .notShown }
        let feedback: NameEditFeedback
        switch error {
        case ManualRenameError.unusableName, FileOrganizerError.invalidStem:
            feedback = .editorStays(message: Self.unusableNameMessage)
        case FileOrganizerError.sourceMissing:
            feedback = .fileMissing
        default:
            let message = "Could not rename: \(UserFacingError.problem(for: error).message)"
            feedback = .editorStays(message: message.hasSuffix(".") ? message : message + ".")
        }
        if case .editorStays(let message) = feedback {
            nameEditor?.isSaving = false
            nameEditor?.problem = message
        } else {
            nameEditor = nil
        }
        return feedback
    }

    /// After a refresh with the same query (`apply`): a renamed row that is still listed stays selected (by id); one
    /// that no longer matches gives its place to the next row, with a status line and an announcement.
    mutating func followPendingRename(previousIndex: Int?) {
        guard let pending = pendingRename else { return }
        if let index = items.firstIndex(where: { $0.id == pending.rowID }) {
            // A refresh that started before the rename still shows the old path: wait for the next one.
            if items[index].path == pending.finalPath { pendingRename = nil }
            return
        }
        pendingRename = nil
        guard !items.isEmpty else {
            pendingAnnouncement = SearchStatusLine.renamedOutOfSearchNoneLeft
            return
        }
        let index = min(previousIndex ?? 0, items.count - 1)
        selectedIndex = index
        statusLines[items[index].id] = .renamedOutOfSearch
        pendingAnnouncement = SearchStatusLine.renamedOutOfSearch.text
    }

    /// The selection may be on another row now (↑/↓, a click, a refresh): what belonged to the row it left goes.
    mutating func selectionMayHaveMoved() {
        dropWaitingTextCopyIfMovedOn()
        let id = selected?.id
        if let editor = nameEditor, editor.rowID != id { nameEditor = nil }
        if let card = consentCard, card.rowID != id { consentCard = nil }  // a selection change is Cancel (design §6)
        if let pending = pendingRename, pending.rowID != id { pendingRename = nil }
        statusLines = statusLines.filter { !$0.value.clearsWhenLeft || $0.key == id }
    }

    /// An announcement the state made on its own, once (the app posts it after a refresh).
    public mutating func takeAnnouncement() -> String? {
        defer { pendingAnnouncement = nil }
        return pendingAnnouncement
    }

    // MARK: Status line and row indicator

    /// The status line under the selected title; nil shows none, so the default preview is unchanged. While the row
    /// has an Analyze Again job, the job's state ("Waiting to analyze…", "Analyzing…", held) is the line.
    public var statusLine: SearchStatusLine? {
        guard let selected else { return nil }
        if let job = analyzeAgainJobs[selected.id] { return .analyzeAgainJob(job, time: time, now: now) }
        return statusLines[selected.id]
    }

    /// What is happening to row `id` (design §5.4).
    public func activity(for id: Int64) -> SearchRowActivity? {
        if let editor = nameEditor, editor.rowID == id, editor.isSaving { return .renaming }
        switch analyzeAgainJobs[id] {
        case .running?: return .analyzing
        case .queued?: return .waitingToAnalyze(held: false)
        case .held?: return .waitingToAnalyze(held: true)
        case nil: return nil
        }
    }

    /// The row's VoiceOver label with its activity: "Invoice from Acme, Mail, today 4:24 PM, renaming".
    public func rowAccessibilityLabel(_ item: SearchResultItem, now: Date) -> String {
        item.accessibilityLabel(now: now, time: time) + (activity(for: item.id)?.spokenSuffix ?? "")
    }
}
