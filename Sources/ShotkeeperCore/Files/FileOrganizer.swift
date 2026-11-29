import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

public enum FileOrganizerError: Error, Equatable, Sendable {
    case sourceMissing(String)
    /// The stem is not a usable filename (empty, contains "/", hidden, too long). Sanitizing is `FilenameSanitizer`'s job.
    case invalidStem(String)
    /// Only from `move(_:to:)`: something already exists at the destination.
    case destinationExists(String)
    case tooManyCollisions(String)
    /// Cross-volume copy did not match the source size; the copy was removed and the source left in place.
    case copyVerificationFailed(String)
    case io(operation: String, path: String, errno: Int32)
    /// Only from `trash(_:)`: the file was not moved to the Trash and is still at its path. Nothing was deleted.
    /// `code` is the system error's domain and code ("NSCocoaErrorDomain 3328 / NSPOSIXErrorDomain 45": the error,
    /// then its underlying error), never its message, which can hold a path. Clean Up logs it so real-Mac checks 3
    /// and 4 can confirm which code a volume without a Trash really gives (ticket 07).
    case trashFailed(path: String, reason: TrashFailure, code: String)
    /// Only from `trash(_:)`: the Trash call reported success but gave no location, so Undo can't find the file.
    /// It is probably in the Trash. Apple documents no such case; this is a defensive check
    /// (`docs/research/trash-and-last-used.md` §1 "Is `resultingItemURL` always filled in?").
    case trashedWithoutLocation(String)
}

/// Why `FileOrganizer.trash(_:)` left a file where it was.
public enum TrashFailure: Error, Equatable, Sendable {
    /// The file's volume has no Trash (or this system has none: the Linux default primitive).
    case noTrashOnVolume
    /// The file system refused: no permission to move the file or to write to the Trash.
    case permission
    /// Any other error, as "<domain> <code>" (never the error's message, which can hold a path).
    case other(String)
}

/// Renames a screenshot to `<stem>.<original ext>` in place, or moves it into another folder. Never overwrites and
/// never deletes a user file; moves to the Trash only from `trash(_:)`. Every rename is a no-replace rename (see
/// `NoReplaceRename`); on a name collision it retries with "Title 2.png", "Title 3.png", …. Across volumes it copies
/// into a hidden temp file in the destination folder, no-replace-renames that, verifies the size, and only then
/// removes the source.
public struct FileOrganizer: Sendable {
    /// Highest collision suffix tried before giving up.
    public var maxCollisionSuffix: Int = 9999

    /// Returns 0 or an errno. Injected in tests (e.g. to force EXDEV).
    let renameNoReplace: @Sendable (String, String) -> Int32
    /// Moves one item to the Trash and returns where it went (nil if the call didn't say). Throws and leaves the
    /// item in place on failure. Default: `systemTrash`. Injected in tests, which never use the system Trash.
    let trashPrimitive: @Sendable (URL) throws -> URL?
    /// `lstat(2)` of a path: 0 when something is there (a symbolic link included), else the errno (`ENOENT`: nothing
    /// there; `EPERM`/`EACCES`: blocked, e.g. by TCC inside `~/.Trash`). Default: `lstatErrno`. Injected in tests,
    /// which can't make `EPERM` as root in Docker (clean-up ticket 09).
    let lstat: @Sendable (String) -> Int32

    public init() {
        self.renameNoReplace = NoReplaceRename.rename
        self.trashPrimitive = Self.systemTrash
        self.lstat = Self.lstatErrno
    }
    init(renameNoReplace: @escaping @Sendable (String, String) -> Int32) {
        self.renameNoReplace = renameNoReplace
        self.trashPrimitive = Self.systemTrash
        self.lstat = Self.lstatErrno
    }
    init(trashPrimitive: @escaping @Sendable (URL) throws -> URL?) {
        self.renameNoReplace = NoReplaceRename.rename
        self.trashPrimitive = trashPrimitive
        self.lstat = Self.lstatErrno
    }
    init(renameNoReplace: @escaping @Sendable (String, String) -> Int32,
         trashPrimitive: @escaping @Sendable (URL) throws -> URL?) {
        self.renameNoReplace = renameNoReplace
        self.trashPrimitive = trashPrimitive
        self.lstat = Self.lstatErrno
    }
    init(renameNoReplace: @escaping @Sendable (String, String) -> Int32 = NoReplaceRename.rename,
         trashPrimitive: @escaping @Sendable (URL) throws -> URL?,
         lstat: @escaping @Sendable (String) -> Int32) {
        self.renameNoReplace = renameNoReplace
        self.trashPrimitive = trashPrimitive
        self.lstat = lstat
    }

