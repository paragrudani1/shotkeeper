import AppKit
import ShotkeeperCore
import SwiftUI
import XCTest
@testable import Shotkeeper

/// The status item menu (PR 1b) and the menu bar glyph. Each entry is rendered light and dark by `MenuSnapshotsTests`.
/// Add a state with ONE line here (see `UISnapshotCatalog`).
@MainActor
enum MenuSnapshots {
    static var all: [UISnapshot] {
        [
            UISnapshot("menu-idle-recents") { Fixtures.menu(.idle) },
            UISnapshot("menu-idle-recents-highlighted") { Fixtures.menu(.idle, highlighted: .recent(2)) },
            UISnapshot("menu-idle-no-recents") { Fixtures.menu(.idle, recents: false, count: 0) },
            UISnapshot("menu-processing") { Fixtures.menu(.processing(current: URL(fileURLWithPath: "/a"), remaining: 2)) },
            UISnapshot("menu-paused") { Fixtures.menu(.paused(until: Fixtures.now.addingTimeInterval(18 * 60)), canUndo: false) },
            UISnapshot("menu-offline") { Fixtures.menu(.offline) },
            UISnapshot("menu-needs-attention") {
                Fixtures.menu(.error("Cloudflare API token is not set"), message: "Queued 3 screenshots")
            },
            UISnapshot("menu-openrouter-out-of-credits") { Fixtures.menu(.error(OpenRouterBackend.outOfCreditsText)) },
            UISnapshot("menu-error") { Fixtures.menu(.idle, failure: "Could not open the index: disk I/O error.") },
            UISnapshot("menu-downloading") { Fixtures.menu(.idle, recents: false, download: 0.45) },
            UISnapshot("menu-setup-unfinished") { Fixtures.menu(.idle, recents: false, setup: true) },
            // "Check for Updates…" (auto-update ticket 07): enabled, highlighted, and disabled while a check runs.
            UISnapshot("menu-check-for-updates-enabled") { Fixtures.menu(.idle, recents: false) },
            UISnapshot("menu-check-for-updates-highlighted") {
                Fixtures.menu(.idle, recents: false, highlighted: .checkForUpdates)
            },
            UISnapshot("menu-check-for-updates-disabled") {
                Fixtures.menu(.idle, recents: false, canCheckForUpdates: false, highlighted: .checkForUpdates)
            },
            // Wave 1 ticket 08: a "Read Text in Existing Screenshots…" run (status line + Stop), and its last message
            // with the item back for the 2 that could not be read.
            UISnapshot("menu-reading-text") { Fixtures.menu(.idle, readingTextLeft: 142) },
            UISnapshot("menu-read-text-done") {
                Fixtures.menu(.idle, message: MenuText.readExistingTextResult(
                    ReadExistingTextProgress(phase: .finished, left: 0, read: 178, failed: 2)), readExistingText: true)
            },
            // Wave 2 ticket 05: a sort running (status line + Stop Sorting), and Undo for a move-only record.
            UISnapshot("menu-sorting") { Fixtures.menu(.idle, sortingLeft: 120) },
            // Clean-up ticket 07 (design §9): the status line and Stop Moving to Trash; Undo is off during the run.
            UISnapshot("menu-moving-to-trash") { Fixtures.menu(.idle, canUndo: false, trashingLeft: 8) },
            UISnapshot("menu-undo-move") {
                Fixtures.menu(.idle, undoRecord: UndoRecord(timestamp: Fixtures.now, from: "/u/Screenshots/Invoice from Acme.png",
                                                            to: "/u/Screenshots/Receipts/Invoice from Acme.png"))
            },
            // Clean-up ticket 03: the menu's Undo takes back a whole batch, "Undo Move to Trash: 12 screenshots" (design
            // §9) and, proposed (not in the design's list), the whole last sort, "Undo Sort: 180 screenshots".
            UISnapshot("menu-undo-trash") { Fixtures.menu(.idle, undoAction: Fixtures.trashBatch) },
            UISnapshot("menu-undo-sort-batch") { Fixtures.menu(.idle, undoAction: Fixtures.sortBatch) },
            // Menu bar glyph (template): normal and pulse frame, at menu bar size and enlarged.
            UISnapshot("menubar-glyph") { Fixtures.glyphs() },
        ]
    }
}

@MainActor
final class MenuSnapshotsTests: XCTestCase {
    func testRenderMenuInLightAndDark() throws {
        try UISnapshotWriter.write(MenuSnapshots.all)
    }
}

