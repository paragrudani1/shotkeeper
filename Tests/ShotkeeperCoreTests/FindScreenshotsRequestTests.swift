import XCTest
@testable import ShotkeeperCore

private func calendar(_ zone: String) -> Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: zone)!
    return calendar
}

private func at(_ iso: String) -> Date {
    ISO8601DateFormatter().date(from: iso)!
}

/// Seam 2 of the Shortcuts spec: `FindScreenshotsRequest.run(in:fileExists:now:calendar:)` on a real in-memory
/// index, with an injected `fileExists`, a fixed clock and calendar. Each test checks the returned files and their order.
final class FindScreenshotsRequestTests: XCTestCase {
    private let utc = calendar("UTC")
    /// 2026-11-21 16:24 UTC, a Saturday.
    private let now = at("2026-11-21T16:24:00Z")

    private func path(_ name: String) -> String { "/Users/parag/Desktop/\(name).png" }

    private func shot(_ name: String, _ configure: (inout IndexedScreenshot) -> Void = { _ in }) -> IndexedScreenshot {
        .testRow(path(name)) {
            $0.title = name
            $0.processedAt = at("2026-11-21T12:00:00Z")
            configure(&$0)
        }
    }

    private func index(_ rows: [IndexedScreenshot]) throws -> ScreenshotIndex {
        let index = try ScreenshotIndex.inMemory()
        for row in rows { try index.save(row) }
        return index
    }

    /// The names (file stems) of the returned files, in order.
    private func names(_ request: FindScreenshotsRequest, in index: ScreenshotIndex,
                       missing: Set<String> = []) throws -> [String] {
        try request.run(in: index, fileExists: { !missing.contains($0.deletingPathExtension().lastPathComponent) },
                        now: now, calendar: utc)
            .map { $0.deletingPathExtension().lastPathComponent }
    }

    func testAnEmptyIndexFindsNothing() throws {
        XCTAssertEqual(try names(FindScreenshotsRequest(limit: 50), in: index([])), [])
        XCTAssertEqual(try names(FindScreenshotsRequest(text: "receipt", limit: 50), in: index([])), [])
    }

    /// 60 rows, `shot 0` processed first, `shot 59` last.
    private func sixtyShots() throws -> ScreenshotIndex {
        try index((0..<60).map { offset in
            shot("shot \(offset)") { $0.processedAt = self.now.addingTimeInterval(Double(offset - 60) * 60) }
        })
    }

    func testTheLimitDefaultsToOneAndIsClampedToOneThroughFifty() throws {
        let index = try sixtyShots()
        XCTAssertEqual(try names(FindScreenshotsRequest(), in: index), ["shot 59"], "a blank action: the newest one")
        XCTAssertEqual(try names(FindScreenshotsRequest(limit: 0), in: index), ["shot 59"])
        XCTAssertEqual(try names(FindScreenshotsRequest(limit: -5), in: index), ["shot 59"])
        XCTAssertEqual(try names(FindScreenshotsRequest(limit: 3), in: index), ["shot 59", "shot 58", "shot 57"])
        XCTAssertEqual(try names(FindScreenshotsRequest(limit: 50), in: index).count, 50)
        XCTAssertEqual(try names(FindScreenshotsRequest(limit: 51), in: index).count, 50)
        XCTAssertEqual(try names(FindScreenshotsRequest(limit: .max), in: index).count, 50)
        XCTAssertEqual(FindScreenshotsRequest(limit: 51).limit, 50)
        XCTAssertEqual(FindScreenshotsRequest(limit: 0).limit, 1)
        XCTAssertEqual(FindScreenshotsRequest().limit, 1)
    }

    func testMissingFilesAreSkippedAndTheResultIsStillFilledToTheLimit() throws {
        let index = try sixtyShots()
        XCTAssertEqual(try names(FindScreenshotsRequest(limit: 3), in: index, missing: ["shot 59", "shot 57"]),
                       ["shot 58", "shot 56", "shot 55"])
        XCTAssertEqual(try names(FindScreenshotsRequest(), in: index, missing: ["shot 59"]), ["shot 58"])
    }

