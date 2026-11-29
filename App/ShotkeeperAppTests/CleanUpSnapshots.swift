import AppKit
import ShotkeeperCore
import SwiftUI
import XCTest
@testable import Shotkeeper

/// The Clean Up window (wave 4 ticket 05, design §5–§6). Each entry is rendered light and dark by
/// `CleanUpSnapshotsTests`. Add a state with ONE line here (see `UISnapshotCatalog`). Ticket 06 added the Never opened
/// section: `cleanup-list` shows both sections (design §13), with two duplicate groups so both fit.
@MainActor
enum CleanUpSnapshots {
    static var all: [UISnapshot] {
        [
            // Both sections, one group with a rowless copy, a selected row, one never-opened screenshot ticked.
            UISnapshot("cleanup-list") {
                Fixtures.cleanUp(Fixtures.cleanUpPlan(groups: Fixtures.cleanUpTwoGroups),
                                 selected: Fixtures.cleanUpInvoiceDesktop, tick: [Fixtures.cleanUpBoardingPass])
            },
            // Keeping the rowless Desktop copy: the indexed copy is ticked, "Search will show this copy".
            UISnapshot("cleanup-list-keep-rowless") { Fixtures.cleanUp(keep: Fixtures.cleanUpInvoiceDesktop) },
            UISnapshot("cleanup-list-only-ticked") { Fixtures.cleanUp(onlyTicked: true) },
            UISnapshot("cleanup-list-many") { Fixtures.cleanUp(Fixtures.cleanUpManyPlan) },
            UISnapshot("cleanup-checking") { Fixtures.cleanUp(checking: .listing(files: 1_240)) },
            UISnapshot("cleanup-comparing") { Fixtures.cleanUp(checking: .comparing(done: 31, total: 86)) },
            UISnapshot("cleanup-checking-opens") { Fixtures.cleanUp(checking: .checkingOpens(done: 31, total: 412)) },
            UISnapshot("cleanup-check-stopped") { Fixtures.cleanUp(stopped: true) },
            UISnapshot("cleanup-no-folders") {
                Fixtures.cleanUp(Fixtures.cleanUpPlan(watched: .notSet, organized: .notSet), names: (nil, nil))
            },
            UISnapshot("cleanup-folder-missing") { Fixtures.cleanUp(Fixtures.cleanUpPlan(organized: .missing)) },
            UISnapshot("cleanup-folder-unreadable") { Fixtures.cleanUp(Fixtures.cleanUpPlan(organized: .unreadable)) },
            UISnapshot("cleanup-index-empty") { Fixtures.cleanUp(Fixtures.cleanUpPlan(groups: [], known: 0)) },
            UISnapshot("cleanup-index-error") { Fixtures.cleanUp(indexError: true) },
            UISnapshot("cleanup-empty-duplicates") { Fixtures.cleanUp(Fixtures.cleanUpPlan(groups: [])) },
            UISnapshot("cleanup-empty-never-opened") {
                Fixtures.cleanUp(Fixtures.cleanUpPlan(groups: Fixtures.cleanUpTwoGroups, neverOpened: []))
            },
            UISnapshot("cleanup-empty-both") { Fixtures.cleanUp(Fixtures.cleanUpPlan(groups: [], neverOpened: [])) },
            // Ticket 08 (design §6 "List out of date"): a changed copy locks its group, a changed screenshot its row.
            UISnapshot("cleanup-out-of-date") {
                Fixtures.cleanUp(Fixtures.cleanUpPlan(groups: Fixtures.cleanUpTwoGroups),
                                 tick: [Fixtures.cleanUpBoardingPass, Fixtures.cleanUpHotel],
                                 changed: [Fixtures.cleanUpInvoice2, Fixtures.cleanUpBoardingPass])
            },
            // Move to Trash (ticket 07, design §5.6, §6, §7).
            UISnapshot("cleanup-moving") { Fixtures.cleanUpRun(.moving) },
            UISnapshot("cleanup-finished") { Fixtures.cleanUpRun(.finished) },
            UISnapshot("cleanup-finished-left") { Fixtures.cleanUpRun(.finishedLeft) },
            // Tickets 06 and 07 together: ticked Never opened rows in a run, one moved and one left in place.
            UISnapshot("cleanup-finished-never-opened") { Fixtures.cleanUpRun(.finishedNeverOpened) },
            UISnapshot("cleanup-stopped") { Fixtures.cleanUpRun(.stopped) },
            UISnapshot("cleanup-confirm") { Fixtures.cleanUpAlert(.confirm(Fixtures.cleanUpConfirmation(surprises: false))) },
            UISnapshot("cleanup-confirm-surprises") {
                Fixtures.cleanUpAlert(.confirm(Fixtures.cleanUpConfirmation(surprises: true)))
            },
            UISnapshot("cleanup-confirm-one") { Fixtures.cleanUpAlert(.confirm(Fixtures.cleanUpConfirmationOne)) },
            UISnapshot("cleanup-nothing-can-move") {
                Fixtures.cleanUpAlert(.nothingToMove(TrashText.nothingToMove(TrashReport(
                    dryRun: true, left: (1...3).map { .init(path: "/\($0)", reason: .changedSinceListed) }))))
            },
        ]
    }
}

