import XCTest
@testable import ShotkeeperCore

/// Edit name in the search window (wave 2 ticket 07), seam 3: `SearchWindowState`. The editor's life (begin, cancel,
/// the Esc order, what cancels it), the save and each result (design §5.2), the status line and the row indicator.
/// The rename itself is seam 1 (`ScreenshotProcessorTests`, `ScreenshotProcessorSubfolderTests`).
final class SearchNameEditorTests: XCTestCase {
    private let folder = "/Users/parag/Desktop"

    /// Rows with distinct ids (1, 2, 3…), named by their file stem.
    private func rows(_ names: [String], firstID: Int64 = 1) -> [IndexedScreenshot] {
        names.enumerated().map { offset, name in
            IndexedScreenshot.testRow("\(folder)/\(name).png") { $0.id = firstID + Int64(offset) }
        }
    }

    private func row(_ name: String, id: Int64, in folder: String? = nil) -> IndexedScreenshot {
        IndexedScreenshot.testRow("\(folder ?? self.folder)/\(name).png") { $0.id = id }
    }

    private func result(_ rows: [IndexedScreenshot]) -> ScreenshotSearchResult {
        ScreenshotSearchResult(rows: rows, matchCount: rows.count, totalCount: 214)
    }

    private func loaded(_ names: [String] = ["Alpha", "Bravo", "Charlie"], text: String = "",
                        selected: Int = 0) -> SearchWindowState {
        var state = SearchWindowState()
        state.setText(text)
        state.apply(result(rows(names)), for: state.query)
        state.select(selected)
        return state
    }

    // MARK: Begin and cancel

    func testBeginEditingStartsWithTheSelectedFilesNameWithoutItsExtension() {
        var state = loaded(selected: 1)
        XCTAssertNil(state.editingText)
        XCTAssertTrue(state.beginEditing())
        XCTAssertEqual(state.editingText, "Bravo")
        XCTAssertEqual(state.nameEditor?.rowID, 2)
        XCTAssertTrue(state.isEditingName)
        state.setEditingText("Bravo two")
        XCTAssertEqual(state.editingText, "Bravo two")

        var empty = SearchWindowState()
        empty.apply(result([]), for: empty.query)
        XCTAssertFalse(empty.beginEditing(), "nothing selected")
        XCTAssertNil(empty.nameEditor)
    }

    func testCancelChangesNothing() {
        var state = loaded()
        state.beginEditing()
        state.setEditingText("Something else")
        state.cancelEdit()
        XCTAssertNil(state.nameEditor)
        XCTAssertEqual(state.selected?.title, "Alpha")
        XCTAssertEqual(state.text, "")
    }

    /// Esc order (design §9): name editor → picker → clear text and filters → close.
    func testEscapeCancelsTheEditFirstThenTheWaveOneOrder() {
        var state = loaded(text: "receipt")
        state.beginEditing()
        XCTAssertEqual(state.escape(), .cancelledEdit)
        XCTAssertNil(state.nameEditor)
        XCTAssertEqual(state.text, "receipt", "Esc while editing cancels only the edit (story 34)")
        state.toggleDatePicker()
        XCTAssertEqual(state.escape(), .closedPicker)
        XCTAssertEqual(state.escape(), .clearedSearch)
        XCTAssertEqual(state.escape(), .close)
    }

    /// Only one of the editor and a picker is open at a time: ⌘E is ignored while a picker is open (the panel
    /// doesn't call this then), and opening a picker cancels the edit.
    func testTheEditorAndAPickerAreNeverOpenTogether() {
        var state = loaded()
        state.toggleDatePicker()
        XCTAssertFalse(state.beginEditing())
        XCTAssertNil(state.nameEditor)
        XCTAssertNotNil(state.datePicker, "the picker stays open")

        state.closePickers()
        state.beginEditing()
        state.toggleDatePicker()
        XCTAssertNil(state.nameEditor, "a filter cancels the edit")
        state.closePickers()
        state.setSources([SourceFacet(key: SourceKey("Slack")!, displayName: "Slack", count: 3)])
        state.beginEditing()
        state.toggleSourcePicker()
        XCTAssertNil(state.nameEditor)
    }

