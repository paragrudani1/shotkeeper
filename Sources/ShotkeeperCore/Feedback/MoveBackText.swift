import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// Why Undo couldn't put one file back from the Trash (clean-up ticket 09, design §8 "Can't move back", research §3).
/// Only `noLongerInTrash` means the file is gone: its record gets a `gone` line. `alreadyBack` means it is where it
/// was. Every other case leaves the file in the Trash and the record undoable.
public enum MoveBackFailure: Equatable, Sendable {
    /// `ENOENT` on the file in the Trash: emptied (by the user, Finder's 30-day rule or iCloud), or taken out of it.
    case noLongerInTrash
    /// `EEXIST`: another file has its name in its folder. Nothing is replaced.
    case nameTaken
    /// The folder it came from no longer exists. Undo never recreates it.
    case folderGone
    /// `EPERM`/`EACCES` (e.g. TCC), or the Trash folder holding the file is missing (its disk is unmounted): the Trash
    /// can't be reached. Never taken as emptied.
    case cantReachTrash
    /// `EXDEV`: the file is on another disk than its folder. Nothing is copied.
    case otherDisk
    /// Any other errno from the rename back.
    case other(errno: Int32)
    /// It was put back by hand (Finder's Put Back, a drag) and is at its original path: nothing to do. From a record
    /// marked gone that way (`UndoError.alreadyBack`), or one the reconcile after this Undo found back in place.
    case alreadyBack

    /// The reason for an error from undoing a `.trash` record; nil for an error that isn't about the move back
    /// (already undone, unknown record).
    public init?(_ error: any Error) {
        switch error as? UndoError {
        case .fileNotAtDestination?: self = .noLongerInTrash
        case .originalPathOccupied?: self = .nameTaken
        case .folderGone?: self = .folderGone
        case .cannotMoveBack(_, let errno)? where errno == EPERM || errno == EACCES: self = .cantReachTrash
        case .cannotMoveBack(_, let errno)? where errno == EXDEV: self = .otherDisk
        case .cannotMoveBack(_, let errno)?: self = .other(errno: errno)
        case .trashUnreachable?: self = .cantReachTrash
        case .alreadyBack?: self = .alreadyBack
        default: return nil
        }
    }

    /// The file is still in the Trash, where Reveal in Finder can show it. Not for `cantReachTrash`: Finder couldn't
    /// either.
    public var canReveal: Bool {
        switch self {
        case .noLongerInTrash, .cantReachTrash, .alreadyBack: return false
        case .nameTaken, .folderGone, .otherDisk, .other: return true
        }
    }

    /// Groups the reasons for the counted sublines: every `other` errno is one group.
    fileprivate var group: Int {
        switch self {
        case .noLongerInTrash: return 0
        case .nameTaken: return 1
        case .folderGone: return 2
        case .cantReachTrash: return 3
        case .otherDisk: return 4
        case .other: return 5
        case .alreadyBack: return 6
        }
    }
}

/// One record an Undo couldn't take back, with why (`UndoBatchResult.failures`). `reason` is nil for a `.move`
/// record (wave 2's wording applies) or an error that isn't about the move back.
public struct UndoFailure: Equatable, Sendable {
    public var record: UndoRecord
    public var reason: MoveBackFailure?

    public init(record: UndoRecord, reason: MoveBackFailure?) {
        self.record = record
        self.reason = reason
    }
}

/// The "Can't move back" words (clean-up design §8): the error toast when nothing came back, and the "Moved back"
/// toast's subline when some did.
public enum MoveBackText {
    /// The error toast when no file of an Undo of `.trash` records came back. One file: design §8's sentence for its
    /// reason. Several with one reason: the same in the plural ("Can't move the 12 screenshots back. They're no longer
    /// in the Trash; the Trash may have been emptied."). Several reasons: counted. Reveal in Finder selects the files
    /// still in the Trash, except when the Trash can't be reached.
    public static func errorToast(_ failures: [UndoFailure]) -> ErrorToast {
        let reasons = failures.compactMap(\.reason)
        let reveal = failures.filter { $0.reason?.canReveal == true }.map(\.record.to)
        guard let first = reasons.first, reasons.count == failures.count else {
            return ErrorToast(.undo, UserFacingProblem(message: RestoredToast.nothingUndone(fromTrash: true)))
        }
        let message: String
        if failures.count == 1 {
            message = one(failures[0].record, first)
        } else if reasons.allSatisfy({ $0.group == first.group }) {
            message = many(failures.count, first)
        } else {
            message = "Can't move the \(MenuText.screenshots(failures.count)) back: \(counted(reasons)). "
                + "Any still in the Trash stay there."
        }
        return ErrorToast(.moveBack, UserFacingProblem(message: message), revealPaths: reveal)
    }

