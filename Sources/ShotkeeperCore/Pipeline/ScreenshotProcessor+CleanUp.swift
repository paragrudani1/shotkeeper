import Foundation

/// One file Clean Up lists (clean-up spec "The plan"): what the window shows and what ticket 07 checks again before a
/// move.
public struct CleanUpCandidate: Hashable, Sendable {
    /// What the index says about this copy, which decides whether it may be ticked.
    public enum RowState: Hashable, Sendable {
        /// No index row: a copy `process` skipped as `.alreadyIndexed`, or an image in the organized folder that
        /// Shotkeeper never saw. Tickable; "Not in search".
        case rowless
        /// A `done` row, not restored by Undo. Tickable.
        case indexed
        /// A `done` row the user restored with Undo: Shotkeeper leaves it alone, so it is never ticked (the run
        /// would skip it as `restoredByUndo`). The preferred Keep.
        case restoredByUndo
        /// A row that is not `done` (queued, retrying, or restored without analysis): shown with a disabled
        /// checkbox, "Still being named" (design §5.2, spec departure 8). May be the Keep copy.
        case stillBeingNamed
    }

    public var url: URL
    public var rowID: Int64?
    public var size: Int64
    /// The row's `captured_at`, else the file's creation date, else its modification date.
    public var capturedAt: Date
    /// `ContentFingerprint` read while listing: ticket 07's "changed since the list was made" check.
    public var fingerprint: String
    public var location: CleanUpScope.Location
    public var rowState: RowState
    /// The row's title, nil for a rowless copy or a row without one.
    public var title: String?
    /// The row as it was read for the list; nil for a rowless copy. Ticket 08 compares it with the row after a
    /// change-feed event (`CleanUpReviewState.noteIndexChange(_:)`).
    public var indexRow: CleanUpRowSnapshot?

    public init(url: URL, rowID: Int64? = nil, size: Int64, capturedAt: Date, fingerprint: String,
                location: CleanUpScope.Location, rowState: RowState, title: String? = nil,
                indexRow: CleanUpRowSnapshot? = nil) {
        self.url = url
        self.rowID = rowID
        self.size = size
        self.capturedAt = capturedAt
        self.fingerprint = fingerprint
        self.location = location
        self.rowState = rowState
        self.title = title
        self.indexRow = indexRow
    }

    public var path: String { url.path }
    /// Only a rowless or indexed copy may be ticked (spec: pending, failed or restored rows are never offered).
    public var canBeTicked: Bool { rowState == .rowless || rowState == .indexed }
    /// Has a `done` row (indexed or restored): what anchors a group on a screenshot Shotkeeper knows.
    public var isDone: Bool { rowState == .indexed || rowState == .restoredByUndo }
}

/// Why a copy is the default Keep: the first rule of the Keep order in which it beat the next copy (design §5.2,
/// the Keep pill's tooltip).
public enum CleanUpKeepReason: Hashable, Sendable {
    case restoredByUndo
    case hasSearchEntry
    case inOrganizedFolder
    case oldest
    /// Every rule above was a tie: the shortest path, then alphabetical, decided.
    case firstByName
    /// The user picked it (`CleanUpReviewState.keep`).
    case chosen
}

/// Byte-identical copies, at least one with a `done` row (spec "Exact duplicates").
public struct CleanUpGroup: Hashable, Sendable, Identifiable {
    /// "<size>-<digest>": unique within a plan.
    public var id: String
    /// In the default Keep order: `copies[0]` is the default Keep.
    public var copies: [CleanUpCandidate]
    public var keepReason: CleanUpKeepReason

    public init(id: String, copies: [CleanUpCandidate], keepReason: CleanUpKeepReason) {
        self.id = id
        self.copies = copies
        self.keepReason = keepReason
    }

    public var defaultKeep: CleanUpCandidate { copies[0] }
    /// Every copy has the same size.
    public var size: Int64 { copies.first?.size ?? 0 }
}

/// What Clean Up found (clean-up spec "The plan (core, read-only)"): duplicate groups (ticket 05) and screenshots
/// never opened (ticket 06).
public struct CleanUpPlan: Hashable, Sendable {
    public enum FolderState: Hashable, Sendable {
        case notSet
        /// Listed.
        case listed
        case missing
        case unreadable
    }

