import XCTest
#if canImport(Glibc)
import Glibc
#elseif canImport(Darwin)
import Darwin
#endif
@testable import ShotkeeperCore

/// Clean-up ticket 09, design §8 "Can't move back": the error toasts and the "Moved back" sublines, and how each
/// `UndoError` of a trash record maps to a reason.
final class MoveBackTextTests: XCTestCase {
    let batch = UUID()

    func record(_ name: String, in folder: String = "Desktop") -> UndoRecord {
        UndoRecord(kind: .trash, timestamp: Date(), from: "/Users/ann/\(folder)/\(name).png",
                   to: "/Users/ann/.Trash/\(name).png", batch: batch)
    }

    func failure(_ name: String, _ reason: MoveBackFailure, in folder: String = "Desktop") -> UndoFailure {
        UndoFailure(record: record(name, in: folder), reason: reason)
    }

    func testReasonsFromUndoErrors() {
        XCTAssertEqual(MoveBackFailure(UndoError.fileNotAtDestination("/t")), .noLongerInTrash)
        XCTAssertEqual(MoveBackFailure(UndoError.originalPathOccupied("/f")), .nameTaken)
        XCTAssertEqual(MoveBackFailure(UndoError.folderGone("/f")), .folderGone)
        XCTAssertEqual(MoveBackFailure(UndoError.cannotMoveBack("/f", errno: EPERM)), .cantReachTrash)
        XCTAssertEqual(MoveBackFailure(UndoError.cannotMoveBack("/f", errno: EACCES)), .cantReachTrash)
        XCTAssertEqual(MoveBackFailure(UndoError.cannotMoveBack("/f", errno: EXDEV)), .otherDisk)
        XCTAssertEqual(MoveBackFailure(UndoError.cannotMoveBack("/f", errno: EIO)), .other(errno: EIO))
        XCTAssertEqual(MoveBackFailure(UndoError.trashUnreachable("/t", errno: ENOENT)), .cantReachTrash)
        XCTAssertEqual(MoveBackFailure(UndoError.alreadyBack("/f")), .alreadyBack)
        XCTAssertNil(MoveBackFailure(UndoError.alreadyUndone(UUID())))
        XCTAssertNil(MoveBackFailure(FileOrganizerError.sourceMissing("/x")))
    }

    /// Design §8's table, word for word.
    func testOneFile() {
        func title(_ reason: MoveBackFailure, in folder: String = "Desktop") -> String {
            MoveBackText.errorToast([failure("Invoice from Acme", reason, in: folder)]).title
        }
        XCTAssertEqual(title(.noLongerInTrash),
                       "Can't move “Invoice from Acme” back. It's no longer in the Trash; the Trash may have been emptied.")
        XCTAssertEqual(title(.nameTaken), "Can't move “Invoice from Acme” back. A file named “Invoice from Acme.png” is "
                       + "already in “Desktop”. The screenshot is still in the Trash.")
        XCTAssertEqual(title(.folderGone, in: "Receipts"), "Can't move “Invoice from Acme” back. The folder “Receipts” "
                       + "no longer exists. The screenshot is still in the Trash.")
        XCTAssertEqual(title(.cantReachTrash),
                       "Can't reach the Trash to move “Invoice from Acme” back. Nothing changed. Undo is still in the menu.")
        XCTAssertEqual(title(.otherDisk), "Can't move “Invoice from Acme” back. It's on another disk than its folder. "
                       + "The screenshot is still in the Trash.")
    }

    func testRevealInFinderOnlyForFilesStillInTheTrash() {
        for reason in [MoveBackFailure.nameTaken, .folderGone, .otherDisk, .other(errno: EIO)] {
            let toast = MoveBackText.errorToast([failure("A", reason)])
            XCTAssertEqual(toast.action, .moveBack)
            XCTAssertEqual(toast.revealTitle, "Reveal in Finder", "\(reason)")
            XCTAssertEqual(toast.revealPaths, ["/Users/ann/.Trash/A.png"])
            XCTAssertNil(toast.fixTitle)
        }
        for reason in [MoveBackFailure.noLongerInTrash, .cantReachTrash] {
            let toast = MoveBackText.errorToast([failure("A", reason)])
            XCTAssertNil(toast.revealTitle, "\(reason): nothing Finder can show")
        }
        XCTAssertGreaterThan(MoveBackText.errorToast([failure("A", .nameTaken)]).titleLineLimit, 3)
        XCTAssertEqual(ErrorToast(.undo, UserFacingProblem(message: "x")).titleLineLimit, 3)
        XCTAssertNil(ErrorToast(.undo, UserFacingProblem(message: "x")).revealTitle)
    }

