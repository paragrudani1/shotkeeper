import AppIntents
import ShotkeeperCore
import XCTest
@testable import Shotkeeper

/// The Find Screenshots action's list parameters. Raw values are persisted in users' shortcuts, so each is pinned with
/// a literal from docs/design/shortcuts-actions.md §6; labels come from §4, "Option labels".
final class ShortcutsOptionsTests: XCTestCase {
    func testTypeOptionsKeepTheirPersistedRawValuesInChipOrder() {
        XCTAssertEqual(ScreenshotTypeOption.allCases.map(\.rawValue),
                       ["any", "tweet", "article", "code", "chat", "receipt", "design"])
    }

    func testTypeOptionsMapToTheSearchWindowsTypeFilter() {
        XCTAssertEqual(ScreenshotTypeOption.allCases.map(\.contentType),
                       [nil, .tweet, .article, .code, .chat, .receipt, .design])
    }

    func testTypeOptionLabels() {
        XCTAssertEqual(ScreenshotTypeOption.allCases.map { String(localized: ScreenshotTypeOption.caseDisplayRepresentations[$0]!.title) },
                       ["Any", "Tweet", "Article", "Code", "Chat", "Receipt", "Design"])
    }

    func testDateOptionsKeepTheirPersistedRawValuesInPickerOrder() {
        XCTAssertEqual(DateOption.allCases.map(\.rawValue), ["anyTime", "today", "yesterday", "last7Days", "last30Days"])
    }

    func testDateOptionsMapToTheSearchWindowsDatePresets() {
        XCTAssertEqual(DateOption.allCases.map(\.dateFilter), [nil, .today, .yesterday, .last7Days, .last30Days])
    }

    func testDateOptionLabels() {
        XCTAssertEqual(DateOption.allCases.map { String(localized: DateOption.caseDisplayRepresentations[$0]!.title) },
                       ["Any time", "Today", "Yesterday", "Last 7 days", "Last 30 days"])
    }

    func testTheFailureShownInShortcutsIsTheApprovedCopyAsIs() {
        let message = "Search failed. The index file is damaged. Run the shortcut again, or quit and reopen Shotkeeper."
        XCTAssertEqual(String(localized: FindScreenshotsError(message: message).localizedStringResource), message)
    }
}
