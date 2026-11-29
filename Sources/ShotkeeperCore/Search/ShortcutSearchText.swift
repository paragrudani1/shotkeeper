import Foundation

/// What the "Search in Shotkeeper" action types into the search field (wave 3 ticket 04; copy in
/// `docs/design/shortcuts-actions.md` §5). The app's intent passes its optional Text here, then sets the result through
/// `SearchWindowState.setText` before the panel's usual `show()`.
public enum ShortcutSearchText {
    /// nil: leave the field as it is ("Leave empty to open the window as it is"), also for blank or whitespace-only
    /// text. Otherwise the words, joined by single spaces: the field is one line, and a shortcut often passes the
    /// clipboard, which may hold a trailing newline or a copied paragraph.
    public static func fieldText(from text: String?) -> String? {
        guard let text else { return nil }
        let words = text.split(whereSeparator: \.isWhitespace)
        return words.isEmpty ? nil : words.joined(separator: " ")
    }
}
