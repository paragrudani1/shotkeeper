# Clean Up (wave 4)

Spec `../specs/clean-up-2026-11.md` (on `t3/roadmap-2026-11` until it merges), tickets in
`../specs/clean-up-2026-11/tickets/`, Trash research [../research/trash-and-last-used.md](../research/trash-and-last-used.md).
Integration branch `t3/cleanup`, cut at `08a677e` (main with waves 1 and 2). Every ticket appends dated lines here.

## Decisions
- 2026-11-28 (`2e88dbc`, ticket 02): **one Trash choke point.** `FileOrganizer.trash(_:) -> URL` is the only code
  that puts a user file in the Trash; only Clean Up may call it (ticket 07). The default primitive is
  `FileManager.trashItem(at:resultingItemURL:)`, not `NSWorkspace.recycle`: Apple DTS gives both the same Put Back
  bug (r. 23153124), and `trashItem` is synchronous, documents the resulting URL and needs no AppKit (research §1).
  It sits behind `#if canImport(Darwin)` because Linux Foundation has no `trashItem`; on Linux it throws
  `.noTrashOnVolume` and no test calls it on macOS. Not wrapped in `NSFileCoordinator` (deadlock report).
- 2026-11-28 (`2e88dbc`): **errors never delete.** `.trashFailed(path:reason:)` (`TrashFailure.noTrashOnVolume`,
  `.permission`, `.other("<domain> <code>")`, never the error's message, which can hold a path) leaves the file at
  its path; a success with no URL throws `.trashedWithoutLocation` (defensive, Apple documents no such case).
  `noTrashOnVolume` is assumed to arrive as Cocoa `featureUnsupported`; Apple documents no code. A wrong guess only
  changes the message (it falls to `.other`); real-Mac checks 3 and 4 (tickets 07, 10) must log the real code.
- 2026-11-28 (`2e88dbc`): **the written exception** is in AGENTS.md "Rules" and CODING_STANDARDS #1, from the spec's
  drafts with the research's changes: it names `FileOrganizer.trash` (core, `trashItem`) and promises nothing about
  Finder's Put Back. `scripts/lint.sh` rule `trash` allows `trashItem(`/`recycle(` only in
  `Sources/ShotkeeperCore/Files/FileOrganizer.swift` (Sources, App and Tests checked) and accepts no `lint-allow`
  marker; `file-op` no longer lists them.
- 2026-11-28: left as is: `SetupView`'s "It never deletes a file" stays true (the Trash is not deletion) and
  `WorkspaceActions`'s comment stays true (it still moves nothing). Ticket 07 decides whether setup copy mentions
  Clean Up.

## Ticket 05: the Clean Up window, duplicates (read-only)
- 2026-11-28 (`c15247e`): **the plan** is `ScreenshotProcessor.cleanUpPlan(scope:digest:progress:)` in
  `ScreenshotProcessor+CleanUp.swift`; ticket 06 adds the spec's `age:lastUsed:` half. It reads only sizes seen
  twice **with a `done` copy among them** (a size bucket with no `done` row can't produce a listed group, so it is
  never read), digests them with `ContentDigest` (FNV-1a 64 over every byte, 1 MiB chunks), and lists a group only
  with a `done` copy. Rows are matched to files by symlink-resolved path. Groups are ordered newest kept copy first.
- 2026-11-28 (`c15247e`): **scope details** the spec left open. A file directly in the watched folder is judged by
  the watched folder's rule (row or screenshot name) even when that folder is also the organized folder or inside
  it. Packages are found with `isPackage` on macOS plus a fixed extension list (`CleanUpScope.packageExtensions`) so
  Linux tests check the same rule. `skipped.outsideScope` counts image files the walk saw and the scope refused
  (symbolic links, non-screenshots without a row in the watched folder); hidden files are never looked at, so they
  aren't counted. `skipped.stillProcessing` counts files with a non-`done` row that are not shown in a listed group.
  A subfolder that can't be listed is left out silently; only the two roots report `missing`/`unreadable`.
- 2026-11-28 (`c15247e`): **departures from the design**, ticket 05:
  1. The list is a `ScrollView` with a `LazyVStack` and pinned section headers, not a SwiftUI `List` (design §2):
     selection is our indigo tint and ↑/↓/Space are handled by the view (`focusable(interactions: .edit)`,
     `onKeyPress`), so Space can never Quick Look or scroll.
  2. A `done` copy restored with Undo that is not the Keep copy is shown with a disabled checkbox and the note
     "Restored with Undo" (the run would skip it as `restoredByUndo`; design §5.2 has no note for it).
  3. A sixth Keep tooltip, "Kept: the copies are alike, so the first by name is kept", when every rule ties and
     the shortest path decided (design §5.2 lists five).
  4. "3,512 files checked at 4:24 PM." shows from 1,000 files checked (design §6 "Many results" gives no number).
  5. The centered "Can't find your folders" state also covers neither folder being listable for other reasons
     ("Can't open your folders" when none is missing).
  6. Show Only Ticked with nothing ticked says "No ticked copies." under the Duplicates header.
  7. ⌘⌫ beeps until ticket 07 wires Move to Trash… (the button stays disabled).
- 2026-11-29 (PR 54 review fixes): **closing the window stops the check.** `WindowPresenter.show(onClose:)` observes
  `NSWindow.willCloseNotification`, which every close path ends in (⌘W's `close(id:)`, the close button, the main
  menu's Close); `WindowPresenter.showCleanUp` passes `CleanUpCheck.stop()`, which cancels the detached walk. Closing
  after the list is shown changes nothing. App test `testClosingTheWindowStopsTheCheck` (slow injected digest).
- 2026-11-29: **hard links are one file.** The walk also de-duplicates by `(.systemNumber, .systemFileNumber)`
  (volume and file number from `attributesOfItem`). The file is listed once: at the path with an index row when only
  a later path has one (so a link on the Desktop, walked first, can't hide the indexed file), else at the first path
  walked. Core tests use `link(2)`.
- 2026-11-29: **the fingerprint comes before the digest.** Each compared file is fingerprinted, then digested; if
  the fingerprint's size differs from the walk's, the file changed after the walk and is left out (not counted as
  unreadable; Check Again lists it). A change during the digest leaves a stale listed fingerprint, which ticket 07's
  "changed since listed" check refuses.
- 2026-11-29: **folders Finder hides are not walked** (Darwin `isHiddenKey`, in addition to "." names), in the spirit
  of research §4: with the home folder as the organized folder, walking `~/Library` is slow and reads other apps'
  data, which can bring up privacy prompts. The flag is read only on macOS; `cleanUpPlan`'s internal
  `isHiddenFolder:` parameter lets Linux tests check the rule. `ContentDigest` drains an autorelease pool per 1 MiB
  chunk on Darwin, so a long walk doesn't keep every chunk alive until it ends.
- 2026-11-29: **key routing test** `CleanUpKeyRoutingTests` hosts `CleanUpView` in a real `NSWindow` (built by
  `WindowPresenter`) with a main menu that has Select All (⌘A) and Close (⌘W), adding stand-ins when the test host's
  menu lacks them. ⌘A and ⌘W go through `NSApp.sendEvent` when the window can become key, else through the window's
  `performKeyEquivalent` (the step AppKit runs before the main menu); Space goes through `NSWindow.sendEvent`. It
  checks the window's actions ran and the menu's Close did not. It does not replace the real-Mac check below.
- 2026-11-28: **real-Mac checks for ticket 05 not run** (no Mac here; they go to ticket 10's list): Space ticks in
  the list without Quick Look or scrolling; ⌘Y Quick Look from this regular window (`quickLookPreview`, with the app
  delegate also answering `acceptsPreviewPanelControl` for the search panel); the zero-size key-command buttons
  (⌘K, ⌘Y, ⌘R, ⌘A, ⇧⌘A, ⌘T, ⌘., ⌘W) reaching the window before the SwiftUI main menu's Select All/Close; pinned
  headers; scrolling 1,000 rows; both Keyboard navigation settings; VoiceOver. **Listing time on a few thousand
  files is not measured yet** (spec "Exact duplicates", "Further Notes"): add the numbers here when measured.
