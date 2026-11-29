import XCTest
@testable import ShotkeeperCore

/// The search window's key table (moved from the app on 2026-11-28 so ⌘ assignments are tested on Linux).
final class SearchKeyMapTests: XCTestCase {
    // MARK: Table rules (new shortcuts must keep these)

    func testNoTwoActionsShareAKey() {
        var seen: [SearchKeyTrigger: SearchKey] = [:]
        for binding in SearchKeyMap.bindings {
            if let other = seen[binding.trigger] {
                XCTFail("\(binding.trigger) is bound to both \(other) and \(binding.key)")
            }
            seen[binding.trigger] = binding.key
        }
    }

    func testCommandKeysAreLowerCaseASCIILettersOrDigits() {
        for binding in SearchKeyMap.bindings {
            guard case .command(let character) = binding.trigger else { continue }
            XCTAssertTrue(character.isASCII && (character.isLowercase || character.isNumber), "⌘\(character)")
        }
    }

    /// A ⌘ key with no ANSI physical key would do nothing on a Russian or Greek layout.
    func testEveryCommandKeyHasAPhysicalKey() {
        for binding in SearchKeyMap.bindings {
            guard case .command(let character) = binding.trigger else { continue }
            let keyCodes = (0..<128).filter { SearchKeyMap.physicalCharacter($0) == character }
            XCTAssertEqual(keyCodes.count, 1, "⌘\(character) needs exactly one physical key, found \(keyCodes)")
        }
    }

    func testTheFieldsEditingKeysStayFree() {
        for binding in SearchKeyMap.bindings {
            guard case .command(let character) = binding.trigger else { continue }
            XCTAssertFalse(SearchKeyMap.reservedCommandCharacters.contains(character),
                           "⌘\(character) belongs to the search field or macOS")
        }
    }

    func testEveryChipHasItsNumberAndTheTooltipSaysSo() {
        for chip in SearchChip.allCases {
            XCTAssertEqual(SearchKeyMap.commandShortcutText(for: .chip(chip)), "⌘\(chip.shortcutNumber)")
            XCTAssertTrue(chip.help.hasSuffix("(⌘\(chip.shortcutNumber))"), chip.help)
        }
    }

    func testCommandShortcutText() {
        XCTAssertEqual(SearchKeyMap.commandShortcutText(for: .copyImage), "⌘C")
        XCTAssertEqual(SearchKeyMap.commandShortcutText(for: .reveal), "⌘R")
        XCTAssertEqual(SearchKeyMap.commandShortcutText(for: .quickLook), "⌘Y")
        XCTAssertNil(SearchKeyMap.commandShortcutText(for: .open))
    }

    // MARK: Lookup (was the app's SearchKeyTests)

    func testPlainKeys() {
        XCTAssertEqual(SearchKeyMap.plain(keyCode: 126, modifiers: []), .up)
        XCTAssertEqual(SearchKeyMap.plain(keyCode: 125, modifiers: []), .down)
        XCTAssertEqual(SearchKeyMap.plain(keyCode: 36, modifiers: []), .open)
        XCTAssertEqual(SearchKeyMap.plain(keyCode: 76, modifiers: []), .open)
        XCTAssertEqual(SearchKeyMap.plain(keyCode: 53, modifiers: []), .close)
        XCTAssertEqual(SearchKeyMap.plain(keyCode: 49, modifiers: []), .space)
        XCTAssertNil(SearchKeyMap.plain(keyCode: 8, modifiers: []), "plain c is typing")
        XCTAssertNil(SearchKeyMap.plain(keyCode: 126, modifiers: [.shift]), "⇧↑ extends the text selection")
        XCTAssertNil(SearchKeyMap.plain(keyCode: 49, modifiers: [.shift]), "⇧Space is typing")
        XCTAssertNil(SearchKeyMap.plain(keyCode: 8, modifiers: [.command]), "⌘ keys go through performKeyEquivalent")
    }