    /// Counted while listing, not listed (design §6 "Skipped while listing").
    public struct Skipped: Hashable, Sendable {
        /// Files that could not be read (stat, digest or fingerprint failed).
        public var unreadable: Int
        /// Image files the walk saw but the scope refused: symbolic links, or images in the watched folder that are
        /// neither screenshots nor indexed. Hidden files and folders are never looked at, so they are not counted.
        public var outsideScope: Int
        /// Files whose row is not `done` yet and that are not shown in any listed group.
        public var stillProcessing: Int

        public init(unreadable: Int = 0, outsideScope: Int = 0, stillProcessing: Int = 0) {
            self.unreadable = unreadable
            self.outsideScope = outsideScope
            self.stillProcessing = stillProcessing
        }
    }

    public var watched: FolderState
    public var organized: FolderState
    /// Newest kept copy first.
    public var duplicateGroups: [CleanUpGroup]
    public var skipped: Skipped
    /// In-scope files the walk looked at.
    public var filesChecked: Int
    /// `done` rows in the index: zero means "Nothing to clean up yet" (design §6, index empty).
    public var knownScreenshots: Int
    public var checkedAt: Date
    /// The age `neverOpened` was cut at.
    public private(set) var age: CleanUpAge
    /// Screenshots taken more than `age` before `checkedAt` and never opened, oldest first (spec "Never opened").
    public private(set) var neverOpened: [CleanUpCandidate]
    /// Every never-opened screenshot older than the shortest age (`CleanUpAge.shortest`), oldest first: what
    /// `neverOpened` is cut from, so another age needs no new listing (design §5.3: changing the age re-lists this
    /// section only).
    public private(set) var neverOpenedPool: [CleanUpCandidate]
    /// When Shotkeeper started counting opens (`AppSettings.opensRecordedSince`), for the section's note.
    public var opensRecordedSince: Date?

    /// - Parameter neverOpenedPool: as the plan lists it, oldest first; `neverOpened` is cut from it at `age`.
    public init(watched: FolderState, organized: FolderState, duplicateGroups: [CleanUpGroup] = [],
                skipped: Skipped = Skipped(), filesChecked: Int = 0, knownScreenshots: Int = 0, checkedAt: Date,
                neverOpenedPool: [CleanUpCandidate] = [], age: CleanUpAge = .default,
                opensRecordedSince: Date? = nil, calendar: Calendar = .current) {
        self.watched = watched
        self.organized = organized
        self.duplicateGroups = duplicateGroups
        self.skipped = skipped
        self.filesChecked = filesChecked
        self.knownScreenshots = knownScreenshots
        self.checkedAt = checkedAt
        self.neverOpenedPool = neverOpenedPool
        self.opensRecordedSince = opensRecordedSince
        self.age = age
        self.neverOpened = []
        self.neverOpened = neverOpened(olderThan: age, calendar: calendar)
    }

    /// The never-opened screenshots taken more than `age` before `checkedAt`, oldest first.
    public func neverOpened(olderThan age: CleanUpAge, calendar: Calendar) -> [CleanUpCandidate] {
        let cutoff = age.cutoff(before: checkedAt, calendar: calendar)
        return neverOpenedPool.filter { $0.capturedAt < cutoff }
    }

    /// Cuts `neverOpened` at another age. Reads nothing: the pool was listed with the plan.
    public mutating func setAge(_ age: CleanUpAge, calendar: Calendar) {
        self.age = age
        neverOpened = neverOpened(olderThan: age, calendar: calendar)
    }

    /// Takes files that left their folder (a Move to Trash run) out of Never opened at every age: out of `neverOpened`
    /// and out of `neverOpenedPool`, so a later age change doesn't list them again.
    public mutating func removeNeverOpened(paths: Set<String>) {
        neverOpenedPool.removeAll { paths.contains($0.path) }
        neverOpened.removeAll { paths.contains($0.path) }
    }
}

/// How far a check is (design §6 "Checking"): first the walk, then the byte digests of same-size files, then
/// macOS's date and the fingerprint of each never-opened candidate.
public enum CleanUpProgress: Hashable, Sendable {
    /// "Looking through Desktop and Screenshots…", "1,240 files so far".
    case listing(files: Int)
    /// "Comparing 86 possible copies…", "31 of 86".
    case comparing(done: Int, total: Int)
    /// "Checking 412 screenshots for opens…", "31 of 412": the Never opened pass (ticket 06; the design has a
    /// second phase only, so this third one copies its wording).
    case checkingOpens(done: Int, total: Int)
}

