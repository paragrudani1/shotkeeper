import AppKit
import ShotkeeperCore
import SwiftUI
import XCTest
@testable import Shotkeeper

/// Review of PR 54: the Clean Up window's keys win over the main menu's (appkit-gotchas 2026-11-21). The window is a
/// real `CommandKeyWindow` hosting `CleanUpView`, built by `WindowPresenter.presentCleanUp` as the app builds it, with
/// a main menu that has Select All (⌘A) and Close (⌘W). The CI test host never becomes the active app (probe in CI run
/// 46206419831), so there the ⌘ keys take the `performKeyEquivalent` route.
///
/// AppKit offers a ⌘ key to the key window's `performKeyEquivalent` first and to the main menu only when that returns
/// false (Cocoa Event Handling Guide, "Handling Key Equivalents"). When the window can become key here, the event goes
/// through `NSApp.sendEvent`, the whole route; otherwise (a test host that is not the active app) through the window's
/// `performKeyEquivalent`, the step that decides whether the menu ever sees the key. Space is an unmodified key and goes
/// to the first responder through `NSWindow.sendEvent`.
@MainActor
final class CleanUpKeyRoutingTests: TempDirectoryTestCase {

    /// A model with Fixtures' four groups listed and the rowless Desktop copy (ticked by default) selected.
    private func listedModel() -> CleanUpCheck {
        var state = CleanUpReviewState(watchedName: "Desktop", organizedName: "Screenshots",
                                       format: Fixtures.cleanUpFormat)
        state.startCheck()
        state.finishCheck(Fixtures.cleanUpPlan())
        state.select(Fixtures.cleanUpInvoiceDesktop)
        let model = CleanUpCheck()
        model.state = state
        model.beep = {}
        model.announce = { _ in }
        return model
    }

    /// The SwiftUI main menu's Select All and Close, or stand-ins with the same keys and actions when the test host has
    /// none, so the menu always competes for ⌘A and ⌘W.
    /// - Returns: puts the main menu back as it was.
    private func ensureMenuCompetes() -> () -> Void {
        func has(_ key: String) -> Bool {
            func search(_ menu: NSMenu) -> Bool {
                menu.items.contains { item in
                    (item.keyEquivalent == key && item.keyEquivalentModifierMask == [.command])
                        || item.submenu.map(search) == true
                }
            }
            return NSApp.mainMenu.map(search) ?? false
        }
        let hadMenu = NSApp.mainMenu != nil
        if !hadMenu { NSApp.mainMenu = NSMenu(title: "Main") }
        let restore: () -> Void = { if !hadMenu { NSApp.mainMenu = nil } }
        guard !has("a") || !has("w"), let main = NSApp.mainMenu else { return restore }
        let submenu = NSMenu(title: "Test Edit")
        submenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        submenu.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        let item = NSMenuItem(title: "Test Edit", action: nil, keyEquivalent: "")
        item.submenu = submenu
        main.addItem(item)
        return {
            main.removeItem(item)
            restore()
        }
    }

