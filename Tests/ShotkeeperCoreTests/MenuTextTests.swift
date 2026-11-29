import XCTest
@testable import ShotkeeperCore

/// Formatters may use U+202F (narrow no-break space) before AM/PM depending on the ICU/CLDR version.
private func plain(_ s: String) -> String {
    s.replacingOccurrences(of: "\u{202F}", with: " ").replacingOccurrences(of: "\u{00A0}", with: " ")
}

private var utc: Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    return calendar
}

/// 2026-11-21 16:24:00 UTC, a Saturday.
private let now = Date(timeIntervalSince1970: 1_795_278_240)
private let us = TimeLabel(calendar: utc, locale: Locale(identifier: "en_US"))

final class TimeLabelTests: XCTestCase {
    func testShortLabels() {
        XCTAssertEqual(plain(us.short(now, now: now)), "4:24 PM")
        XCTAssertEqual(plain(us.short(now.addingTimeInterval(-16 * 3600), now: now)), "12:24 AM")
        XCTAssertEqual(us.short(now.addingTimeInterval(-86_400), now: now), "Yesterday")
        XCTAssertEqual(us.short(now.addingTimeInterval(-17 * 3600), now: now), "Yesterday", "23:24 the day before")
        XCTAssertEqual(us.short(now.addingTimeInterval(-5 * 86_400), now: now), "Mon")
        XCTAssertEqual(us.short(now.addingTimeInterval(-7 * 86_400), now: now), "Nov 14")
        XCTAssertEqual(us.short(now.addingTimeInterval(-365 * 86_400), now: now), "Nov 21, 2025")
    }

    func testSpokenLabelsAlwaysIncludeTheTime() {
        XCTAssertEqual(plain(us.spoken(now, now: now)), "today 4:24 PM")
        XCTAssertEqual(plain(us.spoken(now.addingTimeInterval(-86_400), now: now)), "yesterday 4:24 PM")
        XCTAssertEqual(plain(us.spoken(now.addingTimeInterval(-5 * 86_400), now: now)), "Monday 4:24 PM")
        XCTAssertEqual(plain(us.spoken(now.addingTimeInterval(-7 * 86_400), now: now)), "November 14 4:24 PM")
    }

    func testLocaleAndCalendarAreInjected() {
        let german = TimeLabel(calendar: utc, locale: Locale(identifier: "de_DE"))
        XCTAssertEqual(german.short(now, now: now), "16:24")
        var tokyo = utc
        tokyo.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        // 16:24 UTC is 01:24 the next day in Tokyo; "now" there is the same instant, so still today.
        XCTAssertEqual(plain(TimeLabel(calendar: tokyo, locale: Locale(identifier: "en_US")).short(now, now: now)), "1:24 AM")
    }

    func testTimeOrDateTime() {
        XCTAssertEqual(plain(us.timeOrDateTime(now.addingTimeInterval(600), now: now)), "4:34 PM")
        XCTAssertTrue(plain(us.timeOrDateTime(now.addingTimeInterval(86_400), now: now)).contains("Nov 22"))
    }
}

final class RecentItemsTests: XCTestCase {
    private func row(_ id: Int64, _ path: String, minutesAgo: Double, status: ProcessingStatus = .done,
                     source: String? = "x.com") -> IndexedScreenshot {
        IndexedScreenshot(id: id, path: path, originalFilename: "Screenshot.png", contentHash: "h\(id)",
                          processedAt: now.addingTimeInterval(-minutesAgo * 60), title: "model title \(id)",
                          sourceAppOrSite: source, status: status)
    }

    func testLastFiveDoneNewestFirstWithFileNames() {
        var rows = (1...7).map { row(Int64($0), "/d/Shot \($0).png", minutesAgo: Double(10 - $0)) }
        rows.append(row(8, "/d/failed.png", minutesAgo: 0, status: .failed))
        rows.append(row(9, "/d/pending.png", minutesAgo: 0, status: .pending))
        let items = RecentItems.make(from: rows.shuffled())
        XCTAssertEqual(items.map(\.id), [7, 6, 5, 4, 3])
        XCTAssertEqual(items.first?.title, "Shot 7", "the file name the user sees, not the raw model title")
        XCTAssertEqual(RecentItems.limit, 5)
    }

