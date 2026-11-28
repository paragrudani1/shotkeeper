# Wave 3: Shortcuts actions and Spotlight (2026-11-28)

Implementation notes and deviations for the [wave 3 spec](../specs/shortcuts-spotlight-2026-11.md) and its tickets in
`../specs/shortcuts-spotlight-2026-11/tickets/` (both on `t3/roadmap-2026-11` until it merges). Integration branch
`t3/wave3`, cut from `t3/wave2`. API map: [../core-api.md](../core-api.md). The spec's requirements are not edited;
deviations go here. Ticket 02 created this page; later tickets append dated lines.

## Decisions (Parag, 2026-11-28)
- 2026-11-28: **D1 = require macOS 15**, against the spec's recommendation to keep 14. PR #31, merged into main as
  `6805e4c`. Where the spec says macOS 14 (headings, story 22, the probe target), read macOS 15. Source: workflow,
  ["Wave 3 decisions (Parag)"](https://github.com/paragrudani1/shotkeeper/blob/c8b3f6b825a8816ead0a6d1a3499490c917ade44/docs/wiki/workflow.md#L382-L385)
  and ["PR #31 merged"](https://github.com/paragrudani1/shotkeeper/blob/c8b3f6b825a8816ead0a6d1a3499490c917ade44/docs/wiki/workflow.md#L409-L411).
- 2026-11-28: **D2 = A, rely on macOS Spotlight.** No Core Spotlight code and no Shotkeeper items in system search:
  plain Spotlight finds screenshots by file name, Finder tags and Finder comment. D3 and D4 are moot, and so is the
  spec's whole "if D2 = B or C" section (tickets README, "Spec sections that no longer apply"). Same workflow lines.
  Until the overnight check (2026-11-29) passes, nothing claims that Spotlight finds text inside screenshots.
- 2026-11-28: **The Find action returns `[IntentFile]`, not `FileEntity`; no `IndexedEntity`** (tickets README,
  "Where D1 = macOS 15 changes the spec's macOS 14 assumptions"). Reasons:
  - the files go straight into the next shortcut step; bookmark-based IDs matter only when a shortcut stores a
    screenshot for later, which no user story asks for;
  - a `FileEntity` is an `AppEntity` whose properties become visible to system intelligence features, which the
    spec's Privacy section says needs its own privacy review;
  - the only discovery check that ran (probe, 2026-11-28) used `[IntentFile]`;
  - `IndexedEntity` exists to put entities into Spotlight, which D2 = A declined.

  This is a lasting choice: saved shortcuts store the output type, so switching later could break them. If Parag
  wants rename-proof stored references, that is a new ticket with a privacy note, decided before ticket 03 merges.

## Privacy rules (2026-11-28)
- Both actions run on the Mac. Find Screenshots reads the index and returns file references to the shortcut the user
  built; nothing is uploaded and no image goes to a model, so `UploadConsent` is not involved.
- Logs from the actions record only counts and timings, never the query text, titles or paths. `FindScreenshotsRequest`
  itself logs nothing.
- D2 = A adds nothing to system search beyond the existing Finder tags and comment, under the existing "Write Finder
  tags and comment" switch.
- Core may not import `AppIntents` or `CoreSpotlight` (`scripts/lint.sh`, core-imports). Reviewers check any new
  output field of an action against these rules, as with CODING_STANDARDS #2.

## Ticket 02: `FindScreenshotsRequest` in core (2026-11-28)

### What was built
- `Sources/ShotkeeperCore/Search/FindScreenshotsRequest.swift`: holds text, type, date, source and limit. The limit is
  clamped to `FindScreenshotsRequest.limits` (1…50) in `init`, default 1, and the fields are `let`, so the clamp
  holds. `query` builds the search window's `ScreenshotQuery`; the source goes through `SourceKey`, so "x.com" finds
  "X", and a blank source is no source filter. The batch `paths` filter is not exposed.
- `run(in:fileExists:now:calendar:) -> [URL]` asks `index.search` for `limit + missingFileAllowance` (20) rows,
  drops rows whose file doesn't exist, and returns the first `limit` paths in ranked order. No match: an empty list.
  An index error is thrown as it is; the app's adapter (ticket 03) turns it into `UserFacingError.problem(for:)`'s
  short text.
- Which rows: exactly what `ScreenshotIndex.search` returns, so `done` rows only, restored-by-undo rows included.
- The date parameter is a `DateFilter?`. The action offers only the presets (Any time, Today, Yesterday, Last 7 days,
  Last 30 days); ticket 03's `AppEnum` maps to them. The core type accepts `.days(from:through:)` too, unused.
- `scripts/lint.sh`: `AppIntents` and `CoreSpotlight` are named in the core-imports rule, with one planted self-test
  case each. Core's imports are an allow-list, so these two were already rejected; the change makes the rule
  explicit and keeps a test that fails if the allow-list ever admits them.

### Decisions and notes
- 2026-11-28: **more than `limit + 20` missing files gives a shorter list, not a longer scan.** If the 21st row
  beyond the limit is also missing, the action returns fewer files than asked for (tested). The spec fixes the
  lookahead at 20; a deeper scan would be a spec change.
- 2026-11-28: **trashed rows (wave 4) are not on this branch.** `ProcessingStatus` on `t3/wave3` has `pending`,
  `done`, `failed`, `skipped` only. Note for whichever lands second of this ticket and clean-up's status ticket:
  add a "trashed rows are not returned" test to `FindScreenshotsRequestTests` (tickets README, ownership rules).
  Ticket 06 checks it exists.

### Verification
- 2026-11-28: `FindScreenshotsRequestTests`, 15 tests on a real in-memory index with an injected `fileExists` and a
  fixed UTC clock (plus one Los Angeles calendar case). Mutation-checked by hand: swallowing the index error, reversing
  the order, dropping the lookahead, a lookahead of 100, and ignoring the source each turn at least one test red.
- 2026-11-28: `scripts/lint.sh --self-test` and `scripts/lint.sh` green; a core file importing `AppIntents` or
  `@preconcurrency import CoreSpotlight` is reported.
