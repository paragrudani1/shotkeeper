import AppKit
import QuickLook
import ShotkeeperCore
import SwiftUI

/// What the Clean Up window's buttons outside the list do (the app delegate wires them).
struct CleanUpWindowActions {
    var openSettings: () -> Void = {}
    var processExisting: () -> Void = {}
    var close: () -> Void = {}

    @MainActor static let none = CleanUpWindowActions()
}

/// The Clean Up window (wave 4 ticket 05, design §2–§6, §11): a fixed header, the list or a state, a fixed footer.
/// It renders core's `CleanUpReviewState` and sends every action to `CleanUpCheck`.
///
/// The list is a `ScrollView` with a `LazyVStack` and pinned section headers, not a `List`: selection is the polish
/// spec's indigo tint and Space must tick (not Quick Look, not scroll), so the keys are handled here, as the search
/// panel does. There is no default button: ↩ does nothing (design §11).
struct CleanUpView: View {
    static let size = NSSize(width: 680, height: 600)
    static let minSize = NSSize(width: 560, height: 420)
    static let windowID = "clean-up"

    @Bindable var model: CleanUpCheck
    var actions: CleanUpWindowActions = .none

    private var state: CleanUpReviewState { model.state }

    var body: some View {
        VStack(spacing: 0) {
            CleanUpHeader(model: model)
            Hairline()
            ForEach(state.banners, id: \.self) { text in
                CleanUpBanner(text: text, buttonTitle: CleanUpText.openSettings, action: actions.openSettings)
            }
            // The list went out of date while open (ticket 08, design §6): changed rows are locked until Check Again.
            if let text = state.outOfDateBanner {
                CleanUpBanner(text: text, buttonTitle: CleanUpText.checkAgain, action: { Task { await model.check() } })
                    .disabled(state.isMoving)
            }
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            Hairline()
            CleanUpFooter(model: model)
        }
        .frame(minWidth: Self.minSize.width, idealWidth: Self.size.width, maxWidth: .infinity,
               minHeight: Self.minSize.height, idealHeight: Self.size.height, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
        .quickLookPreview($model.quickLookURL)
    }

    @ViewBuilder private var content: some View {
        switch state.body {
        case .checking(let progress):
            CleanUpCheckingView(title: state.checkingTitle, progress: progress, stop: { model.stop() })
        case .checkStopped:
            CleanUpCenteredState(symbol: "stop.circle", tint: Brand.secondaryText, title: CleanUpText.checkStoppedTitle,
                                 message: CleanUpText.checkStoppedMessage, buttonTitle: CleanUpText.checkAgain,
                                 action: { Task { await model.check() } })
        case .noFolders:
            CleanUpCenteredState(symbol: "folder.badge.questionmark", tint: Brand.secondaryText,
                                 title: CleanUpText.noFoldersTitle, message: CleanUpText.noFoldersMessage,
                                 buttonTitle: CleanUpText.chooseFolders, action: actions.openSettings)
        case .foldersUnavailable(let title, let message):
            CleanUpCenteredState(symbol: "exclamationmark.triangle.fill", tint: Brand.warningText, title: title,
                                 message: message, buttonTitle: CleanUpText.openSettings, action: actions.openSettings)
        case .indexEmpty:
            CleanUpCenteredState(symbol: "viewfinder", tint: Brand.indigo, title: CleanUpText.indexEmptyTitle,
                                 message: CleanUpText.indexEmptyMessage, buttonTitle: CleanUpText.processExisting,
                                 action: actions.processExisting)
        case .indexError:
            CleanUpCenteredState(symbol: "exclamationmark.octagon.fill", tint: Brand.errorText,
                                 title: CleanUpText.indexErrorTitle, message: CleanUpText.indexErrorMessage)
        case .list:
            // Moving: dimmed to 50% and disabled (design §6); the footer has the progress and Stop.
            CleanUpList(model: model)
                .opacity(state.isMoving ? 0.5 : 1)
                .disabled(state.isMoving)
                .accessibilityHidden(state.isMoving)
        }
    }
}

/// Header (design §5.1): where it looks, the promise, Check Again.
struct CleanUpHeader: View {
    let model: CleanUpCheck

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text(model.state.headerLine).font(.system(size: 13)).lineLimit(2)
                Text(model.state.headerDetail).font(.system(size: 12)).foregroundStyle(Brand.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .help(folderPaths)
            .accessibilityElement(children: .combine)
            Spacer(minLength: 8)
            Button(CleanUpText.checkAgain) { Task { await model.check() } }
                .buttonStyle(PanelSecondaryButtonStyle())
                .disabled(model.state.isChecking)
                .help(CleanUpText.checkAgainHelp)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
        .frame(minHeight: 52)
    }