    func testAccessibilityLabel() {
        let item = RecentItem(id: 1, path: "/d/Tweet semiconductor flashcards.png", title: "Tweet semiconductor flashcards",
                              source: "x.com", date: now)
        XCTAssertEqual(plain(item.accessibilityLabel(now: now, time: us)), "Tweet semiconductor flashcards, x.com, today 4:24 PM")
        var noSource = item
        noSource.source = nil
        XCTAssertEqual(plain(noSource.accessibilityLabel(now: now.addingTimeInterval(86_400), time: us)),
                       "Tweet semiconductor flashcards, yesterday 4:24 PM")
    }
}

final class MenuTextTests: XCTestCase {
    private func status(_ queue: QueueStatus, count: Int? = 214, failure: String? = nil) -> MenuStatusSummary {
        let summary = MenuText.status(queue: queue, watchedFolderName: "Desktop", indexedCount: count, failure: failure,
                                      now: now, time: us)
        return MenuStatusSummary(dot: summary.dot, headline: summary.headline, detail: plain(summary.detail))
    }

    func testStatusDotAndLines() {
        XCTAssertEqual(status(.idle), MenuStatusSummary(dot: .green, headline: "Watching Desktop",
                                                        detail: "Idle · 214 screenshots in the index"))
        XCTAssertEqual(status(.idle, count: 1).detail, "Idle · 1 screenshot in the index")
        XCTAssertEqual(status(.idle, count: nil).detail, "Idle")
        XCTAssertEqual(status(.processing(current: URL(fileURLWithPath: "/a"), remaining: 2)),
                       MenuStatusSummary(dot: .green, headline: "Watching Desktop", detail: "Processing: 3 left"))
        XCTAssertEqual(status(.paused(until: now.addingTimeInterval(18 * 60))),
                       MenuStatusSummary(dot: .gray, headline: "Watching Desktop", detail: "Paused until 4:42 PM"))
        XCTAssertEqual(status(.paused(until: now)).detail, "Resuming…")
        XCTAssertEqual(status(.paused(until: nil)).detail, "Paused")
        XCTAssertEqual(status(.offline), MenuStatusSummary(dot: .orange, headline: "Watching Desktop",
                                                           detail: "Offline: waiting for the model backend"))
        XCTAssertEqual(status(.error("Cloudflare API token is not set")),
                       MenuStatusSummary(dot: .orange, headline: "Watching Desktop",
                                         detail: "Needs attention: Cloudflare API token is not set"))
        XCTAssertEqual(status(.idle, failure: "Could not open the index."),
                       MenuStatusSummary(dot: .red, headline: "Not working", detail: "Could not open the index."))
        XCTAssertEqual(MenuText.status(queue: .idle, watchedFolderName: nil, indexedCount: 0, now: now).headline,
                       "Watching for screenshots")
    }

    func testDownloadLine() {
        XCTAssertEqual(MenuText.download(fraction: 0.45, totalGB: 9.1), "Downloading Inkling 2 Mini · 4.1 of 9.1 GB")
        XCTAssertEqual(MenuText.download(fraction: 2, totalGB: 9.1), "Downloading Inkling 2 Mini · 9.1 of 9.1 GB")
        XCTAssertEqual(MenuText.download(fraction: -1, totalGB: 12), "Downloading Inkling 2 Mini · 0.0 of 12.0 GB")
    }

    func testUndoItem() {
        XCTAssertEqual(MenuText.undoItem(for: nil), "Undo")
        let record = UndoRecord(timestamp: now, from: "/d/Screenshot 1.png", to: "/d/Tweet semiconductor flashcards.png")
        XCTAssertEqual(MenuText.undoItem(for: record), "Undo: Tweet semiconductor flashcards")
    }

