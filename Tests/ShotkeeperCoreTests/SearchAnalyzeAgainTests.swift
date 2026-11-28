import XCTest
@testable import ShotkeeperCore

/// Analyze Again in the search window (wave 2 ticket 08), seam 3: `SearchWindowState` (the ✦ button, the press, the
/// queue states, each outcome's line and announcement, Use This Name's own route) and `AnalyzeAgainTracker` (queue
/// states and results to per-row jobs). The queue and the processor are seams 1–2 (`ProcessingQueueTests`,
/// `ReanalyzeTests`).
final class SearchAnalyzeAgainTests: XCTestCase {
    private let folder = "/Users/parag/Desktop"
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private var time: TimeLabel {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return TimeLabel(calendar: calendar, locale: Locale(identifier: "en_US"))
    }

    private func row(_ name: String, id: Int64, title: String? = nil, source: TitleSource? = nil) -> IndexedScreenshot {
        IndexedScreenshot.testRow("\(folder)/\(name).png") {
            $0.id = id
            $0.title = title ?? name
            $0.titleSource = source
        }
    }

    private func loaded(_ rows: [IndexedScreenshot]? = nil, selected: Int = 1,
                        availability: AnalyzeAgainAvailability = .available(.cloudflare)) -> SearchWindowState {
        let rows = rows ?? [row("Alpha", id: 1), row("Settings window dialog", id: 2), row("Charlie", id: 3)]
        var state = SearchWindowState(now: now, time: time)
        state.apply(ScreenshotSearchResult(rows: rows, matchCount: rows.count, totalCount: 214), for: state.query)
        state.select(selected)
        state.analyzeAgainAvailability = availability
        return state
    }

    private func report(_ outcome: ReanalysisOutcome, before: IndexedScreenshot? = nil) -> AnalyzeAgainResult {
        .finished(ReanalysisReport(outcome: outcome, before: before ?? row("Settings window dialog", id: 2)))
    }

    private func url(_ path: String) -> URL { URL(fileURLWithPath: path) }

    // MARK: Readiness and the ✦ button (design §5.1)

    func testAvailabilityComesFromTheGate() throws {
        var settings = AppSettings()
        settings.backend = .clairic
        settings.uploadGrants = []
        XCTAssertEqual(AnalyzeAgainAvailability(settings: settings, readiness: .ready, generation: 0), .available(.cloudflare))
        XCTAssertEqual(AnalyzeAgainAvailability(settings: settings, readiness: .notConfigured("Cloudflare API token is not set"),
                                                generation: 0),
                       .unavailable(reason: "Cloudflare API token is not set"))
        // Ticket 09: set up but not allowed asks first, with Settings' question and the generation of the press.
        XCTAssertEqual(AnalyzeAgainAvailability(settings: settings, readiness: .needsConsent, generation: 3),
                       .asksFirst(AnalyzeAgainConsent(request: try XCTUnwrap(BackendGate.consentRequest(for: settings)),
                                                      generation: 3)))
        settings.backend = .localInkling
        XCTAssertEqual(AnalyzeAgainAvailability(settings: settings, readiness: .ready, generation: 0), .available(.thisMac))
        settings.backend = .customEndpoint
        settings.customEndpointURL = URL(string: "http://gpu-box.lan:8080/v1")
        XCTAssertEqual(AnalyzeAgainAvailability(settings: settings, readiness: .ready, generation: 0),
                       .available(.customEndpoint(host: "gpu-box.lan")))
    }

    /// The custom endpoint's URL, through the real gate (review of PR #47). The gate checks the URL before consent, so a
    /// URL that names no endpoint reads `.notConfigured("Custom endpoint URL is not set")`; Analyze Again then says the
    /// address is incomplete (design §5.3, "Not available, unidentified endpoint"). No URL at all keeps the gate's
    /// reason, and a complete one asks first.
    func testTheCustomEndpointURLThroughTheGate() throws {
        func availability(_ url: String?) -> (BackendReadiness, AnalyzeAgainAvailability) {
            var settings = AppSettings()
            settings.backend = .customEndpoint
            settings.customEndpointURL = url.flatMap { URL(string: $0) }
            settings.customModelName = "inkling-2-mini"
            settings.uploadGrants = []
            let readiness = BackendGate.readiness(settings: settings, hasClairicToken: false)
            return (readiness, AnalyzeAgainAvailability(settings: settings, readiness: readiness, generation: 0))
        }
        for incomplete in ["gpu-box.lan:8080", "ftp://gpu-box.lan/v1", "/v1/chat"] {
            let (readiness, result) = availability(incomplete)
            XCTAssertEqual(readiness, .notConfigured("Custom endpoint URL is not set"), incomplete)
            XCTAssertEqual(result, .endpointUnidentified, incomplete)
        }
        XCTAssertEqual(SearchStatusLine.analyzeAgainUnavailable(availability("gpu-box.lan:8080").1)?.text,
                       "Analyze Again is off: the custom endpoint's address is incomplete, so it can't be allowed. "
                       + "Check the URL in Settings › Model.")

        let (missing, off) = availability(nil)
        XCTAssertEqual(missing, .notConfigured("Custom endpoint URL is not set"))
        XCTAssertEqual(off, .unavailable(reason: "Custom endpoint URL is not set"))
        XCTAssertEqual(SearchStatusLine.analyzeAgainUnavailable(off)?.text,
                       "Analyze Again needs a model: Custom endpoint URL is not set.")

        let (complete, asks) = availability("http://gpu-box.lan:8080/v1")
        XCTAssertEqual(complete, .needsConsent)
        guard case .asksFirst(let consent) = asks else { return XCTFail("expected to ask first, got \(asks)") }
        XCTAssertEqual(consent.destination, .customEndpoint(host: "gpu-box.lan"))
    }