    /// Full paths in the tooltip (design §5.1), from the scope of the last check.
    private var folderPaths: String {
        guard let scope = model.checkedScope else { return "" }
        return [scope.watchedFolder, scope.organizedFolder].compactMap { $0?.path }.joined(separator: "\n")
    }
}

/// Footer (design §5.6): the stack of ticked screenshots, the count and size, Show Only Ticked, Move to Trash…; while
/// the dry run takes over 0.3 s "Checking 12 files…"; while moving the progress and Stop; after a run its line and
/// Undo All; after Undo All "12 screenshots are back where they were."
struct CleanUpFooter: View {
    let model: CleanUpCheck
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let state = model.state
        HStack(spacing: 10) {
            switch state.trashRun {
            case .checking where model.showsCheckingLine:
                ProgressView().controlSize(.small)
                Text(state.footerStatus).font(.system(size: 13)).monospacedDigit()
            case .moving(let progress):
                VStack(alignment: .leading, spacing: 4) {
                    Text(state.footerStatus).font(.system(size: 13)).monospacedDigit()
                    ProgressView(value: Double(progress.done), total: Double(max(progress.total, 1)))
                        .progressViewStyle(.linear)
                        .frame(maxWidth: 260)
                }
                .accessibilityElement(children: .combine)
            case .finished, .movedBack:
                Text(state.footerStatus).font(.system(size: 13)).monospacedDigit()
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
            case .none, .checking:
                ticked(state)
            }
            Spacer(minLength: 8)
            button(state)
        }
        .padding(.horizontal, 16)
        .frame(height: 54)
    }

    @ViewBuilder private func ticked(_ state: CleanUpReviewState) -> some View {
        if state.tickedCount > 0 {
            CleanUpStack(paths: state.stackPaths)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: state.stackPaths)
        }
        Text(state.footerText)
            .font(.system(size: 13))
            .foregroundStyle(state.tickedCount > 0 ? AnyShapeStyle(HierarchicalShapeStyle.primary) : AnyShapeStyle(Brand.secondaryText))
            .monospacedDigit()
        if state.showsTickedToggle {
            Button(state.showOnlyTicked ? CleanUpText.showAll : CleanUpText.showOnlyTicked) {
                model.toggleShowOnlyTicked()
            }
            .buttonStyle(PanelSecondaryButtonStyle())
            .help("\(state.showOnlyTicked ? CleanUpText.showAll : CleanUpText.showOnlyTicked) (⌘T)")
        }
    }

    @ViewBuilder private func button(_ state: CleanUpReviewState) -> some View {
        switch state.footerButton {
        case .moveToTrash:
            Button(CleanUpText.moveToTrash) { model.moveToTrash() }
                .buttonStyle(BrandPrimaryButtonStyle())
                .disabled(!state.canMoveToTrash || model.undoActivity.isRunning)
                .help(CleanUpText.moveToTrashHelp)
                .accessibilityLabel("Move to Trash, \(MenuText.screenshots(state.tickedCount))")
        case .stop:
            Button(TrashText.stop) { model.stopMoving() }
                .buttonStyle(PanelSecondaryButtonStyle())
                .keyboardShortcut(.cancelAction)
                .help("Stop (Esc)")
        case .undoAll:
            Button(TrashText.undoAll) { model.undoAll() }
                .buttonStyle(PanelSecondaryButtonStyle())
                .disabled(model.undoActivity.isRunning)  // an Undo is putting files back (S2)
                .help(TrashText.undoAllHelp)
        case .none:
            EmptyView()
        }
    }
}

