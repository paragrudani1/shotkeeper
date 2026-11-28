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

## Ticket 01: index migration (opens and the Trash)
- 2026-11-28: **migration 5** adds `last_opened_at REAL` and `trashed_from TEXT` (both nullable, NULL for existing
  rows), in one line `addColumns("last_opened_at", "trashed_from")`, with `shippedColumns` `(5, [...])`. Claimed
  number: 5 (main and `t3/cleanup` had 1–4). Re-check at merge: a migration merged first moves this one up.
- 2026-11-28: **`ProcessingStatus.trashed`** (TEXT value, no schema change). A trashed row has `status = trashed`,
  `path` = the file's path in the Trash (path still means "where the file is now"), `trashed_from` = where it was.
- 2026-11-28: **first per-column merge rule.** `IndexColumn` gained `upsert:` (the `ON CONFLICT DO UPDATE SET`
  expression, default `excluded.<name>`). `last_opened_at` keeps the later of the stored and saved values, so a stale
  save by `process` or `reanalyze` never erases an open; when the save changes `content_hash` it takes the saved value
  (`process`'s fresh entry for changed content has nil: the open was of another image). `saveAnalyzedAgain` does not
  write either new column.
- 2026-11-28: **new APIs**, each publishing under the index lock after the commit: `recordOpened(id:at:)` (`.updated`;
  `done` rows only; keeps the later date), `markTrashed(id:trashPath:)` (`.updated`; `done` rows only; one UPDATE
  sets `trashed_from = path, path, status`), `markPutBack(trashPath:originalPath:)` (`.updated`; only a trashed row
  at `trashPath`), `remove(id:)` (`.removed`; index data only, never a file). `markTrashed` and `markPutBack` replace
  a stale row at their target path (publishing its `.removed` first), as `updatePath` does: e.g. a trashed row whose
  file Finder put back before reconcile ran, when another file then takes its name in the Trash.
- 2026-11-28: **rule for later waves: every entry point that acts on a row requires `status == done`.** Wave 3's
  Spotlight sync treats a non-`done` row as absent. Trashed rows are already out of search (results and counts),
  Recent, the menu count and wave 2's `sortPlan` through their `done` filters; excluded explicitly (each tested):
  `lookup(byHash:)` (a fresh copy of a binned screenshot is analyzed as new, not `.alreadyIndexed`),
  `newestPendingTextRow()`, `recordOpened`, and Analyze Again, which refuses a trashed row as `.refused(.missing)`
  (before and after the analysis) rather than wave 2's `.notDone`, whose copy says "being processed right now".
- 2026-11-28: **downgrade risk, not guarded:** an older build reads `trashed` as `.pending` (its decode fallback) and
  would queue the file in the Trash at launch. A downgrade means installing an older build by hand.
  *Corrected 2026-11-28 (review of PR 50):* an older build does not re-queue it, because its launch re-queue filters on
  the text `'pending'` in SQL, and the new columns survive its upserts. What it does do: its text runner may read text
  from a trashed row whose text is queued (on device), `lookup(byHash:)` treats the trashed row as not final so a fresh
  copy is analyzed as new, and `stats().count` includes trashed rows.
- 2026-11-28 (review of PR 50), for ticket 09: `lookup(byHash:)` skips trashed rows, so `process` analyzes a file put
  back by Finder again (an upload) unless the put-back rule runs before the hash lookup. And `markPutBack` trusts its
  caller: check that the file at `originalPath` is this row's (hash, or Finder's "keep both" name) before calling it.

## Ticket 04: record opens
- 2026-11-29: **the rule is core's `ScreenshotAction.countsAsOpen`**, and the one entry point is
  `ScreenshotProcessor.recordOpened(rowID:after:)`. It writes nothing for an action that doesn't count, so an extra
  app call can't add an open. `recordOpened(at:after:)` (by file) only finds the row, for the toast's Edit name, which
  holds a URL. `SearchKey.action` maps keys to actions. Space maps to nil (Quick Look or a typed space).
- 2026-11-29: **where each open is recorded, always after the action succeeded:**
  - `SearchResultActions`: Open, Reveal, Copy Image, Copy Text (only `.copy`; no text, failed or a dropped late copy
    record nothing), Quick Look (when `openQuickLook` shows it), and drag out (`draggingSession(_:endedAt:operation:)`
    with a non-empty operation; a refused or cancelled drop records nothing).
  - The menu's Recent rows: Open, and ⌥ for Reveal.
  - `FileActions`: Edit name (toast and search) and Use This Name, counted as renaming.
  - The coordinator: Analyze Again on `.updated` only. `.notSaved`, refused and skipped are not successes.
  - Clean Up (05–09) never calls it.
- 2026-11-29: **a decision for review:** moving the selection while Quick Look shows is `select`, not an open. Only
  opening Quick Look counts, for the row selected then. The spec counts "Quick Look (Space/⌘Y)", and arrowing through
  previews is closer to browsing results.
- 2026-11-29: **`opensRecordedSince`** is set in `AppCoordinator.openStorage()` once the index opens, through
  `AppSettings.startCountingOpens(at:)` (only when nil). It is saved and also put in `settings` in memory, so a later
  Settings change can't write it back as nil. If the index never opens, nothing can be recorded, and it stays unset.
- 2026-11-29: **`process` and opens:** `process` can only meet an open of a `done` row when the file's content changed.
  The same content is skipped as `.alreadyIndexed` before any save. 01's rule then drops the open, because it was of
  the old image. An open after the new save survives stale saves (`RecordOpenedTests`). Analyze Again racing an open
  keeps it.
- 2026-11-29: **not done yet:** real-Mac check 8, for Shotkeeper rows only (`last_opened_at` and
  `kMDItemLastUsedDate` after Shotkeeper's Open and Quick Look), and whether search results flicker on Quick Look's
  `.updated`. No coalescing was added, because no flicker has been seen.

## Verification
- 2026-11-28 (ticket 01): `SCRATCH=.build/linux-cu-01 scripts/test-linux.sh` green, 857 tests; `scripts/lint.sh` ok.
  `macos-app` CI: see the PR.
- 2026-11-29 (ticket 04): `SCRATCH=.build/linux-cu-04 scripts/test-linux.sh` green, 875 tests; `scripts/lint.sh` ok.