extension ScreenshotProcessor {
    /// Lists exact copies in the scope (clean-up spec "Exact duplicates", ticket 05) and screenshots never opened
    /// (spec "Never opened" and "Old", ticket 06). Read-only: it writes no file, no index row, no undo line and no
    /// setting, and calls no analyzer.
    ///
    /// 1. Walk the watched folder (direct children) and the organized folder (any depth), never following symbolic
    ///    links or entering hidden folders (a "." name, or Finder's hidden flag on macOS, so `~/Library` is never
    ///    walked) or packages; keep the files `scope` accepts. A file reached by two paths (hard links: the same
    ///    volume and file number) is kept once, at the first path walked.
    /// 2. Group by size. Only sizes seen at least twice, with at least one copy that has a `done` row, are read.
    /// 3. Fingerprint each of those files, then digest it in full (`digest`); equal size and digest form a group. The
    ///    fingerprint comes first so a change during the digest shows in ticket 07's "changed since listed" check;
    ///    a file whose fingerprinted size differs from the walk's changed after the walk and is left out.
    /// 4. List a group only when one of its copies has a `done` row; order its copies by the default Keep rule:
    ///    restored by Undo, `done` row, inside the organized folder, oldest capture date, shortest path then
    ///    alphabetical.
    /// 5. Never opened: every walked file with a `done` row, not restored by Undo, with no `last_opened_at`, taken
    ///    (`captured_at`, else the file's creation date, then its modification date) before the shortest age's
    ///    cutoff, not in a listed group, and for which `lastUsed` has no macOS record. Each is fingerprinted; one
    ///    whose fingerprinted size differs from the walk's changed after the walk and is left out. That pool, oldest first, is `neverOpenedPool`; `neverOpened` is the part older than `age`. Files without a row
    ///    are never in it.
    ///
    /// Runs on the caller's task (the app calls it off the main actor) and checks for cancellation between files:
    /// a cancelled check throws `CancellationError`. Index read errors are thrown as they are.
    /// - Parameters:
    ///   - age: where `neverOpened` is cut (`AppSettings.cleanUpAge`); the age counts from `now()`.
    ///   - lastUsed: macOS's last-used dates (`MetadataLastUsedDates` in the app), asked only for pool candidates.
    ///   - calendar: for the age's calendar months.
    ///   - digest: the whole-content digest (`ContentDigest.compute`); tests inject one to force a collision.
    ///   - progress: called on the caller's task while walking (every 100 files), after each digest and after each
    ///     never-opened candidate.
    public func cleanUpPlan(scope: CleanUpScope, age: CleanUpAge = .default,
                            lastUsed: any LastUsedDates, calendar: Calendar = .current,
                            digest: (URL) throws -> UInt64 = ContentDigest.compute(for:),
                            progress: (CleanUpProgress) -> Void = { _ in }) throws -> CleanUpPlan {
        try cleanUpPlan(scope: scope, age: age, lastUsed: lastUsed, calendar: calendar, digest: digest,
                        progress: progress, isHiddenFolder: CleanUpWalk.isHiddenFolder)
    }

