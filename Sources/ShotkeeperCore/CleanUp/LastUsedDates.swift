import Foundation

/// What macOS says about a file's last open (Finder's "Last opened", Spotlight's `kMDItemLastUsedDate`).
///
/// Two cases, not the spec's three (`.date` / `.never` / `.unknown`): the API returns nothing both for a file never
/// opened and for one macOS doesn't track, and offers no way to tell them apart
/// (docs/research/trash-and-last-used.md §2, "How the app reads it": `MDItemCopyAttribute` returns NULL "if there was
/// a failure reading the attribute or the attribute does not exist" [D6]). The tickets README ("Where the research
/// wins over the spec") follows the research. If real-Mac check 8 finds a clean split by disk, an `.unknown` case per
/// volume comes back with design §5.5's row note.
public enum LastUsedRecord: Hashable, Sendable {
    /// macOS recorded an open at this date: the file is not "never opened", however long ago that was.
    case date(Date)
    /// No date: never opened, or macOS keeps no record for it. Doesn't hide a file (spec "Never opened": listing is
    /// the safe direction, the user ticks every file here themselves).
    case noRecord
}

/// The port `cleanUpPlan` asks for macOS's last-used date (clean-up spec "Never opened", ticket 06). Read only while
/// listing and never stored, since it changes outside Shotkeeper. The app's implementation is
/// `MetadataLastUsedDates` (`NSMetadataItem`); core has no way to read it (no `URLResourceKey` exists for it, and
/// neither `NSMetadataItem` nor CoreServices is in swift-corelibs-foundation).
public protocol LastUsedDates: Sendable {
    func lastUsed(_ url: URL) -> LastUsedRecord
}

/// No macOS record for any file: the default where nothing can read one (Linux, tests that don't care).
public struct NoLastUsedDates: LastUsedDates {
    public init() {}
    public func lastUsed(_ url: URL) -> LastUsedRecord { .noRecord }
}
