import AppKit
import ShotkeeperCore

/// Move to Trash's question as a native sheet alert on the Clean Up window (clean-up design §7).
///
/// - The confirmation: the stack of the first three files as the icon, the title, what, the way back (Undo, never
///   Finder's Put Back) and the surprises. **Cancel is the default** (↩, and Esc through the key monitor);
///   Move to Trash is destructive (`hasDestructiveAction`, red text) and answers ⌘⌫, which is ignored for its first
///   0.5 s and when it is a key repeat, so holding or double-tapping the key that opened the sheet can't confirm it.
/// - "Nothing can be moved to the Trash": Check Again (default) and Cancel.
@MainActor
enum CleanUpTrashAlert {
    /// ⌘⌫ is ignored this long after the sheet opens (design §7 "⌘⌫ guard").
    static let keyGuard: TimeInterval = 0.5
    /// The Delete key's virtual key code (kVK_Delete).
    static let deleteKeyCode: UInt16 = 51
    /// The Escape key's virtual key code (kVK_Escape).
    static let escapeKeyCode: UInt16 = 53

    /// Builds the alert (also for the CI snapshots). `thumbnail` loads one file's picture for the icon.
    static func make(_ question: TrashQuestion,
                     thumbnail: (String) -> NSImage? = { NSImage(contentsOfFile: $0) }) -> NSAlert {
        let alert = NSAlert()
        alert.alertStyle = .informational
        switch question {
        case .confirm(let confirmation):
            alert.messageText = confirmation.title
            alert.informativeText = confirmation.message
            if let icon = stackIcon(confirmation.stackPaths, thumbnail: thumbnail) { alert.icon = icon }
            // AppKit gives a first button titled "Cancel" Esc, not ↩, and then no button is the default. "\r" makes
            // Cancel the window's default button cell. When the sheet opens, AppKit clears the button's "\r" but keeps
            // Cancel as `defaultButtonCell`, which ↩ clicks (CI run 46213014174, macOS 26.7; Apple docs
            // NSWindow.defaultButtonCell). Esc then goes through the key monitor in `ask`.
            let cancel = alert.addButton(withTitle: TrashConfirmation.cancel)
            cancel.keyEquivalent = "\r"
            let move = alert.addButton(withTitle: TrashConfirmation.confirm)
            move.hasDestructiveAction = true
            move.keyEquivalent = ""  // only ⌘⌫, through `keyAnswer`; never ↩ or Space by habit
            move.toolTip = "Move to Trash (⌘⌫)"
        case .nothingToMove(let nothing):
            alert.messageText = nothing.title
            alert.informativeText = nothing.message
            alert.addButton(withTitle: TrashNothingToMove.checkAgain)
            alert.addButton(withTitle: TrashNothingToMove.cancel)
        }
        return alert
    }

    /// What the confirmation's key monitor does with a key down.
    enum KeyAnswer: Equatable {
        /// Not the alert's key: AppKit handles it as usual.
        case pass
        /// Esc: click Cancel. (↩ clicks Cancel through AppKit, as the window's default button.)
        case cancel
        /// ⌘⌫ after the guard: click Move to Trash.
        case moveToTrash
        /// ⌘⌫ within the guard or on key repeat: do nothing, and don't pass it on, so it can't reach the window's
        /// Move to Trash… under the sheet.
        case ignore
    }

    /// The confirmation's key rules (design §7): only keys aimed at the alert's own window count (another window of
    /// the app, such as a search panel, keeps its Esc and ⌘⌫); Esc cancels; ⌘⌫ confirms unless it is a key repeat or
    /// comes within `keyGuard` of the sheet opening.
    /// - Parameter since: seconds since the sheet opened.
    static func keyAnswer(_ event: NSEvent, onAlert: Bool, since: TimeInterval) -> KeyAnswer {
        guard onAlert else { return .pass }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags.isEmpty, event.keyCode == escapeKeyCode { return .cancel }
        guard flags == .command, event.keyCode == deleteKeyCode else { return .pass }
        return !event.isARepeat && since >= keyGuard ? .moveToTrash : .ignore
    }

    /// Shows the sheet on `window` (or a modal alert when the window is gone) and returns the answer.
    static func ask(_ question: TrashQuestion, on window: NSWindow?) async -> TrashAnswer {
        let alert = make(question)
        var monitor: Any?
        if case .confirm = question, alert.buttons.count > 1 {
            let cancel = alert.buttons[0], move = alert.buttons[1]
            let shownAt = Date()
            let sheet = alert.window
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                switch keyAnswer(event, onAlert: event.window === sheet, since: Date().timeIntervalSince(shownAt)) {
                case .pass: return event
                case .cancel: cancel.performClick(nil)
                case .moveToTrash: move.performClick(nil)
                case .ignore: break
                }
                return nil
            }
        }
        defer { if let monitor { NSEvent.removeMonitor(monitor) } }
        let response: NSApplication.ModalResponse
        if let window, window.isVisible {
            response = await withCheckedContinuation { continuation in
                alert.beginSheetModal(for: window) { continuation.resume(returning: $0) }
            }
        } else {
            NSApp.activate()
            response = alert.runModal()
        }
        switch (question, response) {
        case (.confirm, .alertSecondButtonReturn): return .moveToTrash
        case (.nothingToMove, .alertFirstButtonReturn): return .checkAgain
        default: return .cancel
        }
    }

    /// The footer's stack at 64 pt (design §2 "the stack"): up to three thumbnails, offset like a fanned deck; one
    /// thumbnail for one file. Nil when none loads (the alert then shows the app icon).
    static func stackIcon(_ paths: [String], thumbnail: (String) -> NSImage?) -> NSImage? {
        let images = paths.prefix(3).compactMap(thumbnail)
        guard !images.isEmpty else { return nil }
        let side: CGFloat = 64, card: CGFloat = images.count == 1 ? 64 : 52, step: CGFloat = 6
        return NSImage(size: NSSize(width: side, height: side), flipped: false) { _ in
            for (offset, image) in images.enumerated() {
                let origin = NSPoint(x: CGFloat(offset) * step, y: side - card - CGFloat(offset) * step)
                let rect = NSRect(origin: origin, size: NSSize(width: card, height: card))
                let path = NSBezierPath(roundedRect: rect, xRadius: 8, yRadius: 8)
                NSGraphicsContext.saveGraphicsState()
                path.addClip()
                image.draw(in: aspectFill(image.size, in: rect))
                NSGraphicsContext.restoreGraphicsState()
                NSColor.black.withAlphaComponent(0.15).setStroke()
                path.lineWidth = 0.5
                path.stroke()
            }
            return true
        }
    }

    private static func aspectFill(_ size: NSSize, in rect: NSRect) -> NSRect {
        guard size.width > 0, size.height > 0 else { return rect }
        let scale = max(rect.width / size.width, rect.height / size.height)
        let drawn = NSSize(width: size.width * scale, height: size.height * scale)
        return NSRect(x: rect.midX - drawn.width / 2, y: rect.midY - drawn.height / 2, width: drawn.width,
                      height: drawn.height)
    }
}
