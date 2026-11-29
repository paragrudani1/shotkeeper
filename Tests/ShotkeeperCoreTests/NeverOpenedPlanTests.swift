import XCTest
@testable import ShotkeeperCore

/// Seam 1 for Clean Up's Never opened half (wave 4 ticket 06): `ScreenshotProcessor.cleanUpPlan(scope:age:lastUsed:)`
/// with a `TempDir` holding a watched folder ("Desktop") and an organized folder, an in-memory index, a fake
/// `LastUsedDates`, an injected clock and a UTC calendar. Checks which screenshots are listed, in what order, and that
/// listing writes nothing.
final class NeverOpenedPlanTests: XCTestCase {
    var dir: TempDir!
    var index: ScreenshotIndex!
    var undoLog: UndoLog!
    var desktop: URL!
    var organized: URL!
    /// 2027-01-15 12:00 UTC.
    let now = Date(timeIntervalSince1970: 1_799_928_000)
    let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    override func setUpWithError() throws {
        dir = try TempDir()
        index = try ScreenshotIndex.inMemory()
        undoLog = UndoLog(fileURL: dir.url.appendingPathComponent("state/undo.jsonl"))
        desktop = dir.url.appendingPathComponent("Desktop", isDirectory: true).standardizedFileURL
        organized = dir.url.appendingPathComponent("Screenshots", isDirectory: true).standardizedFileURL
        for folder in [desktop!, organized!] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
    }

    override func tearDown() { dir = nil }

    var scope: CleanUpScope { CleanUpScope(watchedFolder: desktop, organizedFolder: organized) }

    /// macOS's last-used dates by path; every other file has no record.
    struct FakeLastUsedDates: LastUsedDates {
        var dates: [String: Date] = [:]
        func lastUsed(_ url: URL) -> LastUsedRecord { dates[url.path].map { .date($0) } ?? .noRecord }
    }

    func processor(now: Date? = nil, opensRecordedSince: Date? = nil) -> ScreenshotProcessor {
        let now = now ?? self.now
        var stored = AppSettings()
        stored.opensRecordedSince = opensRecordedSince
        let settings = stored
        return ScreenshotProcessor(analyzer: NeverCalledAnalyzer(), imagePreparer: PassthroughImagePreparer(),
                                   index: index, undoLog: undoLog, settings: { settings }, now: { now })
    }

    func makePlan(age: CleanUpAge = .threeMonths, lastUsed: [String: Date] = [:], now: Date? = nil) throws
        -> CleanUpPlan {
        try processor(now: now).cleanUpPlan(scope: scope, age: age, lastUsed: FakeLastUsedDates(dates: lastUsed),
                                            calendar: calendar)
    }

    func monthsAgo(_ months: Int, plus seconds: TimeInterval = 0) -> Date {
        calendar.date(byAdding: .month, value: -months, to: now)!.addingTimeInterval(seconds)
    }

    @discardableResult
    func file(_ relative: String, _ contents: String, in root: URL? = nil) throws -> URL {
        let url = (root ?? organized).appendingPathComponent(relative).standardizedFileURL
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(contents.utf8).write(to: url)
        return url
    }

    /// A file with a `done` row taken at `captured` (or as `configure` sets it).
    @discardableResult
    func indexed(_ relative: String, captured: Date?, in root: URL? = nil, contents: String? = nil,
                 _ configure: (inout IndexedScreenshot) -> Void = { _ in }) throws -> URL {
        let url = try file(relative, contents ?? relative, in: root)
        try index.save(.testRow(url.path) {
            $0.title = url.deletingPathExtension().lastPathComponent
            $0.capturedAt = captured
            configure(&$0)
        })
        return url
    }

    func paths(_ candidates: [CleanUpCandidate]) -> [String] { candidates.map(\.path) }

    // MARK: Age

