# Clean Up (wave 4)

Spec `../specs/clean-up-2026-11.md` (on `t3/roadmap-2026-11` until it merges; *merged 2026-11-29, PR #51,
`120b707`*), tickets in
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

## Ticket 03: undo batches and trash records (lines from PR 53's body, added by ticket 07)
- 2026-11-28 (ticket 03): **Undo record kinds.** `UndoRecord.kind` is `.move` or `.trash`; a line with no kind reads as a move, and 0.3.0's lines read unchanged (tested with the exact lines). `appendTrash` writes `{"kind":"trash",…,"batch"}`, undone by the same no-replace revert as a move. 0.3.0 reading a newer log skips `trash` and `gone` lines.
  *Superseded 2026-11-29 (ticket 07):* a trash record is undone by `FileOrganizer.putBackFromTrash`, not the move's revert.
- 2026-11-28 (ticket 03): **`gone` lines.** `UndoLog.markGone(id:)` hides a record like an undo, so the menu's Undo moves to the record before it. Undoing a gone record throws `fileNotAtDestination` without touching anything. No-op if already undone or gone; `notFound` for an unknown id.
- 2026-11-28 (ticket 03): **Wave 2's sort menu changes.** The menu's Undo names the batch by its kind: "Undo Move to Trash: 12 screenshots" (one left: "Undo Move to Trash: <title>"), and "Undo Sort: N screenshots" only for a batch of move records. `RestoredToast.fromSort` also needs move records. Batch undo reuses wave 2's read-once `undo(ids:)`: 0.27 s for 1,000 records on the Linux box.
- 2026-11-28 (ticket 03): **Open for 09 / 02.** `FileOrganizer.move` creates missing parent folders and copies across volumes on `EXDEV`; research §3 rules out both for putting a file back from the Trash. The trash undo still uses it, as the ticket says.
  *Resolved 2026-11-29 (ticket 07):* see "Ticket 07" below.

## Ticket 06: Never opened
- 2026-11-29: **`LastUsedDates` has one "no record" case** (`LastUsedRecord.date(Date)` / `.noRecord`), not the spec's
  `.never`/`.unknown`: the research shows the API returns nothing for both (README "Where the research wins"). The app
  reads it with `NSMetadataItem(url:)` + `NSMetadataItemLastUsedDateKey` (`Platform/MetadataLastUsedDates.swift`), never
  `com.apple.lastuseddate#PS` and never the access time. "macOS may have no record" is said once, in the section note
  (design departure 2); no per-row note until real-Mac check 8 splits it by disk (design §5.5).
- 2026-11-29: **the plan lists a pool, and the age cuts it.** `cleanUpPlan(scope:age:lastUsed:calendar:…)` lists every
  never-opened screenshot older than the shortest age (1 month) as `CleanUpPlan.neverOpenedPool`, oldest first, and
  `neverOpened` is the part older than `age`. Changing the age (`CleanUpReviewState.setAge`) re-cuts the pool at once
  and reads no file, so design §5.3's re-listing spinner isn't needed. Cost: macOS's date and the fingerprint are read
  for every candidate older than 1 month, whatever age is chosen. The cut uses the dates read at the check (spec: read
  at listing time). The age is calendar months back from `checkedAt`; a screenshot exactly at the cutoff is not old.
  **For ticket 07:** a run that moves never-opened files must take them out of `neverOpenedPool` as well as
  `neverOpened`, or the next age change lists them again.