    /// Spec: hide, a search, a chip, a filter or a selection change cancels the edit (decision 14: leaving the panel
    /// cancels, story 41). Nothing is saved.
    func testHideSearchChipFilterOrSelectionChangeCancelsTheEdit() {
        let slack = SourceFacet(key: SourceKey("Slack")!, displayName: "Slack", count: 3)
        let cancellers: [(String, (inout SearchWindowState) -> Void)] = [
            ("hide", { $0.windowHidden() }),
            ("typing", { $0.setText("b") }),
            ("chip", { $0.selectChip(.receipt) }),
            ("date", { $0.setDateFilter(.today) }),
            ("source", { $0.setSource(slack) }),
            ("clear filters", { $0.selectChip(.code); $0.beginEditing(); $0.clearFilters() }),
            ("clear search", { $0.clearSearch() }),
            ("tag", { $0.clickTag("#coffee") }),
            ("batch", { $0.showBatch(["/a.png"]) }),
            ("arrow", { $0.moveSelection(by: 1) }),
            ("click", { $0.select(2) }),
        ]
        for (name, cancel) in cancellers {
            var state = loaded()
            state.beginEditing()
            state.setEditingText("Half typed")
            cancel(&state)
            XCTAssertNil(state.nameEditor, name)
        }
    }

    /// "Search in Shotkeeper" with text while the name editor is open drops the edit unsaved (wave 2 decision 14:
    /// a search leaves the editor), even when the text is already in the field. With no text the editor stays.
    func testASearchFromAShortcutDropsTheEdit() {
        var state = loaded(text: "alpha")
        XCTAssertTrue(state.beginEditing())
        state.setEditingText("Half typed")
        XCTAssertFalse(state.searchFromShortcut(nil))
        XCTAssertEqual(state.nameEditor?.text, "Half typed", "no text: the panel opens as it was left")

        XCTAssertTrue(state.searchFromShortcut("bravo"))
        XCTAssertNil(state.nameEditor)
        XCTAssertEqual(state.text, "bravo")

        state.apply(result(rows(["Bravo"])), for: state.query)
        state.select(0)
        XCTAssertTrue(state.beginEditing())
        XCTAssertFalse(state.searchFromShortcut("bravo"), "the same text runs no new search")
        XCTAssertNil(state.nameEditor, "but the edit is still dropped")
    }

    /// A refresh (the change feed) keeps the editor while its row is still selected, wherever it moved; a refresh
    /// that drops the row cancels it.
    func testARefreshKeepsTheEditorWhileItsRowIsStillThere() {
        var state = loaded(selected: 1)
        state.beginEditing()
        state.setEditingText("Bravo two")
        state.apply(result([row("Bravo", id: 2), row("Alpha", id: 1), row("Charlie", id: 3)]), for: state.query)
        XCTAssertEqual(state.selected?.id, 2, "the selection follows the row id")
        XCTAssertEqual(state.editingText, "Bravo two")

        state.apply(result(rows(["Alpha"])), for: state.query)
        XCTAssertNil(state.nameEditor)
    }

    // MARK: Save

    private func renamed(_ stem: String, taken: String? = nil, in folder: String? = nil) -> ManualRenameResult {
        ManualRenameResult(finalURL: URL(fileURLWithPath: "\(folder ?? self.folder)/\(stem).png"), undoRecordID: UUID(),
                           takenStem: taken)
    }

    func testSavingAsksToRenameTheEditedFileAndShowsTheRowAsRenaming() throws {
        var state = loaded(selected: 1)
        state.beginEditing()
        state.setEditingText("Bravo two")
        let commit = try XCTUnwrap(state.commitEdit())
        XCTAssertEqual(commit, NameEditCommit(rowID: 2, path: "\(folder)/Bravo.png", name: "Bravo two"))
        XCTAssertEqual(state.nameEditor?.isSaving, true)
        XCTAssertNil(state.commitEdit(), "one save at a time")
        state.setEditingText("Changed while saving")
        XCTAssertEqual(state.editingText, "Bravo two", "the field is disabled while saving")

        XCTAssertEqual(state.activity(for: 2), .renaming)
        XCTAssertNil(state.activity(for: 1))
        let item = try XCTUnwrap(state.selected)
        XCTAssertEqual(state.rowAccessibilityLabel(item, now: Date()), item.accessibilityLabel(now: Date(), time: state.time) + ", renaming")
        var closed = SearchWindowState()
        XCTAssertNil(closed.commitEdit(), "no editor")
    }

    /// The file was renamed while the editor was open (a refresh shows the row at a new path, as after Analyze Again
    /// in ticket 08): Save renames the file where it is now, not where it was when the editor opened.
    func testSavingUsesTheRowsCurrentPathAfterARefreshWhileEditing() throws {
        var state = loaded(selected: 1)
        state.beginEditing()
        state.setEditingText("Bravo two")
        state.apply(result([row("Alpha", id: 1), row("Bravo analyzed", id: 2), row("Charlie", id: 3)]), for: state.query)
        XCTAssertEqual(state.editingText, "Bravo two", "the refresh keeps the editor and its text")
        let commit = try XCTUnwrap(state.commitEdit())
        XCTAssertEqual(commit, NameEditCommit(rowID: 2, path: "\(folder)/Bravo analyzed.png", name: "Bravo two"))
    }

