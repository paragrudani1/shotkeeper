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
final class CleanUpKeyRoutingTests: XCTestCase {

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
    func testTheShiftAlwaysPicksBetweenTheTwoKeysOnALetterInNewWindows() throws {
        let restoreMenu = ensureMenuCompetes()
        defer { restoreMenu() }
        for attempt in 1...8 {
            let model = listedModel()
            model.selectNone(.duplicates)
            var revealed: [URL] = []
            model.reveal = { revealed.append($0) }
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
            XCTAssertTrue(sendCommandKey(try key("R", keyCode: 15, [.command, .shift], in: window), to: window))
            let deadline = Date().addingTimeInterval(2)
            while model.state.body == .list, Date() < deadline { spin() }
            XCTAssertNotEqual(model.state.body, .list, "window \(attempt): ⇧⌘R checked again (no index here)")
            XCTAssertEqual(revealed.count, 1, "window \(attempt): ⇧⌘R did not reveal")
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
