import Foundation
import ShotkeeperCore

/// Fix a title from the search window (wave 2 tickets 07–09). Edit name renames through the same entry point as the
/// toast, `ScreenshotProcessor.rename(_:to:)`: the sanitizer and the filename style, no-replace "Name 2" through
/// `FileOrganizer`, an undo record, the index row moved and its title marked as the user's (CODING_STANDARDS #1).
/// Ticket 08 adds Analyze Again here (and gives `FileActions` the queue).
extension FileActions {
    /// Edit name in the search panel. The rename runs off the main actor (the panel shows a spinner only if it takes
    /// over 0.3 s); then the menu's "Undo: <new title>" follows it. Errors are thrown as they are, and the panel's
    /// core state turns them into readable lines (`SearchWindowState.finishEdit(_:failed:)`).
    func renameFromSearch(_ url: URL, to name: String) async throws -> ManualRenameResult {
        guard let processor else { throw Self.indexNotOpen }
        let result = try await Task.detached { try processor.rename(url, to: name) }.value
        host?.clearMessageAfterSuccess()
        host?.refreshHistory()
        return result
    }
}