    /// - Returns: the window, and its presenter (close it when done).
    private func show(_ model: CleanUpCheck,
                      close: @escaping () -> Void) throws -> (window: NSWindow, windows: WindowPresenter) {
        let windows = WindowPresenter()
        windows.presentCleanUp(check: model, actions: CleanUpWindowActions(close: close))
        let window = try XCTUnwrap(windows.window(id: CleanUpView.windowID))
        window.makeKeyAndOrderFront(nil)
        window.contentView?.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))  // SwiftUI sets the list's focus (Space)
        return (window, windows)
    }

    private func key(_ characters: String, keyCode: UInt16, _ flags: NSEvent.ModifierFlags,
                     in window: NSWindow) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                                       windowNumber: window.windowNumber, context: nil, characters: characters,
                                       charactersIgnoringModifiers: characters, isARepeat: false, keyCode: keyCode))
    }

    /// Sends a ⌘ key the way AppKit does; true when the window took it (so the main menu never saw it).
    private func sendCommandKey(_ event: NSEvent, to window: NSWindow) -> Bool {
        if NSApp.keyWindow === window {
            NSApp.sendEvent(event)
            return true  // the assertions on the model and the window tell who handled it
        }
        return window.performKeyEquivalent(with: event)
    }

    private func spin() { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }

    private func spin(until condition: () -> Bool, seconds: TimeInterval = 5) {
        let deadline = Date().addingTimeInterval(seconds)
        while !condition(), Date() < deadline { spin() }
    }

    /// An organized screenshot in the index and a byte-identical rowless copy in the watched folder, as
    /// `CleanUpAppTests` sets up: a real check lists the copy ticked, and its dry run asks to move it.
    private func coordinatorWithACopy() throws -> (AppCoordinator, copy: URL) {
        let coordinator = AppCoordinator.forTesting(in: directory)
        let organized = directory.appendingPathComponent("Screenshots", isDirectory: true)
        let watched = directory.appendingPathComponent("Desktop", isDirectory: true)
        for folder in [organized, watched] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        coordinator.updateSettings {
            $0.organizedFolder = organized
            $0.watchedFolderOverride = watched  // never the CI runner's own Desktop
        }
        try Data("invoice".utf8).write(to: organized.appendingPathComponent("Invoice.png"))
        let copy = watched.appendingPathComponent("Screenshot 2026-11-21 at 15.10.02.png")
        try Data("invoice".utf8).write(to: copy)
        try XCTUnwrap(coordinator.index).save(ScreenshotRow.make("Invoice", folder: organized.path))
        return (coordinator, copy)
    }

    /// A digest that waits until its walk is cancelled (Stop), so a check stays running for ⌘. to stop.
    private final class WaitingDigest: @unchecked Sendable {
        private let lock = NSLock()
        private var _waiting = true
        var waiting: Bool {
            get { lock.withLock { _waiting } }
            set { lock.withLock { _waiting = newValue } }
        }

        func digest(_ url: URL) throws -> UInt64 {
            let deadline = Date().addingTimeInterval(10)
            while waiting, !Task.isCancelled, Date() < deadline { usleep(1_000) }
            return try ContentDigest.compute(for: url)
        }
    }

    private func buttons(in view: NSView) -> [NSButton] {
        ((view as? NSButton).map { [$0] } ?? []) + view.subviews.flatMap { buttons(in: $0) }
    }

    func testCommandAIsTheWindowsSelectAllNotTheMenus() throws {
        let restoreMenu = ensureMenuCompetes()
        defer { restoreMenu() }
        let model = listedModel()
        model.selectNone(.duplicates)
        XCTAssertEqual(model.state.tickedCount, 0)
        let (window, windows) = try show(model, close: {})
        defer { windows.close(id: CleanUpView.windowID) }

        let tookIt = sendCommandKey(try key("a", keyCode: 0, .command, in: window), to: window)
        spin()

        XCTAssertTrue(tookIt, "the window's ⌘A button answered the key equivalent")
        XCTAssertGreaterThan(model.state.tickedCount, 0, "⌘A ticked every extra copy in the selected section")
    }

    /// CI runs 46204139499 and 46205183299: SwiftUI `keyboardShortcut` buttons on "a" with and without ⇧ ran ⇧⌘A's
    /// Select None for ⌘A in about a third of new windows (5 of 15 in run 46208483919), and Check Again's ⇧⌘R shared
    /// "r" with Reveal's ⌘R the same way. Each new window could pick differently, so several are opened: with the old
    /// buttons, all eight passing had a chance of about (2/3)^8, 4%.
    ///
    /// Ticket 07's keys go the same way in each window: ⌘Z (Undo), ⌘. (Stop) on a running check, and ⌘⌫ (Move to
    /// Trash…) on a real check's list, which opens the app's own confirmation sheet with Cancel as the default. The
    /// test then cancels: nothing confirms, because the app's organizer uses the real Trash.
    func testTheShiftAlwaysPicksBetweenTheTwoKeysOnALetterInNewWindows() throws {
        let restoreMenu = ensureMenuCompetes()
        defer { restoreMenu() }
        let (coordinator, copy) = try coordinatorWithACopy()
        for attempt in 1...8 {
            let model = listedModel()
            model.selectNone(.duplicates)
            var revealed: [URL] = []
            model.reveal = { revealed.append($0) }
            var undos = 0
            model.undoLast = { undos += 1 }
            model.processor = coordinator.fileActions.cleanUp.processor
            model.scope = coordinator.fileActions.cleanUp.scope
            let waiting = WaitingDigest()
            model.digest = { try waiting.digest($0) }
            let (window, windows) = try show(model, close: {})
            defer { windows.close(id: CleanUpView.windowID) }

            XCTAssertTrue(sendCommandKey(try key("a", keyCode: 0, .command, in: window), to: window))
            spin()
            XCTAssertEqual(model.state.tickedCount, 4, "window \(attempt): ⌘A ticked every extra copy")
            XCTAssertTrue(sendCommandKey(try key("A", keyCode: 0, [.command, .shift], in: window), to: window))
            spin()
            XCTAssertEqual(model.state.tickedCount, 0, "window \(attempt): ⇧⌘A unticked them")

            XCTAssertTrue(sendCommandKey(try key("r", keyCode: 15, .command, in: window), to: window))
            spin()
            XCTAssertEqual(revealed.count, 1, "window \(attempt): ⌘R revealed the selected copy")
            XCTAssertEqual(model.state.body, .list, "window \(attempt): ⌘R did not check again")

            XCTAssertTrue(sendCommandKey(try key("z", keyCode: 6, .command, in: window), to: window))
            spin()
            XCTAssertEqual(undos, 1, "window \(attempt): ⌘Z is the menu's Undo")

            XCTAssertTrue(sendCommandKey(try key("R", keyCode: 15, [.command, .shift], in: window), to: window))
            spin(until: { model.state.body != .list }, seconds: 2)
            XCTAssertTrue(model.state.isChecking, "window \(attempt): ⇧⌘R checked again")
            XCTAssertEqual(revealed.count, 1, "window \(attempt): ⇧⌘R did not reveal")

            // ⌘. stops the running check (the digest waits until it is cancelled).
            XCTAssertTrue(sendCommandKey(try key(".", keyCode: 0x2F, .command, in: window), to: window))
            spin(until: { model.state.body != .list && !model.state.isChecking }, seconds: 2)
            XCTAssertEqual(model.state.body, .checkStopped, "window \(attempt): ⌘. stopped the check")

            // A real check lists the copy, ticked; ⌘⌫ runs the dry run and asks with the app's sheet.
            waiting.waiting = false
            XCTAssertTrue(sendCommandKey(try key("R", keyCode: 15, [.command, .shift], in: window), to: window))
            spin(until: { model.state.body == .list })
            XCTAssertTrue(model.state.canMoveToTrash, "window \(attempt): the copy is listed and ticked")
            let ask = model.ask
            var asked: [TrashQuestion] = []
            model.ask = { question in
                asked.append(question)
                return await ask(question)
            }
            XCTAssertTrue(sendCommandKey(try key("\u{7F}", keyCode: 51, .command, in: window), to: window))
            spin(until: { window.attachedSheet != nil })
            let sheet = try XCTUnwrap(window.attachedSheet, "window \(attempt): ⌘⌫ opened the confirmation sheet")
            if case .confirm? = asked.first {} else { XCTFail("window \(attempt): the confirmation: \(asked)") }
            let sheetButtons = buttons(in: try XCTUnwrap(sheet.contentView))
            let cancel = try XCTUnwrap(sheetButtons.first { $0.title == TrashConfirmation.cancel })
            let move = try XCTUnwrap(sheetButtons.first { $0.title == TrashConfirmation.confirm })
            // An open sheet keeps its default in `defaultButtonCell`, not the button's "\r": AppKit clears the key
            // equivalent of the default button when the sheet begins (CI run 46213014174). ↩ clicks that cell.
            XCTAssertTrue(sheet.defaultButtonCell === cancel.cell, "window \(attempt): Cancel is the default (↩)")
            XCTAssertEqual(move.keyEquivalent, "", "window \(attempt): Move to Trash answers only ⌘⌫, with its guard")

            // Under the sheet the window's ⌘ keys do nothing: without the guard, ⌘⌫ and ⇧⌘A would reach the model and
            // beep (a dry run is going on; no row is selected).
            var beeps = 0
            model.beep = { beeps += 1 }
            let ticked = model.state.tickedCount
            _ = window.performKeyEquivalent(with: try key("\u{7F}", keyCode: 51, .command, in: window))
            _ = window.performKeyEquivalent(with: try key("A", keyCode: 0, [.command, .shift], in: window))
            spin()
            XCTAssertEqual(beeps, 0, "window \(attempt): the model saw no key under the sheet")
            XCTAssertEqual(asked.count, 1, "window \(attempt): ⌘⌫ under the sheet asked nothing")
            XCTAssertEqual(model.state.tickedCount, ticked, "window \(attempt): ⇧⌘A under the sheet unticked nothing")

            cancel.performClick(nil)
            spin(until: { window.attachedSheet == nil && model.state.trashRun == .none })
            XCTAssertNil(window.attachedSheet, "window \(attempt): Cancel closed the sheet")
            XCTAssertEqual(model.state.trashRun, .none, "window \(attempt): Cancel ended the dry run")
            XCTAssertTrue(FileManager.default.fileExists(atPath: copy.path), "window \(attempt): Cancel moved nothing")
        }
    }

    func testCommandWIsTheWindowsCloseNotTheMenus() throws {
        let restoreMenu = ensureMenuCompetes()
        defer { restoreMenu() }
        var closes = 0
        let (window, windows) = try show(listedModel(), close: { closes += 1 })
        defer { windows.close(id: CleanUpView.windowID) }

        let tookIt = sendCommandKey(try key("w", keyCode: 13, .command, in: window), to: window)
        spin()

        XCTAssertTrue(tookIt, "the window's ⌘W button answered the key equivalent")
        XCTAssertEqual(closes, 1, "⌘W ran the window's close action")
        XCTAssertTrue(window.isVisible, "the menu's Close (performClose:) did not run: this test's action doesn't close")
    }

    func testSpaceTicksTheSelectedRow() throws {
        let restoreMenu = ensureMenuCompetes()
        defer { restoreMenu() }
        let model = listedModel()
        let path = Fixtures.cleanUpInvoiceDesktop
        func ticked() -> Bool? { model.state.groups.flatMap(\.copies).first { $0.path == path }?.isTicked }
        XCTAssertEqual(ticked(), true)
        let (window, windows) = try show(model, close: {})
        defer { windows.close(id: CleanUpView.windowID) }
        XCTAssertNil(model.quickLookURL)

        window.sendEvent(try key(" ", keyCode: 49, [], in: window))
        spin()

        XCTAssertEqual(ticked(), false, "Space unticked the selected row")
        XCTAssertNil(model.quickLookURL, "Space is not Quick Look")
    }
}