    func testTheButtonsTooltipsAndHints() throws {
        var state = loaded()
        var button = try XCTUnwrap(state.analyzeAgainButton)
        XCTAssertTrue(button.isEnabled)
        XCTAssertFalse(button.looksDisabled)
        XCTAssertEqual(button.help, "Analyze this screenshot again (⇧⌘E)")
        XCTAssertEqual(button.accessibilityLabel, "Analyze Again")
        XCTAssertEqual(button.accessibilityHint, "Sends this screenshot to your Cloudflare account again")

        state = loaded([row("Alpha", id: 1), row("Acme March", id: 2, source: .user)])
        button = try XCTUnwrap(state.analyzeAgainButton)
        XCTAssertEqual(button.help, "Analyze this screenshot again (⇧⌘E). Your name is kept.")
        XCTAssertEqual(button.accessibilityHint, "Sends this screenshot to your Cloudflare account again. Your name is kept.")

        state = loaded(availability: .available(.thisMac))
        button = try XCTUnwrap(state.analyzeAgainButton)
        XCTAssertEqual(button.help, "Analyze this screenshot again on this Mac (⇧⌘E)")
        XCTAssertEqual(button.accessibilityHint, "Runs on this Mac")

        state = loaded(availability: .available(.openRouter))
        XCTAssertEqual(state.analyzeAgainButton?.accessibilityHint, "Sends this screenshot to OpenRouter again")

        state = loaded(availability: .unavailable(reason: "Cloudflare API token is not set"))
        button = try XCTUnwrap(state.analyzeAgainButton)
        XCTAssertTrue(button.isEnabled, "a click still explains itself")
        XCTAssertTrue(button.looksDisabled)
        XCTAssertEqual(button.help, "Analyze Again needs a model: Cloudflare API token is not set.")

        state = loaded(availability: .endpointUnidentified)
        button = try XCTUnwrap(state.analyzeAgainButton)
        XCTAssertTrue(button.looksDisabled)
        XCTAssertEqual(button.help, "Analyze Again is off: the custom endpoint's address is incomplete, so it can't be "
                       + "allowed. Check the URL in Settings › Model.")
        state = loaded(availability: .noIndex(reason: "the index is not open"))
        XCTAssertEqual(state.analyzeAgainButton?.help, "Analyze Again is off: the index is not open.")
        XCTAssertEqual(state.analyzeAgainButton?.looksDisabled, true)

        XCTAssertNil(SearchWindowState().analyzeAgainButton, "no selection")
    }

    // MARK: The press

    /// Allowed (or local): the row waits at once, "Waiting to analyze" is announced, and the app is told to enqueue
    /// that row. A second press while it waits or runs does nothing (story 63), and ✦ is disabled with its reason.
    func testAPressWithTheDestinationAllowedQueuesTheRowOnce() throws {
        var state = loaded()
        XCTAssertEqual(state.pressAnalyzeAgain(), .enqueue(rowID: 2, announcement: "Waiting to analyze"))
        XCTAssertEqual(state.statusLine?.text, "Waiting to analyze…")
        XCTAssertEqual(state.statusLine?.symbol, "clock")
        XCTAssertEqual(state.activity(for: 2), .waitingToAnalyze(held: false))
        let item = try XCTUnwrap(state.selected)
        XCTAssertTrue(state.rowAccessibilityLabel(item, now: now).hasSuffix(", waiting to analyze"))
        XCTAssertEqual(state.analyzeAgainButton?.isEnabled, false)
        XCTAssertEqual(state.analyzeAgainButton?.help, "Already waiting to analyze this screenshot")

        XCTAssertEqual(state.pressAnalyzeAgain(), .alreadyQueued)
        XCTAssertEqual(state.setAnalyzeAgainJobs([2: .running]), "Analyzing")
        XCTAssertEqual(state.analyzeAgainButton?.help, "Analyzing this screenshot")
        XCTAssertEqual(state.pressAnalyzeAgain(), .alreadyQueued)
    }