    func testCommandKeys() {
        XCTAssertEqual(SearchKeyMap.command(keyCode: 8, modifiers: [.command], characters: "c"), .copyImage)
        XCTAssertEqual(SearchKeyMap.command(keyCode: 15, modifiers: [.command], characters: "r"), .reveal)
        XCTAssertEqual(SearchKeyMap.command(keyCode: 16, modifiers: [.command], characters: "y"), .quickLook)
        XCTAssertEqual(SearchKeyMap.command(keyCode: 18, modifiers: [.command], characters: "1"), .chip(.all))
        XCTAssertEqual(SearchKeyMap.command(keyCode: 26, modifiers: [.command], characters: "7"), .chip(.design))
        XCTAssertEqual(SearchKeyMap.command(keyCode: 8, modifiers: [.command], characters: "C"), .copyImage, "Caps Lock")
        XCTAssertNil(SearchKeyMap.command(keyCode: 28, modifiers: [.command], characters: "8"))
        XCTAssertNil(SearchKeyMap.command(keyCode: 8, modifiers: [.command, .option], characters: "c"))
        XCTAssertNil(SearchKeyMap.command(keyCode: 8, modifiers: [], characters: "c"))
    }

    func testCommandKeysWorkOnOtherLayouts() {
        // Russian: the C key types "с" (Cyrillic); the physical key decides.
        XCTAssertEqual(SearchKeyMap.command(keyCode: 8, modifiers: [.command], characters: "с"), .copyImage)
        // AZERTY: the 1 key types "&" without Shift.
        XCTAssertEqual(SearchKeyMap.command(keyCode: 18, modifiers: [.command], characters: "&"), .chip(.all))
        // Dvorak: the key labelled C is a different physical key; the typed letter decides.
        XCTAssertEqual(SearchKeyMap.command(keyCode: 34, modifiers: [.command], characters: "c"), .copyImage)
        XCTAssertNil(SearchKeyMap.command(keyCode: 8, modifiers: [.command], characters: "j"), "Dvorak J on the QWERTY C key")
        // No characters at all: the physical key.
        XCTAssertEqual(SearchKeyMap.command(keyCode: 15, modifiers: [.command], characters: nil), .reveal)
    }

    // MARK: Date filter (wave 1 ticket 02)

    func testCommandDOpensTheDatePickerOnEveryLayout() {
        XCTAssertEqual(SearchKeyMap.command(keyCode: 2, modifiers: [.command], characters: "d"), .dateFilter)
        // Russian: the D key types "в"; the physical key decides.
        XCTAssertEqual(SearchKeyMap.command(keyCode: 2, modifiers: [.command], characters: "в"), .dateFilter)
        // Dvorak: D is on the QWERTY H key; the typed letter decides.
        XCTAssertEqual(SearchKeyMap.command(keyCode: 4, modifiers: [.command], characters: "d"), .dateFilter)
        XCTAssertNil(SearchKeyMap.command(keyCode: 2, modifiers: [.command, .shift], characters: "d"))
        XCTAssertEqual(SearchKeyMap.commandShortcutText(for: .dateFilter), "⌘D")
        XCTAssertTrue(SearchWindowState().datePillHelp.hasSuffix("(⌘D)"), "the pill's tooltip names the key")
    }

    // MARK: Copy Text (wave 1 ticket 06)

