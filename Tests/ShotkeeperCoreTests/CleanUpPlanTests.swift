import XCTest
#if canImport(Glibc)
import Glibc
#elseif canImport(Darwin)
import Darwin
#endif
@testable import ShotkeeperCore

/// Seam 1 for Clean Up's duplicates (wave 4 ticket 05): `ScreenshotProcessor.cleanUpPlan(scope:digest:progress:)`
/// with a `TempDir` holding a watched folder ("Desktop"), an organized folder with subfolders, and fake Trash
/// folders; an in-memory index; an injected clock and digest. Checks which files are listed, how they are grouped
/// and which copy is kept, and that listing writes nothing.
final class CleanUpPlanTests: XCTestCase {
    var dir: TempDir!
    var index: ScreenshotIndex!
    var undoLog: UndoLog!
    var desktop: URL!
    var organized: URL!
    let now = Date(timeIntervalSince1970: 1_800_000_000)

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

    func processor() -> ScreenshotProcessor {
        let now = self.now
        return ScreenshotProcessor(analyzer: NeverCalledAnalyzer(), imagePreparer: PassthroughImagePreparer(),
                                   index: index, undoLog: undoLog, settings: { AppSettings() }, now: { now })
    }

    func makePlan(_ scope: CleanUpScope? = nil, digest: ((URL) throws -> UInt64)? = nil) throws -> CleanUpPlan {
        if let digest { return try processor().cleanUpPlan(scope: scope ?? self.scope, lastUsed: NoLastUsedDates(), digest: digest) }
        return try processor().cleanUpPlan(scope: scope ?? self.scope, lastUsed: NoLastUsedDates())
    }

