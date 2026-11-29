import AppKit
import os
import Quartz
import ShotkeeperCore
import SwiftUI

@main
struct ShotkeeperApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        // The menu bar item is an AppKit NSStatusItem (`StatusItemController`): its menu needs a status dot,
        // thumbnails and a progress bar, which a MenuBarExtra menu cannot show. Setup and search are opened by the
        // delegate; Settings is the standard SwiftUI scene (toolbar tabs), opened from AppKit by `SettingsOpener`.
        Settings {
            SettingsView(coordinator: appDelegate.coordinator, navigation: appDelegate.settingsNavigation,
                         showSetup: { [appDelegate] in appDelegate.showSetup() })
        }
    }
}

/// Builds the coordinator, the search panel and the windows; starts services at launch, stops them at quit.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let coordinator: AppCoordinator
    private var searchHotKey: SearchHotKey?
    private var statusItem: StatusItemController?
    private var toast: ToastController?
    private let windows = WindowPresenter()
    private let settingsOpener = SettingsOpener()
    let settingsNavigation = SettingsNavigation()
    private lazy var searchPanel = SearchPanelController(model: makeSearchModel())
    /// Keeps the setup window closed when the system launched the app to run an App Intent (Find Screenshots, Search
    /// in Shotkeeper).
    private let launchGate = LaunchSetupGate()
    /// The app to give the keyboard back to after "Search in Shotkeeper" (the system activates Shotkeeper to run it).
    private let frontApps = FrontAppTracker()
    /// Set at the end of `applicationDidFinishLaunching`; until then "Search in Shotkeeper" waits in `afterLaunch`.
    private var hasFinishedLaunching = false
    private var afterLaunch: [() -> Void] = []
    private static let launchLog = Logger(subsystem: "dev.shotkeeper.Shotkeeper", category: "launch")

    override init() {
        if RuntimeEnvironment.isRunningUnitTests {
            // Tests run hosted in this app: never touch the user's settings, index or Keychain.
            let scratch = FileManager.default.temporaryDirectory
                .appendingPathComponent("ShotkeeperTestHost-\(UUID().uuidString)", isDirectory: true)
            coordinator = AppCoordinator(supportDirectory: scratch, credentials: InMemoryCredentialStore(),
                                         applicationSupport: scratch, logDirectory: scratch)
        } else {
            coordinator = AppCoordinator(credentials: KeychainCredentialStore())
        }
        super.init()
        // Before anything else can run: the system may run an intent soon after launch [AI14]. The coordinator opened
        // the index in its init, so the intents see the same index (or the same problem) as the search window.
        frontApps.start()
        ShortcutsAppAccess(index: coordinator.index, indexProblem: coordinator.indexProblem, launchGate: launchGate,
                           openSearch: { [weak self] text in self?.showSearchFromShortcut(typing: text) })
            .register()
    }

    func applicationWillFinishLaunching(_ notification: Notification) {
        // What kind of launch this is, for the real-Mac check of intent launches (docs/wiki/shortcuts-spotlight.md,
        // ticket 03). Four-character Apple event codes only, never the event's parameters.
        let event = NSAppleEventManager.shared().currentAppleEvent
        let kind = "\(Self.fourCharacters(event?.eventClass))/\(Self.fourCharacters(event?.eventID))"
        Self.launchLog.info("Launch Apple event: \(kind, privacy: .public)")
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Unit tests run inside this app (TEST_HOST); do not grab the hotkey or watch folders then.
        guard !RuntimeEnvironment.isRunningUnitTests else { return }
        launchGate.launchFinished()
        // NSApplication.launchIsDefaultUserInfoKey (https://developer.apple.com/documentation/appkit/nsapplication/launchisdefaultuserinfokey):
        // false also when "the app had saved state that will be restored", so it is only logged for the real-Mac
        // check, never used to hide setup (docs/wiki/shortcuts-spotlight.md, ticket 03).
        let isDefault = (notification.userInfo?[NSApplication.launchIsDefaultUserInfoKey] as? Bool).map { String($0) } ?? "absent"
        Self.launchLog.info("Launch is default: \(isDefault, privacy: .public)")
        let coordinator = self.coordinator
        let undo: @MainActor ([UUID]) async -> ToastContent? = { ids in await coordinator.fileActions.undo(ids: ids) }
        let rename: (RenamedToast, String) -> Result<RenamedToast, UserFacingProblem> = { toast, name in
            coordinator.fileActions.rename(toast, to: name)
        }
        let viewInSearch: ([String]) -> Void = { [weak self] paths in self?.searchPanel.showBatch(paths) }
        // Problems with "Fix Settings…" are missing or rejected credentials or endpoints: the Model tab.
        let fixSettings: () -> Void = { [weak self] in self?.showSettings(tab: .model) }
        let useSuggestedName: (RenamedToast) -> Result<RenamedToast, UserFacingProblem> = { toast in
            coordinator.fileActions.useSuggestedName(toast)
        }
        let toast = ToastController(handlers: ToastController.Handlers(undo: undo, rename: rename,
                                                                       useSuggestedName: useSuggestedName,
                                                                       viewInSearch: viewInSearch, fixSettings: fixSettings))
        self.toast = toast
        coordinator.onToast = { content in toast.show(content, on: ToastPlacement.screenForNewScreenshot()) }
        coordinator.onRenameSound = { NSSound(named: "Pop")?.play() }
        statusItem = StatusItemController(coordinator: coordinator) { [weak self] row, reveal in
            self?.perform(row, reveal: reveal)
        }
        searchPanel.onProcessExisting = { Task { _ = await coordinator.capture.processExistingScreenshots() } }
        if let index = coordinator.index { searchPanel.indexChanges = { index.changes() } }
        searchPanel.resultActions.readText = { id in try await coordinator.readTextNow(id: id) }
        searchPanel.resultActions.rename = { rowID, name in
            try await coordinator.fileActions.renameFromSearch(rowID: rowID, to: name)
        }
        // Analyze Again (wave 2 ticket 08): availability from the gate, the request and the front-of-queue job from
        // `FileActions`, the jobs and results from the coordinator. A result while the panel is hidden is a toast,
        // shown even with rename toasts off (design §7).
        searchPanel.resultActions.renameToSuggestion = { rowID, title in
            try await coordinator.fileActions.useSuggestedName(rowID: rowID, title: title)
        }
        searchPanel.resultActions.analyzeAgainAvailability = { coordinator.analyzeAgainAvailability }
        searchPanel.resultActions.enqueueAnalyzeAgain = { rowID in coordinator.fileActions.analyzeAgain(rowID: rowID) }
        // The consent card grants exactly as Settings' confirmation does (ticket 09: no second granting path).
        searchPanel.resultActions.grantConsent = { request in
            coordinator.allowUploads(to: request.destination, endpoint: request.endpoint,
                                     openRouterModel: request.openRouterModel)
        }
        searchPanel.resultActions.fixSettings = { [weak self] in self?.showSettings(tab: .model) }
        searchPanel.resultActions.recordOpened = { rowID, action in
            coordinator.fileActions.recordOpened(rowID: rowID, after: action)
        }
        searchPanel.resultActions.undoRecord = { id in try coordinator.fileActions.undoFromSearch(recordID: id) }
        coordinator.onAnalyzeAgainJobs = { [weak self] jobs in self?.searchPanel.resultActions.analyzeAgainJobsChanged(jobs) }
        coordinator.onAnalyzeAgainResult = { [weak self] rowID, result in
            guard let self else { return }
            if self.searchPanel.isVisible {
                self.searchPanel.resultActions.analyzeAgainFinished(rowID: rowID, result)
            } else {
                coordinator.showToast(.analyzedAgain(rowID: rowID, result))
            }
        }
        searchPanel.organizedFolder = { coordinator.settings.organizedFolder }
        coordinator.existingText.onRowsPutBack = { [weak self] ids in self?.searchPanel.resultActions.readsCancelled(ids) }
        settingsOpener.prepare()
        // Closing Settings commits tokens being typed (the field's onDisappear may not run before the window goes).
        _ = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: nil, queue: .main) { note in
            // Delivered on the main queue; the window is only read there.
            nonisolated(unsafe) let window = note.object as? NSWindow
            MainActor.assumeIsolated {
                guard window?.identifier?.rawValue == SettingsOpener.windowIdentifier else { return }
                coordinator.commitAllSecretDrafts()
            }
        }
        coordinator.startServices()
        let hotKey = SearchHotKey { [weak self] in self?.searchPanel.toggle() }
        searchHotKey = hotKey
        coordinator.registerSearchShortcut = { hotKey.use($0) }
        coordinator.startSearchShortcut()
        if !coordinator.settings.hasSeenPrivacyNotice { showSetupUnlessAnIntentLaunchedTheApp() }
        // As Apple's sample does at launch [AI19] (docs/research/spotlight-shortcuts-ocr.md); App Shortcuts need no
        // registration [AI3], so this only refreshes them (AppShortcutsProvider, macOS 13+).
        ShotkeeperShortcuts.updateAppShortcutParameters()
        hasFinishedLaunching = true
        let waiting = afterLaunch
        afterLaunch = []
        waiting.forEach { $0() }
    }

    /// First launch: setup opens after `LaunchSetupGate.intentGrace`, unless an App Intent started meanwhile. Then
    /// reopening the app or the menu's "Finish Setup…" opens it later (ticket 03, wave 3).
    private func showSetupUnlessAnIntentLaunchedTheApp() {
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(LaunchSetupGate.intentGrace))
            guard let self else { return }
            guard launchGate.showsSetupAtLaunch(hasSeenPrivacyNotice: coordinator.settings.hasSeenPrivacyNotice) else {
                Self.launchLog.info("Setup not shown at launch: an intent started first")
                return
            }
            showSetupKeepingAnOpenFlow()
        }
    }

    /// The user opened the app again while it runs (Finder, Dock, Spotlight): with setup unfinished, that shows setup,
    /// also after an intent launch kept it closed (https://developer.apple.com/documentation/appkit/nsapplicationdelegate/applicationshouldhandlereopen(_:hasvisiblewindows:)).
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        guard !RuntimeEnvironment.isRunningUnitTests,
              launchGate.showsSetupOnReopen(hasSeenPrivacyNotice: coordinator.settings.hasSeenPrivacyNotice) else {
            return true
        }
        showSetupKeepingAnOpenFlow()
        return false
    }

    /// Setup at launch or reopen: an open setup window comes to the front where the user left it, not back at step 1.
    private func showSetupKeepingAnOpenFlow() {
        if windows.bringToFront(id: "setup") { return }
        showSetup()
    }

    private nonisolated static func fourCharacters(_ code: UInt32?) -> String {
        guard let code else { return "none" }
        let bytes = [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: code >> $0) }
        return String(bytes: bytes, encoding: .macOSRoman) ?? String(code)
    }

    /// Quitting while files move (a Move to Trash run, a sort, an Undo) waits for them, so the app never exits between
    /// a move and its undo record (final review of PR 65, S4): `.terminateLater`, then `FileActions.finishForQuit()`
    /// stops a run after the file in hand (an Undo runs to its end), then `reply(toApplicationShouldTerminate: true)`
    /// (Apple: https://developer.apple.com/documentation/appkit/nsapplicationdelegate/applicationshouldterminate(_:)).
    /// Sparkle's install and relaunch comes through here too: its installer sends the app a quit Apple event
    /// (`NSRunningApplication.terminate`, "which gives the application or user a chance to delay or cancel the
    /// request": Sparkle 2.10.1 `Sparkle/InstallerProgress/InstallerProgressAppController.m`, `sendTerminationSignal`)
    /// and installs once the process has exited (`Sparkle/Autoupdate/AppInstaller.m`,
    /// `listenForTerminationWithCompletion:`). Logout and restart send the same event.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let fileActions = coordinator.fileActions
        guard fileActions.isMovingFiles else { return .terminateNow }
        Task { @MainActor in
            await fileActions.finishForQuit()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) {
        // A token typed in Settings and not yet saved is written now (synchronously), before the app exits.
        coordinator.commitAllSecretDrafts()
        coordinator.stopServices()
        ManagedProcess.terminateAllRunning()
    }

    func showSearch() {
        searchPanel.show()
    }

    /// "Search in Shotkeeper" (wave 3 ticket 04): the panel's ⌥⌘S `show()`, with the text typed in when not nil. An
    /// intent that launched the app may run before `applicationDidFinishLaunching` has wired the panel (index changes,
    /// "Process Existing Screenshots…"), so it then waits for the end of launch.
    private func showSearchFromShortcut(typing text: String?) {
        guard hasFinishedLaunching else {
            afterLaunch.append { [weak self] in self?.showSearchFromShortcut(typing: text) }
            return
        }
        searchPanel.show(typing: text, returningFocusTo: frontApps.lastOtherApp)
    }

    private func perform(_ row: MenuRowID, reveal: Bool) {
        switch row {
        case .fixSettings: showSettings(tab: .model)
        case .settings: showSettings()
        case .finishSetup: showSetup()
        case .recent(let id):
            guard let item = coordinator.recentItems.first(where: { $0.id == id }) else { return }
            let url = URL(fileURLWithPath: item.path)
            // Recorded only when the file is still there (clean-up ticket 04: "after it succeeds"; review of PR 55).
            let exists = FileManager.default.fileExists(atPath: url.path)
            if reveal { WorkspaceActions.reveal(url) } else { WorkspaceActions.open(url) }
            if exists { coordinator.fileActions.recordOpened(rowID: id, after: reveal ? .reveal : .open) }
        case .undo: coordinator.fileActions.startUndoLast()
        case .pause: coordinator.pause(minutes: 10)
        case .resume: coordinator.resume()
        case .processExisting: Task { _ = await coordinator.capture.processExistingScreenshots() }
        case .cleanUp: showCleanUp()
        case .stopSorting: coordinator.fileActions.sorting.stop()
        case .stopMovingToTrash: coordinator.fileActions.cleanUp.stopMoving()
        case .readExistingText: confirmReadExistingText()
        case .stopReadingText: Task { await coordinator.existingText.stop() }
        case .search: showSearch()
        case .about:
            NSApp.activate()
            NSApp.orderFrontStandardAboutPanel(nil)
        case .checkForUpdates:
            // The menu panel is already closed (StatusItemController.run). Dock-less app: activate so Sparkle's
            // window comes to the front, as About does (auto-update spec, story 7).
            NSApp.activate()
            coordinator.updates.checkForUpdates()
        case .quit: NSApplication.shared.terminate(nil)
        }
    }

    /// "Read Text in Existing Screenshots…": asks first with the count (design §5), then queues them. Nothing is
    /// uploaded and no consent applies: Vision reads them on this Mac (`ExistingTextReading`).
    private func confirmReadExistingText() {
        let count = coordinator.existingText.refreshCount()
        guard count > 0 else { return }
        let copy = MenuText.readExistingTextConfirm(count: count)
        let alert = NSAlert()
        alert.messageText = copy.title
        alert.informativeText = copy.message
        alert.addButton(withTitle: copy.confirmButton) // the first button is the default (↩)
        alert.addButton(withTitle: copy.cancelButton) // AppKit gives a "Cancel" button Esc
        // An LSUIElement app is not active after a click in its menu: bring the alert to the front (real-Mac check).
        NSApp.activate()
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        Task { await coordinator.existingText.start() }
    }

    /// "Clean Up…" (clean-up design §4): opens the window, or brings it to the front (`WindowPresenter.showCleanUp`).
    func showCleanUp() {
        let actions = CleanUpWindowActions(
            openSettings: { [weak self] in self?.showSettings(tab: .general) },
            processExisting: { [coordinator] in Task { _ = await coordinator.capture.processExistingScreenshots() } },
            close: { [weak windows] in windows?.close(id: CleanUpView.windowID) })
        windows.showCleanUp(check: coordinator.fileActions.cleanUp, actions: actions)
    }

    /// - Parameter tab: switch to this tab, also when the window is already open.
    func showSettings(tab: SettingsTab? = nil) {
        if let tab { settingsNavigation.tab = tab }
        settingsOpener.open()
    }

    /// Setup's "Change Shortcut…": Settings → General, scrolled to the recorder, which starts recording.
    func showShortcutRecorder() {
        settingsNavigation.tab = .general
        settingsNavigation.recordShortcutRequest += 1
        settingsOpener.open()
    }

    /// First launch, the menu's "Finish Setup…" and Settings' "Run setup again…": always a fresh flow at step 1.
    func showSetup() {
        windows.close(id: "setup")
        let services = SetupServices.live(
            coordinator: coordinator,
            openShortcutSettings: { [weak self] in self?.showShortcutRecorder() },
            close: { [weak self] in self?.windows.close(id: "setup") })
        let model = SetupModel(services: services)
        windows.show(id: "setup", title: SetupView.windowTitle,
                     size: NSSize(width: SetupView.size.width, height: SetupView.size.height), resizable: false) {
            SetupView(model: model)
        }
    }

    // MARK: Quick Look controller (informal QLPreviewPanelController protocol)
    // When the user clicks into Quick Look's panel it becomes key, and the search panel (never main) is no longer in
    // the responder chain Quick Look searches; the app delegate is, so it hands control to the search panel.
    // Not main-actor annotated in the SDK; Quick Look calls these on the main thread.

    nonisolated override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool {
        MainActor.assumeIsolated { searchPanel.acceptsQuickLookControl }
    }

    nonisolated override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) {
        MainActor.assumeIsolated { searchPanel.beginQuickLookControl() }
    }

    nonisolated override func endPreviewPanelControl(_ panel: QLPreviewPanel!) {
        MainActor.assumeIsolated { searchPanel.endQuickLookControl() }
    }

    private func makeSearchModel() -> SearchViewModel {
        let index = coordinator.index
        // The index opens once at launch; when it failed, search shows the error state, never the empty state.
        let problem = coordinator.indexProblem ?? UserFacingProblem(message: "the index is not open")
        return SearchViewModel(search: { query, limit, now, calendar in
            guard let index else { throw IndexUnavailableError(problem: problem) }
            return try index.search(query, limit: limit, now: now, calendar: calendar)
        }, sources: {
            guard let index else { throw IndexUnavailableError(problem: problem) }
            return try index.sources()
        })
    }
}

enum RuntimeEnvironment {
    static var isRunningUnitTests: Bool {
        NSClassFromString("XCTestCase") != nil
            || ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    }
}
