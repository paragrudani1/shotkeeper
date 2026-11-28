import AppKit
import ShotkeeperCore
import XCTest
@testable import Shotkeeper

/// Analyze Again asks first (wave 2 ticket 09) in the panel, with the real coordinator: the card opens for a
/// destination with no grant, ↩ grants through Settings' path (`AppCoordinator.allowUploads`) and the real
/// `FileActions.analyzeAgain` then issues the request and enqueues the job, a settings change while the card is open
/// grants nothing, Esc and hiding cancel, and typing goes nowhere. The rules are core's (`SearchConsentCardTests`).
/// Only the queue is the test's (`RecordingHost`): its handler records the job instead of analyzing, so nothing is
/// sent anywhere.
@MainActor
final class SearchConsentAppTests: TempDirectoryTestCase {
    private var coordinator: AppCoordinator!
    private var controller: SearchPanelController!
    private var host: RecordingHost!
    private var announced: [String] = []
    private var beeps = 0
    /// What the test queue's handler received: each job with the request it carried.
    private let handled = LockedValue<[(QueueJob, UserUploadRequest?)]>([])

    private var model: SearchViewModel { controller.model }
    private var index: ScreenshotIndex { coordinator.index! }

    private let endpoint = URL(string: "http://gpu-box.lan:8080/v1")!

    /// The coordinator as `FileActions.analyzeAgain` sees it (`AnalyzeAgainHost`), except the queue: settings,
    /// readiness, user requests and the tracker are the coordinator's own.
    @MainActor
    private final class RecordingHost: AnalyzeAgainHost {
        unowned let coordinator: AppCoordinator
        let queue: ProcessingQueue?

        init(coordinator: AppCoordinator, queue: ProcessingQueue) {
            self.coordinator = coordinator
            self.queue = queue
        }

        var settings: AppSettings { coordinator.settings }
        var readiness: BackendReadiness { coordinator.readiness }
        var userUploadRequests: UserUploadRequests { coordinator.userUploadRequests }
        func analyzeAgainEnqueued(_ rowID: Int64) { coordinator.analyzeAgainEnqueued(rowID) }
        func analyzeAgainNotEnqueued(_ rowID: Int64) { coordinator.analyzeAgainNotEnqueued(rowID) }
    }

    private func start() throws {
        coordinator = .forTesting(in: directory)
        let index = try XCTUnwrap(coordinator.index, "the test index opened")
        controller = SearchPanelController(model: SearchViewModel(debounce: .zero, search: { query, limit, now, calendar in
            try index.search(query, limit: limit, now: now, calendar: calendar)
        }, sources: { try index.sources() }))
        controller.resultActions.announce = { [unowned self] in self.announced.append($0) }
        controller.beep = { [unowned self] in self.beeps += 1 }
        let handled = handled
        host = RecordingHost(coordinator: coordinator, queue: ProcessingQueue(jobHandler: { job, request in
            handled.withValue { $0.append((job, request)) }
        }))
        coordinator.fileActions.analyzeAgainHost = host
        // As the app delegate wires it (`ShotkeeperApp`).
        controller.resultActions.analyzeAgainAvailability = { [unowned self] in self.coordinator.analyzeAgainAvailability }
        controller.resultActions.enqueueAnalyzeAgain = { [unowned self] rowID in
            self.coordinator.fileActions.analyzeAgain(rowID: rowID)
        }
        controller.resultActions.grantConsent = { [unowned self] request in
            self.coordinator.allowUploads(to: request.destination, endpoint: request.endpoint,
                                          openRouterModel: request.openRouterModel)
        }
        coordinator.onAnalyzeAgainJobs = { [unowned self] jobs in self.controller.resultActions.analyzeAgainJobsChanged(jobs) }
        // A custom endpoint, set up (no token needed) but not allowed.
        coordinator.updateSettings {
            $0.backend = .customEndpoint
            $0.customEndpointURL = self.endpoint
            $0.customModelName = "inkling-2-mini"
            $0.uploadGrants = []
        }
        XCTAssertEqual(coordinator.readiness, .needsConsent)
    }

    private func close() {
        controller.hide()
        controller = nil
        host = nil
        coordinator = nil
    }

    /// The jobs the test queue received so far (it runs them at once and records them).
    private var enqueued: [(QueueJob, UserUploadRequest?)] { handled.value }