    func testOnlyTheTwentyRowsBeyondTheLimitAreLookedAt() throws {
        let index = try sixtyShots()
        // Newest 20 missing: the 21st row (`shot 39`) is still within limit + 20 = 21 rows.
        let newest20 = Set((40..<60).map { "shot \($0)" })
        XCTAssertEqual(try names(FindScreenshotsRequest(), in: index, missing: newest20), ["shot 39"])
        // Newest 21 missing: nothing within reach, so an empty list rather than an older file found by scanning on.
        XCTAssertEqual(try names(FindScreenshotsRequest(), in: index, missing: newest20.union(["shot 39"])), [])
        XCTAssertEqual(try names(FindScreenshotsRequest(limit: 2), in: index, missing: newest20.union(["shot 39"])),
                       ["shot 38"], "fewer than the limit when too many are missing")
    }

    func testTextMatchesTheTitleTagsDescriptionAndRecognizedText() throws {
        let index = try self.index([
            shot("Lunch bill") { $0.tags = ["food"] },
            shot("Tagged") { $0.tags = ["invoice"] },
            shot("Described") { $0.description = "An invoice from the hardware store" },
            shot("Read") { $0.recognizedText = "INVOICE #4411\nTotal 12.00"; $0.textStatus = .done },
            shot("Invoice March"),
            shot("Unrelated") { $0.description = "A cat" },
        ])
        // bm25 weights: title 10, tags 6, description 3, recognized text 0.5 (`ScreenshotIndex.ftsColumns`).
        XCTAssertEqual(try names(FindScreenshotsRequest(text: "invoice", limit: 50), in: index),
                       ["Invoice March", "Tagged", "Described", "Read"])
        XCTAssertEqual(try names(FindScreenshotsRequest(text: "4411", limit: 50), in: index), ["Read"])
        XCTAssertEqual(try names(FindScreenshotsRequest(text: "nothing-like-this", limit: 50), in: index), [])
    }

    func testEachTypeFindsOnlyItsRows() throws {
        let index = try self.index(ContentType.allCases.map { type in shot("a \(type.rawValue)") { $0.contentType = type } })
        for type in ContentType.allCases {
            XCTAssertEqual(try names(FindScreenshotsRequest(contentType: type, limit: 50), in: index),
                           ["a \(type.rawValue)"], "\(type)")
        }
        XCTAssertEqual(try names(FindScreenshotsRequest(limit: 50), in: index).count, ContentType.allCases.count,
                       "no type: every row")
    }

    func testEachDatePresetAtTheDayEdges() throws {
        let index = try self.index([
            shot("today midnight") { $0.capturedAt = at("2026-11-21T00:00:00Z") },
            shot("yesterday last second") { $0.capturedAt = at("2026-11-20T23:59:59Z") },
            shot("yesterday midnight") { $0.capturedAt = at("2026-11-20T00:00:00Z") },
            shot("day before last second") { $0.capturedAt = at("2026-11-19T23:59:59Z") },
            shot("6 days ago midnight") { $0.capturedAt = at("2026-11-15T00:00:00Z") },
            shot("7 days ago last second") { $0.capturedAt = at("2026-11-14T23:59:59Z") },
            shot("29 days ago midnight") { $0.capturedAt = at("2026-10-23T00:00:00Z") },
            shot("30 days ago last second") { $0.capturedAt = at("2026-10-22T23:59:59Z") },
            shot("tomorrow") { $0.capturedAt = at("2026-11-22T00:00:00Z") },
        ])
        func found(_ date: DateFilter?) throws -> [String] {
            try names(FindScreenshotsRequest(date: date, limit: 50), in: index)
        }
        XCTAssertEqual(try found(.today), ["today midnight"])
        XCTAssertEqual(try found(.yesterday), ["yesterday last second", "yesterday midnight"])
        XCTAssertEqual(try found(.last7Days), ["today midnight", "yesterday last second", "yesterday midnight",
                                               "day before last second", "6 days ago midnight"])
        XCTAssertEqual(try found(.last30Days), ["today midnight", "yesterday last second", "yesterday midnight",
                                                "day before last second", "6 days ago midnight",
                                                "7 days ago last second", "29 days ago midnight"])
        XCTAssertEqual(try found(nil).count, 9, "any time")
    }