@MainActor
final class CleanUpSnapshotsTests: XCTestCase {
    func testRenderCleanUpInLightAndDark() throws {
        try UISnapshotWriter.write(CleanUpSnapshots.all)
    }

    /// The confirmation and "Nothing can be moved" snapshots show the alert, not an empty frame (clean-up ticket 10:
    /// they were 112 × 112 px before).
    func testTheAlertSnapshotsHaveTheAlertsSize() {
        let questions: [TrashQuestion] = [
            .confirm(Fixtures.cleanUpConfirmation(surprises: true)),
            .nothingToMove(TrashText.nothingToMove(TrashReport(dryRun: true, left: [
                .init(path: "/1", reason: .changedSinceListed)]))),
        ]
        for question in questions {
            let alert = CleanUpTrashAlert.make(question, thumbnail: { FakeThumbnails.image(for: $0, side: 64) })
            let size = AlertSnapshotView.laidOutSize(of: alert)
            XCTAssertGreaterThanOrEqual(size.width, AlertSnapshotView.minimumSize.width, "\(question): \(size)")
            XCTAssertGreaterThanOrEqual(size.height, AlertSnapshotView.minimumSize.height, "\(question): \(size)")
            // Nothing of the alert drawn outside the snapshot's backdrop.
            let hosted = AlertSnapshotView.host(alert, size: size)
            let extent = AlertSnapshotView.visibleExtent(of: hosted, in: hosted)
            XCTAssertTrue(hosted.bounds.insetBy(dx: -1, dy: -1).contains(extent),
                          "\(question): \(extent) outside \(hosted.bounds)")
        }
    }
}

@MainActor
extension Fixtures {
    static let cleanUpDesktop = "/Users/ann/Desktop"
    static let cleanUpOrganized = "/Users/ann/Screenshots"
    static let cleanUpInvoice = cleanUpOrganized + "/Receipts/Invoice from Acme Cloud Services.png"
    static let cleanUpInvoiceDesktop = cleanUpDesktop + "/Screenshot 2026-11-21 at 15.10.02.png"

