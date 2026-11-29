import XCTest
#if canImport(Glibc)
import Glibc
#elseif canImport(Darwin)
import Darwin
#endif
@testable import ShotkeeperCore

final class FileOrganizerTests: XCTestCase {
    var dir: TempDir!
    let organizer = FileOrganizer()

    override func setUpWithError() throws { dir = try TempDir() }
    override func tearDown() { dir = nil }

    func testRenameInPlaceKeepsExtension() throws {
        let source = try dir.file("Screenshot 1.PNG", contents: "img")
        let result = try organizer.organize(source, stem: "Invoice From Acme", into: nil)
        XCTAssertEqual(result.lastPathComponent, "Invoice From Acme.PNG")
        XCTAssertEqual(read(result), "img")
        XCTAssertFalse(FileManager.default.fileExists(atPath: source.path))
    }

    func testCollisionsGetSuffixesAndNeverOverwrite() throws {
        let first = try dir.file("Title.png", contents: "one")
        let second = try dir.file("Title 2.png", contents: "two")
        let source = try dir.file("Screenshot.png", contents: "new")
        let result = try organizer.organize(source, stem: "Title", into: nil)
        XCTAssertEqual(result.lastPathComponent, "Title 3.png")
        XCTAssertEqual(read(first), "one")
        XCTAssertEqual(read(second), "two")
        XCTAssertEqual(read(result), "new")
        XCTAssertEqual(try dir.names(), ["Title 2.png", "Title 3.png", "Title.png"])
    }

    func testAlreadyNamedIsNoOp() throws {
        let source = try dir.file("Title.png")
        XCTAssertEqual(try organizer.organize(source, stem: "Title", into: nil), source.standardizedFileURL)
        XCTAssertEqual(try organizer.organize(source, stem: nil, into: nil), source.standardizedFileURL)
        // "Title 2.png" with stem "Title" while "Title.png" exists: already the right collision name.
        let second = try dir.file("Title 2.png")
        XCTAssertEqual(try organizer.organize(second, stem: "Title", into: nil), second.standardizedFileURL)
    }

    func testMoveIntoFolderCreatesIt() throws {
        let source = try dir.file("Screenshot.png", contents: "img")
        let target = dir.url.appendingPathComponent("Organized/2026", isDirectory: true)
        let result = try organizer.organize(source, stem: "Receipt", into: target)
        XCTAssertEqual(result.path, target.appendingPathComponent("Receipt.png").path)
        XCTAssertEqual(read(result), "img")
        XCTAssertFalse(FileManager.default.fileExists(atPath: source.path))
    }

    func testMoveKeepingName() throws {
        let source = try dir.file("Screenshot.png", contents: "img")
        try dir.file("Screenshot.png", contents: "other", in: "Organized")
        let result = try organizer.organize(source, stem: nil, into: dir.url.appendingPathComponent("Organized"))
        XCTAssertEqual(result.lastPathComponent, "Screenshot 2.png")
        XCTAssertEqual(read(dir.url.appendingPathComponent("Organized/Screenshot.png")), "other")
    }

    func testCrossVolumeMoveCopiesVerifiesThenRemovesSource() throws {
        let source = try dir.file("Screenshot.png", contents: String(repeating: "x", count: 10_000))
        try dir.file("Receipt.png", contents: "existing", in: "Other")
        let sourcePath = source.standardizedFileURL.path
        let crossVolume = FileOrganizer(renameNoReplace: { from, to in
            from == sourcePath ? EXDEV : NoReplaceRename.rename(from, to)
        })
        let result = try crossVolume.organize(source, stem: "Receipt", into: dir.url.appendingPathComponent("Other"))
        XCTAssertEqual(result.lastPathComponent, "Receipt 2.png")
        XCTAssertEqual(read(result)?.count, 10_000)
        XCTAssertEqual(read(dir.url.appendingPathComponent("Other/Receipt.png")), "existing")
        XCTAssertFalse(FileManager.default.fileExists(atPath: source.path))
        XCTAssertEqual(try dir.names(in: "Other"), ["Receipt 2.png", "Receipt.png"], "no temp files left")
    }

    func testCrossVolumeFailureKeepsSource() throws {
        let source = try dir.file("Screenshot.png", contents: "img")
        let sourcePath = source.standardizedFileURL.path
        let failing = FileOrganizer(renameNoReplace: { from, _ in from == sourcePath ? EXDEV : EACCES })
        XCTAssertThrowsError(try failing.organize(source, stem: "Receipt", into: dir.url.appendingPathComponent("Other")))
        XCTAssertEqual(read(source), "img")
        XCTAssertEqual(try dir.names(in: "Other"), [], "temp copy cleaned up")
    }