    /// Not set up → "Analyze Again needs a model: <reason>." with Fix Settings…; nothing is queued (design §5.3).
    func testAPressWhenNotAvailableExplainsAndQueuesNothing() {
        var state = loaded(availability: .unavailable(reason: "Cloudflare API token is not set"))
        let press = state.pressAnalyzeAgain()
        let expected = "Analyze Again needs a model: Cloudflare API token is not set."
        XCTAssertEqual(press, .unavailable(announcement: expected))
        XCTAssertEqual(state.statusLine?.text, expected)
        XCTAssertEqual(state.statusLine?.button, SearchStatusLineButton(title: "Fix Settings…", action: .fixSettings))
        XCTAssertTrue(state.analyzeAgainJobs.isEmpty, "nothing queued")
        XCTAssertNil(state.activity(for: 2))

        var none = SearchWindowState()
        XCTAssertEqual(none.pressAnalyzeAgain(), .noSelection)

        state = loaded(availability: .endpointUnidentified)
        let off = "Analyze Again is off: the custom endpoint's address is incomplete, so it can't be allowed. Check the "
            + "URL in Settings › Model."
        XCTAssertEqual(state.pressAnalyzeAgain(), .unavailable(announcement: off))
        XCTAssertEqual(state.statusLine?.lead, "Analyze Again is off:")
        XCTAssertEqual(state.statusLine?.button, SearchStatusLineButton(title: "Fix Settings…", action: .fixSettings))
        XCTAssertNil(state.consentCard, "never asked: it can't be allowed")
        XCTAssertTrue(state.analyzeAgainJobs.isEmpty)

        state = loaded(availability: .noIndex(reason: "the index is not open"))
        XCTAssertEqual(state.pressAnalyzeAgain(), .unavailable(announcement: "Analyze Again is off: the index is not open."))
        XCTAssertNil(state.statusLine?.button, "Settings can't fix it")
        XCTAssertTrue(state.analyzeAgainJobs.isEmpty)
    }

    // MARK: Paused (story 50; PR 48 final review)

    /// Paused comes first, from the queue (either Pause in the menu) or from the settings' pause window (set at the
    /// click, before the queue hears of it), whatever the backend's state.
    func testAvailabilityIsPausedWhileShotkeeperIsPaused() {
        var settings = AppSettings()
        settings.backend = .clairic
        let until = now.addingTimeInterval(540)
        XCTAssertEqual(AnalyzeAgainAvailability(settings: settings, readiness: .ready, generation: 0,
                                                queueStatus: .paused(until: until), now: now),
                       .paused(until: until))
        XCTAssertEqual(AnalyzeAgainAvailability(settings: settings, readiness: .needsConsent, generation: 0,
                                                queueStatus: .paused(until: nil), now: now),
                       .paused(until: nil), "Pause until resumed; never asks first while paused")
        settings.excludeRules.pause(for: 600, from: now.addingTimeInterval(-60))
        XCTAssertEqual(AnalyzeAgainAvailability(settings: settings, readiness: .ready, generation: 0, now: now),
                       .paused(until: until), "the window, before the queue's status arrives")
        XCTAssertEqual(AnalyzeAgainAvailability(settings: settings, readiness: .ready, generation: 0,
                                                now: now.addingTimeInterval(600)),
                       .available(.cloudflare), "the window is over")
    }

    func testAPressWhilePausedRefusesWithTheDesignsLineAndQueuesNothing() throws {
        let until = now.addingTimeInterval(3600)
        var state = loaded(availability: .paused(until: until))
        let button = try XCTUnwrap(state.analyzeAgainButton)
        XCTAssertTrue(button.isEnabled)
        XCTAssertFalse(button.looksDisabled, "design §5.3: ✦ stays enabled; a press explains")

        let expected = "Not analyzed: Shotkeeper is paused until \(time.timeOrDateTime(until, now: now)). "
            + "Resume from the menu bar first."
        XCTAssertEqual(state.pressAnalyzeAgain(), .unavailable(announcement: expected))
        XCTAssertEqual(state.statusLine?.text, expected)
        XCTAssertEqual(state.statusLine?.symbol, "pause.circle")
        XCTAssertEqual(state.statusLine?.tone, .warning)
        XCTAssertTrue(state.analyzeAgainJobs.isEmpty, "nothing queued or sent")
        XCTAssertNil(state.consentCard)

        state = loaded(availability: .paused(until: nil))
        XCTAssertEqual(state.pressAnalyzeAgain(),
                       .unavailable(announcement: "Not analyzed: Shotkeeper is paused. Resume from the menu bar first."))
    }