    static let cleanUpFormat: CleanUpFormat = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return CleanUpFormat(calendar: calendar, locale: Locale(identifier: "en_US"))
    }()

    static func cleanUpCopy(_ path: String, _ state: CleanUpCandidate.RowState = .rowless, size: Int64 = 2_400_000,
                            daysAgo: Double = 7, title: String? = nil) -> CleanUpCandidate {
        let location: CleanUpScope.Location
        if path.hasPrefix(cleanUpOrganized + "/") {
            let below = path.dropFirst(cleanUpOrganized.count + 1).split(separator: "/").map(String.init)
            location = .organized(subfolder: Array(below.dropLast()))
        } else {
            location = .watched
        }
        return CleanUpCandidate(url: URL(fileURLWithPath: path), rowID: state == .rowless ? nil : 1, size: size,
                                capturedAt: now.addingTimeInterval(-daysAgo * 86_400), fingerprint: "fp",
                                location: location, rowState: state, title: title)
    }

    /// Four groups as in the design's mockup: a rowless Desktop copy, a sync-conflict copy, a copy still being
    /// named, and a restored copy kept.
    static var cleanUpGroups: [CleanUpGroup] {
        [
            CleanUpGroup(id: "invoice", copies: [
                cleanUpCopy(cleanUpInvoice, .indexed, title: "Invoice from Acme Cloud Services"),
                cleanUpCopy(cleanUpInvoiceDesktop),
                cleanUpCopy(cleanUpOrganized + "/Receipts/Invoice from Acme Cloud Services 2.png", daysAgo: 5),
            ], keepReason: .hasSearchEntry),
            CleanUpGroup(id: "slack", copies: [
                cleanUpCopy(cleanUpOrganized + "/Chats/Slack/Launch plan thread.png", .indexed, size: 845_000,
                            daysAgo: 12, title: "Slack thread about the launch plan"),
                cleanUpCopy(cleanUpOrganized + "/Launch plan thread (conflicted copy).png", size: 845_000, daysAgo: 11),
            ], keepReason: .hasSearchEntry),
            CleanUpGroup(id: "xcode", copies: [
                cleanUpCopy(cleanUpOrganized + "/Code/Swift concurrency error in Xcode.png", .indexed, size: 1_320_000,
                            daysAgo: 20, title: "Swift concurrency error in Xcode"),
                cleanUpCopy(cleanUpDesktop + "/Screenshot 2026-11-01 at 09.12.44.png", .stillBeingNamed,
                            size: 1_320_000, daysAgo: 20),
            ], keepReason: .hasSearchEntry),
            CleanUpGroup(id: "figma", copies: [
                cleanUpCopy(cleanUpDesktop + "/Figma onboarding mockup.png", .restoredByUndo, size: 3_100_000,
                            daysAgo: 30, title: "Figma onboarding mockup"),
                cleanUpCopy(cleanUpOrganized + "/Design/Figma onboarding mockup.png", .indexed, size: 3_100_000,
                            daysAgo: 30),
            ], keepReason: .restoredByUndo),
        ]
    }

    /// The first two groups: with Never opened below, both sections fit in the window.
    static var cleanUpTwoGroups: [CleanUpGroup] { Array(cleanUpGroups.prefix(2)) }

    static let cleanUpBoardingPass = cleanUpOrganized + "/Travel/Boarding pass for flight to Lisbon.png"
    static let cleanUpHotel = cleanUpOrganized + "/Receipts/Hotel booking confirmation.png"

    /// Never opened, oldest first (design §5.3's rows): all older than the default 3 months.
    static var cleanUpNeverOpened: [CleanUpCandidate] {
        [
            cleanUpCopy(cleanUpBoardingPass, .indexed, size: 1_100_000, daysAgo: 150,
                        title: "Boarding pass for flight to Lisbon"),
            cleanUpCopy(cleanUpOrganized + "/Receipts/Hotel booking confirmation.png", .indexed, size: 860_000,
                        daysAgo: 132, title: "Hotel booking confirmation"),
            cleanUpCopy(cleanUpDesktop + "/Screenshot 2026-07-21 at 18.02.11.png", .indexed, size: 2_300_000,
                        daysAgo: 131, title: "Conference schedule for day two"),
            cleanUpCopy(cleanUpOrganized + "/Code/Terminal build log.png", .indexed, size: 640_000, daysAgo: 104,
                        title: "Terminal build log with a linker error"),
        ]
    }

    static func cleanUpPlan(groups: [CleanUpGroup]? = nil, watched: CleanUpPlan.FolderState = .listed,
                            organized: CleanUpPlan.FolderState = .listed, files: Int = 412, known: Int = 214,
                            skipped: CleanUpPlan.Skipped = .init(),
                            neverOpened: [CleanUpCandidate]? = nil) -> CleanUpPlan {
        CleanUpPlan(watched: watched, organized: organized, duplicateGroups: groups ?? cleanUpGroups, skipped: skipped,
                    filesChecked: files, knownScreenshots: known, checkedAt: now,
                    neverOpenedPool: neverOpened ?? cleanUpNeverOpened,
                    opensRecordedSince: now.addingTimeInterval(-86_400), calendar: cleanUpFormat.calendar)
    }

    /// Hundreds of rows, thousands of files checked, and files skipped while listing (design §6).
    static var cleanUpManyPlan: CleanUpPlan {
        // Split into typed steps: one expression timed out the type checker in CI (PR 54, run 46199520386).
        let groups = (0..<240).map { (n: Int) -> CleanUpGroup in
            let size = Int64(400_000 + n * 1_000)
            let daysAgo = Double(n)
            let day: String = String(format: "%02d", n % 28 + 1)
            let desktopName: String = "/Screenshot 2026-10-\(day) at 10.00.\(n % 60).png"
            let kept: CleanUpCandidate = cleanUpCopy(cleanUpOrganized + "/Receipts/Receipt \(n).png", .indexed,
                                                     size: size, daysAgo: daysAgo,
                                                     title: "Receipt \(n) from the corner shop")
            let copy: CleanUpCandidate = cleanUpCopy(cleanUpDesktop + desktopName, size: size, daysAgo: daysAgo)
            return CleanUpGroup(id: "g\(n)", copies: [kept, copy], keepReason: .hasSearchEntry)
        }
        return cleanUpPlan(groups: groups, files: 3_512, known: 1_204,
                           skipped: .init(unreadable: 14, outsideScope: 30, stillProcessing: 6))
    }

    static func cleanUp(_ plan: CleanUpPlan = cleanUpPlan(), names: (String?, String?) = ("Desktop", "Screenshots"),
                        checking: CleanUpProgress? = nil, stopped: Bool = false, indexError: Bool = false,
                        selected: String? = nil, keep: String? = nil, onlyTicked: Bool = false,
                        tick: [String] = [], changed: [String] = []) -> some View {
        var state = CleanUpReviewState(watchedName: names.0, organizedName: names.1, format: cleanUpFormat)
        state.startCheck()
        if let checking {
            state.report(checking)
        } else if stopped {
            state.stopCheck()
        } else if indexError {
            state.failCheck()
        } else {
            state.finishCheck(plan)
            if let keep { state.keep(keep) }
            for path in tick { state.toggleTick(path) }
            if onlyTicked {
                state.toggleTick(cleanUpInvoiceDesktop)  // unticked: the invoice group shows one ticked copy
                state.toggleShowOnlyTicked()
            }
            state.select(selected)
            // Locked as a feed change would lock them (the fixtures' rows share one row id, so a feed event can't
            // pick one): the same lock, note and banner.
            if !changed.isEmpty {
                state.noteChanged(by: TrashReport(dryRun: true, left: changed.map {
                    TrashReport.Left(path: $0, reason: .changedSinceListed)
                }))
            }
        }
        let model = CleanUpCheck()
        model.state = state
        return CleanUpView(model: model)
            .frame(width: CleanUpView.size.width, height: CleanUpView.size.height)
            .clipShape(RoundedRectangle(cornerRadius: 10))
    }
}

