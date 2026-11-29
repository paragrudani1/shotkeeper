import XCTest
#if canImport(Glibc)
import Glibc
#elseif canImport(Darwin)
import Darwin
#endif
@testable import ShotkeeperCore

final class UndoLogTests: XCTestCase {
    var dir: TempDir!
    var logURL: URL!
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    override func setUpWithError() throws {
        dir = try TempDir()
        logURL = dir.url.appendingPathComponent("state/undo.jsonl")
    }

    override func tearDown() { dir = nil }

    /// Renames `name` to `newName` and logs it.
    private func renamed(_ name: String, to newName: String, log: UndoLog) throws -> (from: URL, to: URL, record: UndoRecord) {
        let from = try dir.file(name, contents: name)
        let to = try FileOrganizer().organize(from, stem: newName, into: nil)
        return (from, to, try log.append(from: from, to: to, at: t0))
    }

    func testUndoLastMovesBack() throws {
        let log = UndoLog(fileURL: logURL)
        let move = try renamed("Screenshot.png", to: "Invoice", log: log)
        XCTAssertEqual(try log.records().map(\.id), [move.record.id])
        XCTAssertEqual(try log.undoLast(), move.record)
        XCTAssertEqual(read(move.from), "Screenshot.png")
        XCTAssertFalse(FileManager.default.fileExists(atPath: move.to.path))
        XCTAssertEqual(try log.records(), [])
        XCTAssertThrowsError(try log.undoLast()) { XCTAssertEqual($0 as? UndoError, .nothingToUndo) }
    }

    func testUndoByIDAndAlreadyUndone() throws {
        let log = UndoLog(fileURL: logURL)
        let first = try renamed("A.png", to: "First", log: log)
        let second = try renamed("B.png", to: "Second", log: log)
        try log.undo(id: first.record.id)
        XCTAssertTrue(FileManager.default.fileExists(atPath: first.from.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: second.to.path))
        XCTAssertThrowsError(try log.undo(id: first.record.id)) {
            XCTAssertEqual($0 as? UndoError, .alreadyUndone(first.record.id))
        }
        XCTAssertThrowsError(try log.undo(id: UUID())) { guard case .notFound = $0 as? UndoError else { return XCTFail() } }
        XCTAssertEqual(try log.records().map(\.id), [second.record.id])
    }

    func testRefusesWhenOriginalPathOccupied() throws {
        let log = UndoLog(fileURL: logURL)
        let move = try renamed("Screenshot.png", to: "Invoice", log: log)
        try Data("newer".utf8).write(to: move.from)
        XCTAssertThrowsError(try log.undoLast()) {
            XCTAssertEqual($0 as? UndoError, .originalPathOccupied(move.from.path))
        }
        XCTAssertEqual(read(move.from), "newer")
        XCTAssertEqual(read(move.to), "Screenshot.png")
        XCTAssertEqual(try log.records().count, 1, "still undoable later")
    }

