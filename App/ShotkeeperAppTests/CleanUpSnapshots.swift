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
        ]
    }
}

@MainActor
final class CleanUpSnapshotsTests: XCTestCase {
    func testRenderCleanUpInLightAndDark() throws {
        try UISnapshotWriter.write(CleanUpSnapshots.all)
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
                        tick: [String] = []) -> some View {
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
        }
        let model = CleanUpCheck()
        model.state = state
        return CleanUpView(model: model)
            .frame(width: CleanUpView.size.width, height: CleanUpView.size.height)
            .clipShape(RoundedRectangle(cornerRadius: 10))
    }
}