/// A Move to Trash run in the window (ticket 07).
enum CleanUpRunFixture {
    case moving, finished, finishedLeft, stopped
    /// Two duplicate copies and two Never opened rows ticked: three moved, the hotel booking left in place.
    case finishedNeverOpened
}

@MainActor
extension Fixtures {
    static let cleanUpInvoice2 = cleanUpOrganized + "/Receipts/Invoice from Acme Cloud Services 2.png"
    static let cleanUpConflict = cleanUpOrganized + "/Launch plan thread (conflicted copy).png"

    static func cleanUpMoved(_ path: String, size: Int64 = 2_400_000, dry: Bool = false) -> TrashReport.Moved {
        .init(from: path, trashPath: dry ? nil : "/Users/ann/.Trash/" + URL(fileURLWithPath: path).lastPathComponent,
              size: size, undoRecordID: dry ? nil : UUID())
    }

    static func cleanUpRun(_ run: CleanUpRunFixture) -> some View {
        var state = CleanUpReviewState(watchedName: "Desktop", organizedName: "Screenshots", format: cleanUpFormat)
        state.startCheck()
        state.finishCheck(run == .finishedNeverOpened ? cleanUpPlan(groups: cleanUpTwoGroups) : cleanUpPlan())
        switch run {
        case .moving:
            state.startMoving(total: 12)
            state.report(TrashProgress(total: 12, done: 4))
        case .finished:
            state.startMoving(total: 3)
            state.finishMoving(TrashReport(dryRun: false, moved: [
                cleanUpMoved(cleanUpInvoiceDesktop), cleanUpMoved(cleanUpInvoice2),
                cleanUpMoved(cleanUpConflict, size: 845_000)], batch: UUID()))
        case .finishedLeft:
            state.startMoving(total: 3)
            state.finishMoving(TrashReport(dryRun: false, moved: [cleanUpMoved(cleanUpInvoice2),
                                                                  cleanUpMoved(cleanUpConflict, size: 845_000)],
                                           left: [.init(path: cleanUpInvoiceDesktop, reason: .changedSinceListed)],
                                           batch: UUID()))
        case .finishedNeverOpened:
            let hotel = cleanUpOrganized + "/Receipts/Hotel booking confirmation.png"
            state.toggleTick(cleanUpBoardingPass)
            state.toggleTick(hotel)
            state.startMoving(total: 4)
            state.finishMoving(TrashReport(dryRun: false, moved: [
                cleanUpMoved(cleanUpInvoiceDesktop), cleanUpMoved(cleanUpInvoice2),
                cleanUpMoved(cleanUpBoardingPass, size: 1_100_000)],
                left: [.init(path: hotel, reason: .changedSinceListed)], batch: UUID()))
        case .stopped:
            state.startMoving(total: 3)
            state.finishMoving(TrashReport(dryRun: false, moved: [cleanUpMoved(cleanUpInvoiceDesktop)], stopped: true,
                                           notTried: [cleanUpInvoice2, cleanUpConflict], batch: UUID()))
        }
        let model = CleanUpCheck()
        model.state = state
        return CleanUpView(model: model)
            .frame(width: CleanUpView.size.width, height: CleanUpView.size.height)
            .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    /// The confirmation for the window's ticked copies (design §7), as the dry run would give it.
    static func cleanUpConfirmation(surprises: Bool) -> TrashConfirmation {
        // Typed steps: one long expression in this file timed out the type checker before (PR 54).
        var moved: [TrashReport.Moved] = []
        for n in 0..<9 {
            let path: String = cleanUpOrganized + "/Copies/Copy \(n).png"
            moved.append(cleanUpMoved(path, dry: true))
        }
        for n in 0..<3 {
            let path: String = cleanUpDesktop + "/Old \(n).png"
            moved.append(TrashReport.Moved(from: path, size: 1_100_000, inICloud: surprises))
        }
        moved[0].from = cleanUpInvoiceDesktop
        moved[1].from = cleanUpInvoice2
        moved[2].from = cleanUpConflict
        let left: [TrashReport.Left] = surprises ? [.init(path: "/x", reason: .changedSinceListed),
                                                    .init(path: "/y", reason: .keptCopyMissing)] : []
        return TrashText.confirmation(TrashReport(dryRun: true, moved: moved, left: left), copies: 9, neverOpened: 3,
                                      oneName: nil, oneKeptFolder: nil)
    }

    static var cleanUpConfirmationOne: TrashConfirmation {
        TrashText.confirmation(TrashReport(dryRun: true, moved: [cleanUpMoved(cleanUpInvoiceDesktop, dry: true)]),
                               copies: 1, neverOpened: 0, oneName: "Invoice from Acme Cloud Services",
                               oneKeptFolder: "Screenshots › Receipts")
    }

    /// The native sheet alert (`CleanUpTrashAlert.make`), laid out and hosted for the snapshot.
    static func cleanUpAlert(_ question: TrashQuestion) -> some View {
        let alert = CleanUpTrashAlert.make(question, thumbnail: { FakeThumbnails.image(for: $0, side: 64) })
        return AlertSnapshotView(alert: alert, size: AlertSnapshotView.laidOutSize(of: alert))
    }
}

/// Hosts an `NSAlert`'s laid-out content view, so the CI snapshot shows the real alert the app builds.
struct AlertSnapshotView: NSViewRepresentable {
    let alert: NSAlert
    /// The alert's content size as AppKit lays it out for the sheet (`laidOutSize(of:)`).
    let size: CGSize