    func testTodayIsTheCalendarsLocalDay() throws {
        // 06:00 UTC on the 21st is 22:00 on the 20th in Los Angeles.
        let index = try self.index([shot("late friday LA") { $0.capturedAt = at("2026-11-21T05:00:00Z") }])
        let found = try FindScreenshotsRequest(date: .today, limit: 50)
            .run(in: index, fileExists: { _ in true }, now: at("2026-11-21T06:00:00Z"),
                 calendar: calendar("America/Los_Angeles"))
        XCTAssertEqual(found.map(\.path), [path("late friday LA")])
    }

    func testTheSourceIsMatchedByItsSourceKey() throws {
        let index = try self.index([
            shot("from X") { $0.sourceAppOrSite = "X" },
            shot("from x.com") { $0.sourceAppOrSite = "x.com" },
            shot("from GitHub") { $0.sourceAppOrSite = "www.github.com" },
            shot("no source"),
        ])
        func found(_ source: String) throws -> Set<String> {
            Set(try names(FindScreenshotsRequest(source: source, limit: 50), in: index))
        }
        XCTAssertEqual(try found("x.com"), ["from X", "from x.com"], "x.com finds X")
        XCTAssertEqual(try found(" X "), ["from X", "from x.com"])
        XCTAssertEqual(try found("GITHUB"), ["from GitHub"])
        XCTAssertEqual(try found("Slack"), [], "an unknown source finds nothing")
        XCTAssertEqual(try found("").count, 4, "blank: every source")
        XCTAssertEqual(try found(" \t").count, 4, "whitespace only: every source")
    }

    func testFiltersCombineWithText() throws {
        let index = try self.index([
            shot("Invoice receipt from X") { $0.contentType = .receipt; $0.sourceAppOrSite = "x.com"
                                             $0.capturedAt = at("2026-11-21T09:00:00Z") },
            shot("Invoice receipt from Slack") { $0.contentType = .receipt; $0.sourceAppOrSite = "Slack"
                                                 $0.capturedAt = at("2026-11-21T09:00:00Z") },
            shot("Invoice chat from X") { $0.contentType = .chat; $0.sourceAppOrSite = "X"
                                          $0.capturedAt = at("2026-11-21T09:00:00Z") },
            shot("Invoice receipt from X last month") { $0.contentType = .receipt; $0.sourceAppOrSite = "X"
                                                        $0.capturedAt = at("2026-10-01T09:00:00Z") },
        ])
        let request = FindScreenshotsRequest(text: "invoice", contentType: .receipt, date: .today, source: "X", limit: 50)
        XCTAssertEqual(try names(request, in: index), ["Invoice receipt from X"])
    }