    /// Allow on a card opened before the Pause: nothing is granted or queued, and the row says it is paused.
    func testAllowWhilePausedGrantsNothingAndSaysPaused() throws {
        var settings = AppSettings()
        settings.backend = .clairic
        settings.uploadGrants = []
        let consent = AnalyzeAgainConsent(request: try XCTUnwrap(BackendGate.consentRequest(for: settings)), generation: 0)
        var state = loaded(availability: .asksFirst(consent))
        guard case .askConsent = state.pressAnalyzeAgain() else { return XCTFail("the card opens") }

        let line = "Not analyzed: Shotkeeper is paused. Resume from the menu bar first."
        XCTAssertEqual(state.allowConsent(current: .paused(until: nil)), .dropped(rowID: 2, announcement: line))
        XCTAssertNil(state.consentCard)
        XCTAssertTrue(state.analyzeAgainJobs.isEmpty)
        XCTAssertEqual(state.statusLine?.text, line)
    }

    /// A job the queue dropped because of a Pause ends as "Not analyzed: Shotkeeper is paused…", not as a failure,
    /// even when an attempt before the Pause had failed.
    func testTheTrackerReportsAJobDroppedByAPauseAsRefusedPaused() {
        let until = now.addingTimeInterval(600)
        var tracker = AnalyzeAgainTracker()
        tracker.enqueued(2)
        tracker.enqueued(3)
        _ = tracker.update(QueueJobUpdate(states: [.reanalyze(rowID: 2): .queued, .reanalyze(rowID: 3): .running]))
        tracker.attemptFailed(3, UserFacingProblem(message: "the server is busy"))

        let ended = tracker.update(QueueJobUpdate(states: [:], ended: [.reanalyze(rowID: 2): .droppedByPause(until: until),
                                                                      .reanalyze(rowID: 3): .droppedByPause(until: nil)]))
        XCTAssertEqual(ended, [2: .finished(ReanalysisReport(outcome: .refused(.paused(until: until)))),
                               3: .finished(ReanalysisReport(outcome: .refused(.paused(until: .distantFuture))))])
        XCTAssertEqual(tracker.jobs, [:])

        // Asked for while paused: dropped in the queue's first update, before it ever listed the job.
        tracker.enqueued(4)
        XCTAssertEqual(tracker.update(QueueJobUpdate(states: [:], ended: [.reanalyze(rowID: 4): .droppedByPause(until: nil)])),
                       [4: .finished(ReanalysisReport(outcome: .refused(.paused(until: .distantFuture))))])
        // A job that leaves without a result or a reason still failed.
        tracker.enqueued(5)
        _ = tracker.update(QueueJobUpdate(states: [.reanalyze(rowID: 5): .running]))
        XCTAssertEqual(tracker.update(QueueJobUpdate(states: [:])), [5: .failed(AnalyzeAgainTracker.unfinished)])

        var state = loaded()
        _ = state.finishAnalyzeAgain(rowID: 2, ended[3]!)
        XCTAssertEqual(state.statusLine?.text, "Not analyzed: Shotkeeper is paused. Resume from the menu bar first.")
    }

    /// The app could not issue a request after all (the destination changed between the availability and the click):
    /// the row stops waiting and says why.
    func testARequestThatCouldNotBeIssuedLeavesTheRowUnqueued() {
        var state = loaded()
        _ = state.pressAnalyzeAgain()
        let said = state.analyzeAgainNotQueued(rowID: 2, reason: BackendGate.consentReason)
        XCTAssertEqual(said, "Analyze Again needs a model: \(BackendGate.consentReason).")
        XCTAssertNil(state.analyzeAgainJobs[2])
        XCTAssertEqual(state.statusLine?.text, said)
    }

    // MARK: Queue states (design §5.3, §5.4, §9)

    func testQueueStatesShowOnTheLineAndTheRowAndAreAnnounced() throws {
        var state = loaded()
        _ = state.pressAnalyzeAgain()
        XCTAssertEqual(state.setAnalyzeAgainJobs([2: .queued]), nil, "already announced at the press")
        XCTAssertEqual(state.setAnalyzeAgainJobs([2: .running]), "Analyzing")
        XCTAssertEqual(state.statusLine?.text, "Analyzing…")
        XCTAssertEqual(state.statusLine?.showsSpinner, true)
        XCTAssertTrue(state.isAnalyzing(2), "the title dims")
        XCTAssertEqual(state.activity(for: 2), .analyzing)
        XCTAssertEqual(SearchRowActivity.analyzing.spokenSuffix, ", analyzing")

        let offline = state.setAnalyzeAgainJobs([2: .held(.offline)])
        XCTAssertEqual(offline, "Waiting to analyze: you're offline. It starts when the connection is back.")
        XCTAssertEqual(state.statusLine?.symbol, "wifi.slash")
        XCTAssertEqual(state.statusLine?.tone, .warning)
        XCTAssertEqual(state.activity(for: 2), .waitingToAnalyze(held: true))

        _ = state.setAnalyzeAgainJobs([2: .held(.needsAttention("Cloudflare API token is not set"))])
        XCTAssertEqual(state.statusLine?.text, "Waiting to analyze: Cloudflare API token is not set.")
        XCTAssertEqual(state.statusLine?.button?.action, .fixSettings)

        XCTAssertNil(state.setAnalyzeAgainJobs([1: .running, 2: .held(.needsAttention("Cloudflare API token is not set"))]),
                     "another row starting is not announced")
        XCTAssertEqual(state.activity(for: 1), .analyzing, "every listed row shows its indicator")
    }