    /// Smaller than this is no alert: the snapshots before clean-up ticket 10 came out at 56 × 56 pt (112 px, the
    /// padding only), because `alert.layout()` alone left the alert's window unsized.
    static let minimumSize = CGSize(width: 200, height: 100)

    func makeNSView(context: Context) -> NSView { Self.host(alert, size: size) }

    func updateNSView(_ nsView: NSView, context: Context) {}

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSView, context: Context) -> CGSize? { nsView.frame.size }

    /// The alert's content view on a window-background backdrop, grown until every visible view of the alert is
    /// inside it. Taken out of its window, the alert lays itself out again: the surprises confirmation drew its text
    /// and buttons past a frame of the sheet's size (CI run 46221027150).
    @MainActor
    static func host(_ alert: NSAlert, size: CGSize) -> NSView {
        let content = alert.window.contentView ?? NSView()
        content.removeFromSuperview()
        let container = AlertBackdrop(frame: NSRect(origin: .zero, size: size))
        content.frame = container.bounds
        container.addSubview(content)
        let margin: CGFloat = 20
        for _ in 0..<4 {
            container.layoutSubtreeIfNeeded()
            let extent = visibleExtent(of: content, in: container)
            guard !extent.isNull else { break }
            let needed = CGSize(width: max(container.frame.width, extent.maxX + margin) + max(0, -extent.minX),
                                height: max(container.frame.height, extent.maxY + margin) + max(0, -extent.minY))
            if needed == container.frame.size { break }
            container.setFrameSize(needed)
            content.frame = container.bounds
        }
        return container
    }

