import AppKit
import ShotkeeperCore
import SwiftUI
import XCTest
@testable import Shotkeeper

/// The search window (PR 2). Each entry is rendered light and dark by `SearchSnapshotsTests`.
/// Add a state with ONE line here (see `UISnapshotCatalog`).
@MainActor
enum SearchSnapshots {
    static var all: [UISnapshot] {
        [
            UISnapshot("search-results") { Fixtures.search(selected: 1) },
            UISnapshot("search-chip-selected") { Fixtures.search(text: "receipt", chip: .receipt) },
            UISnapshot("search-copied") { Fixtures.search(copied: true) },
            UISnapshot("search-file-missing") { Fixtures.search(problem: SearchWindowState.missingFileMessage) },
            UISnapshot("search-batch") { Fixtures.search(batch: true, selected: 2) },
            UISnapshot("search-no-match") { Fixtures.search(text: "zebra crossing", rows: []) },
            UISnapshot("search-empty-index") { Fixtures.search(rows: [], total: 0) },
            UISnapshot("search-index-error") { Fixtures.searchIndexError() },
            UISnapshot("search-date-custom") { Fixtures.search(rows: Array(Fixtures.searchRows.prefix(5)), date: .novemberWeek, datePicker: true) },
            UISnapshot("search-no-match-filters-only") { Fixtures.search(chip: .receipt, rows: [], date: .yesterday) },
            UISnapshot("search-no-match-filters") { Fixtures.search(text: "stripe", chip: .receipt, rows: [], date: .last30Days) },
            UISnapshot("search-filters-on") { Fixtures.search(chip: .receipt, date: .last30Days, source: "Mail") },
            UISnapshot("search-source-picker") { Fixtures.search(sourcePicker: true) },
            UISnapshot("search-source-long") { Fixtures.search(rows: [], source: "Microsoft Remote Desktop Connection Client for Mac") },
            UISnapshot("search-text-copied") { Fixtures.searchText(.done, pill: .textCopied) },
            UISnapshot("search-text-reading") { Fixtures.searchText(.pending) },
            UISnapshot("search-text-failed") { Fixtures.searchText(.failed, pill: .problem(SearchWindowState.textFailedMessage)) },
            UISnapshot("search-text-none") { Fixtures.searchText(.noText, pill: .noText) },
            UISnapshot("search-edit-name") { Fixtures.searchEditName(.editing) },
            UISnapshot("search-edit-name-error") { Fixtures.searchEditName(.unusableName) },
            UISnapshot("search-edit-name-clash") { Fixtures.searchEditName(.clash) },
            // Analyze Again (wave 2 ticket 08, design §5.3, §5.4) on the selected invoice.
            UISnapshot("search-analyze-waiting") { Fixtures.searchAnalyze(.waiting) },
            UISnapshot("search-analyze-analyzing") { Fixtures.searchAnalyze(.analyzing) },
            UISnapshot("search-analyze-held") { Fixtures.searchAnalyze(.held) },
            UISnapshot("search-analyze-renamed") { Fixtures.searchAnalyze(.renamed) },
            UISnapshot("search-analyze-kept-your-name") { Fixtures.searchAnalyze(.keptYourName) },
            UISnapshot("search-analyze-kept-restored") { Fixtures.searchAnalyze(.keptRestored) },
            UISnapshot("search-analyze-excluded") { Fixtures.searchAnalyze(.excluded) },
            UISnapshot("search-analyze-paused") { Fixtures.searchAnalyze(.paused) },
            UISnapshot("search-analyze-failed") { Fixtures.searchAnalyze(.failed) },
            UISnapshot("search-row-indicators") { Fixtures.searchAnalyze(.rowIndicators) },
            // Analyze Again asks first (wave 2 ticket 09, design §5.3, §6): the consent card, a dropped request, not
            // available.
            UISnapshot("search-consent") { Fixtures.searchAnalyze(.consentCloudflare) },
            UISnapshot("search-consent-custom-endpoint") { Fixtures.searchAnalyze(.consentCustomEndpoint) },
            UISnapshot("search-analyze-dropped") { Fixtures.searchAnalyze(.dropped) },
            UISnapshot("search-analyze-unavailable") { Fixtures.searchAnalyze(.unavailable) },
        ]
    }
}

