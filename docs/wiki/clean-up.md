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
