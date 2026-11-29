import XCTest
@testable import ShotkeeperCore

/// Analyze Again asks first (wave 2 ticket 09), seam 3: `SearchWindowState`'s consent card (the asking state, Allow
/// and the "destination changed" drop, Cancel and everything that counts as Cancel, the Esc order, the keys). The
/// grant itself is Settings' path (`BackendGate.granting`, `AppCoordinator.allowUploads`) and the request is
/// `UserUploadRequests`'; the end-to-end tests here drive those core pieces the way the app does.
final class SearchConsentCardTests: XCTestCase {
    private let folder = "/Users/parag/Desktop"
    private let click = Date(timeIntervalSince1970: 1_800_000_000.25)

    private func row(_ name: String, id: Int64) -> IndexedScreenshot {
        IndexedScreenshot.testRow("\(folder)/\(name).png") {
            $0.id = id
            $0.title = name
        }
    }

    private var rows: [IndexedScreenshot] {
        [row("Alpha", id: 1), row("Settings window dialog", id: 2), row("Charlie", id: 3)]
    }

    private func loaded(_ availability: AnalyzeAgainAvailability) -> SearchWindowState {
        var state = SearchWindowState()
        state.apply(ScreenshotSearchResult(rows: rows, matchCount: 3, totalCount: 214), for: state.query)
        state.select(1)
        state.analyzeAgainAvailability = availability
        return state
    }

    /// Clairic set up, Cloudflare not allowed.
    private var clairicNotAllowed: AppSettings {
        var settings = AppSettings()
        settings.backend = .clairic
        settings.clairicAccountID = "0123456789abcdef0123456789abcdef"
        settings.uploadGrants = []
        return settings
    }

    private func availability(_ settings: AppSettings, _ requests: UserUploadRequests,
                              hasToken: Bool = true) -> AnalyzeAgainAvailability {
        AnalyzeAgainAvailability(settings: settings, readiness: BackendGate.readiness(settings: settings, hasClairicToken: hasToken),
                                 generation: requests.generation)
    }

    private func openCard(_ state: inout SearchWindowState) throws -> AnalyzeAgainConsentCard {
        guard case .askConsent(let card) = state.pressAnalyzeAgain() else {
            XCTFail("expected the consent card")
            throw CancellationError()
        }
        return card
    }

    // MARK: Asking

    /// No grant at the press: the card shows the `ConsentRequest` captured then, in Settings' words, plus what happens
    /// to this screenshot. Nothing is queued, no status line, ✦ looks pressed, and the opening is announced.
    func testAPressWithoutAGrantOpensTheCardAndSendsNothing() throws {
        let requests = UserUploadRequests()
        var state = loaded(availability(clairicNotAllowed, requests))
        let card = try openCard(&state)

        XCTAssertEqual(state.consentCard, card)
        XCTAssertEqual(card.rowID, 2)
        XCTAssertEqual(card.title, "Screenshots will be sent to your Cloudflare account.")
        XCTAssertEqual(card.title, try XCTUnwrap(BackendGate.consentRequest(for: clairicNotAllowed)).prompt + ".",
                       "Settings' question, word for word")
        XCTAssertEqual(AnalyzeAgainConsentCard.message,
                       "Allow it to analyze this screenshot now. Shotkeeper then also sends each new screenshot there "
                       + "to name it. Older screenshots are sent only when you ask.")
        XCTAssertEqual(card.announcement, "Screenshots will be sent to your Cloudflare account. Allow or Cancel.")
        XCTAssertTrue(state.analyzeAgainJobs.isEmpty, "nothing queued")
        XCTAssertNil(state.statusLine, "asking: no status line")
        XCTAssertEqual(state.analyzeAgainButton?.isPressed, true)
        XCTAssertEqual(state.analyzeAgainButton?.looksDisabled, false)
        XCTAssertEqual(state.analyzeAgainButton?.accessibilityHint,
                       "Sends this screenshot to your Cloudflare account again. Asks first")
        XCTAssertEqual(state.pressAnalyzeAgain(), .alreadyQueued, "a second press while asking does nothing")
        XCTAssertEqual(state.consentCard, card)
    }