    // MARK: Results (design §5.3)

    func testRenamedTurnsTheTitleOverAndAnnouncesTheNewName() {
        var state = loaded()
        _ = state.pressAnalyzeAgain()
        let feedback = state.finishAnalyzeAgain(rowID: 2, report(.updated(
            finalURL: url("\(folder)/Invoice from Acme Cloud Services.png"), renamed: true, moved: false, titleKept: nil,
            suggestedTitle: nil)))
        XCTAssertEqual(feedback, AnalyzeAgainFeedback(
            announcement: "Analyzed again. Renamed to Invoice from Acme Cloud Services.", turnsOver: true))
        XCTAssertEqual(state.selected?.title, "Invoice from Acme Cloud Services", "the new title at once")
        XCTAssertEqual(state.statusLine?.lead, "Analyzed again")
        XCTAssertEqual(state.statusLine?.struckTitle, "Settings window dialog")
        XCTAssertEqual(state.statusLine?.tone, .brand)
        XCTAssertNil(state.activity(for: 2))
        XCTAssertEqual(state.analyzeAgainButton?.isEnabled, true)
    }

    func testRenamedAndMovedNamesTheFolder() {
        var state = loaded()
        _ = state.finishAnalyzeAgain(rowID: 2, report(.updated(
            finalURL: url("/Users/parag/Pictures/Screenshots/Receipts/Acme invoice.png"), renamed: true, moved: true,
            titleKept: nil, suggestedTitle: nil)))
        XCTAssertEqual(state.statusLine?.lead, "Analyzed again, now in Receipts")
        XCTAssertEqual(state.statusLine?.struckTitle, "Settings window dialog")
    }

    func testEachKeptNameAndSameTitleLine() {
        let current = url("\(folder)/Settings window dialog.png")
        let receipts = url("/Users/parag/Pictures/Screenshots/Receipts/Settings window dialog.png")
        let cases: [(ReanalysisOutcome, String)] = [
            (.updated(finalURL: receipts, renamed: false, moved: true, titleKept: .lowConfidence, suggestedTitle: nil),
             "Analyzed again, now in Receipts. The name stays: the new title is a low-confidence guess."),
            (.updated(finalURL: current, renamed: false, moved: false, titleKept: nil, suggestedTitle: nil),
             "Analyzed again. The title is the same as before. Description and tags are updated."),
            (.updated(finalURL: current, renamed: false, moved: false, titleKept: .lowConfidence, suggestedTitle: nil),
             "Analyzed again. The name stays: the new title is a low-confidence guess."),
            (.updated(finalURL: current, renamed: false, moved: false, titleKept: .renameOff, suggestedTitle: nil),
             "Analyzed again. The name stays: renaming is off in Settings."),
            (.updated(finalURL: current, renamed: false, moved: false, titleKept: .unusable, suggestedTitle: nil),
             "Analyzed again. The name stays: the model gave no usable title."),
            (.updated(finalURL: current, renamed: false, moved: false, titleKept: .renameFailed, suggestedTitle: nil),
             "Analyzed again. The name stays: it could not be renamed."),
            (.updated(finalURL: current, renamed: false, moved: false, titleKept: .restoredByUndo, suggestedTitle: nil),
             "Analyzed again. Kept the original name because you restored it with Undo. Description and tags are updated."),
        ]
        for (outcome, text) in cases {
            var state = loaded()
            let feedback = state.finishAnalyzeAgain(rowID: 2, report(outcome))
            XCTAssertEqual(state.statusLine?.text, text)
            XCTAssertEqual(feedback, AnalyzeAgainFeedback(announcement: text, turnsOver: false), "the line is announced")
            XCTAssertNil(state.statusLine?.struckTitle)
        }
    }

    func testKeptYourNameOffersUseThisNameOnASecondLine() {
        var state = loaded([row("Alpha", id: 1), row("Acme March", id: 2, source: .user)])
        let feedback = state.finishAnalyzeAgain(rowID: 2, report(.updated(
            finalURL: url("\(folder)/Acme March.png"), renamed: false, moved: false, titleKept: .yourName,
            suggestedTitle: "Acme invoice for November")))
        XCTAssertEqual(feedback.announcement, "Analyzed again. Kept your name. Suggested name: Acme invoice for November.")
        XCTAssertEqual(state.statusLine?.lead, "Analyzed again. Kept your name.")
        XCTAssertEqual(state.statusLine?.detail, "Suggested: “Acme invoice for November”")
        XCTAssertEqual(state.statusLine?.detailOnOwnLine, true)
        XCTAssertEqual(state.statusLine?.button, SearchStatusLineButton(
            title: "Use This Name", isPrimary: true, action: .useSuggestedName("Acme invoice for November")))
    }