    func testTheOrderIsTheSearchWindowsOrder() throws {
        let index = try self.index((0..<30).map { offset in
            shot("shot \(offset)") {
                $0.processedAt = self.now.addingTimeInterval(Double(-offset) * 3_600)
                $0.capturedAt = offset.isMultiple(of: 3) ? nil : self.now.addingTimeInterval(Double(offset) * -7_200)
                $0.contentType = offset.isMultiple(of: 2) ? .receipt : .chat
                $0.sourceAppOrSite = offset.isMultiple(of: 5) ? "x.com" : "Slack"
                $0.tags = offset.isMultiple(of: 4) ? ["invoice", "paid"] : ["invoice"]
                $0.description = offset.isMultiple(of: 7) ? "invoice invoice paid" : nil
            }
        })
        let cases: [(FindScreenshotsRequest, ScreenshotQuery)] = [
            (FindScreenshotsRequest(limit: 50), ScreenshotQuery()),
            (FindScreenshotsRequest(text: "invoice", limit: 50), ScreenshotQuery(text: "invoice")),
            (FindScreenshotsRequest(text: "paid", limit: 7), ScreenshotQuery(text: "paid")),
            (FindScreenshotsRequest(contentType: .receipt, limit: 50), ScreenshotQuery(contentType: .receipt)),
            (FindScreenshotsRequest(date: .yesterday, limit: 50), ScreenshotQuery(date: .yesterday)),
            (FindScreenshotsRequest(text: "invoice", date: .last7Days, source: "X", limit: 50),
             ScreenshotQuery(text: "invoice", date: .last7Days, source: SourceKey("x"))),
        ]
        for (request, query) in cases {
            let window = try index.search(query, limit: request.limit, now: now, calendar: utc).rows.map(\.path)
            XCTAssertFalse(window.isEmpty, "\(query)")
            XCTAssertEqual(try request.run(in: index, fileExists: { _ in true }, now: now, calendar: utc).map(\.path),
                           window, "\(query)")
        }
    }

    func testEmptyTextGivesNewestFirst() throws {
        let index = try self.index([
            shot("middle") { $0.processedAt = at("2026-11-21T10:00:00Z") },
            shot("newest") { $0.processedAt = at("2026-11-21T16:00:00Z") },
            shot("oldest") { $0.processedAt = at("2026-11-01T10:00:00Z") },
        ])
        XCTAssertEqual(try names(FindScreenshotsRequest(limit: 50), in: index), ["newest", "middle", "oldest"])
        XCTAssertEqual(try names(FindScreenshotsRequest(text: "  ", limit: 50), in: index), ["newest", "middle", "oldest"])
    }

    func testOnlyAnalyzedRowsAreReturnedIncludingOnesRestoredByUndo() throws {
        let index = try self.index([
            shot("done"),
            shot("restored") { $0.restoredByUndo = true },
            shot("pending") { $0.status = .pending },
            shot("failed") { $0.status = .failed },
            shot("skipped") { $0.status = .skipped },
        ])
        XCTAssertEqual(Set(try names(FindScreenshotsRequest(limit: 50), in: index)), ["done", "restored"])
        XCTAssertEqual(Set(try names(FindScreenshotsRequest(text: "pending", limit: 50), in: index)), [])
    }

    /// Shortcuts spec story 19: a screenshot Clean Up moved to the Trash is never returned, although its file still
    /// exists there. No code of the action's own does this: `ScreenshotIndex.searchSQL`'s `s.status = 'done'` does.
    func testATrashedRowIsNeverReturnedThoughItsFileExistsInTheTrash() throws {
        let index = try self.index([shot("kept receipt"), shot("older receipt") { $0.processedAt = at("2026-11-20T12:00:00Z") }])
        let trashed = try index.save(shot("trashed receipt") { $0.processedAt = at("2026-11-21T15:00:00Z") })
        XCTAssertTrue(try index.markTrashed(id: trashed, trashPath: "/Users/parag/.Trash/trashed receipt.png"))
        let inTrash = try index.save(shot("saved trashed receipt") {
            $0.status = .trashed
            $0.trashedFrom = self.path("saved trashed receipt")
        })
        XCTAssertGreaterThan(inTrash, 0)

        for request in [FindScreenshotsRequest(limit: 50), FindScreenshotsRequest(text: "trashed", limit: 50),
                        FindScreenshotsRequest(text: "receipt", limit: 50), FindScreenshotsRequest(limit: 1),
                        FindScreenshotsRequest(date: .today, limit: 50)] {
            let names = try names(request, in: index)  // every file exists, the trashed ones too
            XCTAssertFalse(names.contains("trashed receipt"), "\(request)")
            XCTAssertFalse(names.contains("saved trashed receipt"), "\(request)")
        }
        XCTAssertEqual(try names(FindScreenshotsRequest(), in: index), ["kept receipt"], "the newest one skips the trashed row")
        XCTAssertEqual(try names(FindScreenshotsRequest(text: "receipt", limit: 50), in: index).sorted(),
                       ["kept receipt", "older receipt"])
    }