@MainActor
extension Fixtures {
    static let recents: [RecentItem] = [
        RecentItem(id: 1, path: "/d/1.png", title: "Tweet semiconductor flashcards", source: "x.com", date: now),
        RecentItem(id: 2, path: "/d/2.png", title: "Invoice from Acme Cloud Services for November", source: "Mail",
                   date: now.addingTimeInterval(-74 * 60)),
        RecentItem(id: 3, path: "/d/3.png", title: "Swift concurrency error in Xcode", source: "Xcode",
                   date: now.addingTimeInterval(-86_400)),
        RecentItem(id: 4, path: "/d/4.png", title: "Slack thread about the launch plan", source: "Slack",
                   date: now.addingTimeInterval(-5 * 86_400)),
        RecentItem(id: 5, path: "/d/5.png", title: "Figma onboarding mockup", source: "Figma",
                   date: now.addingTimeInterval(-7 * 86_400)),
    ]

    /// A clean-up run's 12 trash records (one batch), as the menu's Undo sees them.
    static var trashBatch: UndoAction {
        let batch = UUID()
        return UndoAction(records: (1...12).map {
            UndoRecord(kind: .trash, timestamp: now, from: "/u/Desktop/Screenshot \($0).png",
                       to: "/u/.Trash/Screenshot \($0).png", batch: batch)
        })
    }

    /// A sort run's 180 move records (one batch).
    static var sortBatch: UndoAction {
        let batch = UUID()
        return UndoAction(records: (1...180).map {
            UndoRecord(timestamp: now, from: "/u/Screenshots/Screenshot \($0).png",
                       to: "/u/Screenshots/Receipts/Screenshot \($0).png", batch: batch)
        })
    }

    /// `undoAction` wins over `undoRecord`; with neither, a single rename.
    static func menu(_ status: QueueStatus, recents: Bool = true, count: Int = 214, failure: String? = nil,
                     message: String? = nil, download: Double? = nil, setup: Bool = false, canUndo: Bool = true,
                     canCheckForUpdates: Bool = true, highlighted: MenuRowID? = nil, readExistingText: Bool = false,
                     readingTextLeft: Int? = nil, sortingLeft: Int? = nil, trashingLeft: Int? = nil,
                     undoRecord: UndoRecord? = nil, undoAction: UndoAction? = nil) -> some View {
        let isPaused: Bool = { if case .paused = status { return true } else { return false } }()
        let isError: Bool = { if case .error = status { return true } else { return false } }()
        let state = MenuViewState(
            status: MenuText.status(queue: status, watchedFolderName: "Desktop", indexedCount: count, failure: failure,
                                    notWatchingReason: setup ? BackendGate.statusReason(for: .notConfigured("Cloudflare account ID is not set")) : nil,
                                    readingTextLeft: readingTextLeft, sortingLeft: sortingLeft,
                                    trashingLeft: trashingLeft, now: now, time: time),
            message: message,
            showsFixSettings: isError,
            showsFinishSetup: setup,
            download: download.map { .init(text: MenuText.download(fraction: $0, totalGB: 9.1), fraction: $0) },
            recents: recents ? Self.recents : [],
            now: now,
            time: time,
            undoTitle: MenuText.undoItem(action: canUndo ? undoAction ?? UndoAction(records: [
                undoRecord ?? UndoRecord(timestamp: now, from: "/d/Screenshot.png", to: "/d/Tweet semiconductor flashcards.png"),
            ]) : nil),
            canUndo: canUndo,
            isPaused: isPaused,
            searchShortcut: "⌥⌘S",
            version: "0.1.0",
            showsCleanUp: !setup,
            showsReadExistingText: readExistingText,
            readingTextLeft: readingTextLeft,
            sortingLeft: sortingLeft,
            trashingLeft: trashingLeft,
            canCheckForUpdates: canCheckForUpdates)
        let highlight = MenuHighlight()
        highlight.row = highlighted
        return MenuContentView(state: state, actions: .none, highlight: highlight, opaqueBackground: true)
            .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    static func glyphs() -> some View {
        HStack(spacing: 24) {
            ForEach([MenuBarGlyph.Variant.normal, .pulse], id: \.self) { variant in
                VStack(spacing: 10) {
                    Image(nsImage: MenuBarGlyph.image(variant)).renderingMode(.template)
                    Image(nsImage: MenuBarGlyph.image(variant, size: 96)).renderingMode(.template)
                }
            }
        }
        .foregroundStyle(.primary)
        .padding(16)
        .background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
    }
}
