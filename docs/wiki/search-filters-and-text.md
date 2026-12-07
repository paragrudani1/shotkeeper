# Wave 1: search filters and Copy Text (2026-11-28)

Implementation notes and departures for the [wave 1 spec](../specs/search-filters-and-text-2026-11.md) (on
`t3/roadmap-2026-11`, PR #12, until it merges; *superseded 2026-11-28: it merged as PR #12*) and the approved [design](../design/search-filters-and-text.md).
Tickets in `../specs/search-filters-and-text-2026-11/tickets/`. Integration branch `t3/wave1-search`. API map:
[../core-api.md](../core-api.md). The spec's requirements are not edited; deviations go here.

## Ticket 01: migration 3, recognized-text columns, FTS (2026-11-28, PR #13)

### Decisions
- 2026-11-28 (`c1c79ce`, ticket 01): **deviation from the spec: one migration, not two.** The spec gives filters and
  OCR one migration each, with whichever merges second renumbering. Ticket 01 owns the only wave 1 migration
  (version 3). It adds the four text columns, rebuilds FTS and creates the filter indexes, so tickets 02 and 03 add no
  migration and no two wave 1 tickets claim a version number in parallel. Reason: the ticket split (2026-11-28).
- 2026-11-28 (`c1c79ce`): **migration 3.** It runs `addColumns("recognized_text", "text_status", "text_recognized_by",
  "text_error")`, then drops the three FTS triggers and `screenshots_fts` and creates them again with `recognized_text`
  as the sixth FTS column (`AFTER UPDATE OF` lists it). Next it runs the FTS5 `'rebuild'` command
  (https://www.sqlite.org/fts5.html, "The 'rebuild' Command") and creates three indexes:
  - `screenshots_taken_at` on `COALESCE(captured_at, processed_at)`. The date filter (02) must use exactly that
    expression, or SQLite does not use the index.
  - `screenshots_source_app_or_site`.
  - `screenshots_text_pending`, a partial index `WHERE text_status = 'pending'`.

  Rows from before the migration keep every value, get NULL text columns (not requested), and are found by FTS again.
- 2026-11-28 (`c1c79ce`): **one FTS list.** `ScreenshotIndex.ftsColumns` holds the FTS columns with their bm25
  weights (10, 6, 3, 1, 2, 0.5). The FTS table, its triggers (`rebuildFTS(_:)`) and `bm25Weights` are built from it.
  Migration 1 keeps its literal SQL (shipped). A later change to the list needs a new migration that rebuilds FTS,
  and migration 3 then needs its own frozen copy of today's list.
- 2026-11-28 (`c1c79ce`): **`TextStatus.noText` is stored as `none`.** The spec's value is `none`, but a Swift case
  named `.none` on `TextStatus?` would read as Optional's nil in `textStatus == .none`.
- 2026-11-28 (`c1c79ce`): **the conditional write.** `setRecognizedText(_:recognizedBy:id:ifContentHash:)` updates
  only the four text columns, and only while `content_hash` and `text_status = 'pending'` still match. It returns
  whether it applied and publishes `.updated` only then. The written state depends only on the result:
  - `.text`: `done`, with the text and `text_error` NULL.
  - `.noText`: `none`, with both NULL.
  - `.failed(reason:)`: `failed`, with the text NULL and the reason in `text_error`.

  `text_recognized_by` is set for every result, failures included. The analysis and `status` are never touched.
  Recognized text goes only into `recognized_text`: the doc comments say a failure reason never contains it, and the
  index logs nothing.
- 2026-11-28 (`c1c79ce`): `newestPendingTextRow()` orders by `COALESCE(captured_at, processed_at)` DESC, then id
  DESC (spec: newest `pending` first).
- 2026-11-28 (`c1c79ce`): **`save` writes the text columns like every column.** A fresh `IndexedScreenshot` built
  without them clears a row's text and status. That is the spec's intent: the processor (ticket 04) sets `pending`
  on a new analysis. Until 04 lands, re-processing a file leaves its text status NULL.
- 2026-11-28 (`1d9f0e2`, ticket 04): **privacy rule: recognized text never leaves the Mac.** It goes only into
  `recognized_text` in the index, and reaches the pasteboard only through the user's Copy Text. It is never put in
  `AnalysisContext` or a prompt (either backend, wave 2's re-analyse included), Finder tags or comment, the undo log,
  `note`, `text_error`, `lastError`, a log, or CLI output. Reviewers check it under CODING_STANDARDS #2, and no new
  send path may carry it. Today core and the app log nothing, and the CLI does not read the index.
  *Superseded 2026-11-28 (`f075989`): the app logs file counts and timings in `shortcuts` and launch diagnostics in
  `launch`. On 2026-11-29 (`6de8dff`), Clean Up added the `clean-up` category for Trash failure reasons and error
  codes. These logs exclude recognized text.*
  `testASuccessfulAnalysisQueuesTheTextAndTheAnalyzerGetsNoRecognizedText` pins `AnalysisContext` to its two fields.
- 2026-11-28 (`1d9f0e2`): **the runner.** `TextRecognitionRunner` (core actor). `start()` subscribes to `changes()`
  first, then reads every `pending` row, newest first, one at a time, in a utility-priority task. Each change wakes
  it again. `stop()` starts no new row; a read already running finishes and is stored. `drain()` returns at once if
  a pass is already running, so two passes never read the same row. The coordinator creates it in `openStorage()`,
  starts it in `startServices()` (not gated on the backend being ready) and stops it in `stopServices()`.
- 2026-11-28 (`1d9f0e2`): **failure reasons.** A missing file gives `failed` with "file missing", and the
  recognizer is not called. A recognizer error gives `failed` with "could not read the text (<domain> <code>)" (for
  example `com.apple.Vision 9`). The error's description is never used, because it could quote text.
- 2026-11-28 (`1d9f0e2`): **truncation is marked in the text.** The spec says "marked truncated", but there is no
  column for that. Text longer than 100,000 characters keeps the whole lines that fit and then gets
  `RecognizedText.truncationMarker` ("[Text cut here: longer than 100,000 characters]") as its last line. Search,
  Copy Text and the user all see it. If even the first line does not fit, its first 100,000 characters are kept.
- 2026-11-28 (`1d9f0e2`): **reading order.** Lines are sorted by vertical centre. A line joins the row of the
  highest line not yet placed when the two centres are less than half the smaller box height apart. Each row is
  read left to right, and every line stays on its own "\n" line. `NormalizedBox` uses Vision's convention
  (normalized, origin at the bottom left), so the app passes `boundingBox` through unchanged.
- 2026-11-28 (`1d9f0e2`): **Vision constants are PROVISIONAL.** *Superseded 2026-11-28 by "Vision constants measured" below.* `VisionTextSettings.current` = Apple's defaults
  (`.accurate`, `minimumTextHeight` 1/32, language correction on), so `text_recognized_by` =
  `vision-r3-accurate-h1/32-lc1`. Automatic language detection is on with `.accurate`. These are not chosen values:
  PR #18 must not merge until Parag's results are in `../research/vision-ocr-settings.md` and the constants are set
  from them. `VisionTextRecognizer` uses exactly the request setup of `scripts/measure-vision.swift`. The pixel floor
  is `VisionTextSettings.MinimumTextHeight.pixelFloor(n).relativeHeight(pixelHeight:)`, the same formula as the
  script's.
- 2026-11-28: **Vision constants measured; PR #18's merge blocker is resolved.** Parag's measurement (MacBook Air
  M4, macOS 27.0.1, 20 synthetic screenshots; results in `../research/vision-ocr-settings.md`) replaces the
  provisional defaults: `.accurate`, minimum height 1/32, language correction **off**, automatic language detection
  on, so `text_recognized_by` = `vision-r3-accurate-h1/32-lc0`.
  **Spec deviation (Parag, 2026-11-28):** the spec's rule would pick 1/128
  (the slowest image took about 0.14 s), but every height below 1/32 missed a spreadsheet number, so 1/32 stays.
- 2026-11-28: **no timeout on a read.** The first recognition once took 28.9 s (probably the model load). Vision runs
  on a utility dispatch queue, never the main thread, and neither `VisionTextRecognizer` nor `TextRecognitionRunner`
  has a timeout (`testASlowFirstReadIsWaitedForWithoutATimeout`).
- 2026-11-28 (`1d9f0e2`): **the processor sets `pending`.** Only on the final `done` save after a successful
  analysis. The entry is new, so old text, `text_recognized_by` and `text_error` are cleared. That ends ticket 01's
  "until 04 lands" gap. A failed analysis leaves `text_status` NULL. `rename(_:to:)` and undo keep the row's text.
- 2026-11-28 (`1d9f0e2`): Pause does not stop reading, by construction: the runner takes no settings (spec decision
  8). Rows restored by Undo are read like any other, and the runner renames nothing
  (`testARowRestoredByUndoIsReadLikeAnyOtherAndStaysWhereItIs`).
- 2026-11-28 (PR #18 review, fix 2): **the text write also checks the path.** `setRecognizedText` gained `ifPath:`
  and applies only while the row's `path` still equals the path that was read. Before, a rename or Undo during a read
  made Vision fail (or the runner see "file missing") at the old path, and the write still applied because the hash
  and `pending` were unchanged: the row stayed `failed` for good and Copy Text said the file was missing. Now that
  write is refused, the row stays `pending`, and the runner's next pass reads it at its new path
  (`testRenamedDuringTheReadIsReadAgainAtItsNewPathAndDone`,
  `testMovedBackByUndoDuringTheReadIsReadAgainAtItsOriginalPathAndDone`). The row must have been moved in the index
  too (the organizer and Undo do both); a file moved by hand behind the index's back still fails "file missing".
- 2026-11-28 (PR #18 review, fix 2): **a write that throws ends the pass.** The runner used `try?` on the write, so a
  write that keeps throwing (disk full, read-only index) re-read the same `pending` row in a tight loop. Now a thrown
  write ends `drain()`; the row stays `pending` and is read again on the next change-feed event or launch
  (`testAWriteThatThrowsEndsThePassInsteadOfReadingTheRowAgainAndAgain`: the recognizer is called once). A refused
  write (hash or path changed) is not an error and still goes on to read the row again.
- 2026-11-28 (PR #18 review, fix 2): **cut text stays within 100,000 characters, marker included** (supersedes the
  truncation line above). When text is cut, the kept whole lines leave room for "\n" and the 47-character marker, so
  stored text is at most `RecognizedText.maximumLength`; a first line too long on its own keeps its first 99,952
  characters (`testCutTextWithItsMarkerFillsTheCapExactly`,
  `testASingleLineLongerThanTheCapKeepsWhatFitsBeforeTheMarker`). Text of exactly 100,000 characters is kept whole.
- 2026-11-28 (PR #18 review, fix 2): `MinimumTextHeight.relativeHeight(pixelHeight:)` takes an autoclosure, so the
  app reads the image header (`VisionTextRecognizer.pixelHeight(of:)`) only for a pixel floor, never for today's 1/32.
- 2026-11-28 (PR #18 review): **risk, not built: a crash loop on one image.** If an image crashes Vision (the whole
  app, not a thrown error), its row stays `pending` and, being the newest, is read first at every launch, so the app
  crashes again at every launch. Proposed follow-up: before a read, store a "reading" marker with an attempt count on
  the row; at launch a row still marked "reading" with, say, 2 attempts is set `failed` ("could not read the text
  (crashed)") instead of read again. Not done in ticket 04.
- 2026-11-28 (PR #18 review), **for wave 2's re-analysis:** the processor builds a fresh `IndexedScreenshot` and
  saves it before `analyze` (`try index.save(entry)` with `status: .pending`), and `recordFailure` saves that fresh
  entry too. Both clear `recognized_text`, `text_status`, `text_recognized_by` and `text_error`. Re-analysing a row
  that already has text therefore drops its text while the analysis runs, and for good if the analysis fails
  (`text_status` NULL, so it is never read again). Wave 2 must keep the text columns (or set `pending`) on those saves.

### Verification
- 2026-11-28 (`c1c79ce`): `SCRATCH=.build/linux-w1-01 scripts/test-linux.sh` green, 420 tests (412 before). Checked
  by hand that the new tests fail without the change they cover:
  - recognized-text weight raised from 0.5 to 20: the ranking test fails;
  - `'rebuild'` removed: the version-2 migration test fails;
  - `recognized_text` left out of `AFTER UPDATE OF`: the conditional-write search test fails.
- 2026-11-28: PR #10's `scripts/lint.sh` (run from its branch) reports only the existing violations in files this
  branch does not touch, none in the changed files.
- 2026-11-28 (`1d9f0e2`, ticket 04): `SCRATCH=.build/linux-w1-04 scripts/test-linux.sh` green, 456 tests.
  `scripts/lint.sh` ok. Every slice was written red first. Checked by hand: removing the runner's `!stopped` guard
  fails `testStopEndsReadingAfterTheCurrentRow`. The app's `VisionTextRecognizerTests` (Vision on a generated image)
  runs only in `macos-app` CI.
- 2026-11-28 (PR #18 fix 2): `SCRATCH=.build/linux-w1-04f2 scripts/test-linux.sh` green, 559 tests; `scripts/lint.sh`
  ok; `TextRecognitionRunnerTests` 5 runs in a row green. Checked by hand: dropping `AND path = ?` fails both
  rename/Undo tests; `continue` instead of ending the pass on a thrown write fails the write-error test.
- 2026-11-28 (ticket 04), open real-Mac checks for Parag: a new screenshot's words become searchable within seconds;
  rename toast timing is unchanged; Vision works on macOS 14 (*superseded 2026-11-28: the minimum is macOS 15, decision D1 in [architecture](architecture.md)*); memory stays bounded while reading.
- 2026-11-28 (PR #18 review), one more real-Mac check: **a tall or scrolling capture**, its threshold and peak memory.
  1/32 is relative to the image height, so on a capture many screens tall the minimum text height is many times a
  normal line and body text may be skipped; and Vision reads the original at full resolution, so check peak memory.

## Ticket 02: date filter (2026-11-28, PR #16, branch `t3/w1-02-date-filter`)

### What was built
- Core `DateFilter` (`Sources/ShotkeeperCore/Search/DateFilter.swift`): `.today`, `.yesterday`, `.last7Days`,
  `.last30Days`, `.days(from:through:)` over `CalendarDay` (year, month, day). `interval(now:calendar:)` gives
  `[start of first day, start of the day after the last)` via `Calendar.startOfDay`, so a DST day is one whole local
  day (23 or 25 hours). A reversed custom range is swapped when resolved; the stored filter keeps the user's order.
- `ScreenshotQuery.date`; `ScreenshotIndex.search(_:limit:now:calendar:)` adds
  `COALESCE(captured_at, processed_at) >= ? AND < ?` and resolves "today" on each call. The app passes the search
  model's `now()` and `time.calendar` (see "one clock and calendar" below).
- `SearchWindowState`: `date`, `setDateFilter(_:)`, `clearFilters()`, `datePicker` (core `DatePickerState`), the
  Date pill's title/value/tooltip, `noMatchButtons` and `help(for:)`, `Announcement` strings, and `now`/`time` for date
  wording (the view model sets `now` before each search).
- `SearchKeyMap`: ⌘D (`.dateFilter`, character `d`, physical key 2) and ⌫ (`.deleteBackward`, plain key 51).
- App: `SearchFilterViews.swift` holds `FilterPill`, `DateFilterPill`, `InPanelPicker` (the shared in-panel list
  container), `PickerRow` and `DatePickerPanel`. `SearchView` adds the pill to row 2, the picker overlay (anchored to
  the pill by `FilterPillAnchorKey`) and the no-match buttons. `SearchPanelController.handleInDatePicker` routes keys
  while the picker is open. Ticket 03 adds `SearchFilterKind.source` and its pill and picker on the same pieces.

### Decisions and departures
- 2026-11-28: **Esc order** is: close an open picker, then clear text, chip and date in one press, then close the
  panel (`SearchWindowState.escape()`, `EscapeOutcome.closedPicker`). Design §6 [Δ polish].
- 2026-11-28: **the picker's state is in core** (`DatePickerState`: highlight, custom range shown, From/To days), not
  only in the view, so the keys, Esc order and ⌫ are tested on Linux (`SearchDatePickerTests`).
- 2026-11-28: **order with a date filter and no text is newest *taken* first**
  (`COALESCE(captured_at, processed_at) DESC`), so the list agrees with the times its rows show. Without a date filter
  the approved "Recent" order (most recently processed first) is unchanged. Without this, an old screenshot run through
  Process Existing today would sort above today's screenshots in "Last 30 days" while its row says "Nov 14".
- 2026-11-28: **"Text and any filter" in design §5 is read as "text and a date (or, after 03, a source)".** Text plus
  only a type chip keeps the approved polish-spec state ("Try other words…", one "Clear search" button), as the
  existing `testNoMatchEmptyIndexAndClearSearch` pins. With a date filter: filters only → "Clear filters"; text and
  filters → "Clear filters" then "Clear search".
- 2026-11-28: custom range VoiceOver value is "October 3 to October 17" (one day: "October 3"). The design gives
  values only for the presets.
- 2026-11-28: range labels use `DateIntervalFormatter` (template `MMMd`, or `yMMMd` when a day is outside the current
  year) in core `TimeLabel.days`; swift-corelibs on Linux gives the design's "Oct 3 – 17", "Oct 28 – Nov 3",
  "Dec 28, 2025 – Jan 4, 2026" (tests normalize the thin spaces ICU puts around the dash).
- 2026-11-28: ⌫ is a plain key in `SearchKeyMap`; the controller returns false for it (the field deletes) unless the
  date list is open. While the custom range is shown, ↑/↓, ⌫ and Space go to the focused date field and ↩ is Apply.
- 2026-11-28: with a picker open, ⌘1–7, ⌘R, ⌘Y and Space (in the list) are swallowed; ⌘C is passed on (it may copy
  a date field's selected text) and never copies the image behind the picker.
- 2026-11-28: the type chips keep their own VoiceOver container "Type"; the Date pill sits outside it in row 2.
- 2026-11-28: no SQL index is added here: ticket 01 (PR #13) owns the one migration with the
  `COALESCE(captured_at, processed_at)` expression index, `screenshots_taken_at`.
- 2026-11-28 (merge of `t3/wave1-search` into this branch): **the date filter uses `screenshots_taken_at`.** The filter
  and its order use `COALESCE(s.captured_at, s.processed_at)`, the index's expression. `ScreenshotIndex.searchSQL`
  (internal) builds the statements `search` runs; `DateFilterQueryPlanTests` runs `EXPLAIN QUERY PLAN` on them over a
  migrated file index. Result (SQLite in the `swift:6.4.3-noble` image):
  - date only, and date with a type chip, both the page and the count:
    `SEARCH s USING INDEX screenshots_taken_at (<expr>>? AND <expr><?)`, no `USE TEMP B-TREE FOR ORDER BY` (newest
    taken first is read from the index);
  - text and a date: `SCAN screenshots_fts VIRTUAL TABLE INDEX 0:M6`, `SEARCH s USING INTEGER PRIMARY KEY`, then a temp
    B-tree for the bm25 order. FTS narrows first and the date is checked per match; expected, not asserted.

  Checked that the test fails when the expression is changed to `COALESCE(s.processed_at, s.captured_at)` (plan
  becomes `SCAN s` with a temp B-tree).
- 2026-11-28: **one clock and calendar for the index and the panel** (review should-fix). `SearchViewModel` passes
  its `now()` (the same instant it stores in `state.now` for the wording) and `time.calendar` to the search function,
  which calls `index.search(_:limit:now:calendar:)`. The model's default `TimeLabel` uses
  `Calendar.autoupdatingCurrent`, so a time-zone change while the app runs moves "today" for the rows and the pill
  alike. Before, the index used `Calendar.current` per call and the panel a `TimeLabel()` calendar captured at launch.
- 2026-11-28: a custom range across years reads both years to VoiceOver ("December 28, 2025 to January 4, 2026"),
  like `takenPhrase`; `TimeLabel.day(_:now:alongside:spelled:)` gives both.
- 2026-11-28: the date picker hangs 6 pt under row 2 (design): the pill's bottom + row 2's 8 pt bottom padding + 6.

### Real-Mac checks (CI can't see these)
- The picker opens without activating Shotkeeper or taking key status from the panel; a click outside it (inside the
  panel) closes it; clicking another app hides the panel and the picker.
- Focus: the date list takes the focus when it opens (typed letters don't edit the search text behind it), the From
  field takes it when the custom range expands, and the search field gets it back when the picker closes.
- ⌘D on QWERTY, Dvorak and Russian layouts; ⌫ in the date list clears the date; ⌫ in the field still deletes.
- `DatePicker(.field)` editing inside the non-activating panel: digits, ↑/↓ on the focused part, Tab From → To →
  Apply, ↩ applies.
- ↩ applies a value just typed into a date field (type a day, press ↩ at once, without Tab): the range searched is
  the typed one, not the field's previous value.
- VoiceOver reads the pill as "Date, any time" / "Date, last 7 days", the ✕ as "Clear date", and announces "Date
  cleared", "Filters cleared" and "Search cleared".

## Ticket 03: source filter (2026-11-28, branch `t3/w1-03-source-filter`)

### What was built
- Core `SourceKey` and `SourceFacet` (`Sources/ShotkeeperCore/Search/SourceKey.swift`), a public API so wave 2's
  ticket 04 can reuse the rule that "x.com" and "X" are one source. `ScreenshotIndex.sources()`; `ScreenshotQuery.source`
  and its filter in `search`.
  `SourceKey.rawValue` is a matching key only, never a display or folder name (it is lowercased, folded and may have
  lost its domain); folder and display names come from `SourceFacet.displayName`.
- `SearchWindowState`: `source`/`sourceName`, `setSource(_:)`, the loaded list (`sources`, `setSources(_:)`), the Source
  pill wording, and the picker (`SourcePickerState` in `Search/SourcePicker.swift`, beside `DatePickerState`).
  `SearchKeyMap`: ⌘S (`.sourceFilter`, character `s`, physical key 1).
- App: `SearchSourceFilterViews.swift` (`SourceFilterPill`, `SourcePickerPanel`) on ticket 02's `FilterPill`,
  `InPanelPicker` and `PickerRow` (which gained a count, a VoiceOver label and a tooltip; `FilterPill` gained `maxWidth`
  and `isDisabled`). `SearchView` hangs either picker with one helper. `SearchPanelController.handleInSourcePicker`
  routes keys while it is open. `SearchViewModel.reloadSources()` runs on each `show()` (and `showBatch` when the panel
  was hidden), off the main actor.

### Decisions and departures
- 2026-11-28: **the normalization rule** (`SourceKey`). Trim, fold case and diacritics, drop a leading `www.`; when what
  is left is one name plus one top-level domain, drop the domain. "One top-level domain" is read as: exactly two
  dot-separated labels, no whitespace, the last label two or more ASCII letters. So `x.com` → `x`, `github.com` →
  `github`, `www.nytimes.com` → `nytimes`; `bbc.co.uk` and `docs.google.com` stay as they are. No alias table (Twitter
  ≠ X). Without a TLD list, a name like "Node.js" also becomes `node` (it only merges with a source spelled "Node").
  Tests go through `sources()` (`SourceListTests`).
- 2026-11-28 (review fix): the rule also folds width ("ＧｉｔＨｕｂ" = "GitHub", "ｘ.ｃｏｍ" → `x`) and collapses runs of
  whitespace to one space ("Google  Chrome" = "Google Chrome"); ß folds to "ss", dotted İ to i, dotless ı stays its
  own letter. The top-level-domain step skips a first label containing `:` or `/`, so "https://github.com" stays a URL
  instead of becoming `https://github`. Tests: `testFullWidthLettersAreFolded`, `testRunsOfWhitespaceCollapseToOneSpace`,
  `testUnicodeEdgeCasesKeepTheirMeaning`, `testAURLKeepsItsDomain`. `reloadSources()` cancels the previous load first.
- 2026-11-28 (wave 2 PR #30 review fix): `SourceKey.fold` also drops invisible format characters (general category
  Cf: U+200E, U+200F, U+061C, U+FEFF, U+00AD, U+2060, …), so "\u{200E}Slack" = "Slack" and the list shows no look-alike
  duplicates. U+200C/U+200D are kept so emoji ZWJ sequences survive. They are removed per word after the whitespace
  split, so a lone mark between spaces leaves one space. Tests: `testInvisibleFormatCharactersAreFoldedAway`,
  `testEmojiZWJSequencesAreKept`. U+200C has no test: swift-foundation's diacritic folding on Linux already drops it
  before this step (macOS not checked). The display name is still the most common trimmed raw spelling, marks included.
- 2026-11-28: the display name is the most common **trimmed** spelling ("Slack " and "Slack" count as one spelling).
  "Alphabetical" for the tie-break and the list's name order ignores case and diacritics, then falls back to Unicode
  order, so it never depends on the locale.
- 2026-11-28: the filter resolves the key against the raw spellings of rows **of any status**, then the query keeps
  `done` rows. `SELECT DISTINCT source_app_or_site` reads only the `screenshots_source_app_or_site` index, and the filter
  itself uses that index (`SourceFilterQueryPlanTests`; checked that `LOWER(...)` on the column makes it `SCAN s`).
- 2026-11-28: **a source with no text lists newest taken first**, like a date (ticket 02's rule): the footer then says
  "N of M", not "Recent", and the list agrees with the times its rows show.
- 2026-11-28: the Source pill is disabled only when the loaded list is empty **and** no source is chosen. Not before the
  list has loaded (nil), so it doesn't flash disabled, and never while a source is chosen, so a gone source can always
  be cleared. ⌘S on a disabled pill beeps and is consumed (it never reaches the menu).
- 2026-11-28: a disabled SwiftUI button shows no tooltip, so the disabled pill's reason is set on the pill's capsule
  (`help(ifSet:)`). Real-Mac check below.
- 2026-11-28: **the chosen source keeps its name** in the state (`sourceName`). When the reloaded list still has it, the
  name follows the list's display name; when it is gone, the pill, the picker's pinned row (count 0, checked) and the
  no-match sentence keep the old name.
- 2026-11-28: while narrowing, "Any source" is hidden, so the first match is the first row and "sl ↩" picks Slack. The
  pinned gone source is narrowed like the others. ↩ with no match does nothing and leaves the picker open. The narrow
  field starts empty each time the picker opens. When the list reloads while the picker is open, the highlighted row is
  kept if it is still there.
- 2026-11-28: **keys while the source picker is open:** ↑/↓ move, ↩ chooses, Esc closes (core Esc order), ⌫ clears the
  source only when the narrow field is empty (else it deletes), Space and ⌘C go to the narrow field, ⌘S closes, ⌘D
  switches to the date picker (and ⌘S in the date picker switches back), ⌘R/⌘Y/⌘1–7 are swallowed. One picker at a time:
  opening one closes the other (`isPickerOpen`, `closePickers()`).
- 2026-11-28: **IME in the narrow field** needs no new code: `SearchPanel.sendEvent` and `performKeyEquivalent` skip the
  key handler while the first responder has marked text, and the narrow field's field editor is then the first
  responder. The narrow field has no `onSubmit`; ↩ is handled only by the panel, so ↩ in the candidate list commits the
  text and never chooses a source. Real-Mac check below.
- 2026-11-28: no-match wording follows design §5: "No screenshots from Slack", "No screenshots from Slack taken in the
  last 7 days", "No Receipt screenshots from Stripe taken in the last 30 days"; with text, "Your filters limit this
  search to screenshots from X." A source counts like a date for the buttons ("Clear filters", plus "Clear search" with
  text). A chip alone keeps the approved states.
- 2026-11-28: the Source pill's VoiceOver value when disabled is the reason ("No screenshot has an app or site yet.");
  VoiceOver adds "dimmed" itself. "Source cleared" is announced for the ✕ and for ⌘S ⌫.

### Real-Mac checks (CI can't see these)
- The narrow field takes the focus when the picker opens (typed letters don't edit the search text) and the search field
  gets it back when it closes, by a choice, Esc, ⌘S or a click outside.
- Japanese IME in the narrow field: type "すらっく", ↩ in the candidate list commits and does not choose a source; the
  next ↩ chooses the highlighted one.
- ⌘S on QWERTY, Dvorak and Russian layouts; ⌘S beeps when the pill is disabled; ⌘S ⌫ clears the source; ⌫ with text in
  the narrow field deletes a letter.
- VoiceOver: the pill reads "Source, any source" / "Source, Slack"; picker rows read "Slack, 64 screenshots" with the
  selected trait on the current one; "Source cleared" is announced.
- The disabled pill shows its tooltip on hover; a long name truncates at 180 pt and shows the full name on hover.
- The list scrolls with ↑/↓ past the eighth row.

## Ticket 06: Copy Text (⇧⌘C and the badge) (2026-11-28, branch `t3/w1-06-copy-text`)

### What was built
- Core: `SearchResultItem` carries `recognizedText`, `textStatus` and `textError`. `SearchWindowState.copyTextOutcome`
  (`CopyTextOutcome`: copy / read first / no text / failed with "file missing" told apart / wait / not available),
  `copyTextBadge` (`CopyTextBadge`: Copy Text, Reading text…, Read text again, with their tooltips and VoiceOver
  wording), and the late-copy rule (`requestCopyText(pasteboardChangeCount:)`, `waitingTextCopy`,
  `resolveWaitingTextCopy(pasteboardChangeCount:)`). Tests: `SearchCopyTextTests` (rows saved to an in-memory index,
  late copies through the index's conditional write).
- `SearchKeyMap`: ⇧⌘C → `.copyText`, a new trigger `.shiftCommand(Character)`, matched like ⌘ keys on the lowercased
  ASCII character, else key code 8. Shift is accepted for C only. ⌘C is unchanged.
- App: `WorkspaceActions.copyText` (one `NSPasteboardItem`, `.string` only), `SearchResultActions.copyText()` and
  `resolveWaitingTextCopy()`, the pills `.textCopied` ("✓ Text copied", the "✓ Copied" 1.4 s) and `.noText` (3 s,
  `text.viewfinder`), `CopyTextBadgeView.swift` (the badge), and four snapshots: `search-text-copied`,
  `search-text-reading`, `search-text-failed` and `search-text-none`.

### Decisions and departures
- 2026-11-28: **departure from the spec: Copy Text is a badge on the preview image, not a button in the button row**
  (design §2 "The one bold choice", approved by Parag). It sits bottom-right of the 220 pt image frame, inset 10 pt:
  a 26 pt capsule, black 72%, with the "⇧⌘C" keycap. The button row keeps its four buttons and the footer keeps its
  five hints. The keycap is shown only on "Copy Text": on a failed row ⇧⌘C shows the error rather than re-reading,
  and the mockup shows no keycap on the reading or failed badges.
- 2026-11-28: **interim until ticket 07: a never-read row (`textStatus` NULL) shows no badge, and ⇧⌘C beeps.** Core
  already returns `.readFirst(id:)` for it. Ticket 07 performs the read and changes `copyTextBadge` for NULL from
  hidden to `.copyText`, as design §5 asks (one line and its test in `SearchCopyTextTests`).
- 2026-11-28: **until ticket 07, a click on "Read text again" does what ⇧⌘C does**: it shows "The text could not be
  read." (or the missing-file sentence). The re-read itself is 07's.
- 2026-11-28: "file missing" is recognised by `textError == "file missing"` (`SearchWindowState.fileMissingReason`).
  That is the spec's reason and the value of PR #18's `TextRecognitionRunner.fileMissingReason`. Core can't reference
  that constant until #18 merges; whoever merges second should make one of them use the other.
- 2026-11-28 (ticket 04 merged with the base): **one "file missing" constant.** `SearchWindowState.fileMissingReason`
  is now `TextRecognitionRunner.fileMissingReason`; `testAFailedRowTellsAMissingFileApart` saves the runner's constant.
- 2026-11-28: **the open panel refreshes on index changes.** While the panel is shown, `SearchPanelController`
  subscribes to `ScreenshotIndex.changes()` (cancelled on hide). An `.updated` change of a listed row runs the search
  again, so the badge goes from "Reading text…" to "Copy Text" without reopening. That refresh is also the moment a
  waiting copy is resolved (`SearchViewModel.resultsApplied`). The spec assumed "an open search refreshes" on the
  `.updated` change, but no ticket built it.
- 2026-11-28: **late copy.** ⇧⌘C on a `pending` row records the pasteboard's `changeCount`. The copy is performed
  after a refresh only if the panel still shows that row and the `changeCount` is unchanged. Moving the selection, a
  query that selects another row, or hiding the panel drops the request at once, and coming back to the row does not
  revive it. Pressing ⇧⌘C again replaces the request (only the last one counts).
- 2026-11-28: a waiting copy whose row ends `none` or `failed` shows that state's pill: the user asked to copy, so
  they learn why nothing was copied. A dropped copy shows nothing (design §5).
- 2026-11-28: a `done` row without text (empty or whitespace only) counts as "no text". The runner never stores one,
  but the badge and the pasteboard should not offer an empty copy.
- 2026-11-28: **badge clicks are handled by `FileDragView`.** The drag view lies over the whole image and is told the
  badge's frame (anchor preference `CopyTextBadgeFrameKey`). A press on the badge never starts a drag and is never
  reported as an image click. The next press on the image counts as a single click, so badge then image is not a
  double-click that opens the file. A release on the badge runs Copy Text. The SwiftUI `Button` underneath gives
  VoiceOver and Full Keyboard Access the same action. This works whichever of the two SwiftUI's hit testing picks
  (`testAClickOnTheBadgeIsNotAClickOnTheImage`).
- 2026-11-28 (corrected in the review fixes): ⇧⌘C is ignored while either picker, date or source, is open (design §6;
  `testTheDatePickerIgnoresShiftCommandC`, `testTheSourcePickerIgnoresShiftCommandC`). In Quick Look's panel it does
  what it does in the search panel.
- 2026-11-28 (review fix): **index-change refreshes are coalesced.** A listed row's `.updated` change calls
  `SearchViewModel.refreshAfterIndexChange()`, which searches after the typing debounce (150 ms), so a burst of changes
  (ticket 07 marking many rows) runs one search. When a search is already scheduled and has not started (typing, a
  chip, an earlier change), the change schedules nothing: that search reads the index afterwards anyway, and the typing
  debounce is neither cancelled nor pushed back. A change that arrives while a search runs schedules the next one; the
  running one's answer is dropped (a detached SQLite query can't be stopped, but at most one runs per 150 ms). Tests:
  `testABurstOfChangesRunsOneSearch`, `testAChangeWhileTypingKeepsTheTypedSearch`,
  `testAfterHideAnIndexWriteRunsNoSearch`, `testAWriteToAnUnlistedRowRunsNoSearch`.
- 2026-11-28 (review fix): **the list follows the selected row when a refresh moves it.** It scrolls on a change of the
  selected id or of its index, so a re-sort that keeps the row (followed by path) but moves it keeps it in view.
- 2026-11-28 (review fix): **the badge's tooltip is set by `FileDragView`.** The drag view lies over the badge, so the
  badge's SwiftUI `.help` never gets the hover. `FileDragView` registers a tooltip rectangle (`addToolTip`) over the
  badge's frame, re-measured when its height changes, and answers with the badge's help (`badgeHelp`). Test:
  `testTheDragViewShowsTheBadgeTooltip`. Real-Mac check below.
- 2026-11-28 (review fix): **the "Read text again" symbol is white**, like the problem pill's
  `exclamationmark.triangle.fill`: design §3 gives the overlay pill and badge black 72% with white content. The
  literal orange (#FFB340) is gone.
- 2026-11-28 (review fix, PR #23 snapshot check): **filter pills hug their content.** `.frame(maxWidth: 180)` made
  the Source pill 180 pt whenever row 2 offered more. `FilterPill` now sits in `HuggingMaxWidth`, a one-child
  `Layout` that proposes the child's ideal width capped at `maxWidth` (and at the parent's offer), so a short name fits
  its text and a long one truncates at the tail at 180 pt (design §4). The Date pill (no `maxWidth`) hugs as before.
  Test: `testTheSourcePillHugsItsValueUpTo180Points` (measured in a 600 pt offer). New snapshot `search-source-long`.
- 2026-11-28: **privacy.** The recognized text reaches only the pasteboard, through the user's ⇧⌘C or badge click.
  `SearchResultActions` logs nothing. The announcement is "Text copied" and the pills never contain the text.

### Real-Mac checks (CI can't see these)
- ⇧⌘C on QWERTY, Dvorak and Russian layouts copies the text; ⌘C still copies the image, or the field's selected text.
- The copy pastes as plain text only into TextEdit (rich text mode) and Slack, with line breaks kept.
- Late copy: press ⇧⌘C on a row still being read, then copy something else in another app before it finishes. The
  clipboard keeps the other copy, and the badge turns to "Copy Text".
- The badge over a light and over a dark screenshot. A click on it doesn't start a drag; a click on it and then on the
  image doesn't open the file.
- The badge's tooltip shows on hover ("Copy the text in this screenshot (⇧⌘C)", the reading and failed wording), and
  hovering the image outside the badge shows none.
- With the panel open while ticket 07 reads many rows, the list doesn't flicker or jump, and typing stays responsive.
- VoiceOver reads the badge as "Copy Text" / "Reading text" / "Read text again" (with its hint), and announces "Text
  copied", "No text found in this screenshot." and "The text could not be read.".
- Quick Look (Space): does macOS Live Text let the user select part of the text? Record the result here (spec
  "Which key copies the text"; design §9).

## Ticket 08: Read Text in Existing Screenshots (2026-11-28, branch `t3/w1-08-read-existing`)

### What was built
- Core `ReadExistingText` (actor, `Sources/ShotkeeperCore/Text/ReadExistingText.swift`): `start()` queues the rows and
  returns how many, `stop()` puts the unread ones back, `resume()` continues a run at launch, and `progress`/`updates`
  give `ReadExistingTextProgress` (`phase` reading/finished/stopped, `left`, `read`, `failed`) to the menu. Index:
  `existingTextToReadCount()`, `queueExistingForText()`, `unqueueExistingText()`, `queuedExistingTextIDs()`,
  `lookup(id:)`, `recordManualRename(path:title:)`, `IndexedScreenshot.isQueuedByReadExisting`, column
  `text_status_before_run` (`TextStatusBeforeRun`, added to migration 3 after the PR #37 review). `MenuText`: the item titles, the confirm alert, "Reading
  text: N left" (`status(…readingTextLeft:)`) and the last messages. Tests: `ReadExistingTextTests` (seam 3, stub
  recognizer over a real index), `ReadExistingTextMenuTests`.
- App: `ExistingTextReading` (`coordinator.existingText`, its own coordinator part), the rows `.readExistingText` /
  `.stopReadingText` under "Process Existing Screenshots…", the `NSAlert` in `AppDelegate.confirmReadExistingText()`,
  and snapshots `menu-reading-text` and `menu-read-text-done`. Tests: `ReadExistingTextAppTests`,
  `MenuTests.testReadTextRows`.

### Decisions and departures
- 2026-11-28 (superseded the same day by "a column in migration 3" below): **no migration: a queued row keeps the
  state to go back to in `text_error`.** Stop has to put rows
  back as they were, after a relaunch too, and tell them apart from rows that new screenshots queued. A new column
  would need migration 4, which wave 2 already holds (`title_source`), and the tickets README gives wave 1 one
  migration only. So while a row is `pending` from this command, `text_error` is "read existing; was not requested",
  or "read existing; was failed: " followed by the old reason (`ScreenshotIndex.queuedNeverRequested`,
  `queuedAfterFailurePrefix`). `text_recognized_by` is left as it was. Departure from the spec's column meaning
  ("`text_error`: a short reason for `failed`"): reviewers, please check it. The markers are fixed ASCII strings,
  never recognized text. The runner's conditional write replaces them when the row is read. The processor's fresh
  entry for a re-analysed file clears them, so that row counts as a new screenshot and stays `pending` on Stop
  (`testARowAnalysedAgainDuringTheRunStaysQueuedOnStop`). Copy Text shows `textError` only for `failed` rows, so the
  marker is never shown.
- 2026-11-28: **no runner change.** `ReadExistingText` works through the index alone. Marking rows `pending` publishes
  one `.updated` change per row, which wakes the runner. The runner's writes publish changes, and this type counts
  them (it subscribes before it queues or resumes, so no read is missed). The runner already reads newest first and
  goes on after a failure, so failures never stop the run (story 43), and a missing file fails as "file missing"
  (story 44). For ticket 07: a row that 07 queues is not part of a run, so Stop leaves it alone. (Corrected after the
  PR #37 review: a row the run had already queued stayed in the run when 07 asked for it, so Stop put it back. Now
  `requestText` takes it out of the run; see "Rows the user asks for during a run" below. The run no longer counts
  that row's read.)
- 2026-11-28: **Stop during a read drops that read.** The row goes back to its previous state at once, and the
  runner's late write is refused because the row is no longer `pending`
  (`testStopDuringAReadPutsThatRowBackAndDropsItsLateResult`). "Stopped reading text. N screenshots were read." counts
  rows read with or without text, not failures.
- 2026-11-28: **counts survive a quit in `read-existing-text.json`** in the support folder. The rows wait in the
  index (story 41), but "how many were read so far" has no home there. The file holds two numbers, is written
  before each progress update is published, and is read only by `resume()` while marked rows remain. A new run writes
  zeros before it queues, and an ended run (finished or stopped) writes zeros, so the file never holds counts a later
  run could resume with (PR #37 review; `testAnEndedRunLeavesZeroCounts`). `startServices()` awaits `resume()` before it starts the
  runner, so reads made at launch are counted.
- 2026-11-28: **"Reading text: N left" replaces only "Idle · …".** Processing, Pause, offline, "Not watching yet",
  consent and failures keep their line; "Stop Reading Text" still shows. N counts this run's rows, not new
  screenshots queued during it. Pause does not stop reading (spec decision 8), so it can run unseen behind "Paused".
- 2026-11-28: **the item needs no setup.** It shows whenever a `done` row has no text yet or failed, even before a
  backend is usable or while paused: reading is local. It hides when nothing needs reading and while a run goes on
  ("Stop Reading Text" takes its place). The count is re-read whenever the menu opens and after each run.
- 2026-11-28: **wording added to design §5:** singular forms ("Read the text in 1 screenshot?", "1 screenshot was
  read."), and for a run where nothing could be read: "The text in 2 screenshots could not be read." (the design's
  "Read the text in 0 screenshots. 2 could not be read." would be odd). Stop with nothing read says "0 screenshots
  were read.". A run that ends with nothing read and nothing failed says **"Finished reading text."** (PR #37 review):
  every row left the run before it was read (the user asked for it in search, or it was analysed again), and "Read
  the text in 0 screenshots" would read as if nothing happened. Same short, past-tense style as "Stopped reading
  text.".
- 2026-11-28: **privacy.** "Read Text in Existing Screenshots…" uploads nothing and needs no consent: it only marks
  rows, and Vision reads them on this Mac (comments in `ReadExistingText`, `ExistingTextReading` and the alert code).
  The progress and messages hold counts only; recognized text never reaches them, `text_error` or a log.
- 2026-11-28 (PR #18 review lines):
  - *A failed re-read drops old text* does not apply here: only rows without text (never requested, or `failed`,
    whose text is NULL) are queued.
  - *Crash-loop risk:* a run makes it more likely, because it reads many more images. Still not built. Stop gets a
    looping app out of it only if the user reaches the menu before the next crash. The proposed attempt counter stays
    the fix.
  - *Search storm:* the open panel's debounced refresh handles a run of 300 rows with at most 2 searches for Start and
    2 for Stop (`ReadExistingTextAppTests.testMarkingManyRowsPendingRunsABoundedNumberOfSearches`; macOS CI only).
    The runner gets one wake-up per change too; after its pass, each leftover wake-up is one indexed query that finds
    no `pending` row.

### PR #37 review fixes (2026-11-28)
- 2026-11-28 (Parag's decision): **a column in migration 3, not a marker in `text_error`.** New column
  `text_status_before_run TEXT` (`IndexedScreenshot.textStatusBeforeRun: TextStatusBeforeRun?`): NULL = not queued
  by a run; `not_requested` = `text_status` was NULL; `failed` = it was `failed`. Set only while the row is `pending`
  from a run. One column, not two: the old failure reason already stays in `text_error` while a failed row is queued
  again (ticket 07's `requestText` keeps it too, and the read writes over it), so a copy would duplicate it. Its own
  enum, not `TextStatus` raw values: there NULL means "never requested", here it must mean "not in a run". Cleared by
  the runner's conditional write, by `requestText`, by Stop, and by the processor's fresh entry for a re-analysed
  file. `text_error` again means only "short reason for `failed`" (kept through a re-read until the read replaces
  it); the `queuedNeverRequested`/`queuedAfterFailurePrefix` markers are gone.
- 2026-11-28: **migration 3 was amended before release.** `text_status_before_run` is in migration 3's
  `addColumns(...)`, `addedIn: 3` in the column table, and in the test's `shippedColumns` entry for 3. Safe because
  migration 3 has never shipped: `main` is at version 2, and wave 1 reaches users only when `t3/wave1-search` merges.
  A version-2 database (every user's) runs migration 3 once and gets all five columns
  (`testVersionTwoDatabaseMigratesWithRowsStillFoundAndNoTextStatus`, `testDatabaseFrom295df83OpensWithEveryValueKept`).
  **Anyone with a local version-3 dev database from a wave 1 build before this change must delete it** (the support
  folder's `index.sqlite` and its `-wal`/`-shm`): it is at version 3 without the column, migration 3 does not run
  again, and the first save fails with "no such column". No code handles that half-state (AGENTS.md: no workarounds
  for a temporary state). **For the wave 2 merger:** wave 2's migration 4 is untouched, but its `(4, [...])` line in
  `shippedColumns` sits right after the `(3, [...])` line that changed here, so git reports a trivial conflict: keep
  this branch's `(3, …)` line and wave 2's `(4, …)` line.
- 2026-11-28: **rows the user asks for during a run (review blocker).** On the combined #36 + #37 code, Stop could put
  back a row the user had asked for, and a Copy Text waiting on it waited for ever. Reproduced red on the merge
  `5116fa4` first: `ReadExistingTextTests.testARowAskedForDuringTheRunStaysQueuedOnStopAndIsRead` (Stop set the row
  back to never read; nothing read it) and `testCopyTextWaitingOnARunRowSurvivesStopAndCopies` (the copy stayed
  `.waiting`). Fixed three ways:
  1. `ScreenshotIndex.requestText(id:)` on a row a run queued clears `text_status_before_run` and keeps it `pending`,
     publishing `.updated`, so the run counts it out ("N left" drops; its read is not counted) and Stop leaves it
     (`testRequestTextTakesARunRowOutOfTheRun`).
  2. ⇧⌘C (or the "Reading text…" badge) on a `pending` row (`.wait`) now calls `readNow` (story 36: read at once,
     ahead of the queue), for every queued row, not only a run's: a new screenshot queued behind a big run is the
     same wait. Its copy keeps waiting whatever the request answers (the row is still queued, or was read
     meanwhile), and an error is not shown: the row was already queued
     (`SearchCopyTextAppTests.testShiftCommandCOnARowQueuedByARunReadsItNowAndStopLeavesIt`; macOS CI).
  3. Backstop: `ReadExistingText.stop()` returns the ids it put back; `ExistingTextReading.stop()` hands them to
     `onRowsPutBack`, wired to `SearchResultActions.readsCancelled(_:)`, which calls `cancelWaitingTextCopy(id:)` for
     each (`testStopReturnsTheRowsItPutBack`, `SearchCopyTextAppTests.testRowsPutBackByStopDropTheirWaitingCopy`,
     `ReadExistingTextAppTests.testTheMenuStartsAndStopsARun`). It covers a Stop that lands between the key press and
     the `readNow` call: the copy is dropped, and the later `readNow` still reads the row (no copy).
- 2026-11-28: **manual rename no longer reads, edits and saves the whole row** (`ScreenshotProcessor.rename`). The
  `lookup` + `save` wrote back every column as read, so a Stop between the two could write a run's
  `text_status_before_run` and `pending` back onto a row Stop had just put back (and a text read in between would be
  undone). With the column the risk was the same, so it is fixed: `ScreenshotIndex.recordManualRename(path:title:)`
  sets `title` and appends "renamed by the user" to `note` in one UPDATE (`testManualRenameWritesOnlyTitleAndNote`).
  For wave 2: a manual rename that also sets `title_source` belongs in that statement.

### Real-Mac checks (CI can't see these)
- The confirm alert comes to the front from the menu (the app is `LSUIElement`); ↩ starts and Esc cancels.
- Quit mid-run and relaunch: the status line continues the count ("Reading text: N left" goes on from where it was)
  and the last message counts reads from before the quit too.
- A large backfill (hundreds of screenshots) keeps the Mac responsive, and the search panel doesn't flicker while
  it is open.
- "Stop Reading Text" while a big screenshot is being read: the item comes back with the right count.
- During a run, ⇧⌘C on an old screenshot still queued copies its text after a short wait, also when "Stop Reading
  Text" is chosen during that wait.

### Verification
- 2026-11-28: `SCRATCH=.build/linux-w1-08 scripts/test-linux.sh` green, 572 tests; `scripts/lint.sh` ok. Each core
  slice was written red first. Checked by hand: restoring every row as never requested (instead of `failed` with its
  reason) fails `testStopPutsUnreadRowsBackAsTheyWereAndLeavesNewScreenshotsQueued` and
  `testStopDuringAReadPutsThatRowBackAndDropsItsLateResult`. App tests and the two snapshots run only in `macos-app`
  CI.
- 2026-11-28 (PR #37 review fixes, on #36 merged in): the two blocker tests failed on `5116fa4` (5 assertions) and
  pass now. `SCRATCH=.build/linux-w1-08f scripts/test-linux.sh` green, 593 tests; `scripts/lint.sh` ok;
  `ReadExistingTextTests`, `TextRecognitionRunnerTests` and `SearchCopyTextTests` (75 tests) green 5 runs in a row.

## Ticket 07: read one screenshot on demand (2026-11-28, branch `t3/w1-07-read-on-demand`)

### What was built
- Core `TextRecognitionRunner.readNow(id:) throws -> Bool`: marks the row `pending` through the new
  `ScreenshotIndex.requestText(id:)` and reads it next, before the rows already queued. The runner keeps a list of
  requested ids; its pass takes the latest requested row that is still `pending` (`ScreenshotIndex.pendingTextRow(id:)`),
  else the newest `pending` row as before. The only change to shared runner code is that one next-row choice in
  `drain()` (ticket 08 builds on the same runner).
- Core `SearchWindowState`: a never-read row's badge is `.copyText`; `requestCopyText` records a wait for `.readFirst`
  too; `clickCopyTextBadge(pasteboardChangeCount:) -> CopyTextBadgeClick` (`.readAgain(id:)` on a failed row, else
  what ⇧⌘C does); `Announcement.readingText` ("Reading text").
- App: `SearchResultActions.readText` (wired to `AppCoordinator.readTextNow(id:)`, which calls the runner) and
  `clickCopyTextBadge()`; `SearchViewActions.copyText` became `clickCopyTextBadge`.

### Decisions
- 2026-11-28: **the interim behaviour of ticket 06 is gone** (supersedes the two "interim until ticket 07" lines and
  the "until ticket 07, a click on Read text again" line above). A never-read row shows the Copy Text badge like a
  ready one; ⇧⌘C or a click asks the runner to read it now, announces "Reading text", and copies under the late-copy
  rule. On a failed row the badge re-reads it ahead of the queue (the badge turns to "Reading text…" on the mark's
  refresh) and copies nothing, then or after the read; ⇧⌘C there still only shows the error pill. No beep remains.
- 2026-11-28: **`requestText(id:)` marks only a `done` row whose text is NULL or `failed`.** A `pending` row is left
  as it is (and still moves to the front of the runner's list); `done` with text and `none` are not re-read. It sets
  only `text_status`: `text_error` stays until the read writes over it (the conditional write sets every text column).
  It publishes `.updated` only when it changed the row, so refreshes still go through the panel's debounced feed.
- 2026-11-28: **a request does not interrupt a read in progress** (one at a time keeps Vision's memory bounded); the
  requested row is read right after it. With several requests, **the latest is read first**: it is the row the user is
  looking at, and an older request's copy has been dropped by the late-copy rule if the user moved on.
- 2026-11-28: **a refresh that lands before the runner's mark keeps the copy waiting.** `resolveWaitingTextCopy`
  treats `.readFirst` for the waited-for row like `.wait`. Before, it dropped the request ("saved again as never read").
- 2026-11-28: a request the index could not store (the write threw) shows "The text could not be read." The error
  itself is not shown or logged. A request that returns false (row not analysed or already read) shows nothing; the
  next refresh shows the row as it is.
- 2026-11-28 (PR #36 review): **a request that throws or returns false drops the waiting copy**
  (`SearchWindowState.cancelWaitingTextCopy(id:)`, called by `SearchResultActions.read`). Before, the copy kept
  waiting, so a later pass that read the row while the panel still showed it copied the text after the user was told
  it could not be read. Tests: `testACancelledReadDropsTheWaitingCopy`,
  `testCancellingAnotherRowsReadKeepsTheWaitingCopy`, and `testARequestThatCannotBeStoredSaysTheTextCouldNotBeRead`
  asserts nothing waits.
- 2026-11-28: **the search snapshots' fixture rows have text status `none`.** With a never-read row now showing the
  badge, the fixtures' NULL status would have added a Copy Text badge to every search snapshot. `none` is the one status
  with no badge, so every existing PNG stays as it was (ticket 07: "existing ones unchanged"), and the `search-text-*`
  snapshots set their own status as before. No new snapshot names.
- 2026-11-28, **for ticket 08:** a row asked for with `readNow` may also be in 08's batch. If 08's Stop sets rows still
  `pending` back to their previous state, a row the user is waiting to copy goes back to NULL and is not read; the
  waiting copy then waits until the user moves on (nothing is written). 08 may want to leave rows in the runner's
  request list `pending`.
- 2026-11-28 (PR #36 review), **reviewer's advice for ticket 08:**
  - The batch lives on the runner actor: `readExisting() -> Int` and `stopReadingExisting()`.
  - `readNow(id:)` removes its id from the batch set, so Stop never reverts a row the user asked for.
  - Stop reverts conditionally in one statement: `UPDATE … SET text_status = CASE WHEN text_error IS NOT NULL THEN
    'failed' END WHERE id IN (batch) AND text_status = 'pending' AND content_hash = <hash at queue time>`.
  - `requestText` keeps `text_error` while `pending`; 08 relies on this invariant to tell a failed row from a
    never-read one.
  - A reverted row must also clear a waiting copy, through `cancelWaitingTextCopy(id:)`.

### Verification
- 2026-11-28: every slice was written red first. Checked by hand that the new runner tests fail without what they
  cover: no request list (7 fail), requests read oldest first instead of latest (`testTheLatestRequestIsReadFirst`),
  `requestText` without the `done` check (4 fail); and `SearchCopyTextTests` with `.readFirst` dropping the wait again
  (3 fail).

### Real-Mac checks (CI can't see these)
- Copying from an old (never-read) screenshot copies after a short wait; VoiceOver says "Reading text", then "Text
  copied".
- Switching rows during that wait leaves the clipboard alone.
- "Read text again" on a file that is back in place succeeds, and the badge reads Copy Text without copying.
- "Read text again" on a file that is still missing fails silently (Reading → Read text again); confirm this is
  acceptable.

## Final review fixes (2026-11-28, branch `t3/w1-final`)

- 2026-11-28: **spec story 5 is now met while the panel is open.** "Today" was only resolved again when a search ran,
  so a panel left open over midnight kept showing the old day under a date filter. `SearchViewModel.refresh()` (panel
  shown) now also waits until `CalendarDay.nextDayStart(after:calendar:)`, by the model's `now()` and
  `time.calendar`, searches again, and waits for the next midnight; `windowHidden()` cancels the wait. The wait is
  `Task.sleep` (an injected `sleep` in tests), whose continuous clock keeps counting while the Mac sleeps, so a Mac
  that wakes after midnight searches at once. Known gap: a wall-clock or time-zone change while the panel is open is
  not followed until the next search (typing, any filter, reopening). Tests: `testTheNextDayStartsAtLocalMidnight`
  (core, DST day included) and `testAnOpenPanelSearchesAgainAtLocalMidnight` (app, injected clock and sleep).
- 2026-11-28: **the "queued by a run" rule has one SQL copy**, `ScreenshotIndex.queuedByRunCondition`, used by
  `requestText(id:)`, `unqueueExistingText()` and `queuedExistingTextIDs()`; `IndexedScreenshot.isQueuedByReadExisting`
  is the same rule on a loaded row. Statuses are bound from `TextStatus` / `ProcessingStatus` raw values instead of
  SQL literals. No behaviour change; every test passed unchanged.
- 2026-11-28: **"Read the text in 180 screenshots." gets a full stop.** Design §5 writes the done message without one,
  but every other menu message of the run ends with one ("… 2 could not be read.", "Stopped reading text. …"), so the
  design table is inconsistent; the code follows the sentences around it.
- 2026-11-28: the tooltips that name a search key ("(⌘D)", "(⌘S)", "(⇧⌘C)") are built from `SearchKeyMap`
  (`shortcutHint(for:)`), so they can't drift from the key table.
- 2026-11-28: the consolidated real-Mac checklist for wave 1 is [mac-checklist-wave1](mac-checklist-wave1.md).
- 2026-11-28: README describes wave 1. It makes no claim that macOS Spotlight finds text inside screenshots: that
  check is still pending.
  *Superseded 2026-11-29 (`5984be7`, PR #67): the overnight check was inconclusive about image text. See
  [Ticket 05: README Spotlight wording](shortcuts-spotlight.md#ticket-05-readme-spotlight-wording-2026-11-29).*
- 2026-11-28: **`testAnOpenPanelSearchesAgainAtLocalMidnight` failed once in CI (run 46199183050, attempt 2): a race
  in the test, not the time of day.** The clock, the calendar and the midnight wait all came from the injected values;
  the failure at 23:15 UTC (00:15 in Berlin, the test's zone) was a coincidence. The fake sleep returned at once, so
  the panel's opening search (22:59:30) and the midnight search (23:00:01) ran on two threads at the same time.
  The stub recorded them in the order they finished, and the test read `.last`. The app was right: the opening
  search was cancelled and its answer never shown. The fake midnight wait now ends only after the opening search has
  run, and the test checks both searches in order. `testAnOpeningSearchThatFinishesAfterTheMidnightSearchIsNotShown`
  forces the order that failed and checks the stale answer is not shown. Core:
  `testJustBeforeAndJustAfterLocalMidnightInAnyTimeZone` (6 zones from UTC−11 to UTC+14, a day after a DST change,
  New Year). Wave 3's `FindScreenshotsRequest` takes `now` and `calendar` as parameters, and its tests fix both; the
  intent passes `Date()` and `.current` when the action runs, which is correct for a one-shot action.
