import Foundation

/// A ⌘ key of the Clean Up window (design §11). The app performs it (`CleanUpCheck.perform(_:close:)`).
public enum CleanUpKey: Hashable, Sendable, CaseIterable {
    case keep, quickLook, reveal, selectAll, selectNone, showOnlyTicked, stop, moveToTrash, undo, close, checkAgain
}

/// The Clean Up window's ⌘ keys and their lookup. The window matches them in `performKeyEquivalent` with the exact
/// modifiers, before the main menu (docs/wiki/appkit-gotchas.md).
///
/// Not SwiftUI `keyboardShortcut` buttons: for two buttons on the same letter, ⌘ and ⇧⌘, SwiftUI runs the ⇧⌘ one for
/// ⌘ in about a third of new windows (CI run 46208483919: 7 of 20 windows; in Clean Up ⌘A ran ⇧⌘A's Select None in
/// 5 of 15), so ⌘A could clear the ticks and ⌘R could check again (docs/wiki/clean-up.md, "Key routing").
public enum CleanUpKeyMap {
    /// ⌘ plus a character (lower-case ASCII), and ⌘⌫ by key code (`moveToTrash`).
    public static let commandKeys: [Character: CleanUpKey] = [
        "k": .keep, "y": .quickLook, "r": .reveal, "a": .selectAll, "t": .showOnlyTicked, ".": .stop, "z": .undo,
        "w": .close,
    ]
    /// ⇧⌘ plus a lower-case ASCII letter.
    public static let shiftCommandKeys: [Character: CleanUpKey] = ["a": .selectNone, "r": .checkAgain]

    /// A ⌘ or ⇧⌘ key; nil for any other modifiers (⌥, ⌃) or a key the window doesn't use, so the main menu gets it.
    /// The key is the typed character, lowercased, when it is ASCII (with Shift held AppKit reports "A"), else the
    /// physical key (Cyrillic or Greek layouts type other letters), as `SearchKeyMap.command` matches.
    public static func command(keyCode: Int, modifiers: HotKeyShortcut.Modifiers, characters: String?) -> CleanUpKey? {
        let table: [Character: CleanUpKey]
        switch modifiers {
        case [.command]:
            if keyCode == KeyCode.delete { return .moveToTrash }
            table = commandKeys
        case [.command, .shift]:
            table = shiftCommandKeys
        default:
            return nil
        }
        if let typed = characters?.lowercased(), typed.count == 1, let first = typed.first, first.isASCII {
            return table[first]
        }
        guard let character = SearchKeyMap.physicalCharacter(keyCode) else { return nil }
        return table[character]
    }
}