    func testRefusalsSayWhyAndChangeNothing() {
        let rule = ExcludeRules.Rule(.filenameContains, "1Password")
        let cases: [(ReanalysisRefusal, String, String)] = [
            (.excluded(rule), "eye.slash",
             "Not analyzed: it matches your exclude rule “1Password”. Screenshots that match a rule are never sent."),
            (.excluded(ExcludeRules.Rule(.folder, " ")), "eye.slash",
             "Not analyzed: it matches one of your exclude rules. Screenshots that match a rule are never sent."),
            (.paused(until: now.addingTimeInterval(3600)), "pause.circle",
             "Not analyzed: Shotkeeper is paused until \(time.timeOrDateTime(now.addingTimeInterval(3600), now: now)). "
                + "Resume from the menu bar first."),
            (.missing, "exclamationmark.triangle.fill",
             "Not analyzed: this file is no longer there. It was moved or deleted after it was indexed."),
            (.notDone(.pending), "exclamationmark.triangle.fill",
             "Not analyzed: this screenshot is being processed right now. Try again when it's done."),
        ]
        for (refusal, symbol, text) in cases {
            var state = loaded()
            let titleBefore = state.selected?.title
            let feedback = state.finishAnalyzeAgain(rowID: 2, report(.refused(refusal)))
            XCTAssertEqual(state.statusLine?.text, text)
            XCTAssertEqual(state.statusLine?.symbol, symbol)
            XCTAssertEqual(state.statusLine?.tone, .warning)
            XCTAssertEqual(feedback.announcement, text)
            XCTAssertEqual(state.selected?.title, titleBefore, "nothing changed")
        }
    }

    func testFailuresSayWhyAndOfferFixSettingsOnlyWhenItApplies() {
        var state = loaded()
        _ = state.finishAnalyzeAgain(rowID: 2, .failed(UserFacingProblem(message: "the server did not answer")))
        XCTAssertEqual(state.statusLine?.text,
                       "Could not analyze again: the server did not answer. The screenshot is unchanged.")
        XCTAssertEqual(state.statusLine?.tone, .error)
        XCTAssertNil(state.statusLine?.button)

        _ = state.finishAnalyzeAgain(rowID: 2, .failed(UserFacingProblem(message: "Cloudflare API token was rejected",
                                                                          needsSettings: true)))
        XCTAssertEqual(state.statusLine?.button?.action, .fixSettings)
    }

    func testADroppedRequestSaysTheDestinationChanged() {
        var state = loaded()
        _ = state.finishAnalyzeAgain(rowID: 2, report(.skipped(.awaitingConsent)))
        XCTAssertEqual(state.statusLine?.text, "The destination changed. Analyze again.")
    }

    // MARK: Not saved (review of PR #45: was "this file is no longer there" for a file that is there)

    func testNotSavedWithoutAMoveSaysNothingWasUpdated() {
        var state = loaded()
        let feedback = state.finishAnalyzeAgain(rowID: 2, report(.notSaved(movedTo: nil, renamed: false, moved: false)))
        XCTAssertEqual(state.statusLine?.text, "Not saved: the screenshot changed while it was analyzed. Nothing was "
                       + "updated. Analyze again to try once more.")
        XCTAssertNil(state.statusLine?.button)
        XCTAssertEqual(state.statusLine?.tone, .warning)
        XCTAssertFalse(state.statusLine?.text.contains("no longer there") ?? true)
        XCTAssertEqual(feedback, AnalyzeAgainFeedback(announcement: state.statusLine!.text, turnsOver: false))
        XCTAssertEqual(state.items[1].path, "\(folder)/Settings window dialog.png", "the row is where it was")
    }

