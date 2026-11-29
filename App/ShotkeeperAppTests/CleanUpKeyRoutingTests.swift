import AppKit
import ShotkeeperCore
import SwiftUI
import XCTest
@testable import Shotkeeper

/// Review of PR 54: the Clean Up window's keys win over the main menu's (appkit-gotchas 2026-11-21). The window is a
/// real `NSWindow` hosting `CleanUpView`, built by `WindowPresenter` as the app builds it, with a main menu that has
/// Select All (⌘A) and Close (⌘W).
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
        windows.show(id: CleanUpView.windowID, title: CleanUpText.windowTitle, size: CleanUpView.size) {
            CleanUpView(model: model, actions: CleanUpWindowActions(close: close))
        }
        let window = try XCTUnwrap(windows.window(id: CleanUpView.windowID))
        window.makeKeyAndOrderFront(nil)
        window.contentView?.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))  // SwiftUI installs shortcuts and focus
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
        print("[DEBUG-cmda] \(event.charactersIgnoringModifiers ?? "?") route: "
              + (NSApp.keyWindow === window ? "NSApp.sendEvent" : "window.performKeyEquivalent")
              + " active=\(NSApp.isActive)")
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

        // [DEBUG-cmda] which route the key took, and whether a menu item sent an action.
        func describe(_ menu: NSMenu, _ depth: Int = 0) -> [String] {
            menu.items.flatMap { item -> [String] in
                let line = String(repeating: "  ", count: depth)
                    + "\(item.title) [\(item.keyEquivalent)|\(item.keyEquivalentModifierMask.rawValue)] "
                    + "\(item.action.map(NSStringFromSelector) ?? "-") target=\(item.target.map { "\(type(of: $0))" } ?? "nil")"
                return [line] + (item.submenu.map { describe($0, depth + 1) } ?? [])
            }
        }
        final class Sent: @unchecked Sendable { var titles: [String] = [] }
        let sent = Sent()
        let menuObserver = NotificationCenter.default.addObserver(forName: NSMenu.didSendActionNotification, object: nil,
                                                                  queue: nil) { note in
            sent.titles.append((note.userInfo?["MenuItem"] as? NSMenuItem)?.title ?? "?")
        }
        defer { NotificationCenter.default.removeObserver(menuObserver) }
        let before = "active=\(NSApp.isActive) keyIsWindow=\(NSApp.keyWindow === window) "
            + "key=\(NSApp.keyWindow.map { "\(type(of: $0)) \($0.title)" } ?? "nil") "
            + "windowIsKey=\(window.isKeyWindow) canBecomeKey=\(window.canBecomeKey) "
            + "firstResponder=\(window.firstResponder.map { "\(type(of: $0))" } ?? "nil") "
            + "selection=\(model.state.selection ?? "nil") section=\(String(describing: model.state.selectedSection))"
        print("[DEBUG-cmda] before ⌘A: \(before)")
        print("[DEBUG-cmda] main menu:\n" + (NSApp.mainMenu.map { describe($0).joined(separator: "\n") } ?? "nil"))

        let tookIt = sendCommandKey(try key("a", keyCode: 0, .command, in: window), to: window)
        spin()
        print("[DEBUG-cmda] after ⌘A: tookIt=\(tookIt) ticked=\(model.state.tickedCount) menuSent=\(sent.titles) "
              + "active=\(NSApp.isActive) keyIsWindow=\(NSApp.keyWindow === window)")
        let tickedByKey = model.state.tickedCount
        if tickedByKey == 0 {
            RunLoop.main.run(until: Date().addingTimeInterval(1))
            let direct = window.performKeyEquivalent(with: try key("a", keyCode: 0, .command, in: window))
            spin()
            print("[DEBUG-cmda] retry via window.performKeyEquivalent after 1 s: took=\(direct) "
                  + "ticked=\(model.state.tickedCount) menuSent=\(sent.titles)")
        }

        XCTAssertTrue(tookIt, "the window's ⌘A button answered the key equivalent")
        XCTAssertGreaterThan(tickedByKey, 0, "⌘A ticked every extra copy in the selected section")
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
