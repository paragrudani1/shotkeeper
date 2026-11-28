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