    /// - Parameter isHiddenFolder: Finder's hidden flag (`CleanUpWalk.isHiddenFolder`, Darwin only); tests inject one
    ///   so the rule runs on Linux.
    func cleanUpPlan(scope: CleanUpScope, age: CleanUpAge = .default, lastUsed: any LastUsedDates,
                     calendar: Calendar = .current, digest: (URL) throws -> UInt64,
                     progress: (CleanUpProgress) -> Void, isHiddenFolder: (URL) -> Bool) throws -> CleanUpPlan {
        let checkedAt = now()
        let rows = try CleanUpRows(index: index)
        var plan = CleanUpPlan(watched: .notSet, organized: .notSet, knownScreenshots: rows.doneCount,
                               checkedAt: checkedAt)
        var walk = CleanUpWalk(scope: scope, rows: rows)
        if let watched = scope.watchedFolder {
            plan.watched = try walk.visit(root: watched, recursive: false, isHiddenFolder: isHiddenFolder,
                                          progress: progress)
        }
        if let organized = scope.organizedFolder {
            plan.organized = try walk.visit(root: organized, recursive: true, isHiddenFolder: isHiddenFolder,
                                            progress: progress)
        }
        plan.filesChecked = walk.files.count
        plan.skipped.unreadable = walk.unreadable
        plan.skipped.outsideScope = walk.outsideScope

        // Sizes seen twice or more, anchored on a `done` row; everything else is never read.
        let bySize = Dictionary(grouping: walk.files, by: \.size)
        let toCompare = bySize.values.filter { $0.count > 1 && $0.contains { rows.isDone($0.rowPath) } }
            .flatMap { $0 }.sorted { $0.path < $1.path }
        var byKey: [String: [(file: CleanUpWalk.File, fingerprint: String)]] = [:]
        for (offset, file) in toCompare.enumerated() {
            try Task.checkCancellation()
            do {
                // Fingerprint before the digest: a later change makes the listed fingerprint stale, which ticket 07
                // refuses. A size that differs from the walk's means the file changed in between: left out (Check
                // Again lists it).
                let fingerprint = try ContentFingerprint.computeWithSize(for: file.url)
                if fingerprint.size == file.size {
                    let value = try digest(file.url)
                    byKey["\(file.size)-\(String(value, radix: 16))", default: []].append((file, fingerprint.value))
                }
            } catch {
                plan.skipped.unreadable += 1
            }
            progress(.comparing(done: offset + 1, total: toCompare.count))
        }

        var listedPaths: Set<String> = []
        for (key, files) in byKey where files.count > 1 && files.contains(where: { rows.isDone($0.file.rowPath) }) {
            var copies = files.map { rows.candidate(for: $0.file, fingerprint: $0.fingerprint) }
            copies.sort(by: Self.keepsBefore)
            plan.duplicateGroups.append(CleanUpGroup(id: key, copies: copies,
                                                     keepReason: Self.keepReason(copies[0], over: copies[1])))
            listedPaths.formUnion(copies.map(\.path))
        }
        plan.duplicateGroups.sort {
            ($0.defaultKeep.capturedAt, $1.defaultKeep.path) > ($1.defaultKeep.capturedAt, $0.defaultKeep.path)
        }
        plan.skipped.stillProcessing = walk.files.filter {
            rows.isStillBeingNamed($0.rowPath) && !listedPaths.contains($0.path)
        }.count

        let (pool, unreadable) = try Self.neverOpenedPool(walk.files, rows: rows, excluding: listedPaths,
                                                          cutoff: CleanUpAge.shortest.cutoff(before: checkedAt,
                                                                                             calendar: calendar),
                                                          lastUsed: lastUsed, progress: progress)
        plan.skipped.unreadable += unreadable
        return CleanUpPlan(watched: plan.watched, organized: plan.organized, duplicateGroups: plan.duplicateGroups,
                           skipped: plan.skipped, filesChecked: plan.filesChecked,
                           knownScreenshots: plan.knownScreenshots, checkedAt: checkedAt, neverOpenedPool: pool,
                           age: age, opensRecordedSince: snapshot().settings.opensRecordedSince,
                           calendar: calendar)
    }

    /// Step 5 of `cleanUpPlan`: the never-opened screenshots taken before `cutoff`, oldest first, and how many could
    /// not be fingerprinted. The cheap checks (row, open, age) come before macOS's date and the fingerprint; the files
    /// that pass them are the `total` of `.checkingOpens`, reported after each.
    private static func neverOpenedPool(_ files: [CleanUpWalk.File], rows: CleanUpRows, excluding listed: Set<String>,
                                        cutoff: Date, lastUsed: any LastUsedDates,
                                        progress: (CleanUpProgress) -> Void) throws
        -> (pool: [CleanUpCandidate], unreadable: Int) {
        let candidates = files.filter { file in
            guard !listed.contains(file.path), let row = rows.row(file.rowPath) else { return false }
            return row.status == .done && !row.restoredByUndo && row.lastOpenedAt == nil
                && (row.capturedAt ?? file.created) < cutoff
        }
        var pool: [CleanUpCandidate] = []
        var unreadable = 0
        for (offset, file) in candidates.enumerated() {
            try Task.checkCancellation()
            if lastUsed.lastUsed(file.url) == .noRecord {
                do {
                    // As in the duplicates pass: a size that differs from the walk's means the file changed after
                    // the walk, so it is left out (Check Again lists it).
                    let fingerprint = try ContentFingerprint.computeWithSize(for: file.url)
                    if fingerprint.size == file.size {
                        pool.append(rows.candidate(for: file, fingerprint: fingerprint.value))
                    }
                } catch {
                    unreadable += 1
                }
            }
            progress(.checkingOpens(done: offset + 1, total: candidates.count))
        }
        pool.sort { ($0.capturedAt, $0.path) < ($1.capturedAt, $1.path) }
        return (pool, unreadable)
    }