    func testRefusesWhenFileNoLongerAtDestination() throws {
        let log = UndoLog(fileURL: logURL)
        let move = try renamed("Screenshot.png", to: "Invoice", log: log)
        let elsewhere = dir.url.appendingPathComponent("moved-by-user.png")
        try FileManager.default.moveItem(at: move.to, to: elsewhere)
        XCTAssertThrowsError(try log.undoLast()) {
            XCTAssertEqual($0 as? UndoError, .fileNotAtDestination(move.to.path))
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: elsewhere.path))
    }

    func testOlderRecordRefusesWhenALaterMoveReusedItsDestination() throws {
        // A's file was deleted by the user, then B was renamed to the same (free) name. Undoing A must not move B.
        let log = UndoLog(fileURL: logURL)
        let a = try renamed("Screenshot A.png", to: "Invoice", log: log)
        try FileManager.default.removeItem(at: a.to)
        let b = try renamed("Screenshot B.png", to: "Invoice", log: log)
        XCTAssertEqual(b.to, a.to)
        XCTAssertThrowsError(try log.undo(id: a.record.id)) {
            XCTAssertEqual($0 as? UndoError, .fileNotAtDestination(a.to.path))
        }
        XCTAssertEqual(read(b.to), "Screenshot B.png")
        XCTAssertFalse(FileManager.default.fileExists(atPath: a.from.path))
        XCTAssertEqual(try log.undoLast(), b.record)
        XCTAssertEqual(read(b.from), "Screenshot B.png")
    }

    func testSurvivesRestart() throws {
        let move = try renamed("Screenshot.png", to: "Invoice", log: UndoLog(fileURL: logURL))
        let reopened = UndoLog(fileURL: logURL)
        XCTAssertEqual(try reopened.records(), [move.record])
        try reopened.undoLast()
        XCTAssertEqual(try UndoLog(fileURL: logURL).records(), [])
    }

    func testToleratesTruncatedLastLine() throws {
        let log = UndoLog(fileURL: logURL)
        let move = try renamed("Screenshot.png", to: "Invoice", log: log)
        let handle = try FileHandle(forWritingTo: logURL)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(#"{"kind":"move","id":"6F1"#.utf8))  // crash mid-write
        try handle.close()
        XCTAssertEqual(try log.records(), [move.record])
        let next = try renamed("Other.png", to: "Second", log: log)
        XCTAssertEqual(try UndoLog(fileURL: logURL).records(), [move.record, next.record])
        XCTAssertEqual(try log.undoLast(), next.record)
    }

    func testMissingLogFileIsEmpty() throws {
        XCTAssertEqual(try UndoLog(fileURL: logURL).records(), [])
    }

    func testABatchSurvivesRestartAndOldLinesWithoutOneStillRead() throws {
        let old = #"{"from":"/d/a.png","id":"6F1A0D8E-35A2-4C8B-9C55-8D3E5A1B7C01","kind":"move","timestamp":"2026-11-21T10:00:00Z","to":"/d/b.png"}"#
        try FileManager.default.createDirectory(at: logURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data((old + "\n").utf8).write(to: logURL)
        let batch = UUID()
        let from = try dir.file("Screenshot.png")
        let to = try FileOrganizer().organize(from, stem: nil, into: dir.url.appendingPathComponent("Receipts"))
        let record = try UndoLog(fileURL: logURL).append(from: from, to: to, at: t0, batch: batch)

        XCTAssertEqual(try UndoLog(fileURL: logURL).records().map(\.batch), [nil, batch])
        XCTAssertEqual(try UndoLog(fileURL: logURL).records().last, record)
    }

    func testUndoingSeveralIdsKeepsGoingAfterAFailure() throws {
        let log = UndoLog(fileURL: logURL)
        let a = try renamed("Screenshot A.png", to: "Invoice A", log: log)
        let b = try renamed("Screenshot B.png", to: "Invoice B", log: log)
        try dir.file("Screenshot A.png", contents: "someone else's")   // A's old name is taken now

        let result = try log.undo(ids: [b.record.id, a.record.id, UUID()])

        XCTAssertEqual(result.restored, [b.record])
        XCTAssertEqual(result.failed.count, 2)
        XCTAssertEqual(read(a.to), "Screenshot A.png", "not moved over the other file")
        XCTAssertEqual(read(b.from), "Screenshot B.png")
        XCTAssertEqual(try UndoLog(fileURL: logURL).records(), [a.record], "B's undo line was written")
    }

    /// The final flush of a batch undo fails after the files are back: they are still reported as restored (the
    /// index must follow them), and the problem comes back separately (review of PR #41).
    func testABatchUndoWhoseFlushFailsStillReportsTheRestoredFiles() throws {
        let failing = Locked(false)
        let log = UndoLog(fileURL: logURL, organizer: FileOrganizer()) { handle in
            if failing.get { throw CocoaError(.fileWriteUnknown) }
            try handle.synchronize()
        }
        let a = try renamed("Screenshot A.png", to: "Invoice A", log: log)
        let b = try renamed("Screenshot B.png", to: "Invoice B", log: log)
        failing.set(true)

        let result = try log.undo(ids: [b.record.id, a.record.id])

        XCTAssertEqual(result.restored, [b.record, a.record])
        XCTAssertEqual(result.failed, [])
        XCTAssertNotNil(result.logError)
        XCTAssertEqual(read(a.from), "Screenshot A.png")
        XCTAssertEqual(read(b.from), "Screenshot B.png")
        XCTAssertEqual(try UndoLog(fileURL: logURL).records(), [], "the undo lines were written, only not flushed")
    }

    // MARK: Kinds, batches and gone lines (clean-up ticket 03)

    /// Lines exactly as 0.3.0 wrote them (a move without a batch, an undo, a sort run's move with a batch), plus a line
    /// without a kind: they still read as moves, the undone one stays hidden, and the old record can still be undone.
    func testLinesWrittenBy030StillReadAsMoves() throws {
        let from = dir.url.appendingPathComponent("Screenshot 1.png").standardizedFileURL.path
        let to = try dir.file("Invoice.png", contents: "Screenshot 1.png").standardizedFileURL.path
        let lines = [
            #"{"from":"/d/a.png","id":"6F1A0D8E-35A2-4C8B-9C55-8D3E5A1B7C01","kind":"move","timestamp":"2026-11-21T10:00:00Z","to":"/d/b.png"}"#,
            #"{"id":"6F1A0D8E-35A2-4C8B-9C55-8D3E5A1B7C01","kind":"undo","timestamp":"2026-11-21T10:01:00Z"}"#,
            #"{"from":"\#(from)","id":"6F1A0D8E-35A2-4C8B-9C55-8D3E5A1B7C02","kind":"move","timestamp":"2026-11-21T10:02:00Z","to":"\#(to)"}"#,
            #"{"from":"/d/c.png","id":"6F1A0D8E-35A2-4C8B-9C55-8D3E5A1B7C03","timestamp":"2026-11-21T10:03:00Z","to":"/d/e.png"}"#,
            #"{"batch":"0B5C1E2D-7A3F-4E61-9D08-2C4B6A8E1F04","from":"/d/f.png","id":"6F1A0D8E-35A2-4C8B-9C55-8D3E5A1B7C04","kind":"move","timestamp":"2026-11-21T10:04:00Z","to":"/d/Receipts/f.png"}"#,
        ]
        try FileManager.default.createDirectory(at: logURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: logURL)
        let log = UndoLog(fileURL: logURL)

        let records = try log.records()
        XCTAssertEqual(records.map { $0.id.uuidString.suffix(2) }, ["02", "03", "04"])
        XCTAssertEqual(records.map(\.kind), [.move, .move, .move])
        XCTAssertEqual(records.map(\.batch), [nil, nil, UUID(uuidString: "0B5C1E2D-7A3F-4E61-9D08-2C4B6A8E1F04")])

        let restored = try log.undo(id: records[0].id)
        XCTAssertEqual(restored.kind, .move)
        XCTAssertEqual(read(URL(fileURLWithPath: from)), "Screenshot 1.png")
    }

    /// `UndoRecord` itself decodes without a kind as a move (it is `Codable`; nothing stores it yet).
    func testAnUndoRecordEncodedWithoutAKindDecodesAsAMove() throws {
        let json = #"{"from":"/d/a.png","id":"6F1A0D8E-35A2-4C8B-9C55-8D3E5A1B7C01","timestamp":1800000000,"to":"/d/b.png"}"#
        let record = try JSONDecoder().decode(UndoRecord.self, from: Data(json.utf8))
        XCTAssertEqual(record.kind, .move)
        XCTAssertNil(record.batch)
        let trash = UndoRecord(kind: .trash, timestamp: t0, from: "/d/a.png", to: "/t/a.png", batch: UUID())
        XCTAssertEqual(try JSONDecoder().decode(UndoRecord.self, from: JSONEncoder().encode(trash)), trash)
    }

    /// A move to a stand-in Trash folder, logged with `appendTrash`.
    private func trashed(_ name: String, log: UndoLog, batch: UUID?) throws -> (from: URL, to: URL, record: UndoRecord) {
        let from = try dir.file(name, contents: name).standardizedFileURL
        let to = dir.url.appendingPathComponent("Trash/\(name)").standardizedFileURL
        try FileOrganizer().move(from, to: to)
        return (from, to, try log.appendTrash(from: from, to: to, at: t0, batch: batch))
    }

    func testATrashRecordRoundTripsAndIsUndoneByTheRenameBackFromTheTrash() throws {
        let batch = UUID()
        let move = try trashed("Invoice.png", log: UndoLog(fileURL: logURL), batch: batch)

        let line = try XCTUnwrap(String(decoding: try Data(contentsOf: logURL), as: UTF8.self)
            .split(separator: "\n").last)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
        XCTAssertEqual(Set(object.keys), ["kind", "id", "timestamp", "from", "to", "batch"])
        XCTAssertEqual(object["kind"] as? String, "trash")
        XCTAssertEqual(object["batch"] as? String, batch.uuidString)

        let log = UndoLog(fileURL: logURL)   // after a restart
        XCTAssertEqual(try log.records(), [move.record])
        XCTAssertEqual(move.record.kind, .trash)
        XCTAssertEqual(move.record.from, move.from.path)
        XCTAssertEqual(move.record.to, move.to.path)

        try Data("someone else's".utf8).write(to: move.from)   // its place is taken: nothing is replaced
        XCTAssertThrowsError(try log.undo(id: move.record.id)) {
            XCTAssertEqual($0 as? UndoError, .originalPathOccupied(move.from.path))
        }
        XCTAssertEqual(read(move.from), "someone else's")
        XCTAssertEqual(read(move.to), "Invoice.png", "still in the Trash")
        XCTAssertEqual(try log.records(), [move.record], "still undoable")

        try FileManager.default.removeItem(at: move.from)   // the test's own file
        let otherVolume = UndoLog(fileURL: logURL, organizer: FileOrganizer(renameNoReplace: { _, _ in EXDEV }))
        XCTAssertThrowsError(try otherVolume.undo(id: move.record.id)) {
            XCTAssertEqual($0 as? UndoError, .cannotMoveBack(move.from.path, errno: EXDEV))
        }
        XCTAssertEqual(read(move.to), "Invoice.png", "EXDEV: reported, still in the Trash, nothing copied")
        XCTAssertFalse(FileManager.default.fileExists(atPath: move.from.path))
        XCTAssertEqual(try log.records(), [move.record], "still undoable")
        XCTAssertEqual(try log.undo(id: move.record.id), move.record)
        XCTAssertEqual(read(move.from), "Invoice.png")
        XCTAssertFalse(FileManager.default.fileExists(atPath: move.to.path))
        XCTAssertEqual(try log.records(), [])
    }

    /// A trash record's undo never recreates the folder the file came from (research §3): the file stays in the Trash.
    func testUndoingATrashRecordNeverRecreatesItsFolder() throws {
        let log = UndoLog(fileURL: logURL)
        let folder = dir.url.appendingPathComponent("Receipts", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let from = folder.appendingPathComponent("Invoice.png").standardizedFileURL
        try Data("img".utf8).write(to: from)
        let to = dir.url.appendingPathComponent("Trash/Invoice.png").standardizedFileURL
        try FileOrganizer().move(from, to: to)
        let record = try log.appendTrash(from: from, to: to, at: t0)
        try FileManager.default.removeItem(at: folder)

        XCTAssertThrowsError(try log.undo(id: record.id)) {
            XCTAssertEqual($0 as? UndoError, .folderGone(from.path))
        }
        XCTAssertEqual(try log.undo(ids: [record.id]).failed, [record.id])
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
        XCTAssertEqual(read(to), "img")
        XCTAssertEqual(try log.records(), [record])
    }

    func testRecordsOfOneRunShareTheirBatch() throws {
        let log = UndoLog(fileURL: logURL)
        let sort = UUID(), cleanUp = UUID()
        let single = try renamed("A.png", to: "Single", log: log)
        let unsorted = try dir.file("B.png")
        let sorted = try FileOrganizer().organize(unsorted, stem: nil, into: dir.url.appendingPathComponent("Receipts"))
        _ = try log.append(from: unsorted, to: sorted, at: t0, batch: sort)
        let first = try trashed("C.png", log: log, batch: cleanUp)
        let second = try trashed("D.png", log: log, batch: cleanUp)

        let records = try UndoLog(fileURL: logURL).records()
        XCTAssertEqual(records.map(\.batch), [nil, sort, cleanUp, cleanUp])
        XCTAssertEqual(records.map(\.kind), [.move, .move, .trash, .trash])
        XCTAssertEqual(records.filter { $0.batch == cleanUp }.map(\.id), [first.record.id, second.record.id])
        XCTAssertEqual(records.first?.id, single.record.id)
        XCTAssertEqual(try log.undo(ids: [second.record.id, first.record.id]).restored.map(\.id),
                       [second.record.id, first.record.id])
        XCTAssertEqual(read(first.from), "C.png")
        XCTAssertEqual(read(second.from), "D.png")
    }

    func testAGoneLineHidesItsRecordAndNothingMoves() throws {
        let log = UndoLog(fileURL: logURL)
        let earlier = try renamed("Screenshot.png", to: "Invoice", log: log)
        let gone = try trashed("Chat.png", log: log, batch: UUID())
        try log.markGone(id: gone.record.id, at: t0)

        XCTAssertEqual(try UndoLog(fileURL: logURL).records(), [earlier.record], "after a restart too")
        XCTAssertThrowsError(try log.undo(id: gone.record.id)) {
            XCTAssertEqual($0 as? UndoError, .fileNotAtDestination(gone.to.path))
        }
        XCTAssertEqual(try log.undo(ids: [gone.record.id]).failed, [gone.record.id])
        XCTAssertEqual(read(gone.to), "Chat.png", "a gone line moves nothing")
        XCTAssertFalse(FileManager.default.fileExists(atPath: gone.from.path))

        let lines = { String(decoding: try Data(contentsOf: self.logURL), as: UTF8.self).split(separator: "\n") }
        XCTAssertEqual(try lines().last, #"{"id":"\#(gone.record.id.uuidString)","kind":"gone","timestamp":"2027-01-15T08:00:00Z"}"#)
        let count = try lines().count
        try log.markGone(id: gone.record.id)   // already gone
        try log.undoLast()                     // the earlier record is the menu's target now
        try log.markGone(id: earlier.record.id)  // already undone
        XCTAssertEqual(try lines().count, count + 1, "only the undo line was added")
        XCTAssertThrowsError(try log.markGone(id: UUID())) { guard case .notFound = $0 as? UndoError else { return XCTFail() } }
        XCTAssertEqual(try log.records(), [])
    }

    /// A file put back by hand (ticket 09, review of PR 63): the gone line says so, and Undo answers `alreadyBack`
    /// while something is at the original path. One pass marks several records with one read.
    func testAGoneLineForAFilePutBackByHand() throws {
        let log = UndoLog(fileURL: logURL)
        let back = try trashed("Chat.png", log: log, batch: UUID())
        let emptied = try trashed("Other.png", log: log, batch: UUID())
        let kept = try trashed("Kept.png", log: log, batch: UUID())
        XCTAssertEqual(NoReplaceRename.rename(back.to.path, back.from.path), 0)  // put back by hand
        let marked = try log.markGone(at: t0) { record in
            switch record.id {
            case back.record.id: return .putBack
            case emptied.record.id: return .leftTrash
            default: return nil
            }
        }
        XCTAssertEqual(marked, [back.record.id, emptied.record.id])
        XCTAssertEqual(try log.records(), [kept.record])
        let lines = String(decoding: try Data(contentsOf: logURL), as: UTF8.self).split(separator: "\n")
        XCTAssertEqual(lines.suffix(2).first,
                       #"{"back":true,"id":"\#(back.record.id.uuidString)","kind":"gone","timestamp":"2027-01-15T08:00:00Z"}"#)
        XCTAssertThrowsError(try log.undo(id: back.record.id)) {
            XCTAssertEqual($0 as? UndoError, .alreadyBack(back.from.path))
        }
        XCTAssertThrowsError(try log.undo(id: emptied.record.id)) {
            XCTAssertEqual($0 as? UndoError, .fileNotAtDestination(emptied.to.path))
        }
        XCTAssertEqual(try log.markGone(at: t0) { _ in .leftTrash }, [kept.record.id], "gone ones aren't marked again")
    }
}