    func testTheAgeCountsFromTheInjectedClockAndAScreenshotAtTheCutoffIsNotOld() throws {
        let justOlder = try indexed("Just older.png", captured: monthsAgo(3, plus: -1))
        try indexed("At the cutoff.png", captured: monthsAgo(3))
        try indexed("Just younger.png", captured: monthsAgo(3, plus: 1))
        let sevenMonths = try indexed("Seven months.png", captured: monthsAgo(7))
        let twoYears = try indexed("Two years.png", captured: monthsAgo(24))

        let plan = try makePlan(age: .threeMonths)

        XCTAssertEqual(plan.age, .threeMonths)
        XCTAssertEqual(paths(plan.neverOpened), [twoYears.path, sevenMonths.path, justOlder.path], "oldest first")
        XCTAssertEqual(paths(plan.neverOpened(olderThan: .sixMonths, calendar: calendar)),
                       [twoYears.path, sevenMonths.path])
        XCTAssertEqual(paths(plan.neverOpened(olderThan: .oneYear, calendar: calendar)), [twoYears.path])
        XCTAssertEqual(paths(plan.neverOpened(olderThan: .oneMonth, calendar: calendar)).count, 5)
        XCTAssertEqual(paths(try makePlan(age: .oneYear).neverOpened), [twoYears.path])

        // A day later, the screenshot at the cutoff is old enough.
        let tomorrow = try makePlan(age: .threeMonths, now: now.addingTimeInterval(86_400))
        XCTAssertEqual(tomorrow.neverOpened.count, 5)
        XCTAssertEqual(tomorrow.checkedAt, now.addingTimeInterval(86_400))
    }

    func testAnotherAgeIsCutFromThePoolWithoutListingAgain() throws {
        try indexed("Two months.png", captured: monthsAgo(2))
        let year = try indexed("Two years.png", captured: monthsAgo(24))
        var plan = try makePlan(age: .threeMonths)
        XCTAssertEqual(paths(plan.neverOpenedPool).count, 2, "the pool holds everything older than 1 month")
        XCTAssertEqual(paths(plan.neverOpened), [year.path])

        // The file is gone, but setAge reads nothing: the pool listed at the check still has it.
        try FileManager.default.removeItem(at: year)
        plan.setAge(.oneMonth, calendar: calendar)
        XCTAssertEqual(plan.age, .oneMonth)
        XCTAssertEqual(plan.neverOpened.count, 2)
    }

    func testCapturedAtWinsOverTheFileDatesWhichAreTheFallback() throws {
        // Brand-new files: only `captured_at` makes them old.
        let capturedLongAgo = try indexed("Captured long ago.png", captured: monthsAgo(6))
        try indexed("Captured last week.png", captured: now.addingTimeInterval(-7 * 86_400))
        let noCaptureDate = try indexed("No capture date.png", captured: nil)
        let attributes = try FileManager.default.attributesOfItem(atPath: noCaptureDate.path)
        let fileDate = try XCTUnwrap(attributes[.creationDate] as? Date ?? attributes[.modificationDate] as? Date)

        // The clock is set from the files' real dates: four months after they were made, none with `captured_at`
        // recent enough to matter.
        let later = calendar.date(byAdding: .month, value: 4, to: fileDate)!
        let laterPlan = try makePlan(age: .threeMonths, now: later)
        XCTAssertTrue(paths(laterPlan.neverOpened).contains(noCaptureDate.path), "no captured_at: the file date counts")
        XCTAssertEqual(laterPlan.neverOpened.first { $0.path == noCaptureDate.path }?.capturedAt, fileDate)

        let soon = try makePlan(age: .threeMonths, now: fileDate.addingTimeInterval(86_400))
        XCTAssertFalse(paths(soon.neverOpened).contains(noCaptureDate.path), "a new file without captured_at is new")

        let current = try makePlan(age: .threeMonths)
        XCTAssertTrue(paths(current.neverOpened).contains(capturedLongAgo.path), "captured_at, not the new file date")
        XCTAssertFalse(paths(current.neverOpened).contains { $0.hasSuffix("Captured last week.png") })
        XCTAssertEqual(current.neverOpened.first?.capturedAt, monthsAgo(6))
    }

    // MARK: Opens

    func testAnOpenInShotkeeperHidesTheRow() throws {
        let opened = try indexed("Opened.png", captured: monthsAgo(6))
        let other = try indexed("Other.png", captured: monthsAgo(6))
        XCTAssertEqual(try makePlan().neverOpened.count, 2)

        let row = try XCTUnwrap(try index.lookup(byPath: opened.path))
        XCTAssertTrue(processor().recordOpened(rowID: row.id, after: .open))

        XCTAssertEqual(paths(try makePlan().neverOpened), [other.path])
    }