    /// The default Keep order (spec "Which copy is kept by default").
    static func keepsBefore(_ a: CleanUpCandidate, _ b: CleanUpCandidate) -> Bool {
        let ranks = keepRanks(a, b)
        if let first = ranks.first(where: { $0.0 != $0.1 }) { return first.0 }
        return (a.path.count, a.path) < (b.path.count, b.path)
    }

    static func keepReason(_ keep: CleanUpCandidate, over next: CleanUpCandidate) -> CleanUpKeepReason {
        let reasons: [CleanUpKeepReason] = [.restoredByUndo, .hasSearchEntry, .inOrganizedFolder, .oldest]
        let ranks = keepRanks(keep, next)
        return ranks.firstIndex(where: { $0.0 != $0.1 }).map { reasons[$0] } ?? .firstByName
    }

    /// Per rule, whether `a` and `b` win it.
    private static func keepRanks(_ a: CleanUpCandidate, _ b: CleanUpCandidate) -> [(Bool, Bool)] {
        func organized(_ c: CleanUpCandidate) -> Bool { if case .organized = c.location { true } else { false } }
        return [
            (a.rowState == .restoredByUndo, b.rowState == .restoredByUndo),
            (a.isDone, b.isDone),
            (organized(a), organized(b)),
            (a.capturedAt < b.capturedAt, b.capturedAt < a.capturedAt),
        ]
    }
}

/// The index rows the plan needs, read once, keyed by symlink-resolved path.
struct CleanUpRows {
    private var byPath: [String: IndexedScreenshot] = [:]
    let doneCount: Int

    init(index: ScreenshotIndex) throws {
        var doneCount = 0
        var resolvedFolders: [String: String] = [:]
        for status in ProcessingStatus.allCases {
            for row in try index.entries(withStatus: status, limit: Int.max) {
                if status == .done { doneCount += 1 }
                let url = URL(fileURLWithPath: row.path).standardizedFileURL
                let folder = url.deletingLastPathComponent().path
                let resolvedFolder = resolvedFolders[folder] ?? {
                    let resolved = CleanUpScope.resolved(URL(fileURLWithPath: folder, isDirectory: true)).path
                    resolvedFolders[folder] = resolved
                    return resolved
                }()
                byPath[(resolvedFolder as NSString).appendingPathComponent(url.lastPathComponent)] = row
            }
        }
        self.doneCount = doneCount
    }

    func row(_ path: String) -> IndexedScreenshot? { byPath[path] }
    func hasRow(_ path: String) -> Bool { byPath[path] != nil }
    func isDone(_ path: String) -> Bool { byPath[path]?.status == .done }
    func isStillBeingNamed(_ path: String) -> Bool { byPath[path].map { $0.status != .done } ?? false }

    func candidate(for file: CleanUpWalk.File, fingerprint: String) -> CleanUpCandidate {
        let row = byPath[file.rowPath]
        let state: CleanUpCandidate.RowState
        switch row {
        case nil: state = .rowless
        case let row? where row.status == .done: state = row.restoredByUndo ? .restoredByUndo : .indexed
        default: state = .stillBeingNamed
        }
        return CleanUpCandidate(url: file.url, rowID: row?.id, size: file.size,
                                capturedAt: row?.capturedAt ?? file.created, fingerprint: fingerprint,
                                location: file.location, rowState: state, title: row?.title,
                                indexRow: row.map(CleanUpRowSnapshot.init))
    }
}

/// The scope walk: lists folders and `lstat`s entries, reads no file content.
struct CleanUpWalk {
    struct File {
        /// The path below the root as the user set it (what the window shows and ticket 07 moves).
        var url: URL
        /// The symlink-resolved path, for row lookups and de-duplication.
        var rowPath: String
        var size: Int64
        /// Creation date, else modification date.
        var created: Date
        var location: CleanUpScope.Location
        var path: String { url.path }
    }

    /// A file's identity on disk: hard links to one file share it.
    private struct FileID: Hashable {
        var volume: UInt64
        var file: UInt64
    }