    func testNotSavedAfterARenameSaysWhereTheFileIsAndOffersUndo() throws {
        var state = loaded()
        let record = UUID()
        let moved = url("\(folder)/Receipts/Settings Dialog.png")
        _ = state.finishAnalyzeAgain(rowID: 2, .finished(ReanalysisReport(
            outcome: .notSaved(movedTo: moved, renamed: true, moved: true),
            before: row("Settings window dialog", id: 2), undoRecordID: record)))
        XCTAssertEqual(state.statusLine?.text, "Not saved: the screenshot changed while it was analyzed. It was renamed "
                       + "to “Settings Dialog” and moved to Receipts, but its description and tags were not updated.")
        XCTAssertEqual(state.statusLine?.button, SearchStatusLineButton(title: "Undo", action: .undo(record)))
        XCTAssertEqual(state.items[1].path, moved.path, "the row shows the file where it is")
        XCTAssertEqual(state.items[1].title, "Settings Dialog")

        XCTAssertEqual(SearchStatusLine.analyzeAgainNotSaved(movedTo: moved, renamed: true, moved: false,
                                                             undoRecordID: nil).detail,
                       "the screenshot changed while it was analyzed. It was renamed to “Settings Dialog”, but its "
                       + "description and tags were not updated.")
        XCTAssertEqual(SearchStatusLine.analyzeAgainNotSaved(movedTo: moved, renamed: false, moved: true,
                                                             undoRecordID: nil).detail,
                       "the screenshot changed while it was analyzed. It was moved to Receipts, but its description "
                       + "and tags were not updated.")

        // Undo: once, then the line says the file is back.
        state.select(0)
        XCTAssertNil(state.undoFromStatusLine(record), "only on the selected row's line")
        state.select(1)
        XCTAssertNil(state.undoFromStatusLine(UUID()), "only this line's record")
        let undo = try XCTUnwrap(state.undoFromStatusLine(record))
        XCTAssertEqual(undo, AnalyzeAgainUndo(rowID: 2, recordID: record))
        XCTAssertNil(state.statusLine?.button, "the button goes at once")
        XCTAssertNil(state.undoFromStatusLine(record), "a second click undoes nothing")
        let back = url("\(folder)/Settings window dialog.png")
        XCTAssertEqual(state.finishUndoFromStatusLine(undo, restoredTo: back),
                       "Undone. The file is back as “Settings window dialog”.")
        XCTAssertEqual(state.items[1].path, back.path)
        XCTAssertEqual(state.items[1].title, "Settings window dialog")
    }

    func testAFailedUndoFromANotSavedLineSaysWhy() throws {
        var state = loaded()
        let record = UUID()
        _ = state.finishAnalyzeAgain(rowID: 2, .finished(ReanalysisReport(
            outcome: .notSaved(movedTo: url("\(folder)/Settings Dialog.png"), renamed: true, moved: false),
            undoRecordID: record)))
        let undo = try XCTUnwrap(state.undoFromStatusLine(record))
        XCTAssertEqual(state.finishUndoFromStatusLine(undo, failed: UserFacingProblem(message: "the old name is taken")),
                       "Could not undo: the old name is taken.")
        XCTAssertEqual(state.statusLine?.tone, .error)
    }

    /// A result's line belongs to its row: it comes back when the user returns, and goes when the panel hides.
    func testTheResultLineStaysWithItsRow() {
        var state = loaded()
        _ = state.finishAnalyzeAgain(rowID: 2, report(.refused(.missing)))
        state.select(0)
        XCTAssertNil(state.statusLine)
        state.select(1)
        XCTAssertNotNil(state.statusLine)
        state.windowHidden()
        XCTAssertNil(state.statusLine)
    }

    // MARK: Use This Name (its own route, review of PR 42)

    private func keptYourName() -> SearchWindowState {
        var state = loaded([row("Alpha", id: 1), row("Acme March", id: 2, source: .user)])
        _ = state.finishAnalyzeAgain(rowID: 2, report(.updated(
            finalURL: url("\(folder)/Acme March.png"), renamed: false, moved: false, titleKept: .yourName,
            suggestedTitle: "Acme invoice for November")))
        return state
    }

    /// Use This Name renames without the name editor: "✓ Renamed", the line cleared, the selection follows the row
    /// after the refresh. `finishEdit` would show nothing here (no editor open).
    func testUseThisNameWorksWithoutTheEditor() throws {
        var state = keptYourName()
        XCTAssertNil(state.nameEditor)
        let commit = try XCTUnwrap(state.useSuggestedName("Acme invoice for November"))
        XCTAssertEqual(commit, SuggestedNameCommit(rowID: 2, title: "Acme invoice for November"))
        XCTAssertNil(state.useSuggestedName("Acme invoice for November"), "one save at a time")

        let final = url("\(folder)/Acme invoice for November.png")
        let feedback = state.finishUseSuggestedName(commit, renamed: ManualRenameResult(finalURL: final, undoRecordID: UUID()))
        XCTAssertEqual(feedback, .renamed(announcement: "Renamed to Acme invoice for November"))
        XCTAssertNil(state.statusLine, "the line is cleared")
        XCTAssertEqual(state.selected?.title, "Acme invoice for November")
        XCTAssertEqual(state.selected?.titleSource, .model, "the mark goes back to the model")

        // The refresh drops the row (it no longer matches): the selection moves on and says so, as for Edit name.
        let rows = [row("Alpha", id: 1), row("Charlie", id: 3)]
        state.apply(ScreenshotSearchResult(rows: rows, matchCount: 2, totalCount: 214), for: state.query)
        XCTAssertEqual(state.statusLine, .renamedOutOfSearch)
    }