    /// ⇧⌘C copies the text; ⌘C still copies the image. AppKit's `charactersIgnoringModifiers` keeps Shift ("C"), so
    /// the character is lowercased; a non-ASCII one falls back to the physical key, as for ⌘ keys.
    func testShiftCommandCCopiesTheTextOnEveryLayout() {
        XCTAssertEqual(SearchKeyMap.command(keyCode: 8, modifiers: [.command, .shift], characters: "C"), .copyText)
        XCTAssertEqual(SearchKeyMap.command(keyCode: 8, modifiers: [.command, .shift], characters: "c"), .copyText)
        // Russian: Shift on the C key types "С" (Cyrillic); the physical key decides.
        XCTAssertEqual(SearchKeyMap.command(keyCode: 8, modifiers: [.command, .shift], characters: "С"), .copyText)
        // Dvorak: C is on the QWERTY I key; the typed letter decides.
        XCTAssertEqual(SearchKeyMap.command(keyCode: 34, modifiers: [.command, .shift], characters: "C"), .copyText)
        XCTAssertNil(SearchKeyMap.command(keyCode: 8, modifiers: [.command, .shift], characters: "J"), "Dvorak J")
        XCTAssertEqual(SearchKeyMap.command(keyCode: 8, modifiers: [.command, .shift], characters: nil), .copyText)
        XCTAssertEqual(SearchKeyMap.command(keyCode: 8, modifiers: [.command], characters: "c"), .copyImage, "⌘C unchanged")
        XCTAssertNil(SearchKeyMap.command(keyCode: 8, modifiers: [.command, .shift, .option], characters: "C"))
        XCTAssertEqual(SearchKeyMap.commandShortcutText(for: .copyText), "⇧⌘C")
    }

    /// Shift is accepted for C (Copy Text) and E (Analyze Again, wave 2 ticket 07) only: ⇧⌘R, ⇧⌘D and ⇧⌘1 do nothing
    /// (⇧⌘ plus a digit types a symbol on most layouts).
    func testShiftIsAcceptedForCopyTextAndAnalyzeAgainOnly() {
        XCTAssertNil(SearchKeyMap.command(keyCode: 15, modifiers: [.command, .shift], characters: "R"))
        XCTAssertNil(SearchKeyMap.command(keyCode: 2, modifiers: [.command, .shift], characters: "D"))
        XCTAssertNil(SearchKeyMap.command(keyCode: 18, modifiers: [.command, .shift], characters: "!"))
        let shiftKeys = SearchKeyMap.bindings.compactMap { binding -> Character? in
            if case .shiftCommand(let character) = binding.trigger { return character }
            return nil
        }
        XCTAssertEqual(Set(shiftKeys), ["c", "e"])
    }

    // MARK: Edit name and Analyze Again (wave 2 ticket 07)

    /// ⌘E edits the name; matched on the lowercased ASCII character, else the physical key (`e` = key code 14).
    func testCommandEEditsTheNameOnEveryLayout() {
        XCTAssertEqual(SearchKeyMap.command(keyCode: 14, modifiers: [.command], characters: "e"), .editName)
        XCTAssertEqual(SearchKeyMap.command(keyCode: 14, modifiers: [.command], characters: "E"), .editName, "Caps Lock")
        // Russian: the E key types "у"; the physical key decides.
        XCTAssertEqual(SearchKeyMap.command(keyCode: 14, modifiers: [.command], characters: "у"), .editName)
        // Dvorak: E is on the QWERTY D key; the typed letter decides.
        XCTAssertEqual(SearchKeyMap.command(keyCode: 2, modifiers: [.command], characters: "e"), .editName)
        XCTAssertNil(SearchKeyMap.command(keyCode: 14, modifiers: [.command], characters: "p"), "a letter on the E key")
        // Not a letter or digit (Dvorak "." on the QWERTY E key): the physical key decides, like AZERTY's "&".
        XCTAssertEqual(SearchKeyMap.command(keyCode: 14, modifiers: [.command], characters: "."), .editName)
        XCTAssertEqual(SearchKeyMap.command(keyCode: 14, modifiers: [.command], characters: nil), .editName)
        XCTAssertNil(SearchKeyMap.command(keyCode: 14, modifiers: [.command, .option], characters: "e"))
        XCTAssertEqual(SearchKeyMap.commandShortcutText(for: .editName), "⌘E")
    }