    func testInvalidStemsAreRejectedNotFixed() throws {
        let source = try dir.file("Screenshot.png")
        for stem in ["", "   ", "a/b", ".hidden", String(repeating: "a", count: 300)] {
            XCTAssertThrowsError(try organizer.organize(source, stem: stem, into: nil), stem) { error in
                XCTAssertEqual(error as? FileOrganizerError, .invalidStem(stem))
            }
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
    }

    func testMissingSource() {
        let missing = dir.url.appendingPathComponent("nope.png")
        XCTAssertThrowsError(try organizer.organize(missing, stem: "x", into: nil)) {
            XCTAssertEqual($0 as? FileOrganizerError, .sourceMissing(missing.path))
        }
    }

    func testTooManyCollisions() throws {
        var limited = FileOrganizer()
        limited.maxCollisionSuffix = 2
        try dir.file("T.png"); try dir.file("T 2.png")
        let source = try dir.file("S.png")
        XCTAssertThrowsError(try limited.organize(source, stem: "T", into: nil)) {
            guard case .tooManyCollisions = $0 as? FileOrganizerError else { return XCTFail("\($0)") }
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
    }

    func testExactMoveRefusesExistingDestination() throws {
        let source = try dir.file("a.png", contents: "a")
        let dest = try dir.file("b.png", contents: "b")
        XCTAssertThrowsError(try organizer.move(source, to: dest)) {
            XCTAssertEqual($0 as? FileOrganizerError, .destinationExists(dest.path))
        }
        XCTAssertEqual(read(source), "a")
        XCTAssertEqual(read(dest), "b")
    }

    func testNoReplacePrimitivesNeverReplace() throws {
        for strategy in [NoReplaceRename.rename, NoReplaceRename.linkThenUnlink, NoReplaceRename.reserveThenRename] {
            let a = try dir.file("a.png", contents: "a")
            let b = try dir.file("b.png", contents: "b")
            XCTAssertEqual(strategy(a.path, b.path), EEXIST)
            XCTAssertEqual(read(a), "a")
            XCTAssertEqual(read(b), "b")
            let c = dir.url.appendingPathComponent("c.png")
            XCTAssertEqual(strategy(a.path, c.path), 0)
            XCTAssertEqual(read(c), "a")
            XCTAssertFalse(FileManager.default.fileExists(atPath: a.path))
            try FileManager.default.removeItem(at: b)
            try FileManager.default.removeItem(at: c)
        }
    }

    // MARK: trash(_:)

    /// The fake Trash from the ticket: a no-replace move into a temp "Trash" folder, renaming on a clash
    /// ("a.png", "a 2.png", …), never replacing. The system Trash is never used in tests.
    private func fakeTrash(_ calls: Counter? = nil) throws -> (FileOrganizer, URL) {
        let trashDir = dir.url.appendingPathComponent("Trash", isDirectory: true)
        try FileManager.default.createDirectory(at: trashDir, withIntermediateDirectories: true)
        let organizer = FileOrganizer(trashPrimitive: { url in
            calls?.increment()
            for suffix in 1...99 {
                let name = FileOrganizer.filename(stem: url.deletingPathExtension().lastPathComponent,
                                                  ext: url.pathExtension, suffix: suffix)
                let target = trashDir.appendingPathComponent(name)
                let result = NoReplaceRename.rename(url.path, target.path)
                if result == 0 { return target }
                if result != EEXIST { throw POSIXError(POSIXErrorCode(rawValue: result) ?? .EIO) }
            }
            throw POSIXError(.EEXIST)
        })
        return (organizer, trashDir)
    }

    func testTrashMovesTheFileAndReturnsWhereItWent() throws {
        let (organizer, trashDir) = try fakeTrash()
        let source = try dir.file("a.png", contents: "one")
        let result = try organizer.trash(source)
        XCTAssertEqual(result.path, trashDir.appendingPathComponent("a.png").path)
        XCTAssertEqual(read(result), "one")
        XCTAssertFalse(FileManager.default.fileExists(atPath: source.path))
    }

    func testTrashClashRenamesAndNeverReplaces() throws {
        let (organizer, _) = try fakeTrash()
        let first = try organizer.trash(try dir.file("a.png", contents: "one"))
        let second = try organizer.trash(try dir.file("a.png", contents: "two"))
        XCTAssertNotEqual(first, second)
        XCTAssertEqual(second.lastPathComponent, "a 2.png", "the returned URL is the only way to find it")
        XCTAssertEqual(read(first), "one")
        XCTAssertEqual(read(second), "two")
        XCTAssertEqual(try dir.names(in: "Trash"), ["a 2.png", "a.png"])
    }

    func testTrashErrorsLeaveTheFileInPlace() throws {
        let cocoa = NSCocoaErrorDomain
        let cases: [(any Error, TrashFailure, String)] = [
            (CocoaError(.fileWriteNoPermission), .permission, "\(cocoa) 513"),
            (CocoaError(.fileReadNoPermission), .permission, "\(cocoa) 257"),
            (NSError(domain: NSPOSIXErrorDomain, code: Int(EPERM)), .permission, "\(NSPOSIXErrorDomain) \(EPERM)"),
            (NSError(domain: cocoa, code: CocoaError.Code.fileWriteUnknown.rawValue,
                     userInfo: [NSUnderlyingErrorKey: NSError(domain: NSPOSIXErrorDomain, code: Int(EACCES))]), .permission,
             "\(cocoa) 512 / \(NSPOSIXErrorDomain) \(EACCES)"),
            (CocoaError(.featureUnsupported), .noTrashOnVolume, "\(cocoa) 3328"),
            (TrashFailure.noTrashOnVolume, .noTrashOnVolume, FileOrganizer.errorCode(TrashFailure.noTrashOnVolume)),
            (NSError(domain: "SomeDomain", code: 7, userInfo: [NSLocalizedDescriptionKey: "/Users/me/a.png failed"]),
             .other("SomeDomain 7"), "SomeDomain 7"),
        ]
        for (thrown, reason, code) in cases {
            let source = try dir.file("a.png", contents: "img")
            let failing = FileOrganizer(trashPrimitive: { _ in throw thrown })
            XCTAssertThrowsError(try failing.trash(source), "\(thrown)") {
                XCTAssertEqual($0 as? FileOrganizerError, .trashFailed(path: source.path, reason: reason, code: code),
                               "the code is the domain and number, never the message")
            }
            XCTAssertEqual(read(source), "img", "never deleted, never moved")
        }
        XCTAssertEqual(try dir.names(), ["a.png"])
    }

    func testTrashPassesOrganizerErrorsThrough() throws {
        let source = try dir.file("a.png", contents: "img")
        let failing = FileOrganizer(trashPrimitive: { url in throw FileOrganizerError.io(operation: "trash", path: url.path, errno: EIO) })
        XCTAssertThrowsError(try failing.trash(source)) {
            XCTAssertEqual($0 as? FileOrganizerError, .io(operation: "trash", path: source.path, errno: EIO))
        }
        XCTAssertEqual(read(source), "img")
    }

    func testTrashSuccessWithoutLocationThrows() throws {
        let source = try dir.file("a.png", contents: "img")
        let moved = dir.url.appendingPathComponent("Elsewhere.png")
        let silent = FileOrganizer(trashPrimitive: { url in
            XCTAssertEqual(NoReplaceRename.rename(url.path, moved.path), 0)
            return nil
        })
        XCTAssertThrowsError(try silent.trash(source)) {
            XCTAssertEqual($0 as? FileOrganizerError, .trashedWithoutLocation(source.path))
        }
        XCTAssertEqual(read(moved), "img", "the item was moved, not deleted")
    }

    func testTrashMissingSourceNeverCallsThePrimitive() throws {
        let calls = Counter()
        let (organizer, _) = try fakeTrash(calls)
        let missing = dir.url.appendingPathComponent("gone.png")
        XCTAssertThrowsError(try organizer.trash(missing)) {
            XCTAssertEqual($0 as? FileOrganizerError, .sourceMissing(missing.path))
        }
        XCTAssertEqual(calls.value, 0)
    }

    /// `lstat`, not `fileExists` (final review of PR 65, N4): a dangling symbolic link is there, and the primitive
    /// gets it (it moves the link, which the run's scope check refuses earlier); `fileExists` follows the link and
    /// said "missing".
    func testTrashChecksTheSourceWithLstat() throws {
        let calls = Counter()
        let (organizer, trashDir) = try fakeTrash(calls)
        let link = dir.url.appendingPathComponent("link.png")
        try FileManager.default.createSymbolicLink(atPath: link.path, withDestinationPath: dir.url.appendingPathComponent("nowhere.png").path)
        XCTAssertFalse(FileManager.default.fileExists(atPath: link.path))
        let result = try organizer.trash(link)
        XCTAssertEqual(calls.value, 1)
        XCTAssertEqual(result.path, trashDir.appendingPathComponent("link.png").path)
    }

    // MARK: putBackFromTrash(_:to:)

    func testPutBackFromTrashRenamesStraightBack() throws {
        let trashed = try dir.file("a 2.png", contents: "img", in: "Trash")
        let original = dir.url.appendingPathComponent("Desktop/a.png")
        try FileManager.default.createDirectory(at: original.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileOrganizer().putBackFromTrash(trashed, to: original)
        XCTAssertEqual(read(original), "img")
        XCTAssertFalse(FileManager.default.fileExists(atPath: trashed.path))
    }

    func testPutBackFromTrashNeverReplacesNeverMakesFoldersNeverCopies() throws {
        let trashed = try dir.file("a.png", contents: "img", in: "Trash")
        let taken = try dir.file("a.png", contents: "other", in: "Desktop")
        XCTAssertThrowsError(try FileOrganizer().putBackFromTrash(trashed, to: taken)) {
            XCTAssertEqual($0 as? FileOrganizerError, .destinationExists(taken.path))
        }
        XCTAssertEqual(read(taken), "other")

        let goneFolder = dir.url.appendingPathComponent("Receipts/a.png")
        XCTAssertThrowsError(try FileOrganizer().putBackFromTrash(trashed, to: goneFolder)) {
            XCTAssertEqual($0 as? FileOrganizerError, .io(operation: "rename", path: goneFolder.path, errno: ENOENT))
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: goneFolder.deletingLastPathComponent().path),
                       "Undo never recreates a folder the user deleted")

        let otherVolume = FileOrganizer(renameNoReplace: { _, _ in EXDEV })
        XCTAssertThrowsError(try otherVolume.putBackFromTrash(trashed, to: dir.url.appendingPathComponent("b.png"))) {
            XCTAssertEqual($0 as? FileOrganizerError,
                           .io(operation: "rename", path: dir.url.appendingPathComponent("b.png").path, errno: EXDEV))
        }
        XCTAssertEqual(read(trashed), "img", "EXDEV: reported, the file stays in the Trash, nothing copied")
        XCTAssertEqual(try dir.names().sorted(), ["Desktop", "Trash"])

        let missing = dir.url.appendingPathComponent("Trash/gone.png")
        XCTAssertThrowsError(try FileOrganizer().putBackFromTrash(missing, to: dir.url.appendingPathComponent("c.png"))) {
            XCTAssertEqual($0 as? FileOrganizerError, .sourceMissing(missing.path))
        }
    }

    /// Research §3's order with the `lstat` seam (clean-up ticket 09): `ENOENT` on the source means gone; `EPERM`
    /// there is "can't check", never gone; a missing folder comes before the name and the rename.
    func testPutBackFromTrashChecksInTheResearchOrder() throws {
        let trashed = try dir.file("a.png", contents: "img", in: "Trash")
        let renames = Locked(0)
        func organizer(blocking prefix: String) -> FileOrganizer {
            FileOrganizer(renameNoReplace: { from, to in
                renames.mutate { $0 += 1 }
                return NoReplaceRename.rename(from, to)
            }, trashPrimitive: { _ in nil }, lstat: { path in
                path.hasPrefix(prefix) ? EPERM : FileOrganizer.lstatErrno(path)
            })
        }
        let original = dir.url.appendingPathComponent("Desktop/a.png")
        XCTAssertThrowsError(try organizer(blocking: trashed.deletingLastPathComponent().path)
            .putBackFromTrash(trashed, to: original)) {
            XCTAssertEqual($0 as? FileOrganizerError, .io(operation: "lstat", path: trashed.path, errno: EPERM))
        }
        let missing = dir.url.appendingPathComponent("Trash/gone.png")
        XCTAssertThrowsError(try organizer(blocking: "/nowhere").putBackFromTrash(missing, to: original)) {
            XCTAssertEqual($0 as? FileOrganizerError, .sourceMissing(missing.path), "source first, though the folder is gone too")
        }
        XCTAssertThrowsError(try organizer(blocking: "/nowhere").putBackFromTrash(trashed, to: original)) {
            XCTAssertEqual($0 as? FileOrganizerError, .io(operation: "rename", path: original.path, errno: ENOENT))
        }
        XCTAssertEqual(renames.get, 0, "decided by lstat alone, nothing renamed")
        XCTAssertEqual(read(trashed), "img")
        XCTAssertEqual(FileOrganizer.lstatErrno(trashed.path), 0)
        XCTAssertEqual(FileOrganizer.lstatErrno(missing.path), ENOENT)
    }

    #if !canImport(Darwin)
    /// Linux only: the default primitive has no Trash to use, so it throws and touches nothing. On macOS the default
    /// is the real Trash call and no test calls it.
    func testLinuxDefaultHasNoTrash() throws {
        let source = try dir.file("a.png", contents: "img")
        XCTAssertThrowsError(try FileOrganizer().trash(source)) {
            guard case .trashFailed(source.path, .noTrashOnVolume, _)? = $0 as? FileOrganizerError else {
                return XCTFail("\($0)")
            }
        }
        XCTAssertEqual(read(source), "img")
    }
    #endif
}

/// Thread-safe call counter for `@Sendable` fakes.
private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var value: Int { lock.withLock { count } }
    func increment() { lock.withLock { count += 1 } }
}
