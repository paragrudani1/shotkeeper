import Foundation

/// Something the user did with one screenshot in Shotkeeper, and whether it counts as opening it (clean-up spec
/// "\"Never opened\"", wave 4 ticket 04). The app records an open with
/// `ScreenshotProcessor.recordOpened(rowID:after:)` once the action succeeded; that call writes nothing for an action
/// that does not count, so the rule lives here and nowhere else.
public enum ScreenshotAction: Hashable, Sendable, CaseIterable {
    // Counted: an explicit action on one screenshot (spec, story 15).
    /// Open in the default app: search ↩, a double click, the Open button, a menu Recent row.
    case open
    /// Quick Look in the search panel (Space, ⌘Y), when it opens. Moving the selection while it shows is `select`.
    case quickLook
    /// Reveal in Finder: search ⌘R and its button, a menu Recent row with ⌥.
    case reveal
    /// Copy Image (⌘C).
    case copyImage
    /// Copy Text (⇧⌘C, the badge), when text was copied.
    case copyText
    /// Dragging a result (row or preview image) out of the panel, when the drop was accepted.
    case dragOut
    /// Edit name (toast and search) and Use This Name, when the rename went through.
    case editName
    /// Analyze Again, when its result was saved.
    case analyzeAgain

    // Not counted (spec: "appearing in results, being selected or shown in the preview, a toast appearing, an Undo,
    // and anything done inside the Clean Up window").
    /// Selected in the results (click, ↑/↓), which also shows it in the preview.
    case select
    /// Listed in the results, or shown in the preview or a toast.
    case shown
    /// A chip or filter changed the results.
    case filter
    /// An Undo put it back (menu, toast, the search panel's status line).
    case undo
    /// Anything in the Clean Up window, Quick Look and Reveal included: Quick Look there is for deciding (story 22).
    case cleanUp

    /// Whether this action sets the row's `last_opened_at`.
    public var countsAsOpen: Bool {
        switch self {
        case .open, .quickLook, .reveal, .copyImage, .copyText, .dragOut, .editName, .analyzeAgain: true
        case .select, .shown, .filter, .undo, .cleanUp: false
        }
    }
}

extension SearchKey {
    /// The action this key performs on the selected screenshot; nil for a key that is not one (close, ⌫) or that is
    /// not always one: Space is Quick Look or a typed space (`SearchWindowState.spaceOpensQuickLook`), so the panel
    /// passes `.quickLook` itself when Space opened it. The app records an open only after the action succeeded
    /// (⌘E opens the editor; the rename is the action).
    public var action: ScreenshotAction? {
        switch self {
        case .up, .down: .select
        case .open: .open
        case .quickLook: .quickLook
        case .reveal: .reveal
        case .copyImage: .copyImage
        case .copyText: .copyText
        case .editName: .editName
        case .analyzeAgain: .analyzeAgain
        case .chip, .dateFilter, .sourceFilter: .filter
        case .close, .space, .deleteBackward: nil
        }
    }

    /// Whether this key's action counts as opening the screenshot (`ScreenshotAction.countsAsOpen`).
    public var countsAsOpen: Bool { action?.countsAsOpen ?? false }
}