    /// ⇧⌘E analyzes again (bound now so the collision tests cover it; ticket 08 performs it).
    func testShiftCommandEAnalyzesAgainOnEveryLayout() {
        XCTAssertEqual(SearchKeyMap.command(keyCode: 14, modifiers: [.command, .shift], characters: "E"), .analyzeAgain)
        XCTAssertEqual(SearchKeyMap.command(keyCode: 14, modifiers: [.command, .shift], characters: "e"), .analyzeAgain)
        // Russian: Shift on the E key types "У"; the physical key decides.
        XCTAssertEqual(SearchKeyMap.command(keyCode: 14, modifiers: [.command, .shift], characters: "У"), .analyzeAgain)
        // Dvorak: E is on the QWERTY D key.
        XCTAssertEqual(SearchKeyMap.command(keyCode: 2, modifiers: [.command, .shift], characters: "E"), .analyzeAgain)
        XCTAssertNil(SearchKeyMap.command(keyCode: 14, modifiers: [.command, .shift, .control], characters: "E"))
        XCTAssertEqual(SearchKeyMap.command(keyCode: 14, modifiers: [.command], characters: "e"), .editName, "⌘E unchanged")
        XCTAssertEqual(SearchKeyMap.commandShortcutText(for: .analyzeAgain), "⇧⌘E")
    }

    /// ⇧⌘ plus ASCII punctuation never falls back to the physical key: Dvorak types ">" for ⇧⌘. on the QWERTY E key,
    /// a Finder habit, and Analyze Again uploads in ticket 08. Non-ASCII still falls back (Russian), and plain ⌘. on
    /// that key still edits the name.
    func testShiftCommandFallsBackToThePhysicalKeyOnlyForNonASCII() {
        // Dvorak ⇧⌘.: AppKit reports ">" (or "." on some systems) on key code 14.
        XCTAssertNil(SearchKeyMap.command(keyCode: 14, modifiers: [.command, .shift], characters: ">"))
        XCTAssertNil(SearchKeyMap.command(keyCode: 14, modifiers: [.command, .shift], characters: "."))
        XCTAssertEqual(SearchKeyMap.command(keyCode: 14, modifiers: [.command], characters: "."), .editName, "⌘. unchanged")
        // Russian ⇧⌘E: the E key types "У"; the physical key decides.
        XCTAssertEqual(SearchKeyMap.command(keyCode: 14, modifiers: [.command, .shift], characters: "У"), .analyzeAgain)
        XCTAssertEqual(SearchKeyMap.command(keyCode: 8, modifiers: [.command, .shift], characters: "С"), .copyText)
        // QWERTY ⇧⌘E and ⇧⌘C.
        XCTAssertEqual(SearchKeyMap.command(keyCode: 14, modifiers: [.command, .shift], characters: "E"), .analyzeAgain)
        XCTAssertEqual(SearchKeyMap.command(keyCode: 8, modifiers: [.command, .shift], characters: "C"), .copyText)
        // No characters at all: the physical key.
        XCTAssertEqual(SearchKeyMap.command(keyCode: 14, modifiers: [.command, .shift], characters: nil), .analyzeAgain)
    }

    /// The tooltips name the keys (the footer keeps its five hints).
    func testTheEditNameAndAnalyzeAgainTooltipsNameTheirKeys() {
        XCTAssertEqual(SearchWindowState.editNameHelp, "Edit name (⌘E)")
        XCTAssertEqual(SearchWindowState.analyzeAgainHelp, "Analyze this screenshot again (⇧⌘E)")
    }

    /// The table rules for ⌘ keys hold for ⇧⌘ keys too: lower-case ASCII, one physical key, not a field key.
    func testShiftCommandKeysFollowTheCommandKeyRules() {
        for binding in SearchKeyMap.bindings {
            guard case .shiftCommand(let character) = binding.trigger else { continue }
            XCTAssertTrue(character.isASCII && character.isLowercase, "⇧⌘\(character)")
            let keyCodes = (0..<128).filter { SearchKeyMap.physicalCharacter($0) == character }
            XCTAssertEqual(keyCodes.count, 1, "⇧⌘\(character) needs exactly one physical key, found \(keyCodes)")
            XCTAssertFalse(SearchKeyMap.reservedCommandCharacters.contains(character))
        }
    }