    /// Design §5.2 "Success": the editor closes, the title shows the new name at once, "Renamed to …" is announced,
    /// and the row stays selected by id after the refresh, wherever the new name ranks it.
    func testASuccessfulRenameClosesTheEditorAndKeepsTheRowSelectedAfterTheRefresh() throws {
        var state = loaded(text: "report", selected: 0)
        state.beginEditing()
        state.setEditingText("Zulu report")
        let commit = try XCTUnwrap(state.commitEdit())
        XCTAssertEqual(state.finishEdit(commit, renamed: renamed("Zulu report")), .renamed(announcement: "Renamed to Zulu report"))
        XCTAssertNil(state.nameEditor)
        XCTAssertNil(state.activity(for: 1))
        XCTAssertEqual(state.selected?.title, "Zulu report", "shown at once, before the refresh")
        XCTAssertEqual(state.selected?.path, "\(folder)/Zulu report.png")
        XCTAssertNil(state.statusLine, "no clash, nothing to say beyond the pill")

        state.apply(result([row("Bravo", id: 2), row("Charlie", id: 3), row("Zulu report", id: 1)]), for: state.query)
        XCTAssertEqual(state.selected?.id, 1)
        XCTAssertEqual(state.selectedIndex, 2)
        XCTAssertNil(state.takeAnnouncement())
    }

    func testSavingTheSameNameClosesTheEditorWithoutARename() throws {
        var state = loaded()
        state.beginEditing()
        let commit = try XCTUnwrap(state.commitEdit())
        XCTAssertEqual(state.finishEdit(commit, renamed: renamed("Alpha")), .unchanged)
        XCTAssertNil(state.nameEditor)
        XCTAssertEqual(state.selected?.title, "Alpha")
    }

    /// Design §5.2 "Name clash": the pill, plus a status line that stays with the row.
    func testATakenNameLeavesAStatusLineThatStaysWithTheRow() throws {
        var state = loaded()
        state.beginEditing()
        state.setEditingText("Invoice from Acme")
        let commit = try XCTUnwrap(state.commitEdit())
        let feedback = state.finishEdit(commit, renamed: renamed("Invoice from Acme 2", taken: "Invoice from Acme"))
        XCTAssertEqual(feedback, .renamed(announcement: "Renamed to Invoice from Acme 2"))
        let line = try XCTUnwrap(state.statusLine)
        XCTAssertEqual(line.text, "Renamed to “Invoice from Acme 2”: “Invoice from Acme” is already in this folder.")
        XCTAssertEqual(line.lead, "Renamed to “Invoice from Acme 2”:")
        XCTAssertEqual(line.symbol, "checkmark.circle")
        XCTAssertEqual(line.tone, .secondary)
        XCTAssertNil(line.button)

        state.apply(result([row("Invoice from Acme 2", id: 1), row("Bravo", id: 2), row("Charlie", id: 3)]), for: state.query)
        XCTAssertEqual(state.statusLine, line, "still there after the refresh")
        state.moveSelection(by: 1)
        XCTAssertNil(state.statusLine, "another row has nothing to say")
        state.moveSelection(by: -1)
        XCTAssertEqual(state.statusLine, line, "it comes back with its row")
        state.windowHidden()
        XCTAssertNil(state.statusLine, "cleared when the panel hides")
    }

    /// A clash line goes away when the row is renamed again without one.
    func testARenameWithoutAClashClearsTheRowsLine() throws {
        var state = loaded()
        state.beginEditing()
        _ = state.finishEdit(try XCTUnwrap(state.commitEdit()), renamed: renamed("Alpha 2", taken: "Alpha"))
        XCTAssertNotNil(state.statusLine)
        state.beginEditing()
        _ = state.finishEdit(try XCTUnwrap(state.commitEdit()), renamed: renamed("Omega"))
        XCTAssertNil(state.statusLine)
    }