    /// The card names each destination as Settings does: a custom endpoint by its address, OpenRouter by its model.
    func testTheCardNamesTheDestinationLikeSettings() throws {
        var custom = AppSettings()
        custom.backend = .customEndpoint
        custom.customEndpointURL = URL(string: "http://gpu-box.lan:8080/v1")
        custom.customModelName = "inkling"
        custom.uploadGrants = []
        var state = loaded(AnalyzeAgainAvailability(settings: custom, readiness: BackendGate.readiness(
            settings: custom, hasClairicToken: false), generation: 0))
        var card = try openCard(&state)
        XCTAssertEqual(card.title, "Screenshots will be sent to http://gpu-box.lan:8080.")
        XCTAssertEqual(card.consent.destination, .customEndpoint(host: "gpu-box.lan"))

        var openRouter = AppSettings()
        openRouter.backend = .openRouter
        openRouter.uploadGrants = []
        state = loaded(AnalyzeAgainAvailability(settings: openRouter, readiness: BackendGate.readiness(
            settings: openRouter, hasClairicToken: false, hasOpenRouterKey: true), generation: 0))
        card = try openCard(&state)
        let model = OpenRouterBackend.effectiveModel(openRouter.openRouterModel)
        XCTAssertEqual(card.title, BackendGate.openRouterConsentPrompt(model: model) + ".")
        XCTAssertEqual(card.consent.request.openRouterModel, model)
    }

    /// Opening the card closes a picker or the editor: only one of them is open at a time (design §9).
    func testOpeningTheCardClosesAPickerOrTheEditor() throws {
        var state = loaded(.asksFirst(AnalyzeAgainConsent(request: try XCTUnwrap(BackendGate.consentRequest(for: clairicNotAllowed)),
                                                          generation: 0)))
        state.toggleDatePicker()
        XCTAssertTrue(state.isPickerOpen)
        _ = try openCard(&state)
        XCTAssertFalse(state.isPickerOpen)

        state = loaded(state.analyzeAgainAvailability)
        XCTAssertTrue(state.beginEditing())
        _ = try openCard(&state)
        XCTAssertNil(state.nameEditor)
    }

    // MARK: Nothing behind the card acts (review of PR #47)

    /// With Full Keyboard Access, Space can press a control behind the card. Each one does nothing while the card is
    /// open, so ↩ meant for it (Save in the editor) can't turn into Allow. The app also disables them (`SearchView`).
    private func asking() throws -> SearchWindowState {
        var state = loaded(.asksFirst(AnalyzeAgainConsent(
            request: try XCTUnwrap(BackendGate.consentRequest(for: clairicNotAllowed)), generation: 0)))
        _ = try openCard(&state)
        return state
    }

    func testEditNameDoesNothingWhileTheCardIsOpen() throws {
        var state = try asking()
        XCTAssertFalse(state.beginEditing())
        XCTAssertNil(state.nameEditor)
        XCTAssertNotNil(state.consentCard, "still asking")

        XCTAssertTrue(state.cancelConsent())
        XCTAssertTrue(state.beginEditing(), "works again once the card is gone")
    }

    func testThePickersDoNotOpenWhileTheCardIsOpen() throws {
        var state = try asking()
        state.toggleDatePicker()
        XCTAssertNil(state.datePicker)
        XCTAssertFalse(state.toggleSourcePicker(), "nothing opened")
        XCTAssertNil(state.sourcePicker)
        XCTAssertNotNil(state.consentCard, "still asking")

        XCTAssertTrue(state.cancelConsent())
        state.toggleDatePicker()
        XCTAssertNotNil(state.datePicker, "works again once the card is gone")
        XCTAssertTrue(state.toggleSourcePicker())
        XCTAssertNotNil(state.sourcePicker)
    }

    /// A status line can't show while the card is open on its row, but its buttons are guarded too: Use This Name,
    /// Undo and Fix Settings… do nothing.
    func testStatusLineButtonsDoNothingWhileTheCardIsOpen() throws {
        var state = try asking()
        let record = UUID()
        let suggestion = SearchStatusLine(symbol: "sparkles", tone: .brand, lead: "Analyzed again. Kept your name.",
                                          button: SearchStatusLineButton(title: "Use This Name", isPrimary: true,
                                                                         action: .useSuggestedName("Acme invoice")))
        let notSaved = SearchStatusLine(symbol: "exclamationmark.triangle.fill", tone: .warning, lead: "Not saved:",
                                        button: SearchStatusLineButton(title: "Undo", action: .undo(record)))
        state.statusLines[2] = suggestion
        XCTAssertNil(state.useSuggestedName("Acme invoice"))
        state.statusLines[2] = notSaved
        XCTAssertNil(state.undoFromStatusLine(record))
        XCTAssertEqual(state.statusLines[2], notSaved, "the button stays")
        XCTAssertFalse(state.fixSettingsFromStatusLine)
        XCTAssertNotNil(state.consentCard, "still asking")

        XCTAssertTrue(state.cancelConsent())
        XCTAssertTrue(state.fixSettingsFromStatusLine)
        XCTAssertNotNil(state.undoFromStatusLine(record), "works again once the card is gone")
        state.statusLines[2] = suggestion
        XCTAssertNotNil(state.useSuggestedName("Acme invoice"))
    }

