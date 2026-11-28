# 06: Integrate wave 3 and verify on a real Mac

**What to build:** `t3/wave3` merges into main as one checked whole: every spec requirement that still applies under
D1 = macOS 15 and D2 = A is met or recorded as a dated deviation (CODING_STANDARDS #7), the real-Mac checks run
together on the build that ships, and the wiki and code map are current.

**Blocked by:** 01–05; wave 1 (`t3/wave1-search`) and wave 2 (`t3/wave2`) merged into main first.

**Status:** ready-for-agent (the real-Mac part needs Parag)

**Sources:** spec (all), tickets README ("Spec sections that no longer apply", "Where D1 changes…", "Gate status"),
CODING_STANDARDS #7, `docs/wiki/appkit-gotchas.md`, auto-update spec P5.

**Test seam:** none new; the full suites and `FindScreenshotsRequest.run(...)` (02) on the final branch.

- [ ] `t3/wave3` has taken the final wave 2 tip and main; no index migration added by wave 3.
- [ ] 02's "same order as `index.search`" test still passes with every wave 1 and wave 2 search change merged.
- [ ] If clean-up's `trashed` status is on main by now: the "trashed rows are not returned" test exists.
- [ ] Every user story ticked against the code, or in `docs/wiki/shortcuts-spotlight.md` as: moot under D2 = A
      (33–39, 41, 45 and the B/C halves of 44), read as macOS 15 (22), or a dated deviation with a reason (for
      example 31 if image text isn't found; the probe gate change from the README).
- [ ] `git grep` finds no `CSSearchableIndex`, `CoreSpotlight` import, `IndexedEntity` or `FileEntity` in `Sources` or
      `App`, and no README or wiki text claiming Spotlight finds text inside screenshots unless 05 recorded that it
      does.
- [ ] No doc says "Shortcuts → Apps"; all say the Shortcuts editor's action search.
- [ ] The CI metadata check names both intents on the integration PR's run.
- [ ] Real-Mac pass, on the **self-signed release build** if the auto-update certificate exists by then (else on the
      ad-hoc CI artifact, and the self-signed run is recorded as owed with auto-update P5):
  - [ ] 03's and 04's real-Mac checks repeated on one build.
  - [ ] Both actions still work after Sort Existing, Edit name, Analyze Again and Undo change a test screenshot's
        path or name (wave 2 on the same build).
  - [ ] A saved shortcut keeps working after an update N → N+1 (joins auto-update P5; may be owed until then).
  - [ ] Shortcuts' own "Get Text from Image" on the returned file: note whether it covers the out-of-scope "return
        the recognized text" action; propose a follow-up only if it doesn't.
  - [ ] These checks are added to the per-release Mac checklist planned in `docs/wiki/workflow.md`.
- [ ] `docs/core-api.md` and `docs/wiki/index.md` current; branch `t3/probe-shortcuts` flagged for deletion (wiki,
      2026-11-28: kept until wave 3 lands).
- [ ] **Done only when `macos-app` CI is green** on the integration PR into main.