    func testUseThisNameOntoATakenNameShowsTheClashLine() throws {
        var state = keptYourName()
        let commit = try XCTUnwrap(state.useSuggestedName("Acme invoice for November"))
        let final = url("\(folder)/Acme invoice for November 2.png")
        _ = state.finishUseSuggestedName(commit, renamed: ManualRenameResult(
            finalURL: final, undoRecordID: UUID(), takenStem: "Acme invoice for November"))
        XCTAssertEqual(state.statusLine?.text,
                       "Renamed to “Acme invoice for November 2”: “Acme invoice for November” is already in this folder.")
    }

    func testUseThisNameFailuresAndAStaleButton() throws {
        var state = keptYourName()
        XCTAssertNil(state.useSuggestedName("Something else"), "only the suggestion on the line")
        var commit = try XCTUnwrap(state.useSuggestedName("Acme invoice for November"))
        XCTAssertEqual(state.finishUseSuggestedName(commit, failed: FileOrganizerError.sourceMissing("x")), .fileMissing)

        state = keptYourName()
        commit = try XCTUnwrap(state.useSuggestedName("Acme invoice for November"))
        let feedback = state.finishUseSuggestedName(commit, failed: UserFacingProblem(message: "the disk is full"))
        XCTAssertEqual(feedback, .editorStays(message: "Could not rename: the disk is full."))
        XCTAssertEqual(state.statusLine?.text, "Could not rename: the disk is full.")
    }

    // MARK: Tracker (queue states and results → per-row jobs)

    func testTheTrackerFollowsTheQueueAndTheResults() {
        var tracker = AnalyzeAgainTracker()
        tracker.enqueued(2)
        XCTAssertEqual(tracker.jobs, [2: .queued])
        XCTAssertEqual(tracker.update([:]), [:], "an update from before the enqueue does not end the job")
        XCTAssertEqual(tracker.update([.reanalyze(rowID: 2): .running, .process(url("/a.png")): .queued]), [:])
        XCTAssertEqual(tracker.jobs, [2: .running], "process jobs are not Analyze Again's")
        tracker.finished(2)
        XCTAssertEqual(tracker.jobs, [:])
        XCTAssertEqual(tracker.update([.reanalyze(rowID: 2): .running]), [:], "a stale update after the result")
        XCTAssertEqual(tracker.jobs, [:])
        XCTAssertEqual(tracker.update([:]), [:], "gone: nothing failed")
    }

    /// A press right after a result, before the queue dropped the finished job (review of PR #45). The queue lists
    /// the finished job a little longer; that is not the new job, and its drop is not a failure.
    func testAPressRightAfterAResultIsNotReportedAsStopped() {
        var tracker = AnalyzeAgainTracker()
        tracker.enqueued(2)
        _ = tracker.update([.reanalyze(rowID: 2): .running])
        tracker.finished(2)

        // The queue took the press (the finished job was already gone there): its drop comes first, then the new job.
        tracker.enqueued(2)
        XCTAssertEqual(tracker.update([.reanalyze(rowID: 2): .running]), [:], "the finished job, still listed")
        XCTAssertEqual(tracker.jobs, [2: .queued], "the new job waits; the stale state is not it")
        XCTAssertEqual(tracker.update([:]), [:], "the finished job's drop does not end the new one")
        XCTAssertEqual(tracker.update([.reanalyze(rowID: 2): .queued]), [:])
        XCTAssertEqual(tracker.update([.reanalyze(rowID: 2): .running]), [:])
        XCTAssertEqual(tracker.jobs, [2: .running], "the new job's states count again")
        tracker.finished(2)

        // The queue ignored the press (the finished job was still running there): taken back, nothing failed.
        tracker.enqueued(2)
        XCTAssertEqual(tracker.update([.reanalyze(rowID: 2): .running]), [:])
        tracker.notEnqueued(2)
        XCTAssertEqual(tracker.jobs, [:])
        XCTAssertEqual(tracker.update([:]), [:], "no \"stopped before it finished\"")
        XCTAssertEqual(tracker.jobs, [:])

        // `notEnqueued` after the queue already listed the job (it was taken after all) changes nothing.
        tracker.enqueued(3)
        _ = tracker.update([.reanalyze(rowID: 3): .queued])
        tracker.notEnqueued(3)
        XCTAssertEqual(tracker.jobs, [3: .queued])
    }

    func testAJobThatLeavesTheQueueWithoutAResultFailedWithItsLastProblem() {
        var tracker = AnalyzeAgainTracker()
        tracker.enqueued(2)
        _ = tracker.update([.reanalyze(rowID: 2): .running])
        tracker.attemptFailed(2, UserFacingProblem(message: "the server is busy"))
        XCTAssertEqual(tracker.update([.reanalyze(rowID: 2): .running]), [:], "retried")
        XCTAssertEqual(tracker.update([:]), [2: UserFacingProblem(message: "the server is busy")])
        XCTAssertEqual(tracker.jobs, [:])

        tracker.enqueued(3)
        _ = tracker.update([.reanalyze(rowID: 3): .queued])
        XCTAssertEqual(tracker.update([:]), [3: AnalyzeAgainTracker.unfinished])
    }
}
