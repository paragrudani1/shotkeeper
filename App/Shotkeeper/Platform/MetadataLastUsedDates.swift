import Foundation
import ShotkeeperCore

/// macOS's last-used date for Clean Up's Never opened section (clean-up ticket 06): Spotlight's
/// `kMDItemLastUsedDate`, Finder's "Last opened", read through `NSMetadataItem(url:)` and
/// `NSMetadataItemLastUsedDateKey`, the way Apple DTS recommends
/// (docs/research/trash-and-last-used.md §2 "How the app reads it", sources [D8] and [F3]). Launch Services updates
/// it when a file is opened by double-clicking or through Launch Services [D5].
///
/// - Never reads the `com.apple.lastuseddate#PS` extended attribute behind it: DTS says not to depend on its name or
///   format, which aren't documented [F3].
/// - Never uses the file's access time: Shotkeeper reads every file itself (fingerprint, text), so it says nothing
///   about the user (spec "Never opened").
/// - No item, or an item without the date, is `.noRecord`: Apple gives no way to tell "never opened" from "not
///   tracked" ([D6]; research "Answer to spec question 2"). Real-Mac check 8 decides whether a per-disk split exists.
struct MetadataLastUsedDates: LastUsedDates {
    func lastUsed(_ url: URL) -> LastUsedRecord {
        guard let item = NSMetadataItem(url: url),
              let date = item.value(forAttribute: NSMetadataItemLastUsedDateKey) as? Date else { return .noRecord }
        return .date(date)
    }
}
