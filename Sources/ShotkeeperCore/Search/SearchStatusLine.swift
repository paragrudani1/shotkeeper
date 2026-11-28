import Foundation

/// The status line under the preview's title (wave 2 design §2, "Where results go"): one place where Edit name and
/// Analyze Again report. A leading symbol, a first phrase in the state's color, the rest in secondary text, and an
/// optional small button at the end. At most 2 lines; `text` is the tooltip and the VoiceOver label.
///
/// It belongs to a row (`SearchWindowState.statusLines`): it stays while the row is selected, comes back when the
/// user returns to it, and is cleared when the panel hides. Ticket 08 adds its states as more factories below (and
/// cases to `SearchStatusLineAction` for "Use This Name" and "Fix Settings…").
public struct SearchStatusLine: Equatable, Sendable {
    /// The color of the symbol and the first phrase (design §2 tokens).
    public enum Tone: Equatable, Sendable {
        /// `Brand.secondaryText`: a plain notice.
        case secondary
        /// `Brand.indigoText`: Analyze Again results.
        case brand
        /// `Brand.warningText`: held or refused.
        case warning
        /// `Brand.errorText`: failed.
        case error
    }

    /// SF Symbol name of the leading 12 pt symbol.
    public var symbol: String
    public var tone: Tone
    /// The first phrase, semibold in the tone's color: "Renamed to “Invoice from Acme 2”:".
    public var lead: String
    /// The rest, regular secondary text; nil when the first phrase says it all.
    public var detail: String?
    public var button: SearchStatusLineButton?
    /// True for a line about the moment, not the row ("…so the next screenshot is selected"): it goes when the
    /// selection leaves the row instead of coming back with it.
    public var clearsWhenLeft = false

    public init(symbol: String, tone: Tone, lead: String, detail: String? = nil, button: SearchStatusLineButton? = nil,
                clearsWhenLeft: Bool = false) {
        self.symbol = symbol
        self.tone = tone
        self.lead = lead
        self.detail = detail
        self.button = button
        self.clearsWhenLeft = clearsWhenLeft
    }

    /// The whole line as one sentence: the tooltip (a third line is cut) and the VoiceOver label.
    public var text: String {
        [lead, detail].compactMap { $0 }.joined(separator: " ")
    }

    // MARK: Edit name (design §5.2)

    /// The name the user typed was taken in the folder, so the file got "Name 2". It stays with the row.
    public static func renamed(to finalName: String, taken: String) -> SearchStatusLine {
        SearchStatusLine(symbol: "checkmark.circle", tone: .secondary, lead: "Renamed to “\(finalName)”:",
                         detail: "“\(taken)” is already in this folder.")
    }

    /// The renamed row no longer matches the search, so the next row took its place. Shown on that row, announced.
    public static let renamedOutOfSearch = SearchStatusLine(
        symbol: "checkmark.circle", tone: .secondary, lead: "Renamed.",
        detail: "It no longer matches your search, so the next screenshot is selected.", clearsWhenLeft: true)

    /// Announced instead when no row is left to select (the no-match state shows).
    public static let renamedOutOfSearchNoneLeft = "Renamed. It no longer matches your search."
}

/// The small button at the end of a status line: secondary style, or the brand primary style ("Use This Name").
public struct SearchStatusLineButton: Equatable, Sendable {
    public var title: String
    public var isPrimary: Bool
    public var action: SearchStatusLineAction

    public init(title: String, isPrimary: Bool = false, action: SearchStatusLineAction) {
        self.title = title
        self.isPrimary = isPrimary
        self.action = action
    }
}

/// What a status line button does; the app performs it. Edit name's lines have no button; ticket 08 adds "Use This
/// Name" and "Fix Settings…".
public enum SearchStatusLineAction: Hashable, Sendable {}