    // MARK: Allow

    /// Allow with nothing changed: the app grants the captured request through Settings' path (grant time now, so new
    /// screenshots are covered too), then issues a request with the generation after that grant, which `decide`
    /// accepts for this older file. The row goes straight to "Waiting to analyze…".
    func testAllowWithNothingChangedGrantsThroughTheSettingsPathAndQueues() throws {
        let requests = UserUploadRequests()
        var settings = clairicNotAllowed
        var state = loaded(availability(settings, requests))
        _ = try openCard(&state)

        guard case .grant(let rowID, let request, let said) = state.allowConsent(current: availability(settings, requests)) else {
            return XCTFail("expected a grant")
        }
        XCTAssertEqual(rowID, 2)
        XCTAssertEqual(said, "Waiting to analyze")
        XCTAssertNil(state.consentCard)
        XCTAssertEqual(state.analyzeAgainJobs[2], .queued)
        XCTAssertEqual(state.statusLine?.text, "Waiting to analyze…")
        XCTAssertEqual(state.analyzeAgainButton?.isEnabled, false)

        // What the app does with it: `AppCoordinator.allowUploads` → `BackendGate.granting`; the grant change
        // invalidates earlier requests; then `FileActions.analyzeAgain` issues one with the new generation.
        settings = BackendGate.granting(request.destination, expectedEndpoint: request.endpoint,
                                        expectedOpenRouterModel: request.openRouterModel, in: settings, at: click)
        requests.invalidateAll()
        let grant = try XCTUnwrap(settings.grant(for: .cloudflare))
        XCTAssertEqual(grant.grantedAt, Date(timeIntervalSince1970: 1_800_000_001), "from now on, as in Settings")
        XCTAssertEqual(BackendGate.readiness(settings: settings, hasClairicToken: true), .ready)
        let issued = try XCTUnwrap(requests.request(forSelectedIn: settings, madeIn: requests.generation))
        let taken = click.addingTimeInterval(-86_400)
        XCTAssertEqual(UploadConsent.decide(settings: settings, capturedAt: taken,
                                            userRequest: requests.authorization(for: issued)), .allow)
        XCTAssertEqual(UploadConsent.decide(settings: settings, capturedAt: taken), .skip(.takenBeforeGrant(grantedAt: grant.grantedAt)),
                       "older screenshots are sent only when the user asks")
        XCTAssertEqual(state.allowConsent(current: availability(settings, requests)), .none, "a second Allow does nothing")
    }

    /// A settings change while the card is open: Allow grants nothing, nothing is queued, and the row says "The
    /// destination changed. Analyze again." Backend switched (even back again), endpoint or model changed, allowed or
    /// granted elsewhere meanwhile, or the backend no longer set up.
    func testAllowAfterASettingsChangeGrantsNothingAndSaysTheDestinationChanged() throws {
        typealias Change = (String, (inout AppSettings, UserUploadRequests) -> Void, Bool)
        let changes: [Change] = [
            ("backend switched", { settings, requests in settings.backend = .openRouter; requests.invalidateAll() }, true),
            ("X → Y → X", { settings, requests in
                settings.backend = .openRouter
                requests.invalidateAll()
                settings.backend = .clairic
                requests.invalidateAll()
            }, true),
            ("allowed in Settings meanwhile", { settings, requests in
                settings = BackendGate.granting(.cloudflare, in: settings)
                requests.invalidateAll()
            }, true),
            ("token removed", { _, _ in }, false),
        ]
        for (name, change, hasToken) in changes {
            let requests = UserUploadRequests()
            var settings = clairicNotAllowed
            var state = loaded(availability(settings, requests))
            _ = try openCard(&state)
            let grantsBefore = settings.uploadGrants
            change(&settings, requests)

            let allow = state.allowConsent(current: availability(settings, requests, hasToken: hasToken))
            let line = "The destination changed. Analyze again."
            XCTAssertEqual(allow, .dropped(rowID: 2, announcement: line), name)
            XCTAssertNil(state.consentCard, name)
            XCTAssertTrue(state.analyzeAgainJobs.isEmpty, "\(name): nothing queued")
            XCTAssertEqual(state.statusLine?.text, line, name)
            XCTAssertEqual(state.statusLine?.tone, .warning, name)
            if name != "allowed in Settings meanwhile" {
                XCTAssertEqual(settings.uploadGrants, grantsBefore, "\(name): the card granted nothing")
            }
        }
    }