    /// Renames and/or moves `source`. `stem == nil` keeps the current name; `folder == nil` keeps the current folder.
    /// Returns the final URL (unchanged `source` when there was nothing to do).
    public func organize(_ source: URL, stem: String?, into folder: URL?) throws -> URL {
        let fm = FileManager.default
        guard fm.fileExists(atPath: source.path) else { throw FileOrganizerError.sourceMissing(source.path) }
        let ext = source.pathExtension
        let baseStem = stem ?? source.deletingPathExtension().lastPathComponent
        if let stem { try Self.validate(stem: stem, ext: ext) }
        let sourceDir = source.deletingLastPathComponent().standardizedFileURL
        let destDir = (folder ?? sourceDir).standardizedFileURL
        if destDir.path != sourceDir.path {
            do { try fm.createDirectory(at: destDir, withIntermediateDirectories: true) }
            catch { throw FileOrganizerError.io(operation: "createDirectory", path: destDir.path, errno: EIO) }
        }
        let candidates = (1...max(1, maxCollisionSuffix)).lazy.map {
            destDir.appendingPathComponent(Self.filename(stem: baseStem, ext: ext, suffix: $0))
        }
        if let placed = try place(source, candidates: candidates) { return placed }
        throw FileOrganizerError.tooManyCollisions(destDir.appendingPathComponent(Self.filename(stem: baseStem, ext: ext, suffix: 1)).path)
    }

    /// Moves `source` to exactly `destination` (no suffixing). Throws `.destinationExists` if anything is there.
    /// Used by `UndoLog` to put a file back.
    public func move(_ source: URL, to destination: URL) throws {
        guard FileManager.default.fileExists(atPath: source.path) else { throw FileOrganizerError.sourceMissing(source.path) }
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard try place(source, candidates: [destination.standardizedFileURL]) != nil else {
            throw FileOrganizerError.destinationExists(destination.path)
        }
    }

    /// Moves `url` to the Trash and returns the item's URL there (its name may differ after a clash in the Trash).
    /// The only code in the repository that puts a user file in the Trash (CODING_STANDARDS #1); only Clean Up may
    /// call it, after the user ticked the file and confirmed. It never deletes and never falls back to deleting:
    /// a volume without a Trash, a permission error or any other error throws `.trashFailed` and the file stays at
    /// its path. A success with no resulting URL throws `.trashedWithoutLocation`. Nothing at `url` (`lstat`, so a
    /// dangling symbolic link counts as there, as its callers check it: final review of PR 65, N4) throws
    /// `.sourceMissing` without calling the primitive; another `lstat` error is left to the primitive to report.
    public func trash(_ url: URL) throws -> URL {
        let status = itemStatus(atPath: url.path)
        guard status != ENOENT, status != ENOTDIR else { throw FileOrganizerError.sourceMissing(url.path) }
        let resulting: URL?
        do { resulting = try trashPrimitive(url) }
        catch let error as FileOrganizerError { throw error }
        catch {
            throw FileOrganizerError.trashFailed(path: url.path, reason: Self.trashFailure(for: error),
                                                 code: Self.errorCode(error))
        }
        guard let resulting else { throw FileOrganizerError.trashedWithoutLocation(url.path) }
        return resulting
    }

    /// The default Trash primitive. On macOS: `FileManager.trashItem(at:resultingItemURL:)`, chosen over
    /// `NSWorkspace.recycle` (same Put Back behavior per Apple DTS, synchronous, documents the resulting URL and the
    /// rename on a clash, no AppKit). Deliberately not wrapped in an `NSFileCoordinator` block (deadlock report).
    /// Put Back in Finder is best-effort (open Apple bug r. 23153124); Undo is the way back Shotkeeper controls.
    /// Source: `docs/research/trash-and-last-used.md` §1. Linux Foundation has no `trashItem` ([O2] there), so on
    /// Linux it throws `.noTrashOnVolume` ("no Trash on this system") and touches nothing.
    static func systemTrash(_ url: URL) throws -> URL? {
        #if canImport(Darwin)
        var resulting: NSURL?
        try FileManager.default.trashItem(at: url, resultingItemURL: &resulting)
        return resulting as URL?
        #else
        throw TrashFailure.noTrashOnVolume
        #endif
    }

