import Foundation

/// The status line under the preview's title (wave 2 design §2, "Where results go"): one place where Edit name and
/// Analyze Again report. A leading symbol, a first phrase in the state's color, the rest in secondary text, and an
/// optional small button at the end. At most 2 lines; `text` is the tooltip and the VoiceOver label.
///
/// It belongs to a row (`SearchWindowState.statusLines`): it stays while the row is selected, comes back when the
/// user returns to it, and is cleared when the panel hides. Analyze Again's lines are in `AnalyzeAgain.swift`.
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
    /// The old title, struck through after the first phrase (Analyze Again's turn-over, design §2): "Analyzed again
    /// ~~Settings window dialog~~". Nil for every other line.
    public var struckTitle: String?
    /// The detail and the button sit on a second line ("Kept your name" with its suggestion and Use This Name, design
    /// §5.3), so the button never wraps into the middle of the quote.
    public var detailOnOwnLine = false
    /// The symbol is a 12 pt spinner instead of `symbol` ("Analyzing…").
    public var showsSpinner = false

    public init(symbol: String, tone: Tone, lead: String, detail: String? = nil, button: SearchStatusLineButton? = nil,
                clearsWhenLeft: Bool = false, struckTitle: String? = nil, detailOnOwnLine: Bool = false,
                showsSpinner: Bool = false) {
        self.symbol = symbol
        self.tone = tone
        self.lead = lead
        self.detail = detail
        self.button = button
        self.clearsWhenLeft = clearsWhenLeft
        self.struckTitle = struckTitle
        self.detailOnOwnLine = detailOnOwnLine
        self.showsSpinner = showsSpinner
    }

    /// The whole line as one sentence: the tooltip (a third line is cut) and the VoiceOver label. A struck title
    /// reads as "(was “Settings window dialog”)".
    public var text: String {
        [lead, struckTitle.map { "(was “\($0)”)" }, detail].compactMap { $0 }.joined(separator: " ")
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

/// What a status line button does; the app performs it (wave 2 ticket 08). Edit name's lines have no button.
public enum SearchStatusLineAction: Hashable, Sendable {
    /// "Use This Name": rename the row's file to the title Analyze Again suggested (`useSuggestedName`).
    case useSuggestedName(String)
    /// "Fix Settings…": open Settings › Model (the backend's problem, or the consent question until ticket 09).
    case fixSettings
    /// "Undo": put back the rename or move of an Analyze Again whose analysis was not saved (`.notSaved`), through
    /// its undo record (`undoFromStatusLine`).
    case undo(UUID)
}
