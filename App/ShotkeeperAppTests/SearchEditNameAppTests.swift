import AppKit
import ShotkeeperCore
import XCTest
@testable import Shotkeeper

/// Edit name in the panel (wave 2 ticket 07): ⌘E, the keys while editing, ↩ through the coordinator's real
/// `FileActions.renameFromSearch` (`ScreenshotProcessor.rename(rowID:to:)`, a real file, index and undo log), the pill, the
/// announcements, the change-feed refresh keeping the row selected, and the menu's "Undo: <new title>". The rules are
/// core's (`SearchNameEditorTests`). Waits are event-based: the rename's task, and `waitForSearch(where:)`.
@MainActor
final class SearchEditNameAppTests: TempDirectoryTestCase {
    private var coordinator: AppCoordinator!
    private var controller: SearchPanelController!
    private var announced: [String] = []
    private var beeps = 0

    private var model: SearchViewModel { controller.model }
    private var index: ScreenshotIndex { coordinator.index! }

    /// Builds the coordinator and the panel for the test, on the main actor (XCTest's `setUpWithError` is
    /// nonisolated); the test closes them (`defer { close() }`).
    private func start() throws {
        coordinator = .forTesting(in: directory)
        let index = try XCTUnwrap(coordinator.index, "the test index opened")
        controller = SearchPanelController(model: SearchViewModel(debounce: .zero, search: { query, limit, now, calendar in
            try index.search(query, limit: limit, now: now, calendar: calendar)
        }, sources: { try index.sources() }))
        controller.indexChanges = { index.changes() }
        controller.resultActions.announce = { [unowned self] in self.announced.append($0) }
        controller.model.announce = { [unowned self] in self.announced.append($0) }  // a refresh's announcement
        controller.resultActions.rename = { [unowned self] rowID, name in
            try await self.coordinator.fileActions.renameFromSearch(rowID: rowID, to: name)
        }
        controller.beep = { [unowned self] in self.beeps += 1 }
    }

    private func close() {
        controller.hide()
        controller = nil
        coordinator = nil
    }