    /// Sorts a Trash error into a reason for the user. Only changes the wording: every reason leaves the file in place.
    /// Apple documents no error for "this volume has no Trash" (research §1, "External, network and iCloud Drive
    /// volumes"); `featureUnsupported` is taken as that case until real-Mac checks 3 and 4 show the actual code.
    static func trashFailure(for error: any Error) -> TrashFailure {
        if let failure = error as? TrashFailure { return failure }
        let ns = error as NSError
        let underlying = ns.userInfo[NSUnderlyingErrorKey] as? NSError
        for e in [ns, underlying].compactMap({ $0 }) {
            switch (e.domain, e.code) {
            case (NSCocoaErrorDomain, CocoaError.Code.fileReadNoPermission.rawValue),
                 (NSCocoaErrorDomain, CocoaError.Code.fileWriteNoPermission.rawValue),
                 (NSPOSIXErrorDomain, Int(EACCES)), (NSPOSIXErrorDomain, Int(EPERM)):
                return .permission
            case (NSCocoaErrorDomain, CocoaError.Code.featureUnsupported.rawValue):
                return .noTrashOnVolume
            default: continue
            }
        }
        return .other("\(ns.domain) \(ns.code)")
    }

    /// "<domain> <code>" of `error`, then " / <domain> <code>" of its underlying error when it has one. Never the
    /// message (it can hold a path).
    static func errorCode(_ error: any Error) -> String {
        let ns = error as NSError
        var code = "\(ns.domain) \(ns.code)"
        if let underlying = ns.userInfo[NSUnderlyingErrorKey] as? NSError {
            code += " / \(underlying.domain) \(underlying.code)"
        }
        return code
    }

    /// Puts a file Clean Up moved to the Trash back at `original` (Undo of a `.trash` record, or a run whose undo
    /// record could not be written). One `renameNoReplace` from the stored Trash URL straight to the original path:
    /// atomic, fails rather than replaces, never creates a folder the user deleted and never copies across volumes
    /// (research §3 "The move back": not `moveItem`, not `move(_:to:)`). The file stays in the Trash on every error.
    ///
    /// `ENOENT` is ambiguous (a missing source or a missing destination folder), so the cause is chosen in this order
    /// (research §3, clean-up ticket 09), only with `lstat` of the stored paths (never a listing of the Trash, §4):
    /// 1. `lstat` of `trashURL`: `ENOENT` → `.sourceMissing` (the only answer that means the file is gone), but only
    ///    when the Trash folder holding it (`trashURL`'s parent) `lstat`s fine. When that folder is missing too, its
    ///    disk is unmounted or unreachable (`/Volumes/X/.Trashes/501`), not emptied: `.io(operation: "lstat", path:
    ///    the folder, errno:)`. Any other error on `trashURL` → `.io(operation: "lstat", path: trashURL, errno:)`
    ///    (`EPERM`: the Trash can't be reached). Neither is ever "gone" (clean-up ticket 09, review of PR 63).
    /// 2. `lstat` of the original folder: `ENOENT`/`ENOTDIR` → `.io(operation: "rename", path: original, errno:)`
    ///    with that errno (the folder is gone).
    /// 3. Something at `original` (`lstat`, a dangling link too), or `EEXIST` from the rename → `.destinationExists`.
    /// 4. Any other rename errno → `.io(operation: "rename", …)`: `EPERM`, `EXDEV` (another volume: reported). A rename
    ///    `ENOENT` is sorted again by steps 1 and 2 (the file or the folder went in between).
    public func putBackFromTrash(_ trashURL: URL, to original: URL) throws {
        let source = trashURL.standardizedFileURL, destination = original.standardizedFileURL
        func sourceOrFolder() throws {
            switch trashItemStatus(atPath: source.path) {
            case .there: break
            case .gone: throw FileOrganizerError.sourceMissing(source.path)
            case .unreachable(let path, let error):
                throw FileOrganizerError.io(operation: "lstat", path: path, errno: error)
            }
            let folder = lstat(destination.deletingLastPathComponent().path)
            if folder == ENOENT || folder == ENOTDIR {
                throw FileOrganizerError.io(operation: "rename", path: destination.path, errno: folder)
            }
        }
        try sourceOrFolder()
        if lstat(destination.path) == 0 { throw FileOrganizerError.destinationExists(destination.path) }
        let result = renameNoReplace(source.path, destination.path)
        switch result {
        case 0: return
        case EEXIST, ENOTEMPTY: throw FileOrganizerError.destinationExists(destination.path)
        case ENOENT, ENOTDIR:
            try sourceOrFolder()
            throw FileOrganizerError.io(operation: "rename", path: destination.path, errno: result)
        default: throw FileOrganizerError.io(operation: "rename", path: destination.path, errno: result)
        }
    }