    /// The "Moved back" subline when some files came back and `failures` didn't: "2 couldn't be moved back: no longer
    /// in the Trash." (one reason) or "2 couldn't be moved back: one is no longer in the Trash, one's name is taken."
    /// (several, design §8). Files already back by hand are not "couldn't": "1 was already back." follows. Nil when a
    /// failure has no reason (the caller keeps the general line).
    public static func partialSubline(_ failures: [UndoFailure]) -> String? {
        let all = failures.compactMap(\.reason)
        guard all.count == failures.count, !all.isEmpty else { return nil }
        let reasons = all.filter { $0 != .alreadyBack }, back = all.count - reasons.count
        var parts: [String] = []
        if let first = reasons.first {
            let count = reasons.count
            parts.append(reasons.allSatisfy({ $0.group == first.group })
                ? "\(count) couldn't be moved back: \(shared(first, count: count))."
                : "\(count) couldn't be moved back: \(counted(reasons)).")
        }
        if back > 0 { parts.append(back == 1 ? "1 was already back." : "\(back) were already back.") }
        return parts.joined(separator: " ")
    }

    // MARK: Private

    private static func name(_ record: UndoRecord) -> String {
        "“\(URL(fileURLWithPath: record.from).deletingPathExtension().lastPathComponent)”"
    }

    private static func folder(_ record: UndoRecord) -> String {
        "“\(URL(fileURLWithPath: record.from).deletingLastPathComponent().lastPathComponent)”"
    }

    private static let stillInTrash = "The screenshot is still in the Trash."
    private static let stillInTrashMany = "The screenshots are still in the Trash."

    /// Design §8's table, one file.
    private static func one(_ record: UndoRecord, _ reason: MoveBackFailure) -> String {
        let cant = "Can't move \(name(record)) back."
        switch reason {
        case .noLongerInTrash:
            return "\(cant) It's no longer in the Trash; the Trash may have been emptied."
        case .nameTaken:
            let file = URL(fileURLWithPath: record.from).lastPathComponent
            return "\(cant) A file named “\(file)” is already in \(folder(record)). \(stillInTrash)"
        case .folderGone:
            return "\(cant) The folder \(folder(record)) no longer exists. \(stillInTrash)"
        case .cantReachTrash:
            return "Can't reach the Trash to move \(name(record)) back. Nothing changed. Undo is still in the menu."
        case .otherDisk:
            return "\(cant) It's on another disk than its folder. \(stillInTrash)"
        case .other(let errno):
            return "\(cant) The file system refused (error \(errno)). \(stillInTrash)"
        case .alreadyBack:
            return "\(name(record)) is already back in \(folder(record))."
        }
    }

    /// Several files, one reason.
    private static func many(_ count: Int, _ reason: MoveBackFailure) -> String {
        let files = "the \(MenuText.screenshots(count))"
        let cant = "Can't move \(files) back."
        switch reason {
        case .noLongerInTrash:
            return "\(cant) They're no longer in the Trash; the Trash may have been emptied."
        case .nameTaken:
            return "\(cant) Files with their names are already in their folders. \(stillInTrashMany)"
        case .folderGone:
            return "\(cant) Their folders no longer exist. \(stillInTrashMany)"
        case .cantReachTrash:
            return "Can't reach the Trash to move \(files) back. Nothing changed. Undo is still in the menu."
        case .otherDisk:
            return "\(cant) They're on another disk than their folders. \(stillInTrashMany)"
        case .other:
            return "\(cant) The file system refused. \(stillInTrashMany)"
        case .alreadyBack:
            return "The \(MenuText.screenshots(count)) are already back in their folders."
        }
    }

    /// One reason for `count` files, without the count: "no longer in the Trash", "their names are taken".
    private static func shared(_ reason: MoveBackFailure, count: Int) -> String {
        let one = count == 1
        switch reason {
        case .noLongerInTrash: return "no longer in the Trash"
        case .nameTaken: return one ? "its name is taken" : "their names are taken"
        case .folderGone: return one ? "its folder no longer exists" : "their folders no longer exist"
        case .cantReachTrash: return "can't reach the Trash"
        case .otherDisk: return one ? "it's on another disk, still in the Trash" : "they're on another disk, still in the Trash"
        case .other: return one ? "it's still in the Trash" : "they're still in the Trash"
        case .alreadyBack: return one ? "it's already back" : "they're already back"
        }
    }

    /// Several reasons, each with its count, in a fixed order: "one is no longer in the Trash, 2 names are taken".
    private static func counted(_ reasons: [MoveBackFailure]) -> String {
        let groups = Dictionary(grouping: reasons, by: \.group).sorted { $0.key < $1.key }
        return groups.map { _, members in
            let n = members.count, count = n == 1 ? "one" : "\(n)"
            switch members[0] {
            case .noLongerInTrash: return n == 1 ? "one is no longer in the Trash" : "\(n) are no longer in the Trash"
            case .nameTaken: return n == 1 ? "one's name is taken" : "\(n) names are taken"
            case .folderGone: return n == 1 ? "one's folder no longer exists" : "\(n) folders no longer exist"
            case .cantReachTrash: return "\(count) can't be reached in the Trash"
            case .otherDisk: return n == 1 ? "one is on another disk" : "\(n) are on another disk"
            case .other: return "\(count) hit an error"
            case .alreadyBack: return n == 1 ? "one is already back" : "\(n) are already back"
            }
        }.joined(separator: ", ")
    }
}