@MainActor
final class SearchSnapshotsTests: XCTestCase {
    func testRenderSearchInLightAndDark() throws {
        try UISnapshotWriter.write(SearchSnapshots.all)
    }

    /// The fixture rows have distinct ids, so `finishEdit` renames the selected invoice in `search-edit-name-clash`,
    /// not another row (review of PR 42: with every id 0 it renamed the Tweet row).
    func testTheEditNameClashSnapshotRenamesTheSelectedInvoice() throws {
        XCTAssertEqual(Set(Fixtures.searchRows.map(\.id)).count, Fixtures.searchRows.count, "distinct row ids")
        let (state, pill) = Fixtures.searchEditNameState(.clash)
        XCTAssertEqual(pill, .renamed)
        XCTAssertEqual(state.selectedIndex, 1)
        XCTAssertEqual(state.selected?.id, Fixtures.searchRows[1].id)
        XCTAssertEqual(state.selected?.title, "Invoice from Acme 2")
        XCTAssertEqual(state.selected?.path, "\(Fixtures.organizedFolder)/Receipts/Invoice from Acme 2.png")
        XCTAssertEqual(state.items.first?.title, "Tweet semiconductor flashcards", "the other rows keep their names")
        XCTAssertEqual(state.statusLine?.text,
                       "Renamed to “Invoice from Acme 2”: “Invoice from Acme” is already in this folder.")
    }
}

@MainActor
extension Fixtures {
    // MARK: Search window

    private static func shot(_ title: String, folder: String = "/Users/parag/Desktop", source: String?, type: ContentType,
                             minutes: Double, tags: [String], description: String) -> IndexedScreenshot {
        var row = ScreenshotRow.make(title, folder: folder, originalFilename: "Screenshot.png",
                                     capturedAt: now.addingTimeInterval(minutes * 60),
                                     processedAt: now.addingTimeInterval(minutes * 60 + 4),
                                     titleConfidence: 0.9, source: source, type: type, description: description, tags: tags)
        // No text, so no Copy Text badge: since ticket 07 a never-read row shows one, and the screens other than the
        // `search-text-*` states stay as they were (those set their own status).
        row.textStatus = .noText
        return row
    }

    static let searchRows: [IndexedScreenshot] = [
        shot("Tweet semiconductor flashcards", source: "x.com", type: .tweet, minutes: -6,
             tags: ["semiconductor", "flashcards", "chips"],
             description: "A thread of flashcards that explains how chips are made, from wafers to packaging."),
        // Sorted into a subfolder of the organized folder: the Folder line reads "Screenshots › Receipts" (wave 2).
        shot("Invoice from Acme Cloud Services for November", folder: "\(organizedFolder)/Receipts", source: "Mail",
             type: .receipt, minutes: -74,
             tags: ["invoice", "acme", "billing"], description: "November invoice for cloud hosting, total $248.12, due December 5."),
        shot("Swift concurrency error in Xcode", source: "Xcode", type: .code, minutes: -1_440,
             tags: ["swift", "xcode", "concurrency"], description: "Compiler error: sending 'fm' risks causing data races."),
        shot("Slack thread about the launch plan", source: "Slack", type: .chat, minutes: -5 * 1_440,
             tags: ["launch", "planning"], description: "Team discussion of the launch date and who writes the release notes."),
        shot("Figma onboarding mockup", folder: "/Users/parag/Pictures/Screenshots", source: "Figma", type: .design,
             minutes: -7 * 1_440, tags: ["onboarding", "mockup"], description: "Five-step setup flow with indigo step dots."),
        shot("Blue Bottle coffee receipt", source: "Wallet", type: .receipt, minutes: -8 * 1_440,
             tags: ["coffee", "receipt"], description: "Receipt for two lattes and a pastry, total $14.75."),
        shot("How SQLite FTS5 ranks results", source: "sqlite.org", type: .article, minutes: -12 * 1_440,
             tags: ["sqlite", "search"], description: "Documentation page about the bm25 ranking function."),
        shot("Uber receipt from SFO", source: nil, type: .receipt, minutes: -20 * 1_440,
             tags: ["travel", "receipt"], description: "Ride from SFO to downtown San Francisco, total $52.30."),
    ].enumerated().map { offset, row in
        var row = row
        row.id = Int64(offset + 1)  // ids identify list rows
        return row
    }