    /// A custom endpoint edited while the card is open: a new address is a new question, never granted by the old card.
    func testAnEndpointChangeWhileAskingIsDropped() throws {
        let requests = UserUploadRequests()
        var settings = AppSettings()
        settings.backend = .customEndpoint
        settings.customEndpointURL = URL(string: "http://gpu-box.lan:8080/v1")
        settings.customModelName = "inkling"
        settings.uploadGrants = []
        var state = loaded(availability(settings, requests))
        _ = try openCard(&state)
        settings.customEndpointURL = URL(string: "http://other-box.lan:8080/v1")
        requests.invalidateAll()
        guard case .dropped = state.allowConsent(current: availability(settings, requests)) else {
            return XCTFail("expected the drop")
        }
    }

    /// Allow granted, but the request could not be issued after all: the row says the destination changed.
    func testARequestThatCouldNotBeIssuedAfterAllowIsDropped() throws {
        let requests = UserUploadRequests()
        var state = loaded(availability(clairicNotAllowed, requests))
        _ = try openCard(&state)
        _ = state.allowConsent(current: availability(clairicNotAllowed, requests))
        XCTAssertEqual(state.analyzeAgainDropped(rowID: 2), "The destination changed. Analyze again.")
        XCTAssertTrue(state.analyzeAgainJobs.isEmpty)
        XCTAssertEqual(state.statusLine, .analyzeAgainDropped)
    }

    // MARK: Cancel and what counts as Cancel

    func testCancelEscapeSelectionChangeAndHidingSendNothingAndLeaveNoLine() throws {
        let consent = AnalyzeAgainConsent(request: try XCTUnwrap(BackendGate.consentRequest(for: clairicNotAllowed)),
                                          generation: 0)
        var state = loaded(.asksFirst(consent))

        _ = try openCard(&state)
        XCTAssertTrue(state.cancelConsent(), "Cancel, or a click outside the card")
        XCTAssertFalse(state.cancelConsent())

        _ = try openCard(&state)
        XCTAssertEqual(state.escape(), .cancelledConsent)

        _ = try openCard(&state)
        state.moveSelection(by: 1)
        XCTAssertNil(state.consentCard, "a selection change")

        state.select(1)
        _ = try openCard(&state)
        state.windowHidden()
        XCTAssertNil(state.consentCard, "hiding the panel")

        for id: Int64 in [1, 2, 3] {
            XCTAssertNil(state.statusLines[id])
            XCTAssertNil(state.analyzeAgainJobs[id])
        }
        XCTAssertEqual(state.allowConsent(current: .asksFirst(consent)), .none, "Allow after Cancel does nothing")
    }

    /// "Search in Shotkeeper" with text while the card is open (wave 3 final review): the user asked for a new search,
    /// so the card is cancelled first (nothing sent, no line) and then the text is searched; the query never changes
    /// under the question (design §9). The same text cancels too. With no text the card and the query stay.
    func testASearchFromAShortcutCancelsTheCardThenSearches() throws {
        let consent = AnalyzeAgainConsent(request: try XCTUnwrap(BackendGate.consentRequest(for: clairicNotAllowed)),
                                          generation: 0)
        var state = loaded(.asksFirst(consent))
        state.setText("settings")
        state.apply(ScreenshotSearchResult(rows: rows, matchCount: 3, totalCount: 214), for: state.query)
        state.select(1)

        let card = try openCard(&state)
        XCTAssertFalse(state.searchFromShortcut(nil), "no text: the panel opens as it was left")
        XCTAssertEqual(state.consentCard, card, "and keeps asking")

        XCTAssertTrue(state.searchFromShortcut("invoice"))
        XCTAssertNil(state.consentCard, "cancelled before the text went in")
        XCTAssertEqual(state.text, "invoice")
        XCTAssertNil(state.statusLines[2], "Cancel leaves no line")
        XCTAssertNil(state.analyzeAgainJobs[2], "nothing queued")
        XCTAssertEqual(state.allowConsent(current: .asksFirst(consent)), .none, "a late Allow does nothing")

        state.apply(ScreenshotSearchResult(rows: rows, matchCount: 3, totalCount: 214), for: state.query)
        state.select(1)
        _ = try openCard(&state)
        XCTAssertFalse(state.searchFromShortcut("invoice"), "the same text runs no new search")
        XCTAssertNil(state.consentCard, "but still cancels the card")
    }

