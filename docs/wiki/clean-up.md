# Clean-up (wave 4): duplicates, never opened, Move to Trash

Spec `../specs/clean-up-2026-11.md` and tickets `../specs/clean-up-2026-11/tickets/` (on `t3/roadmap-2026-11`).
Integration branch `t3/cleanup`. Created by ticket 01 (the first of 01 and 02 to merge creates this page; every later
ticket appends dated lines). API map: [../core-api.md](../core-api.md).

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

## Verification
- 2026-11-28 (ticket 01): `SCRATCH=.build/linux-cu-01 scripts/test-linux.sh` green, 857 tests; `scripts/lint.sh` ok.
  `macos-app` CI: see the PR.