    let scope: CleanUpScope
    let rows: CleanUpRows
    private(set) var files: [File] = []
    private(set) var unreadable = 0
    private(set) var outsideScope = 0
    private var seen: Set<String> = []
    /// Where each file's first path is in `files`.
    private var fileByID: [FileID: Int] = [:]

    init(scope: CleanUpScope, rows: CleanUpRows) {
        self.scope = scope
        self.rows = rows
    }

    /// Walks `root` (its direct children, or every folder below it), adding in-scope files.
    /// - Parameter isHiddenFolder: Finder's hidden flag (`Self.isHiddenFolder`); a folder it accepts is not entered.
    mutating func visit(root: URL, recursive: Bool, isHiddenFolder: (URL) -> Bool,
                        progress: (CleanUpProgress) -> Void) throws -> CleanUpPlan.FolderState {
        let fm = FileManager.default
        var isFolder: ObjCBool = false
        guard fm.fileExists(atPath: root.path, isDirectory: &isFolder), isFolder.boolValue else { return .missing }
        guard (try? fm.contentsOfDirectory(atPath: root.path)) != nil else { return .unreadable }
        var folders: [(shown: URL, resolved: URL)] = [(root, CleanUpScope.resolved(root))]
        while let (shown, resolved) = folders.popLast() {
            // An unreadable subfolder is left out; the root's state says whether the folder itself was readable.
            guard let names = try? fm.contentsOfDirectory(atPath: shown.path) else { continue }
            for name in names.sorted() where !name.hasPrefix(".") {
                try Task.checkCancellation()
                let url = shown.appendingPathComponent(name)
                guard let attributes = try? fm.attributesOfItem(atPath: url.path) else {
                    if CleanUpScope.isImageName(name) { unreadable += 1 }
                    continue
                }
                let type = attributes[.type] as? FileAttributeType
                if type == .typeDirectory {
                    if recursive, !CleanUpScope.isPackageName(name), !Self.isPackage(url), !isHiddenFolder(url) {
                        folders.append((url, resolved.appendingPathComponent(name, isDirectory: true)))
                    }
                    continue
                }
                guard CleanUpScope.isImageName(name) else { continue }
                let rowPath = resolved.appendingPathComponent(name).path
                // Seen already when the watched folder is the organized folder or lies inside it.
                guard seen.insert(rowPath).inserted else { continue }
                guard type == .typeRegular,
                      let location = scope.location(name: name, resolvedFolder: resolved, hasRow: rows.hasRow(rowPath))
                else {
                    outsideScope += 1
                    continue
                }
                let size = (attributes[.size] as? NSNumber)?.int64Value ?? 0
                let created = (attributes[.creationDate] as? Date) ?? (attributes[.modificationDate] as? Date)
                    ?? Date(timeIntervalSince1970: 0)
                let file = File(url: url, rowPath: rowPath, size: size, created: created, location: location)
                // A hard link to a file already walked is the same file, not a copy of it: listed once, at the path
                // with an index row if only the later one has it (so a link on the Desktop can't hide the indexed
                // file), else at the first path walked.
                if let volume = (attributes[.systemNumber] as? NSNumber)?.uint64Value,
                   let number = (attributes[.systemFileNumber] as? NSNumber)?.uint64Value {
                    let id = FileID(volume: volume, file: number)
                    if let earlier = fileByID[id] {
                        if !rows.hasRow(files[earlier].rowPath), rows.hasRow(rowPath) { files[earlier] = file }
                        continue
                    }
                    fileByID[id] = files.count
                }
                files.append(file)
                if files.count % 100 == 0 { progress(.listing(files: files.count)) }
            }
        }
        progress(.listing(files: files.count))
        return .listed
    }

    /// A folder Finder hides without a "." name (`~/Library`): walking it is slow and can bring up privacy prompts
    /// for other apps' data when the organized folder is the home folder (research §4's reason for skipping the
    /// Trash). Darwin only; Linux has no such flag (the "." rule applies everywhere).
    static func isHiddenFolder(_ url: URL) -> Bool {
        #if canImport(Darwin)
        return (try? url.resourceValues(forKeys: [.isHiddenKey]))?.isHidden == true
        #else
        return false
        #endif
    }

    /// A macOS package (an app, a Photos library): its insides are not the user's loose files.
    private static func isPackage(_ url: URL) -> Bool {
        #if canImport(Darwin)
        return (try? url.resourceValues(forKeys: [.isPackageKey]))?.isPackage == true
        #else
        return false
        #endif
    }
}