    /// A real file named `name` in `folder` (under the test directory), indexed as a processed screenshot.
    @discardableResult
    private func screenshot(_ name: String, in folder: String = "Desktop") throws -> URL {
        let dir = directory.appendingPathComponent(folder, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("\(name).png")
        try Data("png bytes".utf8).write(to: url)
        try index.save(ScreenshotRow.make(name, folder: dir.path, processedAt: Date(), type: .design))
        return url
    }

    private func showPanel() async {
        controller.show()
        await model.waitForPendingSearch()
    }

    private func save() async {
        XCTAssertTrue(controller.handle(.open), "↩ saves")
        await controller.resultActions.renameRequest?.value
    }

    // MARK: Rename

    func testCommandEThenReturnRenamesTheFileKeepsItSelectedAndTheMenuCanUndoIt() async throws {
        try start()
        defer { close() }
        let original = try screenshot("Settings window dialog")
        await showPanel()

        XCTAssertTrue(controller.handle(.editName))
        XCTAssertEqual(model.state.editingText, "Settings window dialog", "the name without its extension")
        model.setEditingText("Invoice from Acme")
        await save()

        let renamed = original.deletingLastPathComponent().appendingPathComponent("Invoice from Acme.png")
        XCTAssertTrue(FileManager.default.fileExists(atPath: renamed.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: original.path))
        XCTAssertNil(model.state.nameEditor)
        XCTAssertEqual(model.pill, .renamed)
        XCTAssertEqual(announced, ["Renamed to Invoice from Acme"])
        XCTAssertEqual(model.selected?.title, "Invoice from Acme", "shown at once")
        XCTAssertEqual(try index.lookup(byPath: renamed.path)?.titleSource, .user)

        // The menu's "Undo: <new title>" undoes it with the ordinary rename record.
        XCTAssertEqual(MenuText.undoItem(for: coordinator.undoCandidate), "Undo: Invoice from Acme")
        await coordinator.fileActions.undoLast()
        XCTAssertTrue(FileManager.default.fileExists(atPath: original.path))
    }

    /// The change feed's refresh after a rename (design §5.2): typed "settings", two rows; the selected one is renamed
    /// out of the search. Only the refresh can drop it from the list, so the wait proves the refresh ran; the next row
    /// is then selected with the status line, and the refresh's announcement follows "Renamed to …".
    func testARenameOutOfTheTypedSearchMovesTheSelectionAfterTheRefresh() async throws {
        try start()
        defer { close() }
        try screenshot("Settings window dialog")
        try screenshot("Settings for the printer")
        await showPanel()
        model.setText("settings")
        await model.waitForPendingSearch()
        XCTAssertEqual(model.state.items.count, 2)
        let renamedID = try XCTUnwrap(model.selected?.id)
        let otherID = try XCTUnwrap(model.state.items.first { $0.id != renamedID }?.id)

        XCTAssertTrue(controller.handle(.editName))
        model.setEditingText("Invoice from Acme")
        await save()
        XCTAssertEqual(model.state.items.map(\.id).contains(renamedID), true, "shown at once, still listed")

        let refreshed = await model.waitForSearch { state in !state.items.contains { $0.id == renamedID } }
        XCTAssertTrue(refreshed, "the change feed's refresh dropped the renamed row")
        XCTAssertEqual(model.state.items.map(\.id), [otherID])
        XCTAssertEqual(model.selected?.id, otherID)
        XCTAssertEqual(model.state.statusLine, .renamedOutOfSearch)
        XCTAssertEqual(announced, ["Renamed to Invoice from Acme", SearchStatusLine.renamedOutOfSearch.text])
        XCTAssertEqual(model.state.text, "settings", "the search stays")
    }

    func testATakenNameGetsANumberAndAStatusLine() async throws {
        try start()
        defer { close() }
        try screenshot("Settings window dialog")
        let taken = directory.appendingPathComponent("Desktop/Invoice from Acme.png")
        try Data("older".utf8).write(to: taken)
        await showPanel()

        XCTAssertTrue(controller.handle(.editName))
        model.setEditingText("Invoice from Acme")
        await save()

        XCTAssertEqual(try Data(contentsOf: taken), Data("older".utf8), "never replaced")
        XCTAssertEqual(model.selected?.title, "Invoice from Acme 2")
        XCTAssertEqual(model.pill, .renamed)
        XCTAssertEqual(model.state.statusLine?.text,
                       "Renamed to “Invoice from Acme 2”: “Invoice from Acme” is already in this folder.")
    }

    func testAnUnusableNameKeepsTheEditorOpenAndIsAnnounced() async throws {
        try start()
        defer { close() }
        let original = try screenshot("Settings window dialog")
        await showPanel()

        XCTAssertTrue(controller.handle(.editName))
        model.setEditingText("...")
        await save()

        XCTAssertEqual(model.state.nameEditor?.problem, "Choose a name with letters or numbers.")
        XCTAssertEqual(model.state.nameEditor?.isSaving, false)
        XCTAssertEqual(announced, ["Choose a name with letters or numbers."])
        XCTAssertTrue(FileManager.default.fileExists(atPath: original.path))
        XCTAssertNil(model.pill)
    }

    func testAFileMovedAwayClosesTheEditorWithTheMissingFilePill() async throws {
        try start()
        defer { close() }
        let original = try screenshot("Settings window dialog")
        await showPanel()
        try FileManager.default.removeItem(at: original)

        XCTAssertTrue(controller.handle(.editName))
        model.setEditingText("Invoice from Acme")
        await save()

        XCTAssertNil(model.state.nameEditor)
        XCTAssertEqual(model.pill, .problem(SearchWindowState.missingFileMessage))
        XCTAssertEqual(announced, [SearchWindowState.missingFileMessage])
    }

    // MARK: Keys while editing (design §9)

    func testWhileEditingOnlyReturnAndEscapeArePanelKeys() async throws {
        try start()
        defer { close() }
        let original = try screenshot("Settings window dialog")
        await showPanel()
        XCTAssertTrue(controller.handle(.editName))

        XCTAssertFalse(controller.handle(.up), "↑/↓ move the caret in the field")
        XCTAssertFalse(controller.handle(.space), "Space types")
        XCTAssertFalse(controller.handle(.deleteBackward))
        XCTAssertFalse(controller.handle(.copyImage), "⌘C copies the field's selected text")
        for key: SearchKey in [.reveal, .quickLook, .chip(.code), .dateFilter, .sourceFilter, .copyText, .editName,
                               .analyzeAgain] {
            XCTAssertTrue(controller.handle(key), "\(key) is ignored, and never reaches the main menu")
        }
        XCTAssertNotNil(model.state.nameEditor, "still editing")
        XCTAssertEqual(model.state.chip, .all)
        XCTAssertNil(model.state.datePicker)
        XCTAssertEqual(beeps, 0)
        XCTAssertNil(model.pill)
        XCTAssertTrue(FileManager.default.fileExists(atPath: original.path))
    }

    /// Esc order: the editor first; the typed search and the panel stay (story 34).
    func testEscapeWhileEditingCancelsOnlyTheEdit() async throws {
        try start()
        defer { close() }
        try screenshot("Settings window dialog")
        await showPanel()
        model.setText("settings")
        await model.waitForPendingSearch()
        XCTAssertTrue(controller.handle(.editName))
        model.setEditingText("Half typed")

        XCTAssertTrue(controller.handle(.close))
        XCTAssertNil(model.state.nameEditor)
        XCTAssertEqual(model.state.text, "settings")
        XCTAssertTrue(controller.isVisible)
        XCTAssertEqual(model.selected?.title, "Settings window dialog")
    }

    /// Esc while the name is saving: the editor goes, the rename still happens (the row shows it), and no pill or
    /// announcement follows (`NameEditFeedback.notShown`).
    func testEscapeWhileSavingShowsNoResult() async throws {
        try start()
        defer { close() }
        let original = try screenshot("Settings window dialog")
        await showPanel()
        controller.resultActions.rename = { [unowned self] rowID, name in
            XCTAssertTrue(self.controller.handle(.close), "Esc while saving")
            return try await self.coordinator.fileActions.renameFromSearch(rowID: rowID, to: name)
        }
        XCTAssertTrue(controller.handle(.editName))
        model.setEditingText("Invoice from Acme")
        await save()

        let renamed = original.deletingLastPathComponent().appendingPathComponent("Invoice from Acme.png")
        XCTAssertTrue(FileManager.default.fileExists(atPath: renamed.path))
        XCTAssertNil(model.state.nameEditor)
        XCTAssertEqual(model.selected?.title, "Invoice from Acme")
        XCTAssertNil(model.pill)
        XCTAssertEqual(announced, [])
        XCTAssertTrue(controller.isVisible)
    }

    /// Spec decision 14: leaving the panel while editing saves nothing.
    func testHidingThePanelCancelsTheEdit() async throws {
        try start()
        defer { close() }
        let original = try screenshot("Settings window dialog")
        await showPanel()
        XCTAssertTrue(controller.handle(.editName))
        model.setEditingText("Half typed")
        controller.hide()

        XCTAssertNil(model.state.nameEditor)
        XCTAssertTrue(FileManager.default.fileExists(atPath: original.path))
    }

    func testEditNameIsIgnoredWhileAPickerIsOpen() async throws {
        try start()
        defer { close() }
        try screenshot("Settings window dialog")
        await showPanel()
        XCTAssertTrue(controller.handle(.dateFilter))
        XCTAssertTrue(controller.handle(.editName))
        XCTAssertTrue(controller.handle(.analyzeAgain))
        XCTAssertNil(model.state.nameEditor)
        XCTAssertNotNil(model.state.datePicker, "the picker stays open")
        XCTAssertEqual(beeps, 0)
    }

    /// ⇧⌘E is bound now; it beeps until ticket 08 performs it.
    func testAnalyzeAgainBeepsUntilItExists() async throws {
        try start()
        defer { close() }
        try screenshot("Settings window dialog")
        await showPanel()
        XCTAssertTrue(controller.handle(.analyzeAgain))
        XCTAssertEqual(beeps, 1)
        XCTAssertNil(model.state.nameEditor)
    }

    // MARK: Folder line

    func testThePanelReadsTheOrganizedFolderWhenItOpens() async throws {
        try start()
        defer { close() }
        let organized = directory.appendingPathComponent("Organized", isDirectory: true)
        try screenshot("Invoice from Acme", in: "Organized/Receipts")
        controller.organizedFolder = { organized }
        await showPanel()

        let folder = model.selected?.metadata(organizedFolder: model.state.organizedFolder).last
        XCTAssertEqual(folder?.value, "Organized › Receipts")
        XCTAssertEqual(folder?.accessibilityLabel, "Folder: Organized, Receipts")
    }
}