    func testAnIndexErrorIsThrown() throws {
        let dir = try TempDir()
        let url = dir.url.appendingPathComponent("index.sqlite")
        let index = try ScreenshotIndex(fileURL: url)
        try index.save(shot("a"))
        try SQLiteDatabase(path: url.path).execute("DROP TABLE screenshots_fts")
        XCTAssertThrowsError(try FindScreenshotsRequest(text: "a").run(in: index, fileExists: { _ in true }, now: now,
                                                                       calendar: utc))
    }

    func testEveryFileMissingGivesAnEmptyList() throws {
        let index = try self.index([shot("a"), shot("b")])
        XCTAssertEqual(try names(FindScreenshotsRequest(limit: 50), in: index, missing: ["a", "b"]), [])
    }

    // MARK: files(in:indexProblem:...): the action's adapter input, with the approved error copy

    /// Design `docs/design/shortcuts-actions.md` §4, "Errors": the search window's two failure messages, with the steps
    /// changed for a shortcut.
    func testAnIndexThatNeverOpenedStopsTheShortcutWithTheProblemSentence() {
        let problem = UserFacingProblem(message: "the index file is damaged")
        XCTAssertThrowsError(try FindScreenshotsRequest(text: "a").files(in: nil, indexProblem: problem,
                                                                       fileExists: { _ in true }, now: now, calendar: utc)) {
            XCTAssertEqual($0 as? FindScreenshotsFailure, FindScreenshotsFailure(message:
                "The screenshot index could not be opened. The index file is damaged. Your screenshots are not affected. "
                + "Quit and reopen Shotkeeper, then run the shortcut again."))
        }
    }

    func testASearchThatFailsStopsTheShortcutWithoutThePathOrTheRawError() throws {
        let dir = try TempDir()
        let url = dir.url.appendingPathComponent("index.sqlite")
        let index = try ScreenshotIndex(fileURL: url)
        try index.save(shot("a"))
        try SQLiteDatabase(path: url.path).execute("DROP TABLE screenshots_fts")
        XCTAssertThrowsError(try FindScreenshotsRequest(text: "a").files(in: index, indexProblem: nil,
                                                                       fileExists: { _ in true }, now: now, calendar: utc)) {
            // SQLITE_ERROR is 1 (https://www.sqlite.org/rescode.html); SQLite's own "no such table" text is not shown.
            XCTAssertEqual($0 as? FindScreenshotsFailure, FindScreenshotsFailure(message:
                "Search failed. The index could not be read (SQLite error 1). Run the shortcut again, or quit and reopen Shotkeeper."))
        }
    }

    func testAnOpenIndexGivesTheSameFilesAsRun() throws {
        let index = try self.index([shot("stripe receipt a"), shot("stripe receipt b"), shot("lunch")])
        let request = FindScreenshotsRequest(text: "stripe", limit: 5)
        let files = try request.files(in: index, indexProblem: nil, fileExists: { $0.lastPathComponent != "stripe receipt a.png" },
                                      now: now, calendar: utc)
        XCTAssertEqual(files, [URL(fileURLWithPath: path("stripe receipt b"))])
    }

    func testAnIndexThatNeverOpenedWithoutAKnownProblemStillSaysWhatToDo() {
        XCTAssertThrowsError(try FindScreenshotsRequest().files(in: nil, indexProblem: nil, fileExists: { _ in true },
                                                                now: now, calendar: utc)) {
            XCTAssertEqual(($0 as? FindScreenshotsFailure)?.message,
                           "The screenshot index could not be opened. The index is not open. Your screenshots are not "
                           + "affected. Quit and reopen Shotkeeper, then run the shortcut again.")
        }
    }
}
