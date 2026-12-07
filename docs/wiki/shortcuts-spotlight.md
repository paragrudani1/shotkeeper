# Wave 3: Shortcuts actions and Spotlight (2026-11-28)

Implementation notes and deviations for the [wave 3 spec](../specs/shortcuts-spotlight-2026-11.md) and its tickets in
`../specs/shortcuts-spotlight-2026-11/tickets/` (both on `t3/roadmap-2026-11` until it merges; *merged 2026-11-29,
PR #51, `120b707`*). Integration branch `t3/wave3`, cut from `t3/wave2`. API map: [../core-api.md](../core-api.md).
The spec's requirements are not edited; deviations go here. Ticket 02 created this page; later tickets append dated lines.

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

## Ticket 03: "Find Screenshots" action (2026-11-28)

### What was built
- `App/Shotkeeper/Intents/` (new; ticket 04 adds to it):
  - `FindScreenshotsIntent.swift`: the `AppIntent`, with the design note's identifiers, title, description,
    parameter titles, help, prompts and summary ("Find screenshots of ‹Text›", then Type, Date, Source, Limit). No
    `openAppWhenRun`. `perform()` maps the parameters to `FindScreenshotsRequest` and returns
    `ReturnsValue<[IntentFile]>`: each file is the screenshot **in place** (`IntentFile(fileURL:filename:type:)`, its
    file name, `UTType(filenameExtension:)`), with `removedOnCompletion = false` set explicitly. Nothing is copied,
    moved, renamed or written.
  - `ShortcutsOptions.swift`: `ScreenshotTypeOption` and `DateOption` (`AppEnum`), raw values written out as literals,
    each mapped to `ContentType?` / `DateFilter?`. App test `ShortcutsOptionsTests` pins every raw value and label.
  - `ShortcutsAppAccess.swift`: the index opened at launch (or its problem) plus the launch gate, registered with
    `AppDependencyManager.shared` in `AppDelegate.init`, right after the coordinator opens the index and before
    `applicationDidFinishLaunching` [AI14]. The intent reads it through `@AppDependency`.
- Core: `FindScreenshotsRequest.files(in:indexProblem:...)` throws `FindScreenshotsFailure` with the design note's two
  error messages (§4 "Errors"): "The screenshot index could not be opened. ‹sentence› Your screenshots are not
  affected. Quit and reopen Shotkeeper, then run the shortcut again." and "Search failed. ‹sentence› Run the shortcut
  again, or quit and reopen Shotkeeper." ‹sentence› is `UserFacingError.problem(for:)`'s, so never a path, raw error or
  recognized text. Core `LaunchSetupGate` decides whether setup opens at launch.
- Logs (unified log, subsystem `dev.shotkeeper.Shotkeeper`): category `shortcuts` has one line per run, with the
  file count, the limit, the run time and how long after launch the intent started; on failure only the times.
  Category `launch` has the launch's Apple event class/ID (four-character codes) and `launchIsDefaultLaunch`. No
  query text, titles or paths.
- CI `macos-app`, step "Check App Intents metadata" after the Release build: fails if `Shotkeeper.app` lacks
  `Contents/Resources/Metadata.appintents`, or its `extract.actionsdata` lacks one of `EXPECTED_INTENTS` (now
  `FindScreenshotsIntent`) among the keys of `actions`, or if `FindScreenshotsIntent`'s parameter names are not
  exactly `text, contentType, date, source, limit` (`actions.<intent>.parameters[].name`, as run 46160170106 printed
  them; added 2026-11-28, PR 34 review). File and shape pinned from the probe's CI run 46149736973
  (2026-11-28: `extract.actionsdata` + `version.json`; `actions` keyed `FindProbeScreenshots`, `OpenProbePanel`). The
  step also prints each action's parameter names, so the first run on this PR confirms the file for the real app.
- README: a "Shortcuts" section with one line on the action and where to find it (the editor's action search).

### Decisions and notes
- 2026-11-28: **intent launches and the setup window.** Nothing in `docs/research/` says whether a launch the system
  makes to run an intent is told apart in `applicationDidFinishLaunching`, and Linux can't check. Chosen suppression,
  on first launch only (setup not yet seen): setup opens `LaunchSetupGate.intentGrace` (1 s) after launch instead of at
  once, and not at all if an intent's `perform()` started in that second or AppKit's `launchIsDefaultLaunch` is
  false. A suppressed setup opens from the menu's "Finish Setup…" (already shown while setup is unfinished). Cost: a
  user's first launch shows setup 1 s later. The real-Mac check reads the `launch` and `shortcuts` log lines to record
  what an intent launch looks like (Apple event, default flag, ms from launch to `perform()`), and whether 1 s is
  enough; the result goes here.
- 2026-11-28 (PR 34 review, approved by Parag 2026-11-28): **the launch gate is the 1 s delay plus the "an intent
  started" flag only.** `launchIsDefaultLaunch` no longer hides setup: Apple's page says it is also false "if the app
  had saved state that will be restored" (https://developer.apple.com/documentation/appkit/nsapplication/launchisdefaultuserinfokey),
  so a user's own launch could lose setup. It is still logged (category `launch`). Opening the app again while setup is
  unfinished (`applicationShouldHandleReopen`) shows setup, also after an intent launch; `LaunchSetupGate.showsSetupOnReopen`.
  Setup shown by the launch delay or a reopen never restarts a setup window that is already open (it comes to the
  front). The intent's log line also gives the ms since `applicationDidFinishLaunching` ("before" if it started first).
- 2026-11-28: **"with setup unfinished the action returns an empty list"** holds because nothing is indexed before
  setup finishes: the index opens (empty) at launch and the action returns `[]`, not an error. There is no separate
  setup check in the intent, so a user who re-runs setup from Settings still finds the screenshots already indexed.
- 2026-11-28: **no `openAppWhenRun` and no window:** the intent touches no UI. An intent launch starts the app's
  normal services (watching, as after any launch) and shows the menu bar item; no search panel or setup window.
- 2026-11-28: **[Δ design] no Source placeholder.** The design note asks for the placeholder "App or site".
  `String.IntentInputOptions` has only keyboard type, capitalization, multiline, autocorrect, smart quotes and smart
  dashes (https://developer.apple.com/documentation/swift/string/intentinputoptions), and `docs/research/` has no
  placeholder API. Shortcuts shows the parameter title "Source" in the empty field instead. Approved by Parag
  2026-11-28.
- 2026-11-28: **[Δ design] the result variable is not named "Screenshots".** No documented API sets the display name
  of an intent's result (`ReturnsValue` has none, https://developer.apple.com/documentation/appintents/returnsvalue).
  As the design note foresaw, the next step sees the action's title. The real-Mac check records what it shows.
  Approved by Parag 2026-11-28.
- 2026-11-28: **Type, Date and Limit are non-optional with defaults** (Any, Any time, 1), Text and Source are
  `String?`. None is required in Shortcuts, so a blank action means "the newest screenshot". These types are part of
  what saved shortcuts store: keep them.
- 2026-11-28: **the AppShortcutsProvider (`ShotkeeperShortcuts`) is ticket 04's**: its only App Shortcut is "Search in
  Shotkeeper", and an empty provider is pointless.

### Verification
- 2026-11-28: core tests on Linux (`scripts/test-linux.sh`): 4 new `FindScreenshotsRequestTests` for `files`, 4
  `LaunchSetupGateTests`. The intent, enums and registration compile only in CI (`macos-app`); the app test
  `ShortcutsOptionsTests` runs there too. The CI step was run locally against fake bundles: passes with the intent
  named, fails with it missing and with no `Metadata.appintents`.
- 2026-11-28 (PR 34 review fixes): `scripts/lint.sh` and the Linux core tests green (646 tests);
  `LaunchSetupGateTests` now has 5 tests (adds `testReopeningAfterAnIntentLaunchShowsSetup`,
  `testLaunchFinishedIsRecordedForTheIntentLog`). The frozen-parameter check was run locally on a fake
  `extract.actionsdata`: passes with the five names, fails with one renamed. The reopen path has no app seam: it is a
  real-Mac check, with "setup comes to the front on a first launch from Finder".
- Pending: `macos-app` CI on the PR, and the real-Mac checks (PR body): the action in the editor's action search,
  `SK Find`/`SK Find 3` results, files unchanged in place, launch with Shotkeeper quit, the Desktop privacy prompt.

## Ticket 04: "Search in Shotkeeper" action and the Siri phrase (2026-11-28)

### What was built
- `App/Shotkeeper/Intents/SearchInShotkeeperIntent.swift`: the `AppIntent` with the design note's identifiers and copy
  (§5, §6): title "Search in Shotkeeper", one optional `String` parameter `text` (help "Typed into the search field.
  Leave empty to open the window as it is.", prompt "What do you want to search for?"), summary "Search in Shotkeeper
  for ‹Text›", `openAppWhenRun = true` (`supportedModes` needs macOS 26 [AI16]; the target stays 15). No result value.
  `perform()` is `@MainActor`: it tells `LaunchSetupGate` an intent started, passes the text through core's
  `ShortcutSearchText.fieldText(from:)`, and calls `ShortcutsAppAccess.openSearch`.
- `App/Shotkeeper/Intents/ShotkeeperShortcuts.swift`: the `AppShortcutsProvider`, one `AppShortcut` for this intent,
  phrases "Search screenshots in `\(.applicationName)`" and "Open `\(.applicationName)` search", short title "Search
  Screenshots", symbol `magnifyingglass`. Find Screenshots gets no phrase. `AppDelegate` calls
  `updateAppShortcutParameters()` at the end of launch, as Apple's sample does [AI19].
- The show path: `AppDelegate.showSearchFromShortcut` → `SearchPanelController.show(typing:returningFocusTo:)`, which
  calls the model's `setText` (so `SearchWindowState.setText`) when there is text, then the same `show()` ⌥⌘S's
  `toggle()` calls. No second show path, no new focus rule; `show()` gained only an optional focus-return fallback.
- Core `ShortcutSearchText.fieldText(from:)`: nil, empty or whitespace-only text → nil (the window opens as it is);
  otherwise the words joined by single spaces.
- CI "Check App Intents metadata" now also requires `SearchInShotkeeperIntent` with parameters exactly `[text]` and
  `"openAppWhenRun": true` (and `false` for `FindScreenshotsIntent`), and `autoShortcuts` to be exactly one entry:
  `actionIdentifier` `SearchInShotkeeperIntent`, the two phrases (as `${applicationName}` templates, any order), short
  title "Search Screenshots", `systemImageName` `magnifyingglass`. Shape from the probe's `extract.actionsdata` (CI run
  46149736973, downloaded and read 2026-11-28): top-level `autoShortcuts`, entries with `actionIdentifier`,
  `phraseTemplates[].key`, `shortTitle.key`, `systemImageName`; `autoShortcutProviderMangledName` is printed only
  (Swift's mangling abbreviates repeated words, so it is not a reliable name check).
- README "Shortcuts": one line on the action, the two Siri phrases and the "Search Screenshots" tile.

### Decisions and notes
- 2026-11-28: **whitespace-only text opens the window as it is; line breaks and runs of spaces become one space.** A
  shortcut that passes the clipboard often sends a trailing newline or a copied paragraph, and the field is one line.
  Core decides (`ShortcutSearchTextTests`), as the ticket's test seam asks. Text is otherwise typed as given.
- 2026-11-28: **no text keeps the window's state.** The field, chip, date and source stay as the last search left them,
  as after ⌥⌘S (design note §5: "Leave empty to open the window as it is"; the spec doesn't decide clearing).
- 2026-11-28: **an intent start keeps setup closed, also for this action.** `perform()` calls
  `LaunchSetupGate.intentStarted()` first, as Find Screenshots does, so a first launch made by the action shows the
  search panel, not setup on top of it (setup would take the keyboard and the panel hides on focus loss). Setup then
  opens from "Finish Setup…" or by opening the app again (ticket 03). Not checked on a Mac: whether the system's launch
  for an `openAppWhenRun` intent also sends a reopen event, which would show setup; the real-Mac check records it.
- 2026-11-28: **the panel waits for the end of launch.** An intent that launches the app may run before
  `applicationDidFinishLaunching` wires the panel (index changes, "Process Existing Screenshots…"), so
  `showSearchFromShortcut` queues the call until then (`afterLaunch`).
- 2026-11-28: **focus goes back to the app the user was in.** `openAppWhenRun` activates Shotkeeper before `perform()`,
  so at `show()` the frontmost app is Shotkeeper and the panel would have no app to re-activate on dismiss
  (`appkit-gotchas.md`, 2026-11-21: re-activate the recorded app if `NSApp.isActive`). `FrontAppTracker` (started in
  `AppDelegate.init`) remembers the last other app from `NSWorkspace.didActivateApplicationNotification`, and only
  this action passes it as `show(returningFocusTo:)`'s fallback; ⌥⌘S and the menu pass none, so their behaviour is
  unchanged (with Settings open, Esc after ⌥⌘S still leaves Settings in front). Known gaps: with a Shotkeeper window in
  front the action's Esc goes to the last other app. *Corrected 2026-11-28 (review of PR #38):* after the action
  launched the app, `start()` in `AppDelegate.init` probably recorded the user's app already, so that case is likely not
  a gap; the real-Mac check records it ("Esc after a cold launch by `SK Search` returns the keyboard to Terminal or
  Shortcuts"). The real-Mac check confirms Esc returns the keyboard.
- 2026-11-28: **logs: timings only.** Category `shortcuts`: "Search in Shotkeeper started N ms after launch, M ms
  after launch finished" (or "before"). Not the text, nor whether there was any.
- 2026-11-28: **no new snapshots** (tickets README): the existing panel and states. App test
  `SearchShortcutAppTests` (CI only) checks text reaches the field and the search, no text keeps text and chip, and
  Esc clears then closes.

### Verification
- 2026-11-28: `ShortcutSearchTextTests` (4 tests) on Linux; `scripts/lint.sh` and the Linux core tests green. The CI
  step was run locally (the step's `run` from `ci.yml`, via PyYAML) against fake bundles built from the probe's real
  `extract.actionsdata`: passes with both intents and the App Shortcut; fails with `SearchInShotkeeperIntent` missing,
  its parameter renamed, `openAppWhenRun` false, no App Shortcut, one phrase missing, a different symbol or short
  title, a second App Shortcut for Find Screenshots, a Find parameter missing, and no `Metadata.appintents`.
- Pending: `macos-app` CI on the PR (the intent, provider and app test compile and run only there), and the real-Mac
  checks in the PR body (`SK Search`, `SK Search empty`).

## Merges from main

- 2026-11-28: **`origin/main` merged into `t3/wave3`** (PR 44 auto-update: Sparkle, Check for Updates…, release
  workflow, macOS 15 settings; PR 46 test timeouts). Conflicts: `scripts/lint.sh` (core-imports keeps the
  AppIntents/CoreSpotlight ban, self-test expects 40), `docs/wiki/index.md` (both sides' lines kept),
  `ScreenshotIndexTests` (cancel test reads both streams through `collectOrFail`). Rule `test-await-loop` moved four
  wave 2 loops (`ProcessingQueueTests` ×2, `ReanalyzeTests`, `ScreenshotProcessorSubfolderTests`) to `collectOrFail`.
  The App Intents metadata check sits after the Release build and before the release rehearsal steps. Lint and Linux
  core tests green (738 tests).
- 2026-11-28 (ticket 06): **`origin/main` at `08a677e` merged into `t3/wave3`** (`fe85426`: PR 48, wave 2 with its
  final review). `t3/wave3` already held most of wave 2, so only three files conflicted. In `ProcessingQueueTests`,
  `ReanalyzeTests` and `ScreenshotProcessorSubfolderTests`, wave 3's side was just its own earlier merge of the same
  commits, so main's newer versions were taken. They already use `collectOrFail`: PR 48's Pause-drops-Analyze-Again
  tests, and one write for the move and the analysis. In `docs/wiki/index.md` both sides' dated lines were kept.
  Index migrations are still 1–4 (wave 3 adds none). `scripts/lint.sh` ok;
  `SCRATCH=.build/linux-w3-06 scripts/test-linux.sh`: 871 tests, 0 failures.

## Ticket 06: integrate and verify (2026-11-28)

### Spec stories against the code
Each story of `../specs/shortcuts-spotlight-2026-11.md` (on `t3/roadmap-2026-11`; *on main since 2026-11-29,
PR #51*) and what meets it. Unless marked, the tests are core `FindScreenshotsRequestTests`. "App" means an app test
or CI step (macOS only). "Real Mac" means a real-Mac check below, not run (deviation below).

Shortcuts action
1. `FindScreenshotsIntent`; the CI step "Check App Intents metadata" fails if it is missing. Seen in the editor's
   action search: real Mac.
2. `testTextMatchesTheTitleTagsDescriptionAndRecognizedText`.
3. The same test; the request builds the search window's `ScreenshotQuery`.
4. `testTheOrderIsTheSearchWindowsOrder`, still green with every wave 1 and wave 2 search change merged (ticket 06,
   871 tests).
5. `testTheLimitDefaultsToOneAndIsClampedToOneThroughFifty`; the intent's `limit` defaults to 1.
6. The same test (up to 50); the intent's stepper is 1…50.
7. `testEachTypeFindsOnlyItsRows`; app `ShortcutsOptionsTests`. The list is Any plus six types. "Other" has no chip
   in the window, so it gets no option. This is a deviation from the spec's "seven chip types" (the window's seventh
   chip is All). Recorded in the design note §4 and approved by Parag 2026-11-28 (workflow).
8. `testEachDatePresetAtTheDayEdges`, `testTodayIsTheCalendarsLocalDay`. The parameter is titled "Date", not the
   spec's "Taken" (design note, approved 2026-11-28).
9. `testTheSourceIsMatchedByItsSourceKey`.
10. `testEmptyTextGivesNewestFirst`.
11. Files in place, `removedOnCompletion = false` (ticket 03). Quick Look, Mail and file unchanged: real Mac.
12. `testEveryFileMissingGivesAnEmptyList`, `testAnEmptyIndexFindsNothing`.
13. `testAnIndexThatNeverOpenedStopsTheShortcutWithTheProblemSentence`,
    `testASearchThatFailsStopsTheShortcutWithoutThePathOrTheRawError`,
    `testAnIndexThatNeverOpenedWithoutAKnownProblemStillSaysWhatToDo`.
14. `testMissingFilesAreSkippedAndTheResultIsStillFilledToTheLimit`.
15. The same test. More than 20 missing files past the limit gives a shorter list (`testOnlyTheTwentyRowsBeyondTheLimitAreLookedAt`,
    ticket 02 note).
16. `ShortcutsAppAccess` registered in `AppDelegate.init`, before an intent can run. `LaunchSetupGateTests`. A launch
    by the action while Shotkeeper is quit: real Mac.
17. No `openAppWhenRun`; the CI step requires `openAppWhenRun` false for `FindScreenshotsIntent`. No window shows:
    real Mac.
18. `testOnlyAnalyzedRowsAreReturnedIncludingOnesRestoredByUndo`.
19. **Open, no test yet:** main still has no `trashed` status (`ProcessingStatus` is `pending`, `done`, `failed`,
    `skipped`), so the "trashed rows are not returned" test can't exist. It stays owed by whichever lands second of
    wave 3 and clean-up's status ticket (tickets README, ownership rules). `index.search` returns `done` rows only, so
    a `trashed` status would be left out without code changes. The test proves that.
    *Closed 2026-11-29 (`8e7ef1d`): see "story 19 closed" below.*
20. The same test as 18.
21. Frozen identifiers: the CI step checks both intents' parameter names, `openAppWhenRun` and the App Shortcut.
    App `ShortcutsOptionsTests` pins every raw value. A saved shortcut after an update N → N+1: real Mac, owed with
    the first auto-update to a release containing wave 3.
22. Read as macOS 15 (D1): the app targets 15, and every API used exists on 15.
23. The action reads only the index and never calls an analyzer, so the backend makes no difference.

Opening the search window
24. `SearchInShotkeeperIntent`; the CI step names it and requires `openAppWhenRun` true.
25. Core `ShortcutSearchTextTests`; app `SearchShortcutAppTests` (text reaches the field and the search).
26. `ShotkeeperShortcuts`; the CI step checks both phrases. Phrase 2 is "Open Shotkeeper search", replacing the
    spec's "Find a screenshot in Shotkeeper" (design note §5, approved by Parag 2026-11-28). Siri itself: real Mac.
27. On macOS 26+, whether Spotlight offers the action: real Mac. The spec calls it a bonus, not a requirement.
28. The same `show()` as ⌥⌘S, through `SearchPanelController.show(typing:returningFocusTo:)`. App `SearchShortcutAppTests`
    (Esc clears, then closes). Focus coming back: real Mac.

System search (D2 = A)
29. The file name is Shotkeeper's title (existing rename), and Spotlight indexes file names. The probe didn't check
    names (only tags, comment and image text). A real Shotkeeper screenshot found by its name (spec real-Mac check 7):
    real Mac.
30. Finder tags and comment: probe check 5 found both with `mdfind` within 20 s (2026-11-28, ad-hoc signing).
31. **Deviation (2026-11-28): not claimed.** Text inside the image wasn't found by plain Spotlight within ~12 minutes
    on the probe. The overnight check runs 2026-11-29 08:00 UTC, and ticket 05 records the result and writes the
    README "Spotlight" paragraph. Until then no README, wiki, CHANGELOG or PR text says Spotlight finds text inside
    screenshots. Shotkeeper's own search and Find Screenshots do search recognized text (wave 1).
    *Answered 2026-11-29 (`5984be7`): not found, or unclear; see "Ticket 05: README Spotlight wording" below.*
32. D2 = A: Shotkeeper adds no Spotlight items, so each screenshot appears once.
33–39. Moot under D2 = A (tickets README).

Privacy and control
40. Under D2 = A, Shotkeeper adds nothing to the system index beyond the existing Finder tags and comment (README,
    "Finder tags and Spotlight comment"). Ticket 05's README "Spotlight" paragraph says what Spotlight finds once the
    overnight check is in.
41. Moot under D2 = A.
42. D2 = A: Shotkeeper has no Spotlight items. Recognized text is never written to the Finder comment (wave 1 privacy
    rule).
43. `FindScreenshotsRequest` reads the index only. The intents call no analyzer or `UploadConsent`, and log counts and
    timings only (privacy rules above).
44. "Write Finder tags and comment" is unchanged, and wave 3 adds no other route into Spotlight. The D2 = B/C half is
    moot.
45. Moot under D2 = A.

### Checks
- 2026-11-28: `git grep -E "CSSearchableIndex|import CoreSpotlight|IndexedEntity|FileEntity" -- Sources App` finds
  nothing. The only README mentions of Spotlight are older lines about the Finder comment (probe check 5 found it).
  No README, wiki, CHANGELOG or PR text claims Spotlight finds text inside screenshots.
- 2026-11-28: no doc outside the spec says "Shortcuts → Apps". The README and wiki say the Shortcuts editor's action
  search. The spec itself still says "Shortcuts → Apps": its requirements are never edited, and the tickets README
  records the correction.
- 2026-11-28: frozen identifiers unchanged since ticket 01's design note: `FindScreenshotsIntent`,
  `SearchInShotkeeperIntent`, `ShotkeeperShortcuts`, parameters `text/contentType/date/source/limit` and `text`,
  `ScreenshotTypeOption` (`any tweet article code chat receipt design`), `DateOption`
  (`anyTime today yesterday last7Days last30Days`). The CI step and `ShortcutsOptionsTests` pin them.
- 2026-11-28: no new snapshots (no new views, tickets README). The integration PR's own `macos-app` run renders the
  existing ones, wave 2's included.
- 2026-11-28: CHANGELOG `## 0.3.0 (unreleased)` gets a "Shortcuts" part: the two actions in plain words, with no
  Spotlight claim.

### Deviation (CODING_STANDARDS #7): the real-Mac pass is not run
- 2026-11-28: Parag chose to "just release" and report problems as feedback (workflow, 2026-11-28; the same choice as
  wave 2's ticket 10). So ticket 06's real-Mac pass did not run, and neither did the real-Mac checks of tickets 03 and
  04 (still "pending" above). The probe's checks 2 and 3, which the tickets README moved into 03 and 04, are still
  owed. The checks are listed below, marked not run. They are covered by user feedback after 0.3.0. Until then the
  only macOS evidence is CI: the build, the App Intents metadata step and the app tests.
- 2026-11-28: **the per-release Mac checklist** planned in `workflow.md` (2026-11-28, trash research, "one
  consolidated Mac checklist for Parag per release") has not been written yet. The list below is wave 3's part of it.
  The same day Parag decided the checklists stay "a record of what is unverified, not tasks for Parag" (workflow).
- 2026-11-28: **`t3/probe-shortcuts` can be deleted once this integration PR merges into main** (workflow
  2026-11-28: kept as prior art until wave 3 lands). It is still checked out in a worktree, so the owner of that
  worktree deletes it. This ticket doesn't.

## Real-Mac checks (wave 3): not run; covered by user feedback after 0.3.0
These would run on the self-signed release build (the certificate exists since 0.2.0). The shortcuts `SK Find`,
`SK Find 3`, `SK Search` and `SK Search empty` are described in PR #34 and PR #38. Test screenshots come from the
agent, never from Parag's own files.
*Superseded 2026-11-30 ([../research/app-intents-signing.md](../research/app-intents-signing.md), `d5e4ebb`): on the
self-signed build `linkd` rejects both actions (`LNConnectionErrorDomain` 1200, `requiresValidatedBundle`), so the
action checks below cannot pass until the app is signed with a certificate that carries a Team ID.*

### Ticket 03: Find Screenshots
- The action appears under Shotkeeper in the editor's action search; note what the result variable is called.
- `SK Find` with a title word, then with a word found only in the image text, returns the file. Its SHA-256, inode,
  mtime, size and xattrs are unchanged afterwards, and it stays in place (probe check 2). If not, the fallback is
  returning copies.
- `SK Find 3` (Limit 3, Type Code) with one matching file moved away still returns 3.
- No match: empty output, exit status 0.
- With Shotkeeper quit, `SK Find` launches it with no window and returns the file. Record the `launch` and
  `shortcuts` log lines (Apple event, default flag, ms after launch); no query text appears in them.
- First launch from Finder with setup unfinished: setup comes to the front about 1 s later; opening the app again
  brings the same window forward. After a launch by an intent, opening the app shows setup.
- A test screenshot on the Desktop: note any privacy prompt from Shortcuts.
- Quick Look and Mail attach the returned file (spec real-Mac check 2).

### Ticket 04: Search in Shotkeeper
- With another app in front, `SK Search` brings the panel to the front with focus, "invoice" typed and the results
  filtered. Esc clears the text, a second Esc closes the panel, and the keyboard goes back to the other app. Arrows,
  Return and Space work as after ⌥⌘S (probe check 3).
- `SK Search empty` opens the panel as it was left.
- With Shotkeeper quit (setup done), `SK Search` launches it and shows the panel with no setup window. Esc after this
  cold launch gives the keyboard back to Terminal or Shortcuts. No search text appears in the log.
- With setup unfinished, `SK Search` shows the panel and keeps setup closed. Note whether a reopen event showed setup.
- Siri: "Search screenshots in Shotkeeper" and "Open Shotkeeper search" both open the panel.
- On macOS 26+ (Parag's Mac runs 27): whether ⌘Space offers the action. A bonus either way.
- The Shortcuts app shows the "Search Screenshots" tile.

### Ticket 06: on one build, with wave 2
- Both actions still find a test screenshot after Sort Existing, Edit name, Analyze Again and Undo change its path or
  name.
- A saved shortcut keeps working after an update N → N+1. This is owed with auto-update P5: per Parag's 2026-11-28
  decision, the first auto-update to a release containing wave 3 is that test.
- Shortcuts' own "Get Text from Image" on a file returned by Find Screenshots: does it cover the out-of-scope "return
  the recognized text" action? Propose a follow-up only if it doesn't.
- D2 = A with a real Shotkeeper screenshot (spec real-Mac check 7): found by its file name, tag and comment. Ticket 05
  owns the image-text part.

### Open for the wave 3 final review (from the PR #38 review, workflow 2026-11-28)
Nits only, not fixed here because each is an app change that needs another `macos-app` run:
- print `supportedModes` in the CI metadata line;
- `milliseconds(_:)` is duplicated in both intents;
- rewrap `ShortcutsAppAccess.swift` line 6;
- a test seam for `FrontAppTracker`'s fallback rule;
- optional: Esc shouldn't bury Settings when a Shotkeeper window was in front.

## PR 52 final review fixes (2026-11-28)
On `t3/wave3` at `635ac44` (merge of main with docs PR 51 first, then one fix commit).
- 2026-11-28: **Search in Shotkeeper cancels the consent card.** `show(typing:)` called `setText` while Analyze
  Again's consent card was open, so the query changed under the question (wave 2 design §9). It now calls core
  `SearchWindowState.searchFromShortcut(_:)`: with text, an open card is cancelled first (Cancel semantics: nothing
  sent, no status line, a late Allow does nothing) and an open name editor is dropped unsaved (wave 2 decision 14),
  then the text goes in. Both happen even when the text is already in the field (no new search runs then). nil
  changes nothing, so the card and the editor stay. Chosen over skipping `setText`: the user asked for a new search.
  Tests: `SearchConsentCardTests.testASearchFromAShortcutCancelsTheCardThenSearches`,
  `SearchNameEditorTests.testASearchFromAShortcutDropsTheEdit`, app
  `SearchConsentAppTests.testASearchFromAShortcutCancelsTheCardFirst`.
- 2026-11-28: **the metadata check is `scripts/check-app-intents.sh`.** It moved out of `ci.yml` without changing
  the existing checks, now also pins the `AppEnum` type names `ScreenshotTypeOption` and `DateOption` and their case
  identifiers (as sets), and has a `--self-test` on fake bundles. `macos-app` runs the self-test and then the check
  after the Release build. The release workflow's build job (no environment, no secrets) runs the same check on the
  build it ships. The self-test isn't in `linux-core` because the `swift:6.4.3-noble` container has no python3.
  Enum layout: `enums[].identifier` and `enums[].cases[].identifier`, taken from rules_applecross's golden
  `extract.actionsdata` (PR #228, which says the file is byte-identical to Xcode's; cited in the script). A
  Shotkeeper build confirmed it: the step passed in `macos-app` run 46199821839 (`635ac44`), so both enums and every
  case identifier matched.
- 2026-11-28: **one copy of the intent timings.** Core `IntentTiming` (tested in `IntentTimingTests`) holds
  "started N ms after launch", "N ms / before after launch finished", the elapsed time and `milliseconds(_:)`.
  `ShortcutsAppAccess.intentStarted()` tells the setup gate and returns it, so both intents use it. The log lines
  are unchanged. `ShortcutsAppAccess.swift` line 6 is rewrapped too.
- 2026-11-28: **follow-up: remove the launch Apple-event logging** (`ShotkeeperApp.swift`,
  `applicationWillFinishLaunching` "Launch Apple event" and the "Launch is default" line in
  `applicationDidFinishLaunching`) once real-Mac feedback on intent launches comes in after 0.3.0. They exist only for
  the ticket 03 real-Mac check above and stay until then (PR 52 final review).
- Still open from the list above: `supportedModes` in the metadata output, a `FrontAppTracker` fallback seam, Esc
  burying Settings.
- 2026-11-29: **story 19 closed** on `t3/cleanup` (the merge of main, which has wave 3, into clean-up, which has
  ticket 01's `trashed` status). `FindScreenshotsRequestTests.testATrashedRowIsNeverReturnedThoughItsFileExistsInTheTrash`:
  a row moved by `markTrashed` and a row saved as `trashed` are left out of every request (blank, text, newest one,
  today) while `fileExists` says yes for every file, the Trash ones too. No code change: the only filter is still
  `s.status = 'done'` in `ScreenshotIndex.searchSQL`. The list item 19 above stays as written then.

## Ticket 05: README Spotlight wording (2026-11-29)

- 2026-11-29: **overnight result** (workflow 2026-11-29 13:30 IST): `mdfind` found neither image word,
  `kMDItemTextContent` was `(null)`, the `grep -rl` guard was empty, but `_kMDItemIsInIndex` was also `(null)`, so
  the test folder was probably never indexed. Ticket 05's "Not found, or unclear" case.
- 2026-11-29: **wording chosen:** the README's new "Spotlight" section says ⌘Space finds screenshots by the file name
  Shotkeeper gives them and by Finder tags and the Finder comment ("Write Finder tags and comment"), that Shotkeeper
  adds nothing else to the system index, and points to ⌥⌘S and the Find Screenshots action for text inside
  screenshots. Nothing about image text in Spotlight; no Core Spotlight wording.
- 2026-11-29: **deviation, story 31** (⌘Space finds screenshots by the words in the image): not met. Under D2 = A
  Shotkeeper relies on macOS Spotlight, and the overnight check did not show that Spotlight reads text in images. No
  workaround (the spec allows no copying of text into the Finder comment); the words in images are found through
  ⌥⌘S and Find Screenshots. Result to Parag with this PR.
- 2026-11-29: ticket 05's real-Mac check: not run; covered by user feedback (Parag 2026-11-28: release, then react
  to feedback). No CI (docs only, paths-ignore) in place of `macos-app` green.