    /// Clean-up design §9: "Undo <action>: <object>", for a single record and for what the menu's Undo takes back.
    func testUndoItemPerKindAndBatch() {
        func move(_ from: String, _ to: String, batch: UUID? = nil) -> UndoRecord {
            UndoRecord(timestamp: now, from: from, to: to, batch: batch)
        }
        func trash(_ name: String, batch: UUID? = UUID()) -> UndoRecord {
            UndoRecord(kind: .trash, timestamp: now, from: "/u/Desktop/\(name).png", to: "/u/.Trash/\(name) 2.png",
                       batch: batch)
        }
        let rename = move("/d/Screenshot 1.png", "/d/Invoice from Acme.png")
        let moveOnly = move("/u/Screenshots/Invoice from Acme.png", "/u/Screenshots/Receipts/Invoice from Acme.png")

        XCTAssertEqual(MenuText.undoItem(action: nil), "Undo")
        XCTAssertEqual(MenuText.undoItem(action: UndoAction(records: [])), "Undo")
        XCTAssertEqual(MenuText.undoItem(action: UndoAction(records: [rename])), "Undo: Invoice from Acme")
        XCTAssertEqual(MenuText.undoItem(action: UndoAction(records: [moveOnly])), "Undo Move: Invoice from Acme")

        // A trash record is named by the file's own name, not its name in the Trash.
        XCTAssertEqual(MenuText.undoItem(for: trash("Invoice from Acme", batch: nil)), "Undo Move to Trash: Invoice from Acme")
        let cleanUp = UUID()
        let twelve = (1...12).map { trash("Copy \($0)", batch: cleanUp) }
        XCTAssertEqual(MenuText.undoItem(action: UndoAction(records: twelve)), "Undo Move to Trash: 12 screenshots")
        XCTAssertEqual(MenuText.undoItem(action: UndoAction(records: [trash("Invoice from Acme", batch: cleanUp)])),
                       "Undo Move to Trash: Invoice from Acme")
        XCTAssertEqual(MenuText.undoItem(action: UndoAction(records: [trash("Invoice from Acme", batch: nil)])),
                       "Undo Move to Trash: Invoice from Acme")

        let sort = UUID()
        let sorted = (1...180).map { move("/o/\($0).png", "/o/Receipts/\($0).png", batch: sort) }
        XCTAssertEqual(MenuText.undoItem(action: UndoAction(records: sorted)), "Undo Sort: 180 screenshots")
        XCTAssertEqual(MenuText.undoItem(action: UndoAction(records: [sorted[0]])), "Undo Sort: 1 screenshot")
    }
}

final class ExpiringMessageTests: XCTestCase {
    func testExpiresAfterThirtySeconds() {
        var message = ExpiringMessage()
        message.set("Queued 3 screenshots", at: now)
        XCTAssertEqual(message.visibleText(at: now.addingTimeInterval(29)), "Queued 3 screenshots")
        XCTAssertNil(message.visibleText(at: now.addingTimeInterval(30)), "never shows stale text")
        XCTAssertFalse(message.expire(at: now.addingTimeInterval(10)))
        XCTAssertTrue(message.expire(at: now.addingTimeInterval(31)))
        XCTAssertNil(message.text)
    }

    func testNextSuccessClearsIt() {
        var message = ExpiringMessage()
        message.set("Could not save settings", at: now)
        message.clearAfterSuccess()
        XCTAssertNil(message.visibleText(at: now))
        message.set("again", at: now)
        message.set(nil, at: now)
        XCTAssertNil(message.expiresAt)
    }
}

final class UserFacingErrorTests: XCTestCase {
    func testShortMessagesNeverDumpTheErrorValue() {
        let cases: [(any Error, String, Bool)] = [
            (AnalyzerError.notConfigured("Cloudflare API token is not set"), "Cloudflare API token is not set", true),
            (AnalyzerError.unauthorized("Authentication error 10000 secret-ish detail"), "the model backend rejected the token", true),
            (AnalyzerError.invalidResponse("{json}"), "the model's answer could not be read", false),
            (AnalyzerError.badRequest(status: 413, message: "too big"), "the model backend rejected the image (HTTP 413)", false),
            (FileOrganizerError.sourceMissing("/Users/me/Desktop/x.png"), "the file is no longer there", false),
            (FileOrganizerError.trashFailed(path: "/Volumes/Share/x.png", reason: .noTrashOnVolume, code: "NSCocoaErrorDomain 3328"),
             "this disk has no Trash, so the file was left in place", false),
            (FileOrganizerError.trashFailed(path: "/x.png", reason: .permission, code: "NSCocoaErrorDomain 513"),
             "Shotkeeper is not allowed to move the file to the Trash", false),
            (FileOrganizerError.trashFailed(path: "/x.png", reason: .other("NSCocoaErrorDomain 512"), code: "NSCocoaErrorDomain 512"),
             "the file could not be moved to the Trash", false),
            (FileOrganizerError.trashedWithoutLocation("/x.png"), "the file went to the Trash, but Undo can't find it there", false),
            (UndoError.originalPathOccupied("/Users/me/x.png"), "another file now has the original name", false),
            (UndoError.fileNotAtDestination("/x"), "the file was moved or renamed since", false),
            (ManualRenameError.unusableName("..."), "that name cannot be used as a file name", false),
            (CocoaLikeError(), "something went wrong", false),
        ]
        for (error, message, needsSettings) in cases {
            let problem = UserFacingError.problem(for: error)
            XCTAssertEqual(problem.message, message)
            XCTAssertEqual(problem.needsSettings, needsSettings, message)
            XCTAssertFalse(problem.message.contains("/"), "no paths")
        }
        XCTAssertEqual(UserFacingProblem(message: "the file is no longer there").sentence, "The file is no longer there.")
    }