    /// A refresh that keeps the row selected keeps the card; one that drops the row closes it.
    func testARefreshClosesTheCardOnlyWhenTheRowGoes() throws {
        var state = loaded(.asksFirst(AnalyzeAgainConsent(request: try XCTUnwrap(BackendGate.consentRequest(for: clairicNotAllowed)),
                                                          generation: 0)))
        _ = try openCard(&state)
        state.apply(ScreenshotSearchResult(rows: rows.reversed(), matchCount: 3, totalCount: 214), for: state.query)
        XCTAssertEqual(state.consentCard?.rowID, 2, "the same row, elsewhere in the list")
        state.apply(ScreenshotSearchResult(rows: [rows[0], rows[2]], matchCount: 2, totalCount: 214), for: state.query)
        XCTAssertNil(state.consentCard)
    }

    /// Esc order: consent card → name editor → picker → clear → close (design §9).
    func testEscapeOrderStartsWithTheCard() throws {
        var state = loaded(.asksFirst(AnalyzeAgainConsent(request: try XCTUnwrap(BackendGate.consentRequest(for: clairicNotAllowed)),
                                                          generation: 0)))
        state.setText("settings")
        state.apply(ScreenshotSearchResult(rows: rows, matchCount: 3, totalCount: 214), for: state.query)
        state.select(1)
        _ = try openCard(&state)
        XCTAssertEqual(state.escape(), .cancelledConsent)
        XCTAssertEqual(state.text, "settings", "only the card closed")
        XCTAssertTrue(state.beginEditing())
        XCTAssertEqual(state.escape(), .cancelledEdit)
        state.toggleDatePicker()
        XCTAssertEqual(state.escape(), .closedPicker)
        XCTAssertEqual(state.escape(), .clearedSearch)
        XCTAssertEqual(state.escape(), .close)
    }

    // MARK: Keys (design §9)

    /// ↩ = Allow, Esc = Cancel, Tab moves Full Keyboard Access focus (Cancel → Allow), Space presses a focused card
    /// button but never types, and everything else (typing, ⌘ keys, ↑/↓) is ignored.
    func testKeysWhileTheCardIsOpen() {
        func key(_ key: SearchKey?, _ code: Int, field: Bool = true) -> ConsentCardKey {
            SearchWindowState.consentCardKey(key, keyCode: code, fieldHasFocus: field)
        }
        XCTAssertEqual(key(.open, KeyCode.returnKey), .allow)
        XCTAssertEqual(key(.open, KeyCode.keypadEnter, field: false), .allow, "↩ is Allow wherever the focus is")
        XCTAssertEqual(key(.close, KeyCode.escape), .cancel)
        XCTAssertEqual(key(nil, KeyCode.tab), .passThrough)
        XCTAssertEqual(key(.space, KeyCode.space), .ignored, "no typed space in the field")
        XCTAssertEqual(key(.space, KeyCode.space, field: false), .passThrough, "presses the focused button")
        XCTAssertEqual(key(nil, KeyCode.a), .ignored, "typing goes nowhere")
        XCTAssertEqual(key(nil, KeyCode.q), .ignored, "⌘Q and ⌘W are no panel keys: swallowed too")
        // -1: a panel key without an event (`SearchPanelController.handle`). Never Tab.
        XCTAssertEqual(key(.open, -1), .allow)
        XCTAssertEqual(key(nil, -1), .ignored)
        for ignored: SearchKey in [.up, .down, .deleteBackward, .copyImage, .reveal, .quickLook, .chip(.code), .dateFilter,
                                   .sourceFilter, .copyText, .editName, .analyzeAgain] {
            XCTAssertEqual(key(ignored, 0), .ignored, "\(ignored)")
        }
    }

    /// ↩ while an input method is composing commits the marked text; it must never grant (re-check of PR #47).
    func testReturnWhileComposingIsNotAllow() {
        func key(_ key: SearchKey?, _ code: Int) -> ConsentCardKey {
            SearchWindowState.consentCardKey(key, keyCode: code, fieldHasFocus: true, isComposing: true)
        }
        XCTAssertEqual(key(.open, KeyCode.returnKey), .ignored)
        XCTAssertEqual(key(.open, KeyCode.keypadEnter), .ignored)
        XCTAssertEqual(key(.close, KeyCode.escape), .cancel, "Esc still cancels the card")
        XCTAssertEqual(key(nil, KeyCode.a), .ignored)
        XCTAssertEqual(key(nil, KeyCode.tab), .passThrough)
    }
}