    /// The organized folder in Settings (the Figma row is in it, the invoice in its Receipts subfolder).
    static let organizedFolder = "/Users/parag/Pictures/Screenshots"

    /// The source list the panel loads (`ScreenshotIndex.sources()`): many sources, one long name (design §7).
    static let searchSources: [SourceFacet] = [
        ("Slack", 64), ("X", 41), ("GitHub", 27), ("Mail", 18), ("Xcode", 12),
        ("Microsoft Remote Desktop Connection Client for Mac", 9), ("console.cloud.google.com", 4), ("Figma", 3),
        ("Wallet", 2), ("sqlite.org", 1),
    ].map { SourceFacet(key: SourceKey($0.0)!, displayName: $0.0, count: $0.1) }

    static func search(text: String = "", chip: SearchChip = .all, batch: Bool = false, rows: [IndexedScreenshot]? = nil,
                       total: Int = 214, selected: Int = 0, copied: Bool = false, problem: String? = nil,
                       date: DateFilter? = nil, datePicker: Bool = false, source: String? = nil,
                       sourcePicker: Bool = false) -> some View {
        var state = SearchWindowState(now: now, time: time)
        state.organizedFolder = organizedFolder
        state.setSources(total == 0 ? [] : searchSources)  // an empty index has no source: the pill is disabled
        if batch { state.showBatch(Array(searchRows.prefix(4)).map(\.path)) }
        state.setText(text)
        if chip != .all { state.selectChip(chip) }
        if let date { state.setDateFilter(date) }  // setting nil would leave the batch view
        if let source { state.setSource(searchSources.first { $0.displayName == source }) }
        if datePicker { state.toggleDatePicker() }
        if sourcePicker { state.toggleSourcePicker() }
        var shown = rows ?? (batch ? Array(searchRows.prefix(4)) : searchRows)
        if rows == nil, let type = chip.contentType { shown = shown.filter { $0.contentType == type } }
        if rows == nil, let key = state.source { shown = shown.filter { $0.sourceAppOrSite.flatMap(SourceKey.init) == key } }
        state.apply(ScreenshotSearchResult(rows: shown, matchCount: shown.count, totalCount: total), for: state.query)
        for _ in 0..<selected { state.moveSelection(by: 1) }
        return searchView(state, copied: copied, problem: problem)
    }

    /// Copy Text states (ticket 06): the selected first row has `status` (with its text when `done`), and `pill` is
    /// what ⇧⌘C just showed. The badge follows the status: Copy Text, Reading text…, Read text again, or none.
    static func searchText(_ status: TextStatus, pill: SearchPill? = nil) -> some View {
        var state = SearchWindowState(now: now, time: time)
        var rows = searchRows
        rows[0].textStatus = status
        rows[0].recognizedText = status == .done ? "Semiconductor flashcards\n1. Wafer: a thin slice of silicon" : nil
        rows[0].textError = status == .failed ? "VNErrorDomain 9" : nil
        state.apply(ScreenshotSearchResult(rows: rows, matchCount: rows.count, totalCount: 214), for: state.query)
        return searchView(state, copied: false, problem: nil, pill: pill)
    }