- 2026-11-29: **rules the spec left open:** a file in a listed duplicate group, kept copy or extra, is never in Never
  opened (story 19). A candidate that can't be fingerprinted counts in `skipped.unreadable`. The cheap checks (row,
  open, age) run before macOS's date, so `lastUsed` is asked only for real candidates. `opensRecordedSince` comes from
  the processor's settings snapshot. With it unset, the note says "Shotkeeper relies on macOS, which records opens
  from Finder but not from every app." (the design has no wording for that case). Show Only Ticked with nothing ticked
  here says "No ticked screenshots." (like ticket 05's departure 6). The check's announcement is "Found 9 duplicate
  copies and 38 screenshots never opened." (design §11), with either half left out at 0.
- 2026-11-29: **`AppSettings.cleanUpAge`** (default 3 months; a missing or unknown value decodes as the default; round
  trip and old-file tests in `SettingsTests`). `CleanUpCheck` reads it before each check (`ageSetting`) and saves the
  picker's choice through `AppCoordinator.updateSettings` (`saveAge`).
- 2026-11-29: **views in their own file** (`UI/CleanUpNeverOpened.swift`: header with the inline menu `Picker`, rows,
  empty line); `CleanUpRows.swift` only adds the second `Section`. Snapshots: `cleanup-list` now shows both sections
  with two duplicate groups (four didn't leave room for the second section), `cleanup-empty-never-opened`,
  `cleanup-empty-both`.
- 2026-11-29: **not done here:** the window-level test for ticked never-opened rows in a run (whichever of 06 and 07
  merges second adds it, README), and 07's `trashSelection` items with `.neverOpened`. **Real-Mac checks 8 and 9 not
  run** (no Mac here; they go to ticket 10's list): `kMDItemLastUsedDate` after nothing, Quick Look in Finder,
  double-click in Finder, `open`, Shotkeeper's Open, Preview's File > Open, Shotkeeper's Quick Look, then an external
  disk with indexing off and one in Spotlight's Privacy list; and `xattr -l` on system screenshots for
  `com.apple.quarantine`. Their results decide whether the per-row note (design §5.5) comes back. Also for a Mac: the
  inline picker inside the pinned header, and how long `NSMetadataItem(url:)` takes over a few thousand candidates.
- 2026-11-29 (verification): `SCRATCH=.build/linux-cu-06 scripts/test-linux.sh` green, 979 tests (2 skipped: the
  unreadable-file tests can't run as root in Docker); `scripts/lint.sh` ok. `macos-app` CI: see the PR.
- 2026-11-29 (PR 62 review fixes): **the Never opened pass reports progress** as a third phase,
  `CleanUpProgress.checkingOpens(done:total:)`: "Checking 412 screenshots for opens…", a bar, "31 of 412" (design §6
  has two phases; this copies the second's wording; snapshot `cleanup-checking-opens`). `total` is the candidates
  past the row, open and age checks, reported after each (macOS date, then fingerprint). The pass now uses
  `ContentFingerprint.computeWithSize` like the duplicates pass: a candidate whose size changed since the walk is left
  out, not counted unreadable. `cleanUpPlan`'s `lastUsed:` has no default any more (a forgotten one listed every old
  screenshot as never opened); duplicates tests pass `NoLastUsedDates()`. `CleanUpAge.cutoff` force-unwraps the
  calendar result (no reachable fallback). `SCRATCH=.build/linux-cu-06-fix scripts/test-linux.sh` green, 981 tests
  (2 skipped, as above); `scripts/lint.sh` ok. `macos-app` CI: see the PR.

## Ticket 07: Move to Trash
- 2026-11-29: **the run** is `ScreenshotProcessor.moveToTrash(_:dryRun:scope:isInICloud:progress:)` in its own file
  `ScreenshotProcessor+MoveToTrash.swift` (the README puts it in `+CleanUp.swift`; a sibling file keeps ticket 06's
  edits there conflict-free and still keeps it out of the main file). It is `async` like wave 2's `sort`, and the
  scope is a closure read once per file, so a folder changed during the run takes effect at once (spec "Scope is
  checked twice"). Check order, first failure wins: still at its path (`lstat`) → in scope → fingerprint → listed row
  → `done` / not restored → Keep copy (present, regular file in scope, not itself ticked → `keptCopyMissing`; bytes →
  `keptCopyDiffers`). A Keep copy out of scope reads "the kept copy is gone" (the spec has no reason for it). A listed
  row that disappeared or moved to another file reads "changed since the list was made".
- 2026-11-29: **symbolic links** (review of PR 49): `FileOrganizer.trash` on a link moves the link. The run's scope
  check `lstat`s the file (`CleanUpScope.isRegularFile`), so a link put in a listed file's place is refused as
  `outsideFolders`, and a link in place of the Keep copy doesn't count as kept (`keptCopyMissing`). Test
  `testASymbolicLinkInPlaceOfAListedFileIsNeverTrashed`.
- 2026-11-29: **undo of a trash record** (owed by PR 53's review): `FileOrganizer.putBackFromTrash` is one
  `renameNoReplace` from the stored Trash URL to `from`: no `createDirectory`, no copy fallback. `EEXIST` →
  `originalPathOccupied`; a missing source → `fileNotAtDestination`; any other errno (`ENOENT` folder gone, `EXDEV`,
  `EPERM`) → new `UndoError.cannotMoveBack(path, errno:)`, the file stays in the Trash and the record stays undoable.
  Ticket 09 splits those into its messages and owns the ENOENT order. `ScreenshotProcessor.undo` branches on kind:
  `.trash` calls `markPutBack` only (no `restored_by_undo`, no minimal row for a rowless copy).
- 2026-11-29: **the "no Trash" error code is logged**, not guessed further: `FileOrganizerError.trashFailed` gained
  `code` ("<domain> <code> / <underlying domain> <code>", never the message). The app logs each failed Trash call
  with `os.Logger` (subsystem `dev.shotkeeper.Shotkeeper`, category `clean-up`, public reason and code, no path).
  Real-Mac checks 3 and 4: `log show --last 10m --predicate 'subsystem == "dev.shotkeeper.Shotkeeper"'` after the
  attempt, and record the code here; if it isn't Cocoa 3328 (`featureUnsupported`), change `trashFailure(for:)`.
- 2026-11-29: **an undo record that can't be written** puts the file back with `putBackFromTrash`
  (`undoNotRecorded`). If that fails too, the file is in the Trash without a record: its row is marked trashed (so
  search doesn't offer it) and the report says `undoNotRecordedStillInTrash`, "Drag it out of the Trash in Finder"
  (corrected in the PR 61 review fixes from "Put it back from the Trash": Put Back is best-effort for batches).
  `trashedWithoutLocation` gets the same wording. Both count as not moved but leave the list.
- 2026-11-29: **menu Undo is off during a run**, like wave 2's sort: `FileActions.isRunGoing` (sort or Move to Trash)
  disables the menu row and makes `undoLast()` (also ⌘Z in the window) do nothing. A toast's Undo stays available,
  as in wave 2.
- 2026-11-29: **the confirmation** is a native `NSAlert` sheet (`CleanUpTrashAlert`). Cancel is the first button
  (↩); a local key monitor maps Esc to Cancel and ⌘⌫ to Move to Trash, ignoring ⌘⌫ for 0.5 s after the sheet opens
  and on key repeat, and never passing ⌘⌫ on to the window under the sheet. Move to Trash has no key equivalent of
  its own. The stack icon draws the first three files' images at 64 pt. The CI snapshots host the real alert's laid-out
  content view on a window-background backdrop (the alert's material doesn't render offscreen).
- 2026-11-29: **iCloud Drive** for the 30-day line is `URLResourceValues.isUbiquitousItem` (Darwin; false on Linux).
  Whether it is true for a Desktop synced to iCloud is real-Mac check 5.
- 2026-11-29: **toasts**: the run's summary is a new `ToastContent.trashed(TrashToast)` (Undo All only, subline up to 2
  lines); nothing moved is an error toast ("No screenshots were moved to the Trash: …"). "Moved back" after a trash
  undo uses `RestoredToast.fromTrash`; "in search again" only when a row came back (`UndoBatchResult.backInSearch`).
  The partial subline is generic ("2 couldn't be moved back; any still in the Trash stay there.", neutral since the
  PR 61 review fixes because a `cannotMoveBack` file is still in the Trash) until ticket 09 gives each error its own
  words. Both show with rename toasts off.
- 2026-11-29: **departures**:
  1. The window's "Left in place: <reason>" rows stay tickable; ticket 08 locks changed rows.
  2. After a run, a row that followed a kept rowless copy still shows that copy's old note until Check Again.
  3. Not done here: the window-level test for ticked never-opened rows, which goes to whichever of 06 and 07 merges
     second (06 isn't merged).
     *Done 2026-11-29 (06/07 integration):* see "06 and 07 together" below.
- 2026-11-29 (PR 61 review fixes): **the run tries only what the confirmation counted.** Core's public API is
  `moveToTrashDryRun(_:scope:isInICloud:)` and `moveToTrash(_:confirmed:scope:isInICloud:progress:)`; the run takes
  the confirmed dry run and tries only its `moved` files, each checked again. A file the dry run left ("still naming
  it", a missing kept copy) is never tried even if it became eligible since; it is reported with the dry run's
  reason, so moved + left + not tried = ticked. The unconfirmed `moveToTrash(_:dryRun:)` is internal (tests). This
  departs from the spec's `moveToTrash(_:dryRun:)` signature to make the rule hold in core. Progress counts the files
  tried. Test `testAFileLeftAtConfirmationIsNeverTrashedEvenIfItBecomesEligible`.
- 2026-11-29 (PR 61 review fixes): **the kept copy must be another file**: `isSameFile` compares symlink-resolved
  paths and `(systemNumber, systemFileNumber)`, so a folder swapped for a link, or a hard link, after listing can't
  make the Keep copy the file being trashed (`keptCopyMissing`).
- 2026-11-29 (PR 61 review fixes): **summaries count every ticked file**: the footer line and the toast name moved,
  left in place, in the Trash without Undo and (after Stop) not moved, each when over 0. A failed `markTrashed` or
  `updatePath` after a move goes to `TrashReport.indexErrors` (domain and code only); the app logs it at debug level.
  When every record of an Undo fails, a Trash batch says "none could be moved back; any still in the Trash stay
  there", not "moved or renamed since". The confirmation's ⌘⌫/Esc monitor acts only on the alert's own window.
- 2026-11-29, for ticket 09's reconcile: **`.trashedWithoutLocation` leaves a `done` row with no file.** The Trash
  call reported success without a URL, so the row is not marked trashed (there is no path to give it) and no undo
  record exists: the row stays `done` at the old path, where nothing is. Reconcile should find and settle it.
- 2026-11-29 (PR 61 review fixes): `SCRATCH=.build/linux-cu-07-fix scripts/test-linux.sh` green, 999 tests (1
  skipped, as before); `scripts/lint.sh` ok. `macos-app` CI: see PR 61.
- 2026-11-29 (06/07 integration, PR 62 merged first): **06 and 07 together.**
  - `trashSelection` sends ticked Never opened rows with `.neverOpened`, after the duplicate copies, in list order.
  - They go through the same dry run, confirmation and run. A never-opened file has no kept copy, so it gets the
    checks before the kept-copy ones (path, scope, fingerprint, row `done` and not restored). It must also still have
    its listed row: Never opened lists only indexed screenshots (spec "Old"), so an item without one is refused as
    `changedSinceListed`.
  - Not checked again: whether the file was opened since the list was made. The spec's list of checks and
    CODING_STANDARDS #1 have no such check, and the user ticked the file and confirmed.
  - `finishMoving` takes moved files (and ones in the Trash without a record) out of `neverOpened` and
    `neverOpenedPool` through `CleanUpPlan.removeNeverOpened(paths:)`, so an age change after a run doesn't list
    them again. It also unticks them.
  - Never opened rows left in place show "Left in place: <reason>" (`NeverOpenedRow.note`, also read by VoiceOver).
  - Snapshot `cleanup-finished-never-opened`.
  - The window-level app test stops at the confirmation (Cancel), like 07's other app tests: the app's
    `FileOrganizer` uses the real Trash. The run itself is covered in core.
- 2026-11-29 (06/07 integration): **the menu status during a run, against a settings problem.** "Moving to the
  Trash: 8 left" replaces "Idle" only, ranked like Sort Existing's line: a failure, "Not watching yet" (for example
  "Cloudflare account ID is not set") and the consent line keep theirs, and Stop Moving to Trash stays in the menu.
  `testUndoIsOffWhileARunMovesFiles` (CI run 46206217990) assumed a set-up backend. The fixture now sets one up, and
  the test first checks that the backend problem wins. The app is unchanged.
- 2026-11-29: **real-Mac checks for ticket 07, not run** (no Mac here; they go to ticket 10's list):
  - **4 (SMB share), a SHIP GATE.** Clean-up doesn't ship until it passes: `trashItem` must throw, the file must still
    be at its path, and the logged code is recorded here.
  - **1:** Put Back after one file and after 20, with the Finder Trash window closed and then open.
  - **2:** the resulting URL is non-nil every time.
  - **3:** external APFS, HFS+, exFAT and FAT32 disks (first trash with no `.Trashes`, Undo back), logging the code.
  - **5:** iCloud Desktop, a downloaded and an evicted file; whether `isUbiquitousItem` is true there.
  - **6:** two files with the same name: both kept.
  - **7:** without Full Disk Access: trash, `lstat`, rename back.
  - **Design §13:** Cancel is the default with ↩ and Esc; the ⌘⌫ guard (held key, double tap); the stack as the
    alert icon; toasts with the window in front; ⌘Z in the window against the app menu's Undo (`CleanUpKeyMap` since the
    merge of PR 60, see "Key routing").
- 2026-11-29 (PR 61, CI run 46211473760): **"Cancel is the default" failed in the test, not in the app.** The sheet
  test read the open sheet's Cancel `keyEquivalent` and got "" in all 8 windows. Probe (CI run 46213014174, macOS
  26.7.2): `make` leaves Cancel with "\r", and that makes Cancel `window.defaultButtonCell`. `beginSheetModal` then
  clears the default button's "\r" but keeps `defaultButtonCell` (the same with a button titled "Keep"), and ↩ clicks
  that cell (Apple docs `NSWindow.defaultButtonCell`). Without the explicit "\r", AppKit gives a first "Cancel" Esc and
  no default button, so `make` keeps setting it. The sheet test now checks `sheet.defaultButtonCell === cancel.cell`.
  The ⌘⌫/Esc rules had no test: they moved into `CleanUpTrashAlert.keyAnswer`, tested in `CleanUpTrashAlertTests`
  (0.5 s guard, key repeat, only the alert's window, Esc, other modifiers). The CI host is never active, so ↩ on the
  sheet can't be sent there: Design §13's real-Mac check above still covers ↩.

## Ticket 08: the list goes out of date
- 2026-11-29: **what counts as a change is decided in core by comparing rows.** The plan keeps a snapshot of each
  listed row (`CleanUpCandidate.indexRow`: path, status, restored by Undo, title, content hash, `processedAt`,
  `lastOpenedAt`). For each feed event the window reads the row again (`CleanUpRowChange`), and
  `CleanUpReviewState.noteIndexChange` locks the row only when it now differs, or is removed or gone. This departs
  from the ticket's wording ("a feed event (`.updated`, `.removed`) for a listed row's id marks that row changed"),
  which would also lock on events that change nothing in the list. The on-device text runner and Read Existing Text
  publish `.updated` for every row they read, so with them running, every listed row would lock. The spec asks for
  changes to files: "when files change while it is open" (story 43), and the flag is "set by index change-feed events
  for listed rows". So text is not a change, and an open of a duplicate copy is not one either. An open of a Never
  opened screenshot is a change. Comparing `processedAt` makes Analyze Again a change even when it keeps the title.
  Paths are compared row path to row path, never with the walked path, which can differ by a symlink.
- 2026-11-29: **events for no listed row** set "Files changed since this list was made" only for a new row, or for a
  `done` row with `processedAt` after `checkedAt` (named, or named again, since the check began). Other events (text,
  opens, renames of unlisted rows, removals) can't add a row to either list, so they show nothing. **Not seen, for
  tickets 09 and 10:** Finder's Put Back of a binned file while the window is open. `markPutBack`'s `.updated` looks
  like any other write to an unlisted row, since there is no earlier snapshot to compare with. Ticket 09's put-back
  rule can call `CleanUpCheck.state.noteOtherChange()` if the window should say so. A file renamed or deleted in Finder
  inside the organized folder publishes nothing, because that folder isn't watched. The run's checks catch it there
  (`missing`, which locks the row). Third gap (review of PR 64): a rowless copy in the watched folder that the
  watcher then renames comes back as `.inserted` at a new path. No listed row has that id or path, so its group
  shows only "Files changed…" and doesn't lock. The run catches it as `missing`.
- 2026-11-29: **a duplicate locks its whole group** (design §6): every copy is unticked, its checkbox and Keep This
  Copy are disabled, and it shows "Changed since the list was made". The Keep row shows it too. Keep is locked as well,
  because changing Keep would tick the old Keep copy. Never opened locks the row only. A Never opened file hidden by the
  age is locked too, and shows locked if the age brings it back. Space or Keep on a locked row beeps and says "This
  screenshot changed since the list was made. Check again to tick it." The banner counts locked rows. The design gives
  only the plural, so the singular is "1 screenshot changed since this list was made. It's unticked and can't be ticked
  until you check again." While rows are locked, that banner replaces "Files changed…". Its Check Again is disabled
  during a run. VoiceOver announces the banner when its text changes (feed and settings only: after a dry run the sheet
  speaks, and after a run the toast does).
- 2026-11-29: **a dry run locks too.** The ticket names "a run's `changedSinceListed` and similar skips". The spec says
  the flag is set "by a failed check during a run". The dry run before the confirmation is that check, so its skips are
  unticked and locked before the question, whatever the answer (`noteChanged(by:)`). "Similar skips" are all
  `TrashLeftReason.isSkip` reasons: changed, gone, out of the folders, kept copy gone or different, still being named,
  restored with Undo. Each means the file is no longer what was listed. A failed move (no Trash, permission, other)
  stays tickable so it can be tried again. A run-left row keeps its "Left in place: <reason>" note, which is more
  precise than "Changed…". The rest of its group shows "Changed since the list was made".
- 2026-11-29: **the run's own writes are not changes**: rows of the files a run tries are ignored while it moves, and
  rows of the files it moved after it ends (`markTrashed`, the row that follows a kept rowless copy). Without that, a run
  would lock the groups it just cleaned. Ticket 07's departure 2 (a kept rowless copy keeps its old note) stands.
  Review of PR 64: while it moves, those events are **held, not dropped**, and `finishMoving` judges them after the
  report. Only the moved files' events are dropped. A file the run left with a failed move (permission, no Trash) that
  was renamed or analyzed again meanwhile is locked. Before this change it stayed tickable.
- 2026-11-29 (review of PR 64, blocker): **a row locked while the dry run or the confirmation is open is never
  trashed.** The selection is taken before the dry run. A feed event can lock a row before `ask` returns: an open of a
  Never opened file, or a new title or analysis at the same path. The run's own checks see neither. After the answer,
  `CleanUpReviewState.startMoving(_:confirmed:)` keeps only files still listed, ticked and not locked. It drops the
  others from the selection and from the dry run's `moved` and `left`, and returns a `ConfirmedTrashRun`, or nil
  (nothing starts) when no file is left. That type has an internal init. The app's only run,
  `ScreenshotProcessor.moveToTrash(_ run: ConfirmedTrashRun, ...)`, takes it, so the app can't skip the rule.
  `moveToTrash(_:confirmed:)` is now internal (tests). Dropped files are not in the report, because they are already
  locked with "Changed since the list was made". Still open: a lock that comes during the run itself waits for its end
  (above), so the run's own checks are the only guard while it moves.
- 2026-11-29: **Check Again** clears the flags and remembers no tick or Keep for a file that changed itself, so it gets
  the new list's default (duplicate extras pre-ticked, Never opened not). The other copies in a locked group keep the
  ticks they had before the lock.
- 2026-11-29: **when the window listens:** `presentCleanUp` → `windowOpened()` subscribes before the check starts.
  Events during the check wait in the state and are judged against its list when it finishes: a row the list read
  after the change compares equal. Closing the window ends the subscription. Settings: `AppCoordinator.updateSettings`
  calls `CleanUpCheck.settingsChanged()`, which says "Files changed…" only when `scope()` differs from the checked
  scope. The age the window saves is not a scope change.
- 2026-11-29: **snapshots:** `cleanup-out-of-date` (a locked group and a locked Never opened row; the fixture locks
  them with `noteChanged(by:)` because its rows share one row id, so a feed event can't single one out). The existing
  `cleanup-finished-left` and `cleanup-finished-never-opened` now show the banner and the locked rows, since their left
  reason is `changedSinceListed`.
- 2026-11-29: **real-Mac checks not run** (no Mac here; they go to ticket 10's list): with the window open, rename a
  listed screenshot in Finder **in the watched folder** (the watcher's `process` moves its row; in the organized folder
  nothing is published, see above), and Edit name another in the search panel. Both rows' groups lock and the banner
  shows. Then: VoiceOver reads the banner, Space on a locked row beeps, the banner's Check Again works, and Read
  Existing Text running alongside locks nothing.
- 2026-11-29 (verification): `SCRATCH=.build/linux-cu-08 scripts/test-linux.sh` green, 1055 tests (2 skipped: the unreadable-file tests
  can't run as root in Docker); `scripts/lint.sh` ok.
  `macos-app` CI: see the PR.
- 2026-11-29 (verification, review fixes): `SCRATCH=.build/linux-cu-08-fix scripts/test-linux.sh` green, 1059 tests
  (2 skipped); `scripts/lint.sh` ok. `macos-app` CI: see the PR.

## Key routing (2026-11-29)
- 2026-11-29: **the cause of the ⌘A failure on `t3/cleanup`** (`testCommandAIsTheWindowsSelectAllNotTheMenus`, CI runs
  46204139499 at `b84c300` and 46205183299 at `a087551`): not wave 3, and not the main menu. SwiftUI `keyboardShortcut`
  buttons on the same letter, one with ⌘ and one with ⇧⌘, run the ⇧⌘ one for a plain ⌘ key in about a third of new
  windows, and keep that choice for the window. Ticket 05's hidden ⇧⌘A button (Select None) then took ⌘A: in 5 of 15
  Clean Up windows ⌘A unticked every copy; a bare two-button SwiftUI window did it in 7 of 20 (CI run 46208483919).
  PR 54's single run passed by chance. Users would hit it: the test's ⌘A has the characters and flags of a real
  one. Check Again's ⇧⌘R and the hidden ⌘R (Reveal) shared "r" the same way.
- 2026-11-29: **ruled out with probes** (PR 60's `[DEBUG-cmda]` runs, removed before merge): the CI test host never
  becomes the active app, even after 5 s of `activate(ignoringOtherApps:)`, so CI always takes the window's
  `performKeyEquivalent` route; no main menu item sent an action; the window answered ⌘A (`true`); no beep, and a second
  ⌘A to the same window did the same. The test host's SwiftUI menu has Edit > Select All (⌘A) and no ⌘W item.
- 2026-11-29: **the fix:** every ⌘ key of the window goes through core `CleanUpKeyMap` (exact modifiers, ⌘ or ⇧⌘;
  typed ASCII character, else the physical key), matched in `CommandKeyWindow.performKeyEquivalent`
  (`WindowPresenter.show(commandKeys:)`), which AppKit runs before the main menu. `CleanUpCheck.perform(_:close:)` runs
  the action. The zero-size `CleanUpKeyCommands` buttons and Check Again's `keyboardShortcut` are gone; the context
  menu still shows ⌘K, ⌘Y, ⌘R. `WindowPresenter.presentCleanUp` shows the window without a check, so the app test uses
  the app's own window. Tests: `CleanUpKeyMapTests` (Linux) and
  `testTheShiftAlwaysPicksBetweenTheTwoKeysOnALetterInNewWindows` (⌘A, ⇧⌘A, ⌘R, ⇧⌘R in 8 new windows; with the old
  buttons all eight passing had a chance of about 4%).
- 2026-11-29: **real-Mac check, replacing ticket 05's "zero-size key-command buttons" item:** with the app active and
  the window key, ⌘A ticks and ⇧⌘A unticks the section (over several openings of the window), ⌘R reveals and ⇧⌘R
  checks again, ⌘W closes only Clean Up, and ⌘A doesn't reach Edit > Select All. CI can't run this route (above).
- 2026-11-29 (PR 60 merged into ticket 07): **ticket 07's ⌘ keys go through `CleanUpKeyMap` too.** ⌘⌫ (Move to
  Trash…) and ⌘. (Stop, which also ends a Move to Trash run) were already in PR 60's map; 07's hidden ⌘Z button
  (Undo, the menu's) is now `CleanUpKey.undo` on "z", and ⇧⌘Z stays the menu's Redo. No hidden key buttons remain.
  The footer's Stop keeps SwiftUI's `.cancelAction` (Esc): an unmodified key with no letter, so it can't clash with a
  ⌘ key. `presentCleanUp` now also sets the Move to Trash sheet (`ask`) and `windowOpened()`, so the app test gets
  the app's own sheet. `CommandKeyWindow` passes no ⌘ key to the window's handler while a sheet is attached: under
  the confirmation, ⌘⌫ or ⇧⌘A can't reach the list. The sheet's own ⌘⌫ guard (0.5 s, key repeat, only the alert's
  window) is unchanged. `testTheShiftAlwaysPicksBetweenTheTwoKeysOnALetterInNewWindows` now also sends, in each of
  the 8 windows, ⌘Z, ⌘. on a running check, and ⌘⌫ on a real check's list: the confirmation sheet opens with Cancel
  as the default, keys under it do nothing, and Cancel moves nothing (no confirm: the real Trash).

## Ticket 09: when Undo can't put a file back, and Finder's Put Back
- 2026-11-29: **the error order is research §3's, decided by `lstat` only.** `FileOrganizer.putBackFromTrash` checks in this order:
  1. source `ENOENT` → `fileNotAtDestination`, the only "gone";
  2. any other source error → `cannotMoveBack(errno:)`;
  3. folder `ENOENT`/`ENOTDIR` → new `UndoError.folderGone`;
  4. something at the original path or `EEXIST` → `originalPathOccupied`;
  5. the rename's errno (`EPERM`, `EXDEV`…) → `cannotMoveBack`.

  A rename `ENOENT` is sorted again by steps 1 and 3. The `lstat` is a `FileOrganizer` seam
  (`init(renameNoReplace:trashPrimitive:lstat:)`), because root in Docker can't produce `EPERM`. **Found while doing
  it:** `UndoLog.moveBack` ran `fileExists` on the Trash path before the rename, and `fileExists` is false for `EPERM`.
  A Trash blocked by TCC would have read as emptied and got a `gone` line. Trash records now skip that check; move
  records keep it.
- 2026-11-29: **`EPERM` never counts as gone** (owed by the PR 50 review). In Undo it gives `MoveBackFailure.cantReachTrash`:
  the record stays undoable and the file stays in the Trash. In reconcile, `EPERM` on either path, or a fingerprint
  that can't be read, keeps the row.
- 2026-11-29: **gone records.** After `fileNotAtDestination` on a `.trash` record (`undo(id:)`, `undoLast()`,
  `undo(ids:)`), the processor writes a `gone` line through 03's `markGone` and runs `reconcileTrash()`, which removes
  the row. The menu's Undo moves to the record before it. A `.move` record's `fileNotAtDestination` is unchanged.
- 2026-11-29: **a `gone` line also for files put back by hand.** When reconcile or `process` puts a row back, its
  `.trash` records get `gone` lines: the file isn't in the Trash any more, so Undo of that record could only fail. The
  spec names `gone` only for an emptied Trash. This reuses the line ("leave `records()`") instead of adding a kind.
- 2026-11-29: **reconcile** (`reconcileTrash()`, `ScreenshotProcessor+CleanUpPutBack.swift`) only `lstat`s stored
  paths and reads fingerprints outside the Trash. It never lists `~/.Trash` or `.Trashes` (research §4). It runs:
  - at launch (`AppCoordinator.startServices`);
  - at every Clean Up check (`CleanUpCheck.check`, inside the detached task before `cleanUpPlan`, so Check Again
    reconciles too);
  - after a `fileNotAtDestination` undo.

  It removes a row with new `ScreenshotIndex.remove(id:ifTrashedAt:)`, a conditional delete. 01's `remove(id:)`
  could drop a row that Undo or the watcher put back between the read and the delete. Another file at
  `trashed_from` (different fingerprint) counts as "gone from both", since files moved elsewhere aren't followed. So
  `markPutBack` is only called after the fingerprint matched (owed by the PR 50 review).
- 2026-11-29: **the put-back rule in `process`** (owed by the PR 50 review) runs right after the "file exists" guard:
  before exclusions, Pause and consent (they are about analyzing, and a put-back analyzes nothing; without this an
  old screenshot put back by Finder without consent would stay out of search until reconcile), and before the hash
  lookup that skips trashed rows. It costs one `SELECT` per file (no index on `trashed_from`) and reads the file only when a trashed
  row came from that path (new `ScreenshotIndex.trashedRows(trashedFrom:)`). The file must no longer be at the row's
  Trash path. A copy taken out while the file is still in the Trash is analyzed as new (ticket 01's rule). Any answer
  but "it's there", `EPERM` included, counts as "left the Trash", so a blocked Trash never leads to an upload.
- 2026-11-29: **Finder's "Keep Both" is assumed to name the file "Invoice 2.png"** (suffixes 2–9). This is not an
  Apple document, so real-Mac check 1 must confirm it. Reconcile looks at those names only when another file has the
  original name. `process` maps "Invoice 2.png" back to "Invoice.png". Both still require the row's fingerprint. If
  Finder names it differently, the row is removed instead of put back, and the file is analyzed again when it is in
  the watched folder.
- 2026-11-29: **`.trashedWithoutLocation` leftovers** (owed by ticket 07): the run now marks the row trashed in place
  (`markTrashed(id:trashPath:)` with its own path, so `path == trashed_from`). That takes it out of search, since its
  file isn't there. Reconcile checks only that path: the file is back → put back; `ENOENT` → removed. Before this the
  row stayed `done` with no file, and reconcile, which looks only at trashed rows, couldn't find it without checking
  every `done` row (unmounted disks would have lost theirs).
- 2026-11-29: **the words** (owed by ticket 07: one line per error, design §8) are in core `MoveBackText`:
  - One file: design §8's table word for word. `ErrorToast` gains `.moveBack` (the message is the whole title),
    `revealPaths` / "Reveal in Finder" in the error toast's button slot, and a 6-line title limit.
  - Not in the design, so written here: several files with one reason ("Can't move the 3 screenshots back. Their
    folders no longer exist. The screenshots are still in the Trash."), mixed reasons ("…back: one is no longer in
    the Trash, 2 names are taken. Any still in the Trash stay there."), `EXDEV` ("It's on another disk than its
    folder.") and other errnos ("The file system refused (error N).").
  - The "Moved back" partial subline: "2 couldn't be moved back: no longer in the Trash." or the counted form. It
    falls back to 07's general line when a reason is unknown.
  - Reveal in Finder shows only files still in the Trash, never for "can't reach". It is not an open.
- 2026-11-29: **trash undos always go through `undo(ids:)` in the app**, even for one record (a one-file run's toast),
  so the failure comes back with its reason. When nothing came back, the menu's Undo of a Trash batch shows the error
  toast. Before, it only set the menu message.
- 2026-11-29: **a race covered:** when the watcher puts the row back before Undo's `markPutBack`, `recordUndone`
  counts the row as back when a `done` row is at the original path, so "in search again" stays right.
- 2026-11-29: **real-Mac checks for ticket 09, not run** (no Mac here; they go to ticket 10's list):
  - **1:** Finder's Put Back of a batch, then search shows the rows again, both in the watched folder (watcher) and
    outside it (reconcile at the next Clean Up open or launch). With the name taken, record Finder's "Keep Both" name.
  - **5:** Undo of an evicted iCloud Desktop file after it re-syncs; empty the Trash, then Undo, for the "no longer in
    the Trash" toast.
  - **7:** without Full Disk Access, `lstat` and the rename back; if TCC blocks them, the `EPERM` toast.
  - Reveal in Finder selects the file in the Trash.
- 2026-11-29 (verification): `SCRATCH=.build/linux-cu-09 scripts/test-linux.sh` green, 1063 tests (2 skipped: the
  root-in-Docker permission tests); `scripts/lint.sh` ok. New: `TrashPutBackTests` (seam 1), `MoveBackTextTests`,
  `FileOrganizerTests.testPutBackFromTrashChecksInTheResearchOrder`. Snapshots `toast-cant-move-back-emptied`,
  `toast-cant-move-back-name-taken`, `toast-cant-move-back-folder-gone`. `macos-app` CI: see PR 63.
- 2026-11-29 (review of PR 63): **an unmounted disk is not an emptied Trash.** A file trashed on an external or
  network disk answers `ENOENT` at its Trash path (`/Volumes/X/.Trashes/501/…`) and at `trashed_from` once the disk
  is unmounted. A source `ENOENT` now counts as gone only when the Trash folder (the Trash path's parent) `lstat`s fine
  (new `FileOrganizer.trashItemStatus(atPath:)`: `.there`, `.gone`, `.unreachable(path:errno:)`). Otherwise:
  - Undo throws new `UndoError.trashUnreachable(trashPath, errno:)`, mapped to `MoveBackFailure.cantReachTrash`, so
    the toast is design §8's "Can't reach the Trash to move “Invoice” back. Nothing changed. Undo is still in the
    menu." No `gone` line; the record stays undoable.
  - Reconcile keeps the row (`kept`). A row trashed without a location (path = `trashed_from`) is kept the same way
    when its folder doesn't `lstat`.

  Assumed: emptying the Trash leaves `.Trashes/501` in place. If it doesn't, such a row stays "can't reach" until the
  folder is back; real-Mac check 9 below shows which.
- 2026-11-29 (review of PR 63): **one undo-log read per reconcile pass.** `markRecordsGone` read the whole log once per
  row and `markGone` read it again (O(rows × log)). Now each pass collects its rows' moves and writes every `gone`
  line with new `UndoLog.markGone(at:_:)`: one read, one flush. A failed Undo no longer runs a whole
  `reconcileTrash()` on the main actor (`FileActions` is `@MainActor`). It settles only the failed records' rows
  (`settleNoLongerInTrash`), with the same rules and one read. The other trashed rows wait for the next launch or Clean
  Up check. `UndoLog` has a `read` seam so `TrashPutBackTests` counts reads.
- 2026-11-29 (review of PR 63): **"already back" instead of "the Trash may have been emptied".** A `gone` line written
  because a file was put back by hand (by `process` or reconcile) now carries `"back":true`
  (`UndoGoneReason.putBack`; old readers ignore the key). Undoing such a record throws new
  `UndoError.alreadyBack(from)` while something is at `from` (`lstat`), else `fileNotAtDestination` as before. An
  Undo that finds the file gone from the Trash, when the settle then finds it back in place (put back by hand, not yet
  reconciled), reports `.alreadyBack` too (`undo(id:)`/`undoLast()` throw it). New `MoveBackFailure.alreadyBack`,
  not in design §8, so written here:
  - one file: "“Invoice” is already back in “Receipts”.";
  - several: "The 3 screenshots are already back in their folders.";
  - counted: "one is already back";
  - "Moved back" subline: "1 couldn't be moved back: its name is taken. 1 was already back." It isn't counted as
    "couldn't".

  No Reveal in Finder. The app still shows the all-already-back case in the error toast's slot (no app change).
- 2026-11-29 (review of PR 63): **the put-back rule in `process` matches by folder, not by name.** This replaces the
  name part of the earlier "put-back rule" and "Keep Both" lines for `process`. It now takes a file whose fingerprint
  matches a trashed row whose Trash path no longer `lstat`s and that sits in the same folder as `trashed_from`,
  under any name. So a Keep Both name other than "Invoice 2.png" isn't analyzed again. The row from that exact path is
  tried first. Another name is taken only when the path has no row of its own (`markPutBack` would replace it). A file
  in a subfolder doesn't count. `keepBothOriginal` is removed: everything it found, the folder rule finds.
  Reconcile keeps the "Invoice 2…9" names: it never lists a folder, so a name is its only way to find a Keep Both file
  outside the watched folder.
  *Superseded 2026-11-29 (final review fixes, S1):* any folder, not only `trashed_from`'s.
- 2026-11-29 (review of PR 63): **migration 6, a partial index** `screenshots_trashed_from ON screenshots(trashed_from)
  WHERE status = 'trashed'`, no columns (`shippedColumns` gets `(6, [])`). `trashedRows(inFolder:)` (replaces
  `trashedRows(trashedFrom:)`) is a range on `trashed_from` ("folder/" up to "folder0") with `status = 'trashed'`
  as a literal: SQLite uses a partial index only when the query's WHERE has the index's own term
  (sqlite.org/partialindex.html). A test checks `EXPLAIN QUERY PLAN` names the index. Only trashed rows are in it, so
  the lookup `process` makes for every file stays cheap.
- 2026-11-29: **real-Mac check 9 for ticket 09, not run** (to ticket 10's list):
  1. Move a screenshot on an external disk to the Trash with Clean Up, then eject the disk.
  2. Relaunch Shotkeeper. The row must stay out of search and not be removed. Undo shows "Can't reach the Trash…",
     and Undo stays in the menu.
  3. Remount the disk, then Undo: the file is back and in search.
  4. Empty the Trash with the disk mounted, then check that `/Volumes/X/.Trashes/501` still exists (the assumption
     above).

  Check 1 also confirms that a differently named "Keep Both" file in the watched folder comes back without analysis.
- 2026-11-29 (verification, review fixes): `SCRATCH=.build/linux-cu-09-fix scripts/test-linux.sh` green, 1074 tests
  (2 skipped: the root-in-Docker permission tests); `scripts/lint.sh` ok. New tests are in:
  - `TrashPutBackTests`: unmounted disk, trashed without a location on an unmounted disk, `trashItemStatus`, already
    back via `process` and before reconcile, one log read per pass, any name in the folder, never over another row's
    path, the index's query plan;
  - `MoveBackTextTests`: already back;
  - `UndoLogTests`: the `back` gone line.

  `macos-app` CI: see PR 63.

## Ticket 10: integrate and verify (2026-11-29)
- 2026-11-29 (`98fca52`): **main merged into `t3/cleanup`** (merge commit, no rebase): only PR 59, whose `ci.yml`
  trigger `t3/cleanup` the branch already had, so nothing conflicted. Migrations run 1–6 with no gap (6 is ticket
  09's index-only migration; `shippedColumns` `(6, [])`); main has no migration of its own.
- 2026-11-29: **greps.** `git grep -n "trashItem\|recycle("` over `Sources App scripts` finds only
  `FileOrganizer.swift` (the primitive and `trashItemStatus`, its own Undo helper) and `scripts/lint.sh` (the rule and
  its self-test cases), plus a prefix match on `organizer.trashItemStatus(atPath:)` in
  `ScreenshotProcessor+CleanUpPutBack.swift`, an `lstat` and not the Trash call (the lint rule matches whole names). `lint-allow:
  trash` appears only in the spec, the tickets and the lint self-test's failing case. AGENTS.md and CODING_STANDARDS
  #1 carry only the new wording. Spelling: the only British spellings in clean-up's lines were two "behaviour"s in
  comments (`FileOrganizer.swift`, `+CleanUpPutBack.swift`), now "behavior". Older lines on main still say
  "behaviour"/"colour" in comments and one test class name. They're not clean-up's, so they're left as they are.
- 2026-11-29: **design §14 departures, all implemented**: against the polish spec 1–7 (menu item, "Undo Move to
  Trash: N screenshots", the status line with Stop Moving to Trash, toasts with rename toasts off, Undo All only with a
  2-line subline, Reveal in Finder in the error toast, key hints in tooltips and the context menu); against the
  clean-up spec 1–11 (one thumbnail and size per group, one "no record" note, the count beside the button, the menu
  wording, Undo All in the footer and ⌘Z, locked rows, Show Only Ticked, still-being-named copies disabled, ⌘⌫ with the
  0.5 s and key-repeat guard, the two extra undo messages, Reveal in Finder not counting as an open); against wave 2,
  Cancel as the default; against appkit-gotchas, no `.defaultAction` in the window.
- 2026-11-29: **"research wins" (tickets README), each implemented:** `trashItem` in core `FileOrganizer` and the
  lint names only that file (02); the default behind `#if canImport(Darwin)` (02); no Put Back promise in the
  confirmation, toasts, docs or CHANGELOG (07, 02, 10); Undo is one `renameNoReplace` from the stored Trash URL (07,
  09); "folder no longer exists" and "can't reach the Trash", source `ENOENT` first (09); only `ENOENT` means gone,
  `EPERM` never (09, and unmounted disks since the PR 63 review); one "no record" case and one note per section, read
  with `NSMetadataItem` (06); `.trashedWithoutLocation` kept as a defensive check (02, 07, 09); the iCloud 30-day line
  (07); the walk never touches `~/.Trash` or `.Trashes`, reconcile only `lstat`s (05, 09); no `NSFileCoordinator`
  (02). Network volumes: see the deviation below.
- 2026-11-29: **the spec's stories, against the code.** Met: 1–7, 9–14, 16–18, 20–28, 30–37, 39–42 and 45. Each was
  checked against the ticket that built it (above) and its tests. Met with a recorded deviation:
  - 8 (each copy's size): one size per group (design departure 1).
  - 15 (what counts as an open): as the spec lists it. Moving the selection while Quick Look shows is not an open
    (ticket 04).
  - 19 (a duplicate not listed again in Never opened): met. A file in a listed group, kept copy or extra, is never in
    Never opened (ticket 06).
  - 29 (no Trash): met, and **files on network disks are now left too**, with their reason (below).
  - 38 (Finder's Put Back as well as Undo): the research wins. Nothing promises Put Back. A file put back by Finder or
    dragged back gets its row back through `process` (watched folder, any name in the original folder) or reconcile
    (at launch and at every Clean Up check). Whether Finder offers Put Back for a batch is Apple's bug r. 23153124.
  - 43 (out of date): ticket 08 locks changed rows. Renames in Finder inside the organized folder publish nothing (that
    folder isn't watched), so the run's checks catch them as `missing`. A put-back while the window is open now says
    "Files changed" (below).
  - 44 (VoiceOver): the announcements are built (design §11), but no one has heard them on a Mac (real-Mac list).
- 2026-11-29: **snapshots.** Every name listed in the tickets README for 03 and 05–09 is in the artifact of CI run
  46219723614 (`40e9bf3`, PR 63 merged), light and dark. So are ticket 06's `cleanup-checking-opens` and
  `cleanup-finished-never-opened`, and 03's proposed `menu-undo-sort-batch`. I looked at them. **The four alert
  snapshots** (`cleanup-confirm`, `-surprises`, `-one`, `cleanup-nothing-can-move`) were 112 × 112 px, the padding
  only: `alert.layout()` alone left the alert's window unsized, so the hosted content view was 0 × 0. Now
  `AlertSnapshotView.laidOutSize(of:)` attaches the alert as a sheet to an offscreen window, as `ask` does, and takes
  the size AppKit gives it. In CI run 46221027150 (`99c4084`) all four showed their alert, but out of its window the
  surprises confirmation laid itself out again, wider, and drew text and buttons past the backdrop. So
  `AlertSnapshotView.host` now grows the backdrop until every visible view of the alert is inside it.
  `testTheAlertSnapshotsHaveTheAlertsSize` fails below 200 × 100 pt or when anything is drawn outside.
- 2026-11-29 (**deviation, ship gate: research check 4 not run; network volumes excluded instead**). Check 4 was
  "SMB share: `trashItem` throws, the file stays", and it was a ship gate. Parag chose to release 0.4.0 without manual
  QA (2026-11-28), and Apple documents nothing about `trashItem` on network volumes (research §1, "Silent"), so the
  check can't pass before shipping. The rule is now safe by construction. Move to Trash never tries the Trash for a
  file whose volume isn't local: `ScreenshotProcessor.isOnLocalVolume` reads `URLResourceKey.volumeIsLocalKey`, and
  an unreadable value counts as not local. The run leaves such a file as `TrashLeftReason.networkVolume`, "on a network
  disk". This happens after the list's checks, so a file that also changed says so, in both the dry run (the
  confirmation counts it: "1 is on a network disk and will be left in place.") and the run (checked again per file).
  It is not a skip, so the row stays tickable. The decision is made in core through the injected `isOnLocalVolume:`
  seam (`MoveToTrashNetworkTests`, Linux). Local external disks (check 3) still go to their `.Trashes`. To lift this,
  run check 4 on a Mac, and if `trashItem` throws and the file stays, drop the guard with a dated line here.
  `volumeIsLocal` for an SMB share, and for a disk image on a share, is part of that check.
- 2026-11-29: **the put-back hook (ticket 08's gap).** When `process`'s put-back rule brings a trashed row back,
  `ProcessingReport.putBackFromTrash` is true. `AppCoordinator.handle` then calls `CleanUpCheck.fileCameBackFromTrash()`,
  which, with the window open, sets "Files changed since this list was made" (`noteOtherChange()`; nothing unticked)
  and VoiceOver says it. Reconcile's put-backs need no hook: they run at launch and at the start of every check. Tests:
  `TrashPutBackTests.testTheReportSaysWhenProcessPutARowBack`,
  `CleanUpOutOfDateAppTests.testAFilePutBackFromTheTrashSaysFilesChanged`.
- 2026-11-29 (**deviation: the real-Mac pass not run; covered by user feedback after 0.4.0**, Parag's choice,
  2026-11-28). This is every real-Mac check from tickets 03–09 and research checks 1–9, in one list. Each goes into
  the per-release Mac checklist (workflow, 2026-11-28). Results go here, and Apple facts also go into
  `docs/research/trash-and-last-used.md`.
  - Research 1: Put Back after 1 file and a batch of 20, Finder's Trash window closed then open (07). Then search
    shows the rows again, in the watched folder (watcher) and outside it (reconcile at the next check or launch). With
    the name taken, record Finder's "Keep Both" name (09). A differently named Keep Both file in the watched folder
    comes back without analysis.
  - Research 2: `resultingItemURL` non-nil on every success.
  - Research 3: external APFS, HFS+, exFAT and FAT32 disks: first trash with no `.Trashes`, Undo back, log the error
    code (`log show --last 10m --predicate 'subsystem == "dev.shotkeeper.Shotkeeper"'`). If "no Trash" isn't Cocoa
    3328, change `trashFailure(for:)`.
  - Research 4 (no longer a gate, see above): an SMB share: `volumeIsLocal` is false and Clean Up says "on a network
    disk". To lift the guard: `trashItem` throws, the file stays, and the code is logged.
  - Research 5: iCloud Desktop, a downloaded and an evicted file. Is `isUbiquitousItem` true there? Undo after
    re-sync. Empty the Trash, then Undo, for the "no longer in the Trash" toast (09).
  - Research 6: two files with the same name both kept in the Trash.
  - Research 7: without Full Disk Access: trash, `lstat`, rename back; if TCC blocks it, the `EPERM` toast (09).
  - Research 8: `kMDItemLastUsedDate` after nothing, Quick Look in Finder, a double-click in Finder, `open`,
    Shotkeeper's Open, Preview's File > Open, Shotkeeper's Quick Look; an external disk with indexing off and one in
    Spotlight's Privacy list (06). `last_opened_at` after Shotkeeper's Open and Quick Look (04). How long
    `NSMetadataItem(url:)` takes over a few thousand candidates.
  - Research 9: `xattr -l` on system screenshots for `com.apple.quarantine` (06).
  - Ticket 09 check 9: an external disk's file trashed then ejected. After a relaunch the row stays out of search and
    Undo says "Can't reach the Trash…". After remounting, Undo works. After emptying the Trash, `.Trashes/501` still
    exists.
  - Ticket 05 and design §13: Space ticks without Quick Look or scrolling; ⌘Y Quick Look from this window doesn't set
    `last_opened_at`; pinned headers with the inline age picker; scrolling 1,000 rows; both Keyboard navigation
    settings; VoiceOver's announcements (§11); **listing time on a few thousand files** (spec "Further Notes").
  - Key routing: with the app active, ⌘A and ⇧⌘A, ⌘R and ⇧⌘R over several openings; ⌘W closes only Clean Up; ⌘A
    never reaches Edit > Select All.
  - Ticket 07 and design §13: Cancel is the default with ↩ and Esc; the ⌘⌫ guard (held key, double tap); the stack
    as the alert icon; toasts with the window in front; ⌘Z in the window against the menu's Undo; Reveal in Finder
    selects the file in the Trash (09).
  - Ticket 08: with the window open, rename a listed screenshot in Finder in the watched folder and Edit name another
    in search. Both groups lock and the banner shows. Then: VoiceOver reads the banner, Space on a locked row beeps,
    the banner's Check Again works, and Read Existing Text running alongside locks nothing. New in 10: Finder's Put
    Back into the watched folder with the window open shows "Files changed".
  - Ticket 04: whether search results flicker on Quick Look's `.updated`.
  - Ticket 10's migration on a real index: rows kept, `last_opened_at` and `trashed_from` NULL.

## Final review fixes (2026-11-29)
- 2026-11-29 (S1, stories 37 and 41): **`process`'s put-back rule matches by fingerprint from any folder.** Before,
  it looked only at trashed rows from the file's own folder, so `Organized/X.png` dragged out of the Trash onto the
  watched Desktop was analyzed and uploaded again. Now, before exclusions, Pause, consent and the hash lookup, a file
  whose fingerprint is a trashed row's, while that row's Trash path no longer `lstat`s, gets the row back at its new
  path (`markPutBack`) and `.alreadyIndexed`. It is not renamed or moved (story 41; spec "Watcher race" returns
  `.alreadyIndexed`): it stays where the user put it, as a restored row does. Order: the row from that exact path,
  then rows from its folder, then the rest, newest first; a row from another path only when the file's path has no
  row. A copy made while the original is still in the Trash is analyzed as new (spec lines on `lookup(byHash:)` and
  "Out of scope"). Cost per processed file: `hasTrashedRows()` on migration 6's partial index (the query plan is
  tested), and a fingerprint plus `trashedRows(withHash:)` (the `content_hash` index) only when some row is trashed.
  `trashedRows(inFolder:)` is gone.
- 2026-11-29 (S1, a decision for review): **a rowless twin that comes out after its indexed twin left the Trash takes
  the row.** Same fingerprint and the indexed file's Trash path empty: Shotkeeper can't tell the two apart. Taking
  the row uploads nothing, and the analysis was of identical content. While the indexed twin is still in the Trash,
  the twin is a fresh copy and is analyzed as new. Tests:
  `TrashPutBackTests.testAFileDraggedOutOfTheTrashIntoAnotherFolderIsPutBackWithoutAnalysis`,
  `testACopyInAnotherFolderOfAFileStillInTheTrashIsAnalyzedAsNew`, `testARowlessTwinComingBackAfterItsIndexedTwinWasTrashed`,
  `testProcessPutsBackAnyNameInAnyFolder` (replaces the folder-only test).
- 2026-11-29 (S2): **Undo runs off the main actor.** The menu's Undo, a toast's Undo and the Clean Up window's Undo
  All, ⌘Z included, run `undoLastAction()` / `undo(ids:)` in a detached task (`FileActions.startUndoLast()`,
  `startUndo(ids:)`; each file costs an `lstat`, a rename, a log line and an index transaction). The toast and the
  menu message come back on the main actor. The design has no progress for an Undo, so this is a busy state:
  `UndoActivity.isRunning` (observable, owned by `CleanUpCheck`). While it is set, `isRunGoing` is true, so the menu's
  Undo row is off; `startUndo` and `startUndoLast` return nil (a second click does nothing); the window's Undo All and
  Move to Trash… are disabled and beep. A toast's Undo stays available during a sort or a Move to Trash run, as in
  wave 2. The toast handler is now `async -> ToastContent?`. App test
  `ToastAndMenuTests.testOneUndoAtATimeAndQuitWaitsForIt`.
- 2026-11-29 (S3): **a file gone for good takes its older undo records with it** (the first option in the review,
  chosen because it matches ticket 03's `gone` meaning, "the file is no longer where the record put it"; the other
  option would have changed what a `.move` record's `fileNotAtDestination` means). When reconcile removes a row
  because its file is in neither the Trash nor where it was, `UndoLog.markGone(at:goneForGood:_:)` also marks
  `.leftTrash` every older active record that brought that file there, walking the log back from its `.trash` record
  by path. It stops at a record that took another file away from that path (a new screenshot reusing a name), or
  at an undone record that moved the file away. A row removed because another row has the path (N2) keeps its older
  records, because the file is still there. A file put back by hand keeps them too. Tests:
  `testAFileGoneForGoodTakesItsOlderRecordsWithIt`, `testAFilePutBackKeepsItsOlderRecords`.
- 2026-11-29 (S4): **quitting waits for files that are moving** (option (a)). The app had no `applicationShouldTerminate`.
  Now, while a Move to Trash run, a sort or an Undo moves files, it returns `.terminateLater`.
  `FileActions.finishForQuit()` then stops a run after the file in hand (an Undo can't stop mid-batch and runs to its
  end), waits for it, and replies `true`. After that nothing new starts. A move and its record are one synchronous
  step in core (`trashOne`, `sort`), and cancellation is checked only between files, so the app can't exit between
  them. Core test: `MoveToTrashTests.testAStopDuringTheTrashCallStillWritesThatFilesRecordAndRow`.
  - **Sparkle goes through this path.** In 2.10.1 its installer sends the app a quit Apple event
    (`NSRunningApplication.terminate`, "which gives the application or user a chance to delay or cancel the request",
    `Sparkle/InstallerProgress/InstallerProgressAppController.m` `sendTerminationSignal`). It installs only after
    the process has exited (`Sparkle/Autoupdate/AppInstaller.m` `listenForTerminationWithCompletion:`). Logout and
    restart send the same event.
  - **Why not (b), a pending line before the move:** (a) covers every quit AppKit sees, Sparkle's included. (b) would
    add a log line kind, an older-reader question and a reconcile rule. It would only add cover for a crash or a
    force quit between two synchronous calls.
  - **Real-Mac check:** quit during a 200-file Move to Trash. The app exits after the file in hand, and every file in
    the Trash has a record. Also: AppKit runs the main run loop in the modal panel mode while the reply waits, and
    main-actor tasks need the main queue served there. Same for an install-and-relaunch started mid-run.
- 2026-11-29 (N2): **reconcile never puts back over another row.** A row found at `trashed_from` or a "keep both" name
  whose path already has another row (e.g. a copy taken out while the original was in the Trash, analyzed as new) is
  removed instead: that row indexes the file. Test `testReconcileNeverPutsBackOverAnotherRow`.
- 2026-11-29 (N1, N3, N4): the CHANGELOG's put-back bullet now says when a put-back shows in search: at once in the
  watched folder; at the next launch or Clean Up check back where it was elsewhere; not when put anywhere else.
  `ScreenshotIndex.remove(id:)` is internal (tests only; reconcile uses `remove(id:ifTrashedAt:)`).
  `FileOrganizer.trash` checks its source with `lstat` (`itemStatus`), like its callers: `ENOENT`/`ENOTDIR` →
  `sourceMissing`, any other error goes to the primitive (test `testTrashChecksTheSourceWithLstat`).
- 2026-11-29 (N5, not done): files on network disks are still pre-ticked in the list, and the run leaves them as
  "on a network disk". Not ticking them would need the plan to read `volumeIsLocal` per candidate and a new per-row
  note in the window, with its snapshot. That isn't simple for a release with no manual QA, so it is left for after 0.4.0.
- 2026-11-29 (verification): `SCRATCH=.build/linux-cu-final scripts/test-linux.sh` green, 1109 tests (2 skipped:
  the root-in-Docker permission tests); `scripts/lint.sh` ok. `macos-app` CI: see PR 65.
- 2026-11-29 (re-check of the fixes, high, should-fix): S1 let `process` take any candidate whose Trash path did not
  `lstat` as gone, so with an unplugged disk (or `EPERM` from TCC) a copy could put the row back and mark the trash
  record gone while the original was still in that Trash, which Undo could then not move back. As of the commit after
  `6c728fc`, `putBackIfReturnedFromTrash` returns `TrashReturn` and reads candidates through `trashItemStatus`:
  `.there` skips, `.gone` puts back, `.unreachable` → `.cannotTell`, and `process` skips the file (`.alreadyIndexed`,
  nothing analyzed, row and records untouched). Tests `testACopyWhileTheTrashIsOnAnUnmountedDiskChangesNothing`,
  `testACopyWhileTheTrashAnswersEPERMChangesNothing`; 1111 tests (2 skipped), lint ok. Nits left for after 0.4.0: S3's
  walk with no trash record starts at the log's end (N-a); S3 can mark a still-undoable record in a contrived
  move-away/move-back case (N-b); a sort can start during an off-main Undo (N-c, renames still fail rather than
  replace); quit waits for a long Undo All with nothing on screen (N-d); a second quit request starts a second wait
  (N-e); a toast Undo or ⌘Z refused during a run gives no feedback (N-f); `process` at rank 0 still replaces another
  row at `url` where reconcile refuses (N-g).

## Verification
- 2026-11-28 (ticket 01): `SCRATCH=.build/linux-cu-01 scripts/test-linux.sh` green, 857 tests; `scripts/lint.sh` ok.
  `macos-app` CI: see the PR.
- 2026-11-29 (ticket 05 review fixes, merged with ticket 01): `SCRATCH=.build/linux-cu-05-fix scripts/test-linux.sh`
  green, 904 tests (1 skipped: the unreadable-folder test can't run as root in Docker); `scripts/lint.sh` ok.
  `macos-app` CI: see PR 54.
- 2026-11-29 (main merged into `t3/cleanup`, merge commit, no rebase): main's wave 3 (PR 52), docs PR 51, the midnight
  test fix (PR 56), the CI artifact fix (PR 57, `ci.yml` taken from main) and the 0.3.0 CHANGELOG. Conflicts: both
  sides' dated lines kept in `index.md` and `workflow.md`; `scripts/lint.sh` keeps main's AppIntents/CoreSpotlight
  core-imports rule and clean-up's `trash` rule (self-test 51: main's 2 new imports on clean-up's 49);
  `WindowPresenter` keeps clean-up's `window(id:)` and main's `bringToFront(id:)`. Migrations 1–5 and
  `shippedColumns` merged without conflict; `docs/core-api.md` auto-merged with both. Wave 3 story 19 closed with
  `FindScreenshotsRequestTests.testATrashedRowIsNeverReturnedThoughItsFileExistsInTheTrash`
  ([shortcuts-spotlight](shortcuts-spotlight.md)). `SCRATCH=.build/linux-cu-merge scripts/test-linux.sh` green, 946
  tests (1 skipped); `scripts/lint.sh` ok, no bare test `for await`. **`macos-app` CI did not run** for the push
  (`8e7ef1d`): `ci.yml`'s push trigger lists `'t3/clean-up'`, but the branch is `t3/cleanup`, and no PR is open from
  it. Not worked around; to fix in `ci.yml` or by opening the integration PR.
- 2026-11-29 (ticket 04): `SCRATCH=.build/linux-cu-04 scripts/test-linux.sh` green, 875 tests; `scripts/lint.sh` ok.
- 2026-11-29 (ticket 07): `SCRATCH=.build/linux-cu-07 scripts/test-linux.sh` green, 947 tests (1 skipped, as
  before); `scripts/lint.sh` ok (no new `trashItem` caller). `macos-app` CI: see PR 61.
- 2026-11-29 (key routing fix, PR 60, ticket 06 merged in): `SCRATCH=.build/linux-cu-fix-cmd-a scripts/test-linux.sh`
  green, 987 tests (2 skipped); `scripts/lint.sh` ok. `macos-app` CI: see PR 60.
- 2026-11-29 (PR 60 merged into ticket 07): `SCRATCH=.build/linux-cu-07-km scripts/test-linux.sh` green, 1038 tests
  (2 skipped); `scripts/lint.sh` ok. `macos-app` CI: see PR 61.
