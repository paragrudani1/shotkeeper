import AppKit
import ShotkeeperCore
import XCTest
@testable import Shotkeeper

/// Analyze Again asks first (wave 2 ticket 09) in the panel, with the real coordinator: the card opens for a
/// destination with no grant, ↩ grants through Settings' path (`AppCoordinator.allowUploads`) and a request can then
/// be issued, a settings change while the card is open grants nothing, Esc and hiding cancel, and typing goes nowhere.
/// The rules are core's (`SearchConsentCardTests`). The test coordinator has no queue, so the enqueue step is
/// replaced by a probe that issues the request as `FileActions.analyzeAgain` does and records it.
@MainActor
final class SearchConsentAppTests: TempDirectoryTestCase {
    private var coordinator: AppCoordinator!
    private var controller: SearchPanelController!
    private var announced: [String] = []
    private var beeps = 0
    /// Rows the probe enqueued, each with the request issued for it at that moment.
    private var enqueued: [(Int64, UserUploadRequest)] = []

    private var model: SearchViewModel { controller.model }
    private var index: ScreenshotIndex { coordinator.index! }

    private let endpoint = URL(string: "http://gpu-box.lan:8080/v1")!

    private func start() throws {
        coordinator = .forTesting(in: directory)
        let index = try XCTUnwrap(coordinator.index, "the test index opened")
        controller = SearchPanelController(model: SearchViewModel(debounce: .zero, search: { query, limit, now, calendar in
            try index.search(query, limit: limit, now: now, calendar: calendar)
        }, sources: { try index.sources() }))
        controller.resultActions.announce = { [unowned self] in self.announced.append($0) }
        controller.beep = { [unowned self] in self.beeps += 1 }
        // As the app delegate wires it (`ShotkeeperApp`), except the queue.
        controller.resultActions.analyzeAgainAvailability = { [unowned self] in self.coordinator.analyzeAgainAvailability }
        controller.resultActions.grantConsent = { [unowned self] request in
            self.coordinator.allowUploads(to: request.destination, endpoint: request.endpoint,
                                          openRouterModel: request.openRouterModel)
        }
        controller.resultActions.enqueueAnalyzeAgain = { [unowned self] rowID in
            guard self.coordinator.readiness == .ready else { return BackendGate.consentReason }
            let requests = self.coordinator.userUploadRequests
            guard let request = requests.request(forSelectedIn: self.coordinator.settings, madeIn: requests.generation) else {
                return BackendGate.consentReason
            }
            self.enqueued.append((rowID, request))
            return nil
        }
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
        coordinator = nil
    }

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
        XCTAssertEqual(enqueued.map { $0.0 }, [rowID])
        XCTAssertNotNil(coordinator.userUploadRequests.authorization(for: enqueued.first?.1),
                        "issued with the generation after the grant")
        XCTAssertEqual(model.state.analyzeAgainJobs[rowID], .queued)
        XCTAssertEqual(model.state.statusLine?.text, "Waiting to analyze…")
        XCTAssertEqual(announced.last, "Waiting to analyze")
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

    /// An endpoint without an identity: off, with the reason, and a beep for ⇧⌘E; never asked.
    func testAnUnidentifiedEndpointIsOffAndExplainsItself() async throws {
        try start()
        defer { close() }
        try screenshot("Settings window dialog")
        let unidentified = AnalyzeAgainAvailability.endpointUnidentified
        controller.resultActions.analyzeAgainAvailability = { unidentified }
        await showPanel()

        XCTAssertTrue(controller.handle(.analyzeAgain))
        XCTAssertEqual(beeps, 1)
        XCTAssertNil(model.state.consentCard)
        XCTAssertEqual(model.state.statusLine?.lead, "Analyze Again is off:")
        XCTAssertTrue(enqueued.isEmpty)
    }
}