    /// Design §5.2: a renamed row that no longer matches moves the selection to the next row, with the status line
    /// "Renamed. It no longer matches your search, so the next screenshot is selected.", announced once.
    func testARenamedRowThatNoLongerMatchesSelectsTheNextRowAndSaysSo() throws {
        var state = loaded(text: "report", selected: 1)
        state.beginEditing()
        _ = state.finishEdit(try XCTUnwrap(state.commitEdit()), renamed: renamed("Holiday photo"))
        // A refresh that started before the rename still lists the old path: the selection waits on the row.
        state.apply(result(rows(["Alpha", "Bravo", "Charlie"])), for: state.query)
        XCTAssertEqual(state.selected?.id, 2)
        XCTAssertNil(state.takeAnnouncement())

        state.apply(result([row("Alpha", id: 1), row("Charlie", id: 3)]), for: state.query)
        XCTAssertEqual(state.selected?.id, 3, "the next screenshot took its place")
        let message = "Renamed. It no longer matches your search, so the next screenshot is selected."
        XCTAssertEqual(state.statusLine?.text, message)
        XCTAssertEqual(state.takeAnnouncement(), message)
        XCTAssertNil(state.takeAnnouncement(), "announced once")

        state.apply(result([row("Alpha", id: 1), row("Charlie", id: 3)]), for: state.query)
        XCTAssertEqual(state.selected?.id, 3, "a later refresh changes nothing")
        state.moveSelection(by: -1)
        state.moveSelection(by: 1)
        XCTAssertNil(state.statusLine, "a line about the moment, not about the row")
    }

    func testARenamedLastRowThatNoLongerMatchesSelectsTheRowBefore() throws {
        var state = loaded(text: "report", selected: 2)
        state.beginEditing()
        _ = state.finishEdit(try XCTUnwrap(state.commitEdit()), renamed: renamed("Holiday photo"))
        state.apply(result([row("Alpha", id: 1), row("Bravo", id: 2)]), for: state.query)
        XCTAssertEqual(state.selected?.id, 2)

        var only = loaded(["Alpha"], text: "report")
        only.beginEditing()
        _ = only.finishEdit(try XCTUnwrap(only.commitEdit()), renamed: renamed("Holiday photo"))
        only.apply(result([]), for: only.query)
        XCTAssertNil(only.selected)
        XCTAssertEqual(only.takeAnnouncement(), "Renamed. It no longer matches your search.")
    }

    /// Moving on before the refresh: the refresh does not move the selection the user chose.
    func testMovingOnBeforeTheRefreshKeepsTheUsersSelection() throws {
        var state = loaded(text: "report", selected: 1)
        state.beginEditing()
        _ = state.finishEdit(try XCTUnwrap(state.commitEdit()), renamed: renamed("Holiday photo"))
        state.select(0)
        state.apply(result([row("Alpha", id: 1), row("Charlie", id: 3)]), for: state.query)
        XCTAssertEqual(state.selected?.id, 1)
        XCTAssertNil(state.statusLine)
        XCTAssertNil(state.takeAnnouncement())
    }

    // MARK: Errors (spec "Errors", design §5.2)

    func testAnUnusableNameKeepsTheEditorOpenWithTheMessage() throws {
        for error in [ManualRenameError.unusableName("..."), FileOrganizerError.invalidStem("...")] as [any Error] {
            var state = loaded()
            state.beginEditing()
            state.setEditingText("...")
            let commit = try XCTUnwrap(state.commitEdit())
            XCTAssertEqual(state.finishEdit(commit, failed: error),
                           .editorStays(message: "Choose a name with letters or numbers."))
            XCTAssertEqual(state.nameEditor?.problem, "Choose a name with letters or numbers.")
            XCTAssertEqual(state.nameEditor?.isSaving, false)
            XCTAssertEqual(state.editingText, "...", "the text stays, to be fixed")
            state.setEditingText("Fixed")
            XCTAssertNil(state.nameEditor?.problem, "typing brings the key hint back")
        }
    }

    func testAMissingFileClosesTheEditor() throws {
        var state = loaded()
        state.beginEditing()
        let commit = try XCTUnwrap(state.commitEdit())
        XCTAssertEqual(state.finishEdit(commit, failed: FileOrganizerError.sourceMissing("\(folder)/Alpha.png")), .fileMissing)
        XCTAssertNil(state.nameEditor)
        XCTAssertEqual(state.selected?.title, "Alpha", "nothing was renamed")
    }

    func testOtherErrorsKeepTheEditorWithAReadableMessage() throws {
        let cases: [(any Error, String)] = [
            (FileOrganizerError.io(operation: "rename", path: "/secret/path", errno: 5),
             "Could not rename: the file system refused the rename (error 5)."),
            (UndoError.originalPathOccupied("/secret/path"), "Could not rename: another file now has the original name."),
            (CocoaError(.fileWriteOutOfSpace), "Could not rename: something went wrong."),
        ]
        for (error, message) in cases {
            var state = loaded()
            state.beginEditing()
            let commit = try XCTUnwrap(state.commitEdit())
            XCTAssertEqual(state.finishEdit(commit, failed: error), .editorStays(message: message))
            XCTAssertEqual(state.nameEditor?.problem, message)
            XCTAssertFalse(message.contains("/secret"), "no path, no String(describing:)")
        }
    }

