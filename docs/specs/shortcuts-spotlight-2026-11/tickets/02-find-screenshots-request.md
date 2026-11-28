# 02: `FindScreenshotsRequest` in core

**What to build:** the whole "Find Screenshots" behaviour, minus the Shortcuts adapter: given text, type, date,
source and limit, return the screenshot files the search window would show, in the same order, skipping files that
have gone missing and still filling up to the limit. Works the same for either backend, and sends nothing anywhere.

**Blocked by:** None (can start immediately on `t3/wave3`; everything it needs from wave 1 is on `t3/wave2`).

**Status:** ready-for-agent

**Sources:** spec "Shortcuts action: 'Find Screenshots'" (Parameters, Output, Which rows, Core logic), "Testing
Decisions" seam 2, "Where code lives" (Lint), "Privacy"; stories 2–10, 12, 14, 15, 18–20, 23, 43.

**Test seam:** `FindScreenshotsRequest.run(in:fileExists:now:calendar:) -> [URL]` with a real in-memory
`ScreenshotIndex`, an injected `fileExists`, a fixed clock and calendar. Fixtures from `IndexedScreenshot.testRow`.
Prior art: wave 1's date and source tests, `ScreenshotIndexTests`.

- [ ] `FindScreenshotsRequest` holds text, type, date, source and limit; builds the `ScreenshotQuery` (source
      through `SourceKey`, so "x.com" finds "X"); clamps the limit to 1…50, default 1.
- [ ] `run` asks `index.search` for `limit + 20` rows, drops rows whose file doesn't exist, returns the first
      `limit` paths in ranked order. No match → empty list. Index error → thrown, not swallowed.
- [ ] Tests, each checking the returned files and their order (not SQL or call counts):
  - [ ] for several inputs, the order equals `index.search` for the same query;
  - [ ] text matches the title, tags, description and recognized text (seeded on the row);
  - [ ] each type; each date preset at day edges; source normalization;
  - [ ] empty text → newest first;
  - [ ] limit clamped (0, 51) and default 1;
  - [ ] missing files skipped, result still filled to the limit;
  - [ ] only `done` rows; restored-by-undo rows included; pending, failed, skipped not returned;
  - [ ] empty index → empty result;
  - [ ] trashed rows not returned — only if clean-up's `trashed` status is on the branch; otherwise leave a note in
        the wiki page for whichever lands second (README, ownership rules).
- [ ] `scripts/lint.sh`: `AppIntents` and `CoreSpotlight` join the imports forbidden in core, with a lint self-test
      case for each, like the existing ones.
- [ ] Creates `docs/wiki/shortcuts-spotlight.md` (dated): decisions D1/D2 with a link to the workflow lines, the
      privacy rules (runs on the Mac, no `UploadConsent`, logs carry counts and timings only, never query text,
      titles or paths), and the `FileEntity` decision from the tickets README. Add it to `docs/wiki/index.md`.
- [ ] `docs/core-api.md` lists the new type.
- [ ] Linux tests pass (`scripts/test-linux.sh`, own `SCRATCH`).
- [ ] **Done only when `macos-app` CI is green** on the PR (Linux has no availability checks).

Real-Mac checks: none (core only; 03 and 06 cover the action on a Mac).
