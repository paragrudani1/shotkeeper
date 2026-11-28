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
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            Hairline()
            CleanUpFooter(model: model)
        }
        .frame(minWidth: Self.minSize.width, idealWidth: Self.size.width, maxWidth: .infinity,
               minHeight: Self.minSize.height, idealHeight: Self.size.height, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
        .background { CleanUpKeyCommands(model: model, close: actions.close) }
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
            CleanUpList(model: model)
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
                .keyboardShortcut("r", modifiers: [.command, .shift])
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

/// Footer (design §5.6): the stack of ticked screenshots, the count and size, Show Only Ticked, Move to Trash….
struct CleanUpFooter: View {
    let model: CleanUpCheck
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let state = model.state
        HStack(spacing: 10) {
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
            Spacer(minLength: 8)
            Button(CleanUpText.moveToTrash) { model.moveToTrash() }
                .buttonStyle(BrandPrimaryButtonStyle())
                .disabled(!state.canMoveToTrash)
                .help(CleanUpText.moveToTrashHelp)
                .accessibilityLabel("Move to Trash, \(MenuText.screenshots(state.tickedCount))")
        }
        .padding(.horizontal, 16)
        .frame(height: 54)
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

/// Keys without a visible button (design §11). ⌘ keys go through key equivalents (appkit-gotchas: not `sendEvent`).
/// Zero-size, transparent buttons still answer their shortcuts.
struct CleanUpKeyCommands: View {
    let model: CleanUpCheck
    let close: () -> Void

    var body: some View {
        ZStack {
            command("k", .command) { model.keepSelected() }
            command("y", .command) { model.quickLook() }
            command("r", .command) { model.revealInFinder() }
            command("a", .command) { model.selectAllInSelectedSection(true) }
            command("a", [.command, .shift]) { model.selectAllInSelectedSection(false) }
            command("t", .command) { model.toggleShowOnlyTicked() }
            command(".", .command) { model.stop() }
            command(.delete, .command) { model.moveToTrash() }
            command("w", .command) { close() }
        }
        .frame(width: 0, height: 0)
        .opacity(0)
        .accessibilityHidden(true)
    }

    private func command(_ key: KeyEquivalent, _ modifiers: EventModifiers, action: @escaping () -> Void) -> some View {
        Button("", action: action).keyboardShortcut(key, modifiers: modifiers)
    }
}

extension WindowPresenter {
    /// Shows the Clean Up window, or brings it to the front. A newly shown window starts the check; bringing an open
    /// one forward doesn't. Closing the window any way (⌘W, the close button, the main menu's Close) stops a running
    /// check, so the walk never reads files for a window that is gone.
    /// - Returns: whether a check started.
    @discardableResult
    func showCleanUp(check: CleanUpCheck, actions: CleanUpWindowActions) -> Bool {
        let wasShown = isShown(id: CleanUpView.windowID)
        show(id: CleanUpView.windowID, title: CleanUpText.windowTitle, size: CleanUpView.size,
             minSize: CleanUpView.minSize, frameAutosaveName: "CleanUp", onClose: { [weak check] in check?.stop() }) {
            CleanUpView(model: check, actions: actions)
        }
        guard !wasShown else { return false }
        Task { await check.check() }
        return true
    }
}

/// A 0.5 pt separator (design §5.1).
struct Hairline: View {
    var body: some View {
        Rectangle().fill(Color.primary.opacity(0.1)).frame(height: 0.5)
    }
}