    func testABatch() {
        let emptied = (1...12).map { failure("s\($0)", .noLongerInTrash) }
        XCTAssertEqual(MoveBackText.errorToast(emptied).title,
                       "Can't move the 12 screenshots back. They're no longer in the Trash; the Trash may have been emptied.")
        XCTAssertEqual(MoveBackText.errorToast(emptied).revealPaths, [])
        let blocked = (1...3).map { failure("s\($0)", .cantReachTrash) }
        XCTAssertEqual(MoveBackText.errorToast(blocked).title,
                       "Can't reach the Trash to move the 3 screenshots back. Nothing changed. Undo is still in the menu.")
        let taken = (1...2).map { failure("s\($0)", .nameTaken) }
        XCTAssertEqual(MoveBackText.errorToast(taken).title, "Can't move the 2 screenshots back. Files with their names "
                       + "are already in their folders. The screenshots are still in the Trash.")
        XCTAssertEqual(MoveBackText.errorToast(taken).revealPaths.count, 2)

        let mixed = [failure("a", .noLongerInTrash), failure("b", .nameTaken), failure("c", .nameTaken),
                     failure("d", .other(errno: EIO)), failure("e", .other(errno: EBUSY))]
        let toast = MoveBackText.errorToast(mixed)
        XCTAssertEqual(toast.title, "Can't move the 5 screenshots back: one is no longer in the Trash, 2 names are taken, "
                       + "2 hit an error. Any still in the Trash stay there.")
        XCTAssertEqual(toast.revealPaths, ["b", "c", "d", "e"].map { "/Users/ann/.Trash/\($0).png" })
    }

    /// A failure without a reason (undone meanwhile): the general line.
    func testAnUnknownReasonFallsBackToTheGeneralLine() {
        let unknown = [UndoFailure(record: record("a"), reason: nil)]
        XCTAssertEqual(MoveBackText.errorToast(unknown).title,
                       "Could not undo: none could be moved back; any still in the Trash stay there")
        XCTAssertNil(MoveBackText.partialSubline(unknown))
    }

    func testTheMovedBackSubline() {
        let back = (1...10).map { record("s\($0)") }
        func subline(_ failures: [UndoFailure]) -> String {
            RestoredToast(restored: back, failedCount: failures.count, backInSearch: 10, failures: failures).subline
        }
        XCTAssertEqual(subline([failure("x", .noLongerInTrash), failure("y", .noLongerInTrash)]),
                       "2 couldn't be moved back: no longer in the Trash.")
        XCTAssertEqual(subline([failure("x", .noLongerInTrash), failure("y", .nameTaken)]),
                       "2 couldn't be moved back: one is no longer in the Trash, one's name is taken.")
        XCTAssertEqual(subline([failure("x", .nameTaken)]), "1 couldn't be moved back: its name is taken.")
        XCTAssertEqual(subline([failure("x", .folderGone), failure("y", .folderGone)]),
                       "2 couldn't be moved back: their folders no longer exist.")
        XCTAssertEqual(subline([failure("x", .cantReachTrash), failure("y", .folderGone), failure("z", .otherDisk)]),
                       "3 couldn't be moved back: one's folder no longer exists, one can't be reached in the Trash, "
                       + "one is on another disk.")
        XCTAssertEqual(subline([failure("x", .alreadyBack)]), "1 was already back.")
        XCTAssertEqual(subline([failure("x", .alreadyBack), failure("y", .alreadyBack), failure("z", .nameTaken)]),
                       "1 couldn't be moved back: its name is taken. 2 were already back.")
        XCTAssertEqual(RestoredToast(restored: back, failedCount: 2, backInSearch: 10).subline,
                       "2 couldn't be moved back; any still in the Trash stay there.", "no reasons known: the general line")
    }

    /// Put back by hand before the Undo (review of PR 63): not an error about the Trash.
    func testAlreadyBack() {
        XCTAssertEqual(MoveBackText.errorToast([failure("Invoice", .alreadyBack, in: "Receipts")]).title,
                       "“Invoice” is already back in “Receipts”.")
        let all = (1...3).map { failure("s\($0)", .alreadyBack) }
        XCTAssertEqual(MoveBackText.errorToast(all).title, "The 3 screenshots are already back in their folders.")
        XCTAssertEqual(MoveBackText.errorToast([failure("a", .alreadyBack), failure("b", .nameTaken)]).title,
                       "Can't move the 2 screenshots back: one's name is taken, one is already back. "
                       + "Any still in the Trash stay there.")
        XCTAssertEqual(MoveBackText.errorToast(all).revealPaths, [])
    }

    func testUserFacingUndoMessages() {
        XCTAssertEqual(UserFacingError.message(for: UndoError.trashUnreachable("/t", errno: ENOENT)),
                       "Shotkeeper can't reach the Trash on its disk; nothing changed")
        XCTAssertEqual(UserFacingError.message(for: UndoError.alreadyBack("/f")), "it's already back in its folder")
        XCTAssertEqual(UserFacingError.message(for: UndoError.folderGone("/f")),
                       "its folder no longer exists, so it's still in the Trash")
        XCTAssertEqual(UserFacingError.message(for: UndoError.cannotMoveBack("/f", errno: EPERM)),
                       "Shotkeeper can't reach the Trash; nothing changed")
    }
}