    /// Edit name (wave 2 ticket 07, design §5.2) on the invoice: the editor open, the editor with the unusable-name
    /// error, and the result of a name that was taken (the "✓ Renamed" pill and the status line).
    enum EditNameSnapshot {
        case editing, unusableName, clash
    }

    static func searchEditName(_ stage: EditNameSnapshot) -> some View {
        let (state, pill) = searchEditNameState(stage)
        return searchView(state, copied: false, problem: nil, pill: pill)
    }

    /// The state behind `searchEditName(_:)`, checked by `testTheEditNameClashSnapshotRenamesTheSelectedInvoice`.
    static func searchEditNameState(_ stage: EditNameSnapshot) -> (SearchWindowState, SearchPill?) {
        var state = SearchWindowState(now: now, time: time)
        state.organizedFolder = organizedFolder
        state.setSources(searchSources)
        state.apply(ScreenshotSearchResult(rows: searchRows, matchCount: searchRows.count, totalCount: 214), for: state.query)
        state.moveSelection(by: 1)
        state.beginEditing()
        var pill: SearchPill?
        switch stage {
        case .editing:
            break
        case .unusableName:
            state.setEditingText("...")
            if let commit = state.commitEdit() {
                _ = state.finishEdit(commit, failed: ManualRenameError.unusableName("..."))
            }
        case .clash:
            state.setEditingText("Invoice from Acme")
            if let commit = state.commitEdit() {
                let final = URL(fileURLWithPath: "\(organizedFolder)/Receipts/Invoice from Acme 2.png")
                _ = state.finishEdit(commit, renamed: ManualRenameResult(finalURL: final, undoRecordID: UUID(),
                                                                         takenStem: "Invoice from Acme"))
            }
            pill = .renamed
        }
        return (state, pill)
    }

    /// Analyze Again states (wave 2 ticket 08) on the selected invoice (row 2), through core's state machine.
    enum AnalyzeSnapshot {
        case waiting, analyzing, held, renamed, keptYourName, keptRestored, excluded, paused, failed, rowIndicators
        case consentCloudflare, consentCustomEndpoint, dropped, unavailable
    }

    /// The question Settings asks for `backend`, not allowed yet (ticket 09's card shows it word for word).
    static func consentAvailability(_ backend: AppSettings.Backend) -> AnalyzeAgainAvailability {
        var settings = AppSettings()
        settings.backend = backend
        settings.clairicAccountID = "0123456789abcdef0123456789abcdef"
        settings.customEndpointURL = URL(string: "http://gpu-box.lan:8080/v1")
        settings.customModelName = "inkling-2-mini"
        settings.uploadGrants = []
        // The real gate's answer (a saved token for Cloudflare): set up, not allowed.
        let readiness = BackendGate.readiness(settings: settings, hasClairicToken: true)
        return AnalyzeAgainAvailability(settings: settings, readiness: readiness, generation: 0)
    }

    static func searchAnalyze(_ stage: AnalyzeSnapshot) -> some View {
        searchView(searchAnalyzeState(stage), copied: false, problem: nil)
    }