    /// Writes `contents` at `relative` below `root` (default: the organized folder), with an optional mtime.
    @discardableResult
    func file(_ relative: String, _ contents: String, in root: URL? = nil, modified: Date? = nil) throws -> URL {
        let url = (root ?? organized).appendingPathComponent(relative).standardizedFileURL
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(contents.utf8).write(to: url)
        if let modified { try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: url.path) }
        return url
    }

    /// A file with a `done` row (or as `configure` sets it).
    @discardableResult
    func indexed(_ relative: String, _ contents: String, in root: URL? = nil,
                 _ configure: (inout IndexedScreenshot) -> Void = { _ in }) throws -> URL {
        let url = try file(relative, contents, in: root)
        try index.save(.testRow(url.path) {
            $0.title = url.deletingPathExtension().lastPathComponent
            configure(&$0)
        })
        return url
    }

    func paths(_ group: CleanUpGroup) -> [String] { group.copies.map(\.path) }

    // MARK: Duplicates

    func testCopiesWithDifferentModificationTimesAreGroupedWithTheIndexedCopyKept() throws {
        let kept = try indexed("Receipts/Invoice.png", "invoice bytes") { $0.capturedAt = Date(timeIntervalSince1970: 1_700_000_000) }
        let copy = try file("Screenshot 2026-11-21 at 15.10.02.png", "invoice bytes", in: desktop,
                            modified: Date(timeIntervalSince1970: 1_790_000_000))
        let organizedCopy = try file("Receipts/Invoice 2.png", "invoice bytes",
                                     modified: Date(timeIntervalSince1970: 1_795_000_000))
        try indexed("Other.png", "something else")

        let plan = try makePlan()

        XCTAssertEqual(plan.duplicateGroups.count, 1)
        let group = try XCTUnwrap(plan.duplicateGroups.first)
        XCTAssertEqual(group.defaultKeep.path, kept.path)
        XCTAssertEqual(group.keepReason, .hasSearchEntry)
        XCTAssertEqual(Set(paths(group)), [kept.path, copy.path, organizedCopy.path])
        XCTAssertEqual(group.size, Int64("invoice bytes".utf8.count))
        let byPath = Dictionary(uniqueKeysWithValues: group.copies.map { ($0.path, $0) })
        XCTAssertEqual(byPath[kept.path]?.rowState, .indexed)
        XCTAssertNotNil(byPath[kept.path]?.rowID)
        XCTAssertEqual(byPath[kept.path]?.title, "Invoice")
        XCTAssertEqual(byPath[kept.path]?.capturedAt, Date(timeIntervalSince1970: 1_700_000_000))
        XCTAssertEqual(byPath[kept.path]?.location, .organized(subfolder: ["Receipts"]))
        XCTAssertEqual(byPath[copy.path]?.rowState, .rowless)
        XCTAssertNil(byPath[copy.path]?.rowID)
        XCTAssertEqual(byPath[copy.path]?.location, .watched)
        XCTAssertEqual(byPath[copy.path]?.fingerprint, try ContentFingerprint.compute(for: copy))
        XCTAssertEqual(byPath[organizedCopy.path]?.rowState, .rowless)
        XCTAssertEqual(plan.watched, .listed)
        XCTAssertEqual(plan.organized, .listed)
        XCTAssertEqual(plan.filesChecked, 4)
        XCTAssertEqual(plan.knownScreenshots, 2)
        XCTAssertEqual(plan.checkedAt, now)
    }

    func testSameSizeButDifferentBytesAreNotGrouped() throws {
        try indexed("A.png", "aaaa")
        try file("B.png", "bbbb")
        try file("Screenshot 2026-01-01 at 10.00.00.png", "cccc", in: desktop)

        XCTAssertEqual(try makePlan().duplicateGroups, [])
    }

    func testAForcedDigestCollisionIsListed() throws {
        // Different bytes, same size: only the byte comparison before a move (ticket 07) refuses them.
        let a = try indexed("A.png", "aaaa")
        let b = try file("B.png", "bbbb")

        let plan = try makePlan(digest: { _ in 42 })

        XCTAssertEqual(plan.duplicateGroups.map { Set(paths($0)) }, [[a.path, b.path]])
    }

    func testGroupsWithoutADoneRowAreNotListed() throws {
        try file("Mine.png", "photo")                                     // two identical images, no rows
        try file("Mine copy.png", "photo")
        try indexed("Queued.png", "queued") { $0.status = .pending }        // only a pending row
        try file("Queued 2.png", "queued")
        try indexed("Failed.png", "failed") { $0.status = .failed }
        try file("Failed 2.png", "failed")

        let plan = try makePlan()

        XCTAssertEqual(plan.duplicateGroups, [])
        XCTAssertEqual(plan.skipped.stillProcessing, 2)
    }

    func testAStillBeingNamedCopyIsListedInItsGroupAndNotCountedAsSkipped() throws {
        let done = try indexed("Done.png", "same")
        let pending = try indexed("Pending.png", "same") { $0.status = .pending }

        let plan = try makePlan()

        let group = try XCTUnwrap(plan.duplicateGroups.first)
        XCTAssertEqual(paths(group), [done.path, pending.path])
        XCTAssertEqual(group.copies[1].rowState, .stillBeingNamed)
        XCTAssertFalse(group.copies[1].canBeTicked)
        XCTAssertEqual(plan.skipped.stillProcessing, 0)
    }

    func testTheDefaultKeepFollowsTheSpecOrder() throws {
        let early = Date(timeIntervalSince1970: 1_600_000_000)
        let late = Date(timeIntervalSince1970: 1_700_000_000)
        // 1. Restored by Undo beats a done row in the organized folder.
        let restored = try indexed("Screenshot 2026-01-01 at 10.00.00.png", "group 1", in: desktop) {
            $0.restoredByUndo = true
        }
        try indexed("One.png", "group 1")
        // 2. A done row beats a rowless copy, even one in the organized folder.
        let done = try indexed("Screenshot 2026-01-02 at 10.00.00.png", "group 2", in: desktop)
        try file("Two.png", "group 2")
        // 3. Inside the organized folder beats the watched folder.
        try indexed("Screenshot 2026-01-03 at 10.00.00.png", "group 3", in: desktop) { $0.capturedAt = early }
        let inOrganized = try indexed("Three.png", "group 3") { $0.capturedAt = late }
        // 4. The oldest capture date.
        try indexed("Four new.png", "group 4") { $0.capturedAt = late }
        let oldest = try indexed("Sub/Four old, longer path.png", "group 4") { $0.capturedAt = early }
        // 5. The shortest path, then alphabetical.
        try indexed("Five bb.png", "group 5") { $0.capturedAt = early }
        let shortest = try indexed("Five.png", "group 5") { $0.capturedAt = early }
        try indexed("Five aa.png", "group 5") { $0.capturedAt = early }

        let groups = Dictionary(uniqueKeysWithValues: try makePlan().duplicateGroups.map { ($0.defaultKeep.path, $0) })

        XCTAssertEqual(groups[restored.path]?.keepReason, .restoredByUndo)
        XCTAssertEqual(groups[done.path]?.keepReason, .hasSearchEntry)
        XCTAssertEqual(groups[inOrganized.path]?.keepReason, .inOrganizedFolder)
        XCTAssertEqual(groups[oldest.path]?.keepReason, .oldest)
        XCTAssertEqual(groups[shortest.path]?.keepReason, .firstByName)
        XCTAssertEqual(groups[shortest.path].map(paths),
                       [shortest.path, organized.appendingPathComponent("Five aa.png").path,
                        organized.appendingPathComponent("Five bb.png").path])
        XCTAssertEqual(groups.count, 5)
        XCTAssertEqual(groups[restored.path]?.copies.first?.rowState, .restoredByUndo)
        XCTAssertEqual(groups[restored.path]?.copies.first?.canBeTicked, false)
    }

    func testARowlessCopyUsesTheFileDateAndADoneCopyItsCaptureDate() throws {
        try indexed("A.png", "same") { $0.capturedAt = Date(timeIntervalSince1970: 1_000) }
        let rowless = try file("B.png", "same")
        let created = try XCTUnwrap(FileManager.default.attributesOfItem(atPath: rowless.path)[.creationDate] as? Date
            ?? FileManager.default.attributesOfItem(atPath: rowless.path)[.modificationDate] as? Date)

        let group = try XCTUnwrap(try makePlan().duplicateGroups.first)

        XCTAssertEqual(group.copies.map(\.capturedAt), [Date(timeIntervalSince1970: 1_000), created])
    }

    // MARK: Scope

    func testEveryOutOfScopeCaseIsNeverListed() throws {
        let fm = FileManager.default
        let bytes = "the screenshot"
        let kept = try indexed("Receipts/Invoice.png", bytes)
        let screenshotCopy = try file("Screenshot 2026-11-21 at 15.10.02.png", bytes, in: desktop)
        let renamedWithRow = try indexed("Renamed by Shotkeeper.png", bytes, in: desktop) { $0.status = .done }
        let elsewhere = dir.url.appendingPathComponent("Elsewhere", isDirectory: true)
        try file("Screenshot 2026-11-21 at 15.10.03.png", bytes, in: elsewhere)          // outside both folders
        try file("Sub/Screenshot 2026-11-21 at 15.10.04.png", bytes, in: desktop)         // watched subfolder
        try file("Holiday photo.png", bytes, in: desktop)                                 // not a screenshot, no row
        try file(".Screenshot 2026-11-21 at 15.10.05.png", bytes, in: desktop)            // hidden in watched
        try file(".hidden.png", bytes)                                                    // hidden file
        try file(".Trash/Invoice.png", bytes)                                             // the Trash (home as organized)
        try file("External/.Trashes/501/Invoice.png", bytes)                              // a volume's Trashes
        try file(".shotkeeper-\(UUID().uuidString).tmp", bytes)                           // FileOrganizer temp file
        try file("Old.photoslibrary/originals/Invoice.png", bytes)                       // inside a package
        try file("Invoice.pdf", bytes)                                                    // not an image
        try fm.createSymbolicLink(at: desktop.appendingPathComponent("Screenshot 2026-11-21 at 15.10.06.png"),
                                  withDestinationURL: kept)                               // a symbolic link
        try fm.createSymbolicLink(at: organized.appendingPathComponent("Linked", isDirectory: true),
                                  withDestinationURL: elsewhere)                          // a symlinked folder

        let plan = try makePlan()

        XCTAssertEqual(plan.duplicateGroups.map { Set(paths($0)) },
                       [[kept.path, screenshotCopy.path, renamedWithRow.path]])
        XCTAssertEqual(plan.skipped.outsideScope, 2)  // the photo and the symbolic link
        XCTAssertEqual(plan.filesChecked, 3)
    }

    func testTheScopeComparesResolvedPathComponents() throws {
        let scope = self.scope
        let screenshot = try file("Screenshot 2026-11-21 at 15.10.02.png", "x", in: desktop)
        let photo = try file("Photo.png", "x", in: desktop)
        let deep = try file("Chats/Slack/Chat.png", "x")
        let lookalike = try file("Screenshot 2026-11-21 at 15.10.02.png", "x",
                                 in: dir.url.appendingPathComponent("Screenshots 2"))  // a string-prefix sibling
        let viaLink = dir.url.appendingPathComponent("DesktopLink", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: viaLink, withDestinationURL: desktop)

        XCTAssertEqual(scope.location(of: screenshot, hasRow: false), .watched)
        XCTAssertNil(scope.location(of: photo, hasRow: false))
        XCTAssertEqual(scope.location(of: photo, hasRow: true), .watched)
        XCTAssertEqual(scope.location(of: deep, hasRow: false), .organized(subfolder: ["Chats", "Slack"]))
        XCTAssertNil(scope.location(of: lookalike, hasRow: true))
        XCTAssertEqual(scope.location(of: viaLink.appendingPathComponent(screenshot.lastPathComponent), hasRow: false),
                       .watched)  // the same file through a linked folder resolves into the watched folder
        XCTAssertNil(scope.location(of: desktop.appendingPathComponent("Missing.png"), hasRow: true))
        XCTAssertNil(CleanUpScope(watchedFolder: nil, organizedFolder: nil).location(of: deep, hasRow: true))
    }

    func testTheScopeFollowsTheSettingsSnapshot() {
        var settings = AppSettings()
        settings.organizedFolder = organized
        let scope = CleanUpScope(settings: settings, watchedFolder: desktop,
                                 detector: ScreenshotDetector(customPrefix: "Shot"))
        XCTAssertEqual(scope.organizedFolder, organized)
        XCTAssertEqual(scope.watchedFolder, desktop)
        XCTAssertEqual(scope.detector.customPrefix, "Shot")
    }

    func testAWatchedFolderInsideTheOrganizedFolderIsListedOnce() throws {
        let inbox = organized.appendingPathComponent("Inbox", isDirectory: true)
        let kept = try indexed("Invoice.png", "same")
        let copy = try file("Screenshot 2026-11-21 at 15.10.02.png", "same", in: inbox)
        try file("Photo.png", "same", in: inbox)  // the watched folder's rule: no row, not a screenshot

        let plan = try makePlan(CleanUpScope(watchedFolder: inbox, organizedFolder: organized))

        XCTAssertEqual(plan.duplicateGroups.map(paths), [[kept.path, copy.path]])
        XCTAssertEqual(plan.duplicateGroups.first?.copies.last?.location, .watched)
        XCTAssertEqual(plan.skipped.outsideScope, 1)
        XCTAssertEqual(plan.filesChecked, 2)
    }

    // MARK: Folders and the index

    func testFolderStates() throws {
        let missing = dir.url.appendingPathComponent("Gone", isDirectory: true)
        let notAFolder = try file("NotAFolder", "x", in: dir.url)

        let plan = try makePlan(CleanUpScope(watchedFolder: notAFolder, organizedFolder: missing))
        XCTAssertEqual(plan.watched, .missing)
        XCTAssertEqual(plan.organized, .missing)

        let none = try makePlan(CleanUpScope(watchedFolder: nil, organizedFolder: nil))
        XCTAssertEqual(none.watched, .notSet)
        XCTAssertEqual(none.organized, .notSet)
        XCTAssertEqual(none.knownScreenshots, 0)
    }

    func testAnUnreadableFolderIsReported() throws {
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: organized.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: organized.path) }
        if (try? FileManager.default.contentsOfDirectory(atPath: organized.path)) != nil {
            throw XCTSkip("running as root: permissions don't stop reading")
        }
        XCTAssertEqual(try makePlan().organized, .unreadable)
        XCTAssertEqual(try makePlan().watched, .listed)
    }

    func testAnUnreadableFileIsCountedNotListed() throws {
        try indexed("A.png", "same")
        let b = try file("B.png", "same")
        try file("C.png", "same")

        let plan = try makePlan(digest: { url in
            if url == b { throw CocoaError(.fileReadNoPermission) }
            return try ContentDigest.compute(for: url)
        })

        XCTAssertEqual(plan.duplicateGroups.first?.copies.count, 2)
        XCTAssertEqual(plan.skipped.unreadable, 1)
    }

    // MARK: Read-only, progress, cancel

    func testListingWritesNothing() async throws {
        let kept = try indexed("Receipts/Invoice.png", "invoice")
        try file("Screenshot 2026-11-21 at 15.10.02.png", "invoice", in: desktop)
        try file("Receipts/Invoice 2.png", "invoice")
        try file(".Trash/Old.png", "old")
        let tree = try snapshotTree()
        let rows = try allRows()
        let changes = index.changes()

        let plan = try makePlan()
        XCTAssertEqual(plan.duplicateGroups.first?.copies.count, 3)

        XCTAssertEqual(try snapshotTree(), tree)
        XCTAssertEqual(try allRows(), rows)
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.url.appendingPathComponent("state/undo.jsonl").path))
        XCTAssertEqual(try undoLog.records(), [])
        // The feed's next event is a marker written after the plan: the plan published nothing.
        let marker = organized.appendingPathComponent("Marker.png").path
        try index.save(.testRow(marker))
        let events = await collectOrFail(changes, "the marker row's event") { $0.contains { $0.path == marker } }
        XCTAssertEqual(events?.map(\.path), [marker])
        _ = kept
    }

    func testProgressReportsListingThenComparing() throws {
        try indexed("A.png", "same")
        try file("B.png", "same")
        var reports: [CleanUpProgress] = []

        _ = try processor().cleanUpPlan(scope: scope, lastUsed: NoLastUsedDates(), progress: { reports.append($0) })

        XCTAssertEqual(reports.last, .comparing(done: 2, total: 2))
        XCTAssertTrue(reports.contains(.listing(files: 2)))
        XCTAssertEqual(reports.firstIndex(of: .comparing(done: 1, total: 2)), reports.count - 2)
    }

    func testACancelledCheckThrows() async throws {
        try indexed("A.png", "same")
        try file("B.png", "same")
        let processor = processor()
        let scope = self.scope
        let task = Task.detached {
            try processor.cleanUpPlan(scope: scope, lastUsed: NoLastUsedDates(), progress: { _ in withUnsafeCurrentTask { $0?.cancel() } })
        }
        do {
            _ = try await task.value
            XCTFail("expected CancellationError")
        } catch is CancellationError {}
    }

    func testTheDigestCoversEveryByte() throws {
        let head = String(repeating: "a", count: ContentFingerprint.prefixLength + ContentDigest.chunkSize)
        let one = try file("One.png", head + "1")
        let two = try file("Two.png", head + "2")
        let same = try file("Same.png", head + "1")

        XCTAssertNotEqual(try ContentDigest.compute(for: one), try ContentDigest.compute(for: two))
        XCTAssertEqual(try ContentDigest.compute(for: one), try ContentDigest.compute(for: same))
        XCTAssertEqual(try ContentDigest.compute(for: try file("Empty.png", "")), ContentFingerprint.fnv1a64Seed)
        XCTAssertEqual(try ContentDigest.compute(for: try file("Short.png", "abc")),
                       ContentFingerprint.fnv1a64(Data("abc".utf8)))
    }

    // MARK: Review fixes (PR 54)

    /// Makes `path` a hard link to `target` with `link(2)`.
    func hardLink(_ target: URL, at path: URL) throws {
        XCTAssertEqual(link(target.path, path.path), 0, "link(2) failed: errno \(errno)")
    }

    func testAHardLinkIsNotACopyOfItself() throws {
        let kept = try indexed("Receipts/Invoice.png", "invoice")
        try hardLink(kept, at: organized.appendingPathComponent("Invoice link.png"))
        try hardLink(kept, at: desktop.appendingPathComponent("Screenshot 2026-11-21 at 15.10.02.png"))

        let plan = try makePlan()

        XCTAssertEqual(plan.duplicateGroups, [], "three paths to one file are one file")
        XCTAssertEqual(plan.filesChecked, 1)
    }

    func testAHardLinkOnTheDesktopDoesNotHideTheIndexedPath() throws {
        let kept = try indexed("Receipts/Invoice.png", "invoice")
        let link = desktop.appendingPathComponent("Screenshot 2026-11-21 at 15.10.02.png")
        try hardLink(kept, at: link)  // walked first (the watched folder is walked first) and rowless
        let copy = try file("Receipts/Invoice 2.png", "invoice")

        let plan = try makePlan()

        XCTAssertEqual(plan.duplicateGroups.count, 1)
        XCTAssertEqual(plan.duplicateGroups.first.map(paths), [kept.path, copy.path], "the link is not listed")
        XCTAssertEqual(plan.duplicateGroups.first?.defaultKeep.rowState, .indexed)
    }

    func testTheFingerprintIsTakenBeforeTheDigest() throws {
        try indexed("A.png", "same")
        let changing = try file("B.png", "same")

        // The file changes while it is being digested: the listed fingerprint must be the one from before.
        let plan = try makePlan(digest: { url in
            let value = try ContentDigest.compute(for: url)
            if url == changing {
                let handle = try FileHandle(forWritingTo: url)
                try handle.seekToEnd()
                try handle.write(contentsOf: Data(" changed".utf8))
                try handle.close()
            }
            return value
        })

        let listed = try XCTUnwrap(plan.duplicateGroups.first?.copies.first { $0.path == changing.path })
        XCTAssertNotEqual(listed.fingerprint, try ContentFingerprint.compute(for: changing),
                          "ticket 07's check sees the change")
    }

    func testACopyWhoseSizeChangedAfterTheWalkIsNotListed() throws {
        let scope = CleanUpScope(watchedFolder: nil, organizedFolder: organized)
        try indexed("A.png", "same")
        try file("B.png", "same")
        let grown = try file("C.png", "same")
        var grew = false

        let plan = try processor().cleanUpPlan(scope: scope, lastUsed: NoLastUsedDates(), digest: { _ in 1 }, progress: { progress in
            // The walk has ended (one folder, under 100 files): C grows before it is fingerprinted.
            guard case .listing = progress, !grew else { return }
            grew = true
            try? Data("same, but longer".utf8).write(to: grown)
        })

        XCTAssertTrue(grew)
        XCTAssertEqual(plan.duplicateGroups.first.map { Set(paths($0)) },
                       [organized.appendingPathComponent("A.png").path, organized.appendingPathComponent("B.png").path])
        XCTAssertEqual(plan.skipped.unreadable, 0, "a changed file is not an unreadable one")
    }

    func testFoldersFinderHidesAreNotWalked() throws {
        try indexed("A.png", "same")
        try file("Library/Caches/B.png", "same")
        try file("Notes/Library/C.png", "same")
        var asked: [String] = []

        let plan = try processor().cleanUpPlan(scope: scope, lastUsed: NoLastUsedDates(), digest: ContentDigest.compute(for:), progress: { _ in },
                                               isHiddenFolder: { url in
            asked.append(url.path)
            return url.path == self.organized.appendingPathComponent("Library").path
        })

        XCTAssertEqual(plan.duplicateGroups.first.map { Set(paths($0)) },
                       [organized.appendingPathComponent("A.png").path,
                        organized.appendingPathComponent("Notes/Library/C.png").path])
        XCTAssertFalse(asked.contains { $0.hasPrefix(organized.path + "/Library/") },
                       "nothing below a hidden folder is looked at")
        XCTAssertTrue(asked.contains(organized.appendingPathComponent("Library").path))
        XCTAssertEqual(CleanUpWalk.isHiddenFolder(organized.appendingPathComponent("Notes")), false)
        XCTAssertEqual(try makePlan().duplicateGroups.first?.copies.count, 3, "Linux has no hidden flag")
    }

    // MARK: Helpers

    struct Entry: Equatable {
        var size: Int64
        var modified: Date?
        var digest: UInt64?
    }

    /// Every path below the temp folder with its size, mtime and digest (links not followed).
    func snapshotTree() throws -> [String: Entry] {
        var tree: [String: Entry] = [:]
        let fm = FileManager.default
        var folders = [dir.url]
        while let folder = folders.popLast() {
            for name in try fm.contentsOfDirectory(atPath: folder.path) {
                let url = folder.appendingPathComponent(name)
                let attributes = try fm.attributesOfItem(atPath: url.path)
                let type = attributes[.type] as? FileAttributeType
                if type == .typeDirectory { folders.append(url) }
                tree[url.path] = Entry(size: (attributes[.size] as? NSNumber)?.int64Value ?? 0,
                                       modified: attributes[.modificationDate] as? Date,
                                       digest: type == .typeRegular ? try ContentDigest.compute(for: url) : nil)
            }
        }
        return tree
    }

    func allRows() throws -> [IndexedScreenshot] {
        try ProcessingStatus.allCases.flatMap { try index.entries(withStatus: $0, limit: Int.max) }
    }
}