    /// `lstat(2)` of `path`, through the injected seam: 0 when something is there (a symbolic link included), else
    /// the errno. Reconcile and the put-back rule read the Trash only this way (research §4: never list it).
    func itemStatus(atPath path: String) -> Int32 { lstat(path) }

    /// Where a file Clean Up put in the Trash stands, from `lstat` only (research §4: never a listing of the Trash).
    public enum TrashItemStatus: Equatable, Sendable {
        /// Something is at the Trash path.
        case there
        /// `ENOENT` at the Trash path while the Trash folder holding it is there: emptied, or taken out of the Trash.
        case gone
        /// Can't tell, with the path and errno that failed: `EPERM` (TCC) on the file, or the Trash folder itself
        /// missing or unreadable (its disk is unmounted, a network volume is away). Never taken as gone.
        case unreachable(path: String, errno: Int32)
    }

    /// `lstat` of a stored Trash path, then of its folder when the file is missing: a source `ENOENT` counts as gone
    /// only when the Trash folder (the path's parent) `lstat`s fine (clean-up ticket 09, review of PR 63).
    public func trashItemStatus(atPath path: String) -> TrashItemStatus {
        switch lstat(path) {
        case 0: return .there
        case ENOENT:
            let folder = URL(fileURLWithPath: path).deletingLastPathComponent().path
            let status = lstat(folder)
            return status == 0 ? .gone : .unreachable(path: folder, errno: status)
        case let error: return .unreachable(path: path, errno: error)
        }
    }

    /// The default `lstat` seam.
    static func lstatErrno(_ path: String) -> Int32 {
        var info = stat()
        #if canImport(Darwin)
        return Darwin.lstat(path, &info) == 0 ? 0 : errno
        #else
        return Glibc.lstat(path, &info) == 0 ? 0 : errno
        #endif
    }

    /// Something is at `url`, a symbolic link included (`lstat`, unlike `fileExists`).
    static func exists(_ url: URL) -> Bool {
        (try? FileManager.default.attributesOfItem(atPath: url.path)) != nil
    }

    /// "Title.png" for suffix 1, else "Title 2.png", "Title 3.png", ….
    public static func filename(stem: String, ext: String, suffix: Int) -> String {
        let base = suffix <= 1 ? stem : "\(stem) \(suffix)"
        return ext.isEmpty ? base : "\(base).\(ext)"
    }

    static func validate(stem: String, ext: String) throws {
        let longest = filename(stem: stem, ext: ext, suffix: 9999)
        if stem.trimmingCharacters(in: .whitespaces).isEmpty || stem.contains("/") || stem.contains("\0")
            || stem.hasPrefix(".") || longest.utf8.count > 255 {
            throw FileOrganizerError.invalidStem(stem)
        }
    }

    /// Tries each candidate with a no-replace rename. Returns nil when every candidate was taken.
    private func place<C: Sequence>(_ source: URL, candidates: C) throws -> URL? where C.Element == URL {
        let source = source.standardizedFileURL
        var moving = source.path
        var tempCopy: URL?
        defer { if let tempCopy { try? FileManager.default.removeItem(at: tempCopy) } }  // only ever our own temp file

        for candidate in candidates {
            if candidate.path == source.path { return source }  // already has this name
            while true {
                let result = renameNoReplace(moving, candidate.path)
                if result == 0 {
                    if tempCopy != nil {
                        tempCopy = nil  // it now lives at `candidate`
                        try finishCrossVolumeMove(source: source, copy: candidate)
                    }
                    return candidate
                }
                if result == EEXIST || result == ENOTEMPTY { break }  // taken: next candidate
                if result == EXDEV, tempCopy == nil {
                    let temp = candidate.deletingLastPathComponent()
                        .appendingPathComponent(".shotkeeper-\(UUID().uuidString).tmp")
                    do { try FileManager.default.copyItem(at: source, to: temp) }
                    catch { throw FileOrganizerError.io(operation: "copy", path: temp.path, errno: EIO) }
                    tempCopy = temp
                    moving = temp.path
                    continue  // retry the same candidate with the local copy
                }
                throw FileOrganizerError.io(operation: "rename", path: candidate.path, errno: result)
            }
        }
        return nil
    }

    private func finishCrossVolumeMove(source: URL, copy: URL) throws {
        guard let sourceSize = Self.size(of: source), Self.size(of: copy) == sourceSize else {
            try? FileManager.default.removeItem(at: copy)  // our incomplete copy; the source is untouched
            throw FileOrganizerError.copyVerificationFailed(copy.path)
        }
        // If removing the source fails, the file exists in both places: nothing is lost.
        try? FileManager.default.removeItem(at: source)
    }

    static func size(of url: URL) -> Int64? {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value
    }
}