/// The ticked screenshots as a fanned stack, the toast's deck at 28 pt (design §2 "the stack").
struct CleanUpStack: View {
    let paths: [String]

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            ForEach(Array(paths.enumerated()), id: \.element) { offset, path in
                ThumbnailView(path: path, side: 28, cornerRadius: 6)
                    .offset(x: CGFloat(offset) * 4, y: CGFloat(-offset) * 2)
                    .transition(.asymmetric(insertion: .move(edge: .top).combined(with: .opacity), removal: .opacity))
            }
        }
        .frame(width: 28 + CGFloat(max(0, paths.count - 1)) * 4, height: 34, alignment: .bottomLeading)
        .accessibilityHidden(true)
    }
}

/// The window's ⌘ keys (design §11), matched by `CleanUpKeyMap` in `CommandKeyWindow.performKeyEquivalent` (Check
/// Again's ⇧⌘R too): not SwiftUI `keyboardShortcut` buttons, which ran ⇧⌘A for ⌘A in some windows.
extension CleanUpKeyMap {
    static func command(_ event: NSEvent) -> CleanUpKey? {
        command(keyCode: Int(event.keyCode), modifiers: GlobalHotKey.modifiers(from: event.modifierFlags),
                characters: event.charactersIgnoringModifiers)
    }
}

extension CleanUpCheck {
    /// Performs a ⌘ key of the window; each action beeps when it can't apply (nothing selected, a check running).
    func perform(_ key: CleanUpKey, close: () -> Void) {
        switch key {
        case .keep: keepSelected()
        case .quickLook: quickLook()
        case .reveal: revealInFinder()
        case .selectAll: selectAllInSelectedSection(true)
        case .selectNone: selectAllInSelectedSection(false)
        case .showOnlyTicked: toggleShowOnlyTicked()
        case .stop: stop()
        case .moveToTrash: moveToTrash()
        case .undo: undoLast()
        case .close: close()
        case .checkAgain:
            // The Check Again button is disabled while a check runs.
            if state.isChecking { beep() } else { Task { await check() } }
        }
    }
}

extension WindowPresenter {
    /// Shows the Clean Up window, or brings it to the front. A newly shown window starts the check; bringing an open
    /// one forward doesn't. Closing the window any way (⌘W, the close button, the main menu's Close) stops a running
    /// check, so the walk never reads files for a window that is gone.
    /// - Returns: whether a check started.
    /// Move to Trash's question is a native sheet on this window (`CleanUpTrashAlert`); a run goes on after the
    /// window closes.
    @discardableResult
    func showCleanUp(check: CleanUpCheck, actions: CleanUpWindowActions) -> Bool {
        let wasShown = isShown(id: CleanUpView.windowID)
        presentCleanUp(check: check, actions: actions)
        guard !wasShown else { return false }
        Task { await check.check() }
        return true
    }

    /// Shows the Clean Up window, or brings it to the front, without starting a check (tests show a listed model).
    /// Move to Trash's question is set up here too, so tests get the app's own sheet.
    func presentCleanUp(check: CleanUpCheck, actions: CleanUpWindowActions) {
        show(id: CleanUpView.windowID, title: CleanUpText.windowTitle, size: CleanUpView.size,
             minSize: CleanUpView.minSize, frameAutosaveName: "CleanUp",
             onClose: { [weak check] in check?.windowClosed() },
             commandKeys: { [weak check] event in
                 guard let check, let key = CleanUpKeyMap.command(event) else { return false }
                 check.perform(key, close: actions.close)
                 return true
             }) {
            CleanUpView(model: check, actions: actions)
        }
        check.windowOpened()
        check.ask = { [weak self] question in
            await CleanUpTrashAlert.ask(question, on: self?.window(id: CleanUpView.windowID))
        }
    }
}

/// A 0.5 pt separator (design §5.1).
struct Hairline: View {
    var body: some View {
        Rectangle().fill(Color.primary.opacity(0.1)).frame(height: 0.5)
    }
}