    func testAMacOSDateHidesTheRowAndNoRecordDoesNot() throws {
        let openedInFinder = try indexed("Opened in Finder.png", captured: monthsAgo(6))
        let noRecord = try indexed("No record.png", captured: monthsAgo(6))

        let plan = try makePlan(lastUsed: [openedInFinder.path: monthsAgo(5)])

        XCTAssertEqual(paths(plan.neverOpened), [noRecord.path])
        XCTAssertEqual(paths(plan.neverOpenedPool), [noRecord.path], "a file opened once is never in the pool")
        // An open long ago still counts: "never opened" means never.
        XCTAssertEqual(paths(try makePlan(lastUsed: [openedInFinder.path: .distantPast]).neverOpened), [noRecord.path])
    }

    // MARK: Which rows

    func testOnlyDoneRowsNotRestoredWithAFilePresentAreListed() throws {
        let listed = try indexed("Listed.png", captured: monthsAgo(6))
        try indexed("Restored.png", captured: monthsAgo(6)) { $0.restoredByUndo = true }
        try indexed("Pending.png", captured: monthsAgo(6)) { $0.status = .pending }
        try indexed("Failed.png", captured: monthsAgo(6)) { $0.status = .failed }
        try file("Screenshot 2026-01-01 at 10.00.00.png", "rowless", in: desktop)  // no row: never listed
        let gone = try indexed("Gone.png", captured: monthsAgo(6))
        try FileManager.default.removeItem(at: gone)
        // A row whose file is outside the scope.
        let outside = try file("Outside/Elsewhere.png", "elsewhere", in: dir.url)
        try index.save(.testRow(outside.path) { $0.capturedAt = monthsAgo(6) })

        let plan = try makePlan()

        XCTAssertEqual(paths(plan.neverOpened), [listed.path])
        let candidate = try XCTUnwrap(plan.neverOpened.first)
        XCTAssertEqual(candidate.rowState, .indexed)
        XCTAssertNotNil(candidate.rowID)
        XCTAssertEqual(candidate.title, "Listed")
        XCTAssertEqual(candidate.location, .organized(subfolder: []))
        XCTAssertEqual(candidate.size, Int64("Listed.png".utf8.count))
        XCTAssertEqual(candidate.fingerprint, try ContentFingerprint.compute(for: listed))
    }

    func testAWatchedFolderScreenshotAndASubfolderOneAreListedWithTheirLocation() throws {
        let desktopShot = try indexed("Screenshot 2026-06-01 at 10.00.00.png", captured: monthsAgo(7), in: desktop)
        let receipt = try indexed("Receipts/Invoice.png", captured: monthsAgo(6))

        let plan = try makePlan()

        XCTAssertEqual(plan.neverOpened.map(\.location), [.watched, .organized(subfolder: ["Receipts"])])
        XCTAssertEqual(paths(plan.neverOpened), [desktopShot.path, receipt.path])
    }

    func testAFileListedAsADuplicateIsNotListedAgain() throws {
        let kept = try indexed("Invoice.png", captured: monthsAgo(6), contents: "same bytes")
        let copy = try file("Screenshot 2026-06-01 at 10.00.00.png", "same bytes", in: desktop)
        let indexedCopy = try indexed("Receipts/Invoice 2.png", captured: monthsAgo(6), contents: "same bytes")
        let alone = try indexed("Alone.png", captured: monthsAgo(6))

        let plan = try makePlan()

        XCTAssertEqual(Set(plan.duplicateGroups.flatMap(\.copies).map(\.path)), [kept.path, copy.path, indexedCopy.path])
        XCTAssertEqual(paths(plan.neverOpened), [alone.path], "neither the kept copy nor an extra is listed twice")
    }

    func testTheNoteDateComesFromTheSettings() throws {
        try indexed("Old.png", captured: monthsAgo(6))
        let since = Date(timeIntervalSince1970: 1_795_000_000)
        let plan = try processor(opensRecordedSince: since).cleanUpPlan(scope: scope, lastUsed: NoLastUsedDates(), calendar: calendar)
        XCTAssertEqual(plan.opensRecordedSince, since)
        XCTAssertEqual(plan.age, .threeMonths, "the default age")
        XCTAssertNil(try makePlan().opensRecordedSince)
    }