    /// The union of every visible, non-empty view below `view`, in `container`'s coordinates.
    @MainActor
    static func visibleExtent(of view: NSView, in container: NSView) -> CGRect {
        view.subviews.reduce(CGRect.null) { extent, subview in
            guard !subview.isHidden, subview.alphaValue > 0, !subview.frame.isEmpty else { return extent }
            return extent.union(subview.convert(subview.bounds, to: container))
                .union(visibleExtent(of: subview, in: container))
        }
    }

    /// Attaches the alert as a sheet to an offscreen window, as the app's `ask` does, so AppKit sizes and lays it out
    /// for real; then ends the sheet and returns the content size. The largest of that, the content's fitting size
    /// and its subviews' extent, in case one of them is unset on the CI host.
    @MainActor
    static func laidOutSize(of alert: NSAlert) -> CGSize {
        alert.layout()
        let host = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: 720, height: 560),
                            styleMask: [.titled], backing: .buffered, defer: false)
        host.isReleasedWhenClosed = false
        host.orderFront(nil)
        alert.beginSheetModal(for: host) { _ in }
        let deadline = Date().addingTimeInterval(2)
        while host.attachedSheet == nil, Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.02)) }
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))  // the sheet's open animation sets its final frame
        let content = alert.window.contentView
        content?.layoutSubtreeIfNeeded()
        var size = alert.window.contentLayoutRect.size
        if let content {
            let fitting = content.fittingSize
            let extent = content.subviews.reduce(CGRect.zero) { $0.union($1.frame) }
            size.width = max(size.width, content.frame.width, fitting.width, extent.maxX)
            size.height = max(size.height, content.frame.height, fitting.height, extent.maxY)
        }
        if host.attachedSheet != nil { host.endSheet(alert.window) }
        host.orderOut(nil)
        host.close()
        return size
    }

    /// The window background, resolved for the snapshot's appearance when it draws (the alert's own material
    /// background doesn't render offscreen).
    final class AlertBackdrop: NSView {
        override func draw(_ dirtyRect: NSRect) {
            NSColor.windowBackgroundColor.setFill()
            bounds.fill()
        }
    }
}