    @discardableResult
    private func screenshot(_ name: String) throws -> URL {
        let dir = directory.appendingPathComponent("Desktop", isDirectory: true)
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

    private let title = "Screenshots will be sent to http://gpu-box.lan:8080."

    func testShiftCommandEAsksFirstAndReturnAllowsThroughTheSettingsPath() async throws {
        try start()
        defer { close() }
        try screenshot("Settings window dialog")
        await showPanel()
        let rowID = try XCTUnwrap(model.selected?.id)

        XCTAssertTrue(controller.handle(.analyzeAgain))
        XCTAssertEqual(beeps, 0)
        XCTAssertEqual(model.state.consentCard?.title, title)
        XCTAssertEqual(announced, ["\(title) Allow or Cancel."])
        XCTAssertTrue(enqueued.isEmpty, "nothing queued or sent before Allow")
        XCTAssertTrue(coordinator.settings.uploadGrants.isEmpty)

        XCTAssertTrue(controller.handle(.open), "↩ is Allow while the card is open")
        XCTAssertNil(model.state.consentCard)
        let grant = try XCTUnwrap(coordinator.settings.uploadGrants.first)
        XCTAssertEqual(grant.destination, .customEndpoint)
        XCTAssertEqual(grant.endpoint, CustomEndpointIdentity(url: endpoint))
        XCTAssertEqual(coordinator.readiness, .ready)
        // `FileActions.analyzeAgain` passed its checks and told the coordinator: its tracker and the panel show the job.
        XCTAssertEqual(coordinator.analyzeAgain.jobs[rowID], .queued)
        XCTAssertEqual(model.state.analyzeAgainJobs[rowID], .queued)
        XCTAssertEqual(model.state.statusLine?.text, "Waiting to analyze…")
        XCTAssertEqual(announced.last, "Waiting to analyze")
        // The queue got the job with a request issued in the generation after the grant.
        let queued = await waitUntil { self.enqueued.count == 1 }
        XCTAssertTrue(queued, "the queue received the job")
        XCTAssertEqual(enqueued.first?.0, .reanalyze(rowID: rowID))
        XCTAssertNotNil(coordinator.userUploadRequests.authorization(for: enqueued.first?.1),
                        "issued with the generation after the grant")
        XCTAssertTrue(controller.isVisible)
    }

    func testASettingsChangeWhileTheCardIsOpenGrantsNothing() async throws {
        try start()
        defer { close() }
        try screenshot("Settings window dialog")
        await showPanel()
        XCTAssertTrue(controller.handle(.analyzeAgain))
        coordinator.updateSettings { $0.customEndpointURL = URL(string: "http://other-box.lan:8080/v1") }

        controller.resultActions.allowConsent()  // the Allow button
        XCTAssertNil(model.state.consentCard)
        XCTAssertTrue(coordinator.settings.uploadGrants.isEmpty, "the card granted nothing")
        XCTAssertTrue(enqueued.isEmpty, "nothing queued or sent")
        XCTAssertTrue(model.state.analyzeAgainJobs.isEmpty)
        XCTAssertEqual(model.state.statusLine?.text, "The destination changed. Analyze again.")
        XCTAssertEqual(announced.last, "The destination changed. Analyze again.")
    }

    func testEscapeAndHidingCancelAndTypingGoesNowhere() async throws {
        try start()
        defer { close() }
        try screenshot("Settings window dialog")
        await showPanel()
        model.setText("settings")
        await model.waitForPendingSearch()

        XCTAssertTrue(controller.handle(.analyzeAgain))
        let typed = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                                   windowNumber: controller.panel.windowNumber, context: nil,
                                                   characters: "a", charactersIgnoringModifiers: "a", isARepeat: false,
                                                   keyCode: UInt16(KeyCode.a)))
        XCTAssertEqual(controller.panel.keyHandler?(typed), true, "consumed and ignored")
        let paste = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
                                                   windowNumber: controller.panel.windowNumber, context: nil,
                                                   characters: "v", charactersIgnoringModifiers: "v", isARepeat: false,
                                                   keyCode: UInt16(KeyCode.v)))
        XCTAssertEqual(controller.panel.commandKeyHandler?(paste), true, "⌘V is ignored too")
        XCTAssertTrue(controller.handle(.chip(.code)), "consumed")
        XCTAssertEqual(model.state.chip, .all)
        // ✎ and the pills behind the card (Full Keyboard Access + Space) do nothing (review of PR #47).
        XCTAssertFalse(controller.resultActions.editName())
        XCTAssertFalse(model.state.isEditingName)
        XCTAssertFalse(model.toggleSourcePicker())
        model.toggleDatePicker()
        XCTAssertFalse(model.state.isPickerOpen)
        XCTAssertNotNil(model.state.consentCard, "still asking")

        XCTAssertTrue(controller.handle(.close))
        XCTAssertNil(model.state.consentCard, "Esc closes the card first")
        XCTAssertEqual(model.state.text, "settings")
        XCTAssertTrue(controller.isVisible)
        XCTAssertNil(model.state.statusLine, "Cancel leaves no line")

        XCTAssertTrue(controller.handle(.analyzeAgain))
        controller.hide()
        XCTAssertNil(model.state.consentCard, "hiding is Cancel")
        XCTAssertTrue(coordinator.settings.uploadGrants.isEmpty)
        XCTAssertTrue(enqueued.isEmpty)
    }

    /// "Search in Shotkeeper" with text while the card is open (wave 3 final review): the card is cancelled before
    /// the text goes in, nothing is granted or sent, and the panel searches the new text. With no text the card stays.
    /// The rule is core's (`SearchConsentCardTests.testASearchFromAShortcutCancelsTheCardThenSearches`).
    func testASearchFromAShortcutCancelsTheCardFirst() async throws {
        try start()
        defer { close() }
        try screenshot("Settings window dialog")
        try screenshot("Invoice March")
        await showPanel()
        model.setText("settings")
        await model.waitForPendingSearch()

        XCTAssertTrue(controller.handle(.analyzeAgain))
        controller.show(typing: nil, returningFocusTo: nil)
        await model.waitForPendingSearch()
        XCTAssertNotNil(model.state.consentCard, "no text: still asking")
        XCTAssertEqual(model.state.text, "settings")

        controller.show(typing: "invoice", returningFocusTo: nil)
        XCTAssertNil(model.state.consentCard, "cancelled before the text went in")
        XCTAssertEqual(model.state.text, "invoice")
        await model.waitForPendingSearch()
        XCTAssertEqual(model.selected.map { URL(fileURLWithPath: $0.path).lastPathComponent }, "Invoice March.png")
        XCTAssertTrue(controller.isVisible)
        XCTAssertNil(model.state.statusLine, "Cancel leaves no line")
        XCTAssertTrue(coordinator.settings.uploadGrants.isEmpty, "nothing granted")
        XCTAssertTrue(enqueued.isEmpty, "nothing queued or sent")
        controller.resultActions.allowConsent()  // a late Allow (the button) has no card to answer
        XCTAssertTrue(coordinator.settings.uploadGrants.isEmpty)
        XCTAssertTrue(enqueued.isEmpty)
    }

    /// A custom endpoint URL that names no endpoint ("gpu-box.lan:8080", no scheme): the real gate reads
    /// `.notConfigured`, and Analyze Again is off with design §5.3's line and a beep for ⇧⌘E; never asked.
    func testAnIncompleteEndpointURLIsOffAndExplainsItself() async throws {
        try start()
        defer { close() }
        try screenshot("Settings window dialog")
        coordinator.updateSettings { $0.customEndpointURL = URL(string: "gpu-box.lan:8080") }
        XCTAssertEqual(coordinator.readiness, .notConfigured("Custom endpoint URL is not set"))
        XCTAssertEqual(coordinator.analyzeAgainAvailability, .endpointUnidentified)
        await showPanel()

        XCTAssertTrue(controller.handle(.analyzeAgain))
        XCTAssertEqual(beeps, 1)
        XCTAssertNil(model.state.consentCard)
        XCTAssertEqual(model.state.statusLine, .analyzeAgainEndpointUnidentified)
        XCTAssertTrue(coordinator.settings.uploadGrants.isEmpty)
        XCTAssertTrue(enqueued.isEmpty)
    }

    /// No URL at all: the gate's reason, "Analyze Again needs a model: Custom endpoint URL is not set."
    func testAMissingEndpointURLNeedsAModel() async throws {
        try start()
        defer { close() }
        try screenshot("Settings window dialog")
        coordinator.updateSettings { $0.customEndpointURL = nil }
        await showPanel()

        XCTAssertTrue(controller.handle(.analyzeAgain))
        XCTAssertEqual(beeps, 1)
        XCTAssertNil(model.state.consentCard)
        XCTAssertEqual(model.state.statusLine?.text, "Analyze Again needs a model: Custom endpoint URL is not set.")
        XCTAssertTrue(enqueued.isEmpty)
    }
}
