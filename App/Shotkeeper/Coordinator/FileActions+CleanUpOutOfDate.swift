import Foundation
import ShotkeeperCore

/// The Clean Up list goes out of date (clean-up ticket 08, spec "App side", design §6 "List out of date"). While the
/// window is open, `CleanUpCheck` follows the index's change feed. For each event it reads the row again and hands
/// both to core's `CleanUpReviewState.noteIndexChange(_:)`, which decides what is a change. A changed listed row is
/// unticked and locked until Check Again. A change that touches no listed row only shows a banner. A setting that
/// changes where Clean Up looks counts as such a change too. Read-only: nothing here moves or writes a file or a row.
extension CleanUpCheck {
    /// Starts following the feed (`presentCleanUp`, every time the window is shown); does nothing while it already
    /// does, or when the index never opened. The subscription is made here, before the check starts, so a change
    /// during the check is judged against its list.
    func watchIndexChanges() {
        guard changesTask == nil, let index else { return }
        let changes = index.changes()
        changesTask = Task.detached { [weak self] in
            for await change in changes {
                // Read off the main actor, in feed order, right after the event: what the row is now.
                let row = try? index.lookup(id: change.id)
                let judged = CleanUpRowChange(change, row: row)
                guard let self else { return }
                await self.noteIndexChange(judged)
            }
        }
    }

    /// The window closed: the subscription ends with the task (nothing is listed for a closed window).
    func stopWatchingIndexChanges() {
        changesTask?.cancel()
        changesTask = nil
    }

    func noteIndexChange(_ change: CleanUpRowChange) {
        let before = state.outOfDateBanner
        state.noteIndexChange(change)
        announceBanner(ifChangedFrom: before)
    }

    /// Settings changed (`AppCoordinator.updateSettings`): when the folders Clean Up looks in are no longer the ones the
    /// list was made from, the list says so. Other settings (the age the window saves, the backend) change nothing
    /// here.
    func settingsChanged() {
        guard isOpen, let checkedScope, scope() != checkedScope else { return }
        let before = state.outOfDateBanner
        state.noteOtherChange()
        announceBanner(ifChangedFrom: before)
    }

    /// `process` put a trashed row back (Finder's Put Back or a drag out of the Trash, `ProcessingReport.putBackFromTrash`):
    /// that file may belong in the list now, and the feed's `.updated` for an unlisted row can't tell (ticket 08's gap).
    /// "Files changed since this list was made." Nothing is unticked (clean-up ticket 10).
    func fileCameBackFromTrash() {
        guard isOpen else { return }
        let before = state.outOfDateBanner
        state.noteOtherChange()
        announceBanner(ifChangedFrom: before)
    }

    /// VoiceOver says the banner when it appears or its text changes (design §11 "Out of date").
    private func announceBanner(ifChangedFrom before: String?) {
        guard let banner = state.outOfDateBanner, banner != before else { return }
        announce(banner)
    }
}
