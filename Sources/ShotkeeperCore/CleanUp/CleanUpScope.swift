import Foundation

/// Where Clean Up looks (clean-up spec "Where clean-up looks (scope)"): the watched folder's direct children and the
/// organized folder at any depth. Nothing else. A value built from the settings snapshot and the folder the app
/// watches; the listing (`ScreenshotProcessor.cleanUpPlan`) uses it, and ticket 07 checks it again right before each
/// move.
///
/// A file is in scope only if all of these hold:
/// - its symlink-resolved, standardized folder is the watched folder, or the organized folder or a folder below it,
///   compared by path components (not string prefix);
/// - it is a regular file (not a symbolic link), not hidden, with no hidden folder and no package between it and the
///   organized folder, and not a `FileOrganizer` temp file (".shotkeeper-…tmp", hidden as well);
/// - its extension is one of `ScreenshotDetector.imageExtensions`;
/// - in the watched folder: it has an index row, or `detector` calls it a screenshot, so a Desktop that is also the
///   watched folder never offers the user's own photos.
///
/// A file directly in the watched folder is judged by the watched folder's rule even when that folder is also the
/// organized folder or lies inside it (the stricter rule wins).
///
/// Hidden folders are never entered, so `~/.Trash` and every `.Trashes` are never listed, even when the organized
/// folder is the home folder (docs/research/trash-and-last-used.md §4: listing the Trash is TCC-protected).
public struct CleanUpScope: Equatable, Sendable {
    /// Where a file in scope is.
    public enum Location: Hashable, Sendable {
        /// Directly in the watched folder.
        case watched
        /// In the organized folder (`[]`) or in a subfolder below it (`["Receipts"]`, `["Chats", "Slack"]`).
        case organized(subfolder: [String])
    }

    /// As the app shows them (not symlink-resolved). Nil when not set.
    public var watchedFolder: URL?
    public var organizedFolder: URL?
    /// The screenshot names the watcher accepts (with the user's custom prefix).
    public var detector: ScreenshotDetector

    public init(watchedFolder: URL?, organizedFolder: URL?, detector: ScreenshotDetector = ScreenshotDetector()) {
        self.watchedFolder = watchedFolder?.standardizedFileURL
        self.organizedFolder = organizedFolder?.standardizedFileURL
        self.detector = detector
    }

    /// The organized folder from the settings snapshot, the watched folder from the app (`FolderCapture`: the
    /// override or the system screenshot folder).
    public init(settings: AppSettings, watchedFolder: URL?, detector: ScreenshotDetector = ScreenshotDetector()) {
        self.init(watchedFolder: watchedFolder, organizedFolder: settings.organizedFolder, detector: detector)
    }

    /// Package folders on macOS are found with `URLResourceValues.isPackage` while walking (Darwin only). These
    /// extensions are refused on every platform as well, so the rule is the same in Linux tests: the usual libraries
    /// and bundles a user keeps in Pictures or Documents.
    public static let packageExtensions: Set<String> = [
        "app", "bundle", "framework", "plugin", "photoslibrary", "photolibrary", "aplibrary", "migratedphotolibrary",
        "imovielibrary", "tvlibrary", "musiclibrary", "fcpbundle", "logicx", "band", "rtfd", "pages", "numbers", "key",
        "pkg", "xcodeproj", "xcworkspace", "playground", "lrlibrary", "lrdata", "sparsebundle",
    ]

    /// Where `url` is, nil when it is out of scope. Reads the disk: `lstat` of the file (regular, not a link) and the
    /// resolution of its folder's symbolic links.
    /// - Parameter hasRow: the index has a row at this path (any status).
    public func location(of url: URL, hasRow: Bool) -> Location? {
        let file = url.standardizedFileURL
        guard Self.isRegularFile(file) else { return nil }
        return location(name: file.lastPathComponent, resolvedFolder: Self.resolved(file.deletingLastPathComponent()),
                        hasRow: hasRow)
    }

    /// The path rules of `location(of:hasRow:)` for a regular file named `name` in `resolvedFolder` (already
    /// symlink-resolved and standardized). Pure.
    func location(name: String, resolvedFolder: URL, hasRow: Bool) -> Location? {
        guard !name.hasPrefix("."), Self.isImageName(name) else { return nil }
        let folder = resolvedFolder.pathComponents
        if let watched = resolvedWatched, folder == watched.pathComponents {
            return hasRow || detector.isScreenshot(filename: name) ? .watched : nil
        }
        if let organized = resolvedOrganized {
            let root = organized.pathComponents
            guard folder.count >= root.count, Array(folder.prefix(root.count)) == root else { return nil }
            let below = Array(folder.dropFirst(root.count))
            guard below.allSatisfy({ !$0.hasPrefix(".") && !Self.isPackageName($0) }) else { return nil }
            return .organized(subfolder: below)
        }
        return nil
    }

    var resolvedWatched: URL? { watchedFolder.map(Self.resolved) }
    var resolvedOrganized: URL? { organizedFolder.map(Self.resolved) }

    static func resolved(_ url: URL) -> URL { url.standardizedFileURL.resolvingSymlinksInPath().standardizedFileURL }

    static func isImageName(_ name: String) -> Bool {
        let ext = (name as NSString).pathExtension.lowercased()
        return ScreenshotDetector.imageExtensions.contains(ext)
    }

    static func isPackageName(_ name: String) -> Bool {
        let ext = (name as NSString).pathExtension.lowercased()
        return !ext.isEmpty && packageExtensions.contains(ext)
    }

    /// `attributesOfItem` does not follow a symbolic link, so a link reads as `.typeSymbolicLink`.
    static func isRegularFile(_ url: URL) -> Bool {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType) == .typeRegular
    }
}