    // MARK: Source filter (wave 1 ticket 03)

    func testCommandSOpensTheSourcePickerOnEveryLayout() {
        XCTAssertEqual(SearchKeyMap.command(keyCode: 1, modifiers: [.command], characters: "s"), .sourceFilter)
        // Russian: the S key types "ы"; the physical key decides.
        XCTAssertEqual(SearchKeyMap.command(keyCode: 1, modifiers: [.command], characters: "ы"), .sourceFilter)
        // Dvorak: S is on the QWERTY ; key; the typed letter decides.
        XCTAssertEqual(SearchKeyMap.command(keyCode: 41, modifiers: [.command], characters: "s"), .sourceFilter)
        XCTAssertNil(SearchKeyMap.command(keyCode: 1, modifiers: [.command, .option], characters: "s"),
                     "⌥⌘S is the global search shortcut")
        XCTAssertEqual(SearchKeyMap.commandShortcutText(for: .sourceFilter), "⌘S")
        XCTAssertTrue(SearchWindowState().sourcePillHelp.hasSuffix("(⌘S)"), "the pill's tooltip names the key")
    }

    func testDeleteIsAPlainKey() {
        XCTAssertEqual(SearchKeyMap.plain(keyCode: 51, modifiers: []), .deleteBackward)
        XCTAssertNil(SearchKeyMap.plain(keyCode: 51, modifiers: [.option]), "⌥⌫ deletes a word in the field")
        XCTAssertNil(SearchKeyMap.plain(keyCode: 51, modifiers: [.command]))
    }

    // MARK: Which actions count as an open (clean-up ticket 04)

    /// Spec "\"Never opened\"": open, Quick Look, reveal, copy image, copy text, drag out, edit name and Analyze Again
    /// count; being selected or shown, a filter, an Undo and anything in the Clean Up window don't.
    func testEachActionSaysWhetherItCountsAsAnOpen() {
        let expected: [ScreenshotAction: Bool] = [
            .open: true, .quickLook: true, .reveal: true, .copyImage: true, .copyText: true, .dragOut: true,
            .editName: true, .analyzeAgain: true,
            .select: false, .shown: false, .filter: false, .undo: false, .cleanUp: false,
        ]
        XCTAssertEqual(Set(expected.keys), Set(ScreenshotAction.allCases), "every action is decided here")
        for action in ScreenshotAction.allCases {
            XCTAssertEqual(action.countsAsOpen, expected[action], "\(action)")
        }
    }

    /// Every bound key maps to its action; Space is left to the panel (Quick Look or a typed space), so it never
    /// counts by itself, and nor do Esc and ⌫.
    func testEachSearchKeyMapsToItsAction() {
        let expected: [SearchKey: ScreenshotAction?] = [
            .up: .select, .down: .select, .open: .open, .close: nil, .space: nil, .copyImage: .copyImage,
            .reveal: .reveal, .quickLook: .quickLook, .dateFilter: .filter, .sourceFilter: .filter,
            .deleteBackward: nil, .copyText: .copyText, .editName: .editName, .analyzeAgain: .analyzeAgain,
        ]
        for binding in SearchKeyMap.bindings {
            if case .chip = binding.key {
                XCTAssertEqual(binding.key.action, .filter)
                XCTAssertFalse(binding.key.countsAsOpen)
                continue
            }
            guard let action = expected[binding.key] else { return XCTFail("decide \(binding.key) here") }
            XCTAssertEqual(binding.key.action, action, "\(binding.key)")
            XCTAssertEqual(binding.key.countsAsOpen, action?.countsAsOpen ?? false, "\(binding.key)")
        }
        let counted = Set(SearchKeyMap.bindings.map(\.key).filter(\.countsAsOpen))
        XCTAssertEqual(counted, [.open, .copyImage, .reveal, .quickLook, .copyText, .editName, .analyzeAgain])
    }
}