    static func searchAnalyzeState(_ stage: AnalyzeSnapshot) -> SearchWindowState {
        var state = SearchWindowState(now: now, time: time)
        state.organizedFolder = organizedFolder
        state.setSources(searchSources)
        var rows = searchRows
        if stage == .keptYourName {
            rows[1].path = "\(organizedFolder)/Receipts/Acme March.png"
            rows[1].titleSource = .user
        }
        state.apply(ScreenshotSearchResult(rows: rows, matchCount: rows.count, totalCount: 214), for: state.query)
        state.moveSelection(by: 1)
        state.analyzeAgainAvailability = .available(.cloudflare)
        let invoice = rows[1]
        let id = invoice.id
        let receipts = "\(organizedFolder)/Receipts"
        func finished(_ outcome: ReanalysisOutcome) {
            _ = state.finishAnalyzeAgain(rowID: id, .finished(ReanalysisReport(outcome: outcome, before: invoice)))
        }
        switch stage {
        case .waiting:
            _ = state.pressAnalyzeAgain()
        case .analyzing:
            _ = state.pressAnalyzeAgain()
            _ = state.setAnalyzeAgainJobs([id: .running])
        case .held:
            _ = state.pressAnalyzeAgain()
            _ = state.setAnalyzeAgainJobs([id: .held(.needsAttention("Cloudflare API token is not set"))])
        case .renamed:
            finished(.updated(finalURL: URL(fileURLWithPath: "\(receipts)/Acme Cloud invoice November 2026.png"),
                              renamed: true, moved: false, titleKept: nil, suggestedTitle: nil))
        case .keptYourName:
            finished(.updated(finalURL: URL(fileURLWithPath: invoice.path), renamed: false, moved: false,
                              titleKept: .yourName, suggestedTitle: "Acme invoice for November"))
        case .keptRestored:
            finished(.updated(finalURL: URL(fileURLWithPath: invoice.path), renamed: false, moved: false,
                              titleKept: .restoredByUndo, suggestedTitle: nil))
        case .excluded:
            finished(.refused(.excluded(ExcludeRules.Rule(.filenameContains, "1Password"))))
        case .paused:
            finished(.refused(.paused(until: now.addingTimeInterval(32 * 60))))
        case .failed:
            _ = state.finishAnalyzeAgain(rowID: id, .failed(UserFacingProblem(message: "Cloudflare API token was rejected",
                                                                               needsSettings: true)))
        case .rowIndicators:
            // Design §5.4: analyzing (spinner), queued (clock) and held (clock in the warning color) on three rows.
            _ = state.setAnalyzeAgainJobs([rows[0].id: .running, id: .queued, rows[2].id: .held(.offline)])
        case .consentCloudflare:
            state.analyzeAgainAvailability = consentAvailability(.clairic)
            _ = state.pressAnalyzeAgain()
        case .consentCustomEndpoint:
            state.analyzeAgainAvailability = consentAvailability(.customEndpoint)
            _ = state.pressAnalyzeAgain()
        case .dropped:
            finished(.skipped(.awaitingConsent))
        case .unavailable:
            state.analyzeAgainAvailability = .unavailable(reason: "Cloudflare API token is not set")
            _ = state.pressAnalyzeAgain()
        }
        return state
    }

    static func searchIndexError() -> some View {
        var state = SearchWindowState()
        let problem = UserFacingProblem(message: "the index file is damaged")  // core maps SQLITE_NOTADB to this
        state.fail(IndexUnavailableError(problem: problem), for: state.query)
        return searchView(state, copied: false, problem: nil)
    }

    private static func searchView(_ state: SearchWindowState, copied: Bool, problem: String?,
                                   pill: SearchPill? = nil) -> some View {
        let model = SearchViewModel(state: state, now: { now }, time: time) { _, _, _, _ in throw CancellationError() }
        if copied { model.showCopied() }
        if let problem { model.showProblem(problem) }
        switch pill {
        case .copied?: model.showCopied()
        case .renamed?: model.showRenamed()
        case .textCopied?: model.showTextCopied()
        case .noText?: model.showNoText()
        case .problem(let message)?: model.showProblem(message)
        case nil: break
        }
        return SearchView(model: model, actions: .none, opaqueBackground: true)
    }
}

extension DateFilter {
    /// Nov 14 – 21, 2026: the fixture week ending on `Fixtures.now`, which holds the first five search rows.
    static let novemberWeek = DateFilter.days(from: CalendarDay(year: 2026, month: 11, day: 14),
                                              through: CalendarDay(year: 2026, month: 11, day: 21))
}