    func testOnlyNonRetryableErrorsNotify() {
        XCTAssertFalse(UserFacingError.shouldNotify(AnalyzerError.unreachable("x")))
        XCTAssertFalse(UserFacingError.shouldNotify(AnalyzerError.rateLimited(retryAfter: 3)))
        XCTAssertFalse(UserFacingError.shouldNotify(AnalyzerError.serverError(status: 502, message: "")))
        XCTAssertTrue(UserFacingError.shouldNotify(AnalyzerError.notConfigured("x")))
        XCTAssertTrue(UserFacingError.shouldNotify(ImagePreparerError.unreadable("x")))
    }

    private struct CocoaLikeError: Error {}
}

/// "Read Text in Existing Screenshots…" in the menu (wave 1 ticket 08; design §5, "Read text in existing screenshots").
final class ReadExistingTextMenuTests: XCTestCase {
    func testItemsAndConfirmAlert() {
        XCTAssertEqual(MenuText.readExistingTextItem, "Read Text in Existing Screenshots…")
        XCTAssertEqual(MenuText.stopReadingTextItem, "Stop Reading Text")
        let confirm = MenuText.readExistingTextConfirm(count: 180)
        XCTAssertEqual(confirm.title, "Read the text in 180 screenshots?")
        XCTAssertEqual(confirm.message, "Shotkeeper reads them on this Mac, newest first. The text never leaves your Mac. "
                       + "You can stop at any time from the menu.")
        XCTAssertEqual(confirm.confirmButton, "Read Text")
        XCTAssertEqual(confirm.cancelButton, "Cancel")
        XCTAssertEqual(MenuText.readExistingTextConfirm(count: 1).title, "Read the text in 1 screenshot?")
    }

    func testStatusLineWhileReading() {
        let reading = MenuText.status(queue: .idle, watchedFolderName: "Desktop", indexedCount: 214,
                                      readingTextLeft: 142, now: now)
        XCTAssertEqual(reading, MenuStatusSummary(dot: .green, headline: "Watching Desktop", detail: "Reading text: 142 left"))
        let notReading = MenuText.status(queue: .idle, watchedFolderName: "Desktop", indexedCount: 214, now: now)
        XCTAssertEqual(notReading.detail, "Idle · 214 screenshots in the index")
        // Analysing a screenshot, Pause, offline and problems keep their line: reading text is the quieter state.
        let processing = MenuText.status(queue: .processing(current: URL(fileURLWithPath: "/a"), remaining: 0),
                                         watchedFolderName: "Desktop", indexedCount: 214, readingTextLeft: 142, now: now)
        XCTAssertEqual(processing.detail, "Processing: 1 left")
        let broken = MenuText.status(queue: .idle, watchedFolderName: "Desktop", indexedCount: 214,
                                     failure: "Could not open the index", readingTextLeft: 142, now: now)
        XCTAssertEqual(broken.dot, .red)
    }

    func testLastMessages() {
        func message(_ phase: ReadExistingTextProgress.Phase, read: Int, failed: Int) -> String? {
            MenuText.readExistingTextResult(ReadExistingTextProgress(phase: phase, left: 0, read: read, failed: failed))
        }
        XCTAssertEqual(message(.finished, read: 180, failed: 0), "Read the text in 180 screenshots.")
        XCTAssertEqual(message(.finished, read: 178, failed: 2), "Read the text in 178 screenshots. 2 could not be read.")
        XCTAssertEqual(message(.finished, read: 1, failed: 1), "Read the text in 1 screenshot. 1 could not be read.")
        XCTAssertEqual(message(.finished, read: 0, failed: 2), "The text in 2 screenshots could not be read.")
        XCTAssertEqual(message(.finished, read: 0, failed: 1), "The text in 1 screenshot could not be read.")
        XCTAssertEqual(message(.finished, read: 0, failed: 0), "Finished reading text.",
                       "every row left the run (asked for in search, or analyzed again): not \"in 0 screenshots\"")
        XCTAssertEqual(message(.stopped, read: 38, failed: 3), "Stopped reading text. 38 screenshots were read.")
        XCTAssertEqual(message(.stopped, read: 1, failed: 0), "Stopped reading text. 1 screenshot was read.")
        XCTAssertEqual(message(.stopped, read: 0, failed: 0), "Stopped reading text. 0 screenshots were read.")
        XCTAssertNil(message(.reading, read: 3, failed: 0), "no last message while it runs")
    }
}