    /// The editor was cancelled while saving (the panel hid, or Esc): the rename happened, so the row shows it, but
    /// no editor, status line, pill or announcement comes (`.notShown`; the app performs nothing for it).
    func testAResultAfterTheEditorWasCancelledLeavesNoEditorOrLine() throws {
        var state = loaded()
        state.beginEditing()
        let commit = try XCTUnwrap(state.commitEdit())
        state.windowHidden()
        XCTAssertEqual(state.finishEdit(commit, renamed: renamed("Alpha 2", taken: "Alpha")), .notShown)
        XCTAssertNil(state.nameEditor)
        XCTAssertNil(state.statusLine)
        XCTAssertEqual(state.selected?.title, "Alpha 2")

        var escaped = loaded()
        escaped.beginEditing()
        let same = try XCTUnwrap(escaped.commitEdit())
        XCTAssertEqual(escaped.escape(), .cancelledEdit)
        XCTAssertEqual(escaped.finishEdit(same, renamed: renamed("Alpha")), .notShown, "unchanged, but not shown")

        var failed = loaded()
        failed.beginEditing()
        let other = try XCTUnwrap(failed.commitEdit())
        failed.cancelEdit()
        XCTAssertEqual(failed.finishEdit(other, failed: ManualRenameError.unusableName("")), .notShown)
        XCTAssertEqual(failed.finishEdit(other, failed: FileOrganizerError.sourceMissing("")), .notShown,
                       "no missing-file pill either")
        XCTAssertNil(failed.nameEditor, "a cancelled editor does not reopen with the error")

        // The user opened the editor again before the late result came: it is not theirs to show or close.
        failed.beginEditing()
        let late = try XCTUnwrap(failed.commitEdit())
        failed.cancelEdit()
        failed.beginEditing()
        _ = failed.finishEdit(late, failed: ManualRenameError.unusableName(""))
        XCTAssertNil(failed.nameEditor?.problem)
        _ = failed.finishEdit(late, failed: FileOrganizerError.sourceMissing(""))
        XCTAssertNotNil(failed.nameEditor, "the new editor stays open")
    }

    // MARK: Folder line (design §5.1)

    private func folderRow(_ path: String, organized: String?) -> SearchMetadataRow? {
        let item = SearchResultItem(IndexedScreenshot.testRow(path))
        return item.metadata(organizedFolder: organized).first { $0.label == "Folder" }
    }

    /// Inside the organized folder: the path from the organized folder down, joined with " › ", the full path in
    /// the tooltip, and VoiceOver "Folder: Screenshots, Chats, Slack". Anywhere else: the folder name, as before.
    func testTheFolderLineShowsThePathInsideTheOrganizedFolder() throws {
        let organized = "/Users/parag/Pictures/Screenshots"
        let nested = try XCTUnwrap(folderRow("\(organized)/Chats/Slack/Launch plan.png", organized: organized))
        XCTAssertEqual(nested.value, "Screenshots › Chats › Slack")
        XCTAssertEqual(nested.help, "\(organized)/Chats/Slack")
        XCTAssertEqual(nested.accessibilityLabel, "Folder: Screenshots, Chats, Slack")

        let sorted = try XCTUnwrap(folderRow("\(organized)/Receipts/Invoice.png", organized: organized + "/"))
        XCTAssertEqual(sorted.value, "Screenshots › Receipts", "a trailing slash in the setting changes nothing")

        let top = try XCTUnwrap(folderRow("\(organized)/Invoice.png", organized: organized))
        XCTAssertEqual(top.value, "Screenshots")
        XCTAssertEqual(top.accessibilityLabel, "Folder: Screenshots")

        let elsewhere = try XCTUnwrap(folderRow("/Users/parag/Desktop/Invoice.png", organized: organized))
        XCTAssertEqual(elsewhere.value, "Desktop")
        XCTAssertNil(elsewhere.help)
        XCTAssertEqual(elsewhere.accessibilityLabel, "Folder: Desktop")

        let lookalike = try XCTUnwrap(folderRow("\(organized) Old/Receipts/Invoice.png", organized: organized))
        XCTAssertEqual(lookalike.value, "Receipts", "a sibling whose name starts the same is not inside")

        XCTAssertEqual(folderRow("/Users/parag/Desktop/Invoice.png", organized: nil)?.value, "Desktop")
        XCTAssertEqual(folderRow("/x.png", organized: organized)?.value, "/")
    }
}