    func testAnUnreadableCandidateIsCountedNotListed() throws {
        let locked = try indexed("Locked.png", captured: monthsAgo(6))
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: locked.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: locked.path) }
        try XCTSkipIf(FileManager.default.isReadableFile(atPath: locked.path), "root reads every file")

        let plan = try makePlan()

        XCTAssertEqual(plan.neverOpened, [])
        XCTAssertEqual(plan.skipped.unreadable, 1)
    }

    func testACandidateWhoseSizeChangedAfterTheWalkIsNotListed() throws {
        let growing = try indexed("Growing.png", captured: monthsAgo(6))
        let kept = try indexed("Kept.png", captured: monthsAgo(7))
        // macOS's date is read after the walk and before the fingerprint: the file grows in between.
        struct GrowingFile: LastUsedDates {
            let url: URL
            func lastUsed(_ url: URL) -> LastUsedRecord {
                if url.path == self.url.path { try? Data("Growing.png, but longer".utf8).write(to: url) }
                return .noRecord
            }
        }

        let plan = try processor().cleanUpPlan(scope: scope, age: .threeMonths, lastUsed: GrowingFile(url: growing),
                                               calendar: calendar)

        XCTAssertEqual(paths(plan.neverOpenedPool), [kept.path])
        XCTAssertEqual(plan.skipped.unreadable, 0, "a changed file is not an unreadable one")
    }

    // MARK: Progress

    func testProgressCountsTheCandidatesAfterTheCheapChecks() throws {
        try indexed("Old.png", captured: monthsAgo(6))
        try indexed("Opened by macOS.png", captured: monthsAgo(5))
        try indexed("Older.png", captured: monthsAgo(8))
        try indexed("Young.png", captured: monthsAgo(0, plus: -86_400))
        try indexed("Opened.png", captured: monthsAgo(6)) { $0.lastOpenedAt = self.monthsAgo(1) }
        try file("No row.png", "no row")
        let openedByMacOS = organized.appendingPathComponent("Opened by macOS.png").path
        var reports: [CleanUpProgress] = []

        let plan = try processor().cleanUpPlan(scope: scope, age: .threeMonths,
                                               lastUsed: FakeLastUsedDates(dates: [openedByMacOS: monthsAgo(1)]),
                                               calendar: calendar, progress: { reports.append($0) })

        XCTAssertEqual(plan.neverOpened.count, 2)
        // Only the three old, unopened rows are checked; one with a macOS date is still counted as checked.
        XCTAssertEqual(reports.filter { if case .checkingOpens = $0 { true } else { false } },
                       [.checkingOpens(done: 1, total: 3), .checkingOpens(done: 2, total: 3),
                        .checkingOpens(done: 3, total: 3)])
        XCTAssertEqual(reports.last, .checkingOpens(done: 3, total: 3), "the last phase of the check")
    }

    // MARK: Read-only

    func testListingWritesNothing() throws {
        let old = try indexed("Old.png", captured: monthsAgo(6))
        try indexed("Restored.png", captured: monthsAgo(6)) { $0.restoredByUndo = true }
        let before = try allRows()
        let bytes = try Data(contentsOf: old)
        let modified = try FileManager.default.attributesOfItem(atPath: old.path)[.modificationDate] as? Date

        let plan = try makePlan(age: .oneMonth)
        XCTAssertEqual(paths(plan.neverOpened), [old.path])

        XCTAssertEqual(try allRows(), before, "no index row changed (no last_opened_at, nothing else)")
        XCTAssertEqual(try Data(contentsOf: old), bytes)
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: old.path)[.modificationDate] as? Date, modified)
        XCTAssertEqual(try undoLog.records(), [])
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.url.appendingPathComponent("state/undo.jsonl").path))
    }

    func allRows() throws -> [IndexedScreenshot] {
        try ProcessingStatus.allCases.flatMap { try index.entries(withStatus: $0, limit: Int.max) }
    }
}
