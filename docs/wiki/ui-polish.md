# UI polish (spec: [../specs/ui-polish-2026-11.md](../specs/ui-polish-2026-11.md))

Implementation decisions for the four UI polish PRs. The spec holds the requirements; this page records how they were
built and where we deviated, with dates and commits.

## PR 1: rename toast + menu bar menu (branch `t3/ui-pr1-toast-menu`)

Core: `02e6420`. App and CI snapshots: `83ba0ee`; first macOS compile fixes `6fd83d6`. First green run with
snapshots: 44934052047 (21 views × light/dark). Reviewing them caught that the "was:" line was cut in the middle
because the whole text column kept clear of the close button; now only the top row does.

### Core rules (`Sources/ShotkeeperCore/Feedback/`, Linux-tested)
- 2026-11-21 (`02e6420`): toast batching is `ToastBatcher`. A "burst" starts when the counted files in the last 10 s
  exceed 3 (the 4th file turns the toast into "Renamed 4 screenshots", counting the 3 already shown singly); it continues
  while each next file arrives within 10 s of the previous one. "Process existing screenshots" calls `beginRun(urls)`:
  every file of that run goes into one summary however slowly it arrives; files outside the run keep their own toasts.
- 2026-11-21 (`02e6420`): what counts: renamed or moved files, and files skipped by an exclude rule. Kept names (low
  confidence), already-indexed, missing, paused and restored files neither count nor show a toast. A lone excluded file
  shows nothing (a toast would draw attention to a file the user wanted ignored).
- 2026-11-21 (`02e6420`): "a file restored by Undo is never processed again" is a `restored_by_undo` column (index
  migration 2). `ScreenshotProcessor` checks it before fingerprinting, so it holds after a restart, when the watcher sees
  the restored name appear, and even if the file is edited later. Undo of a file without an index row adds a minimal
  `skipped` row so the flag persists. Caveat: the flag is per path; a different file later created at exactly that
  path would also be skipped (macOS names screenshots by second, so this is not expected in practice).
- 2026-11-21 (`02e6420`): "Edit name" is `ScreenshotProcessor.rename(_:to:)`: the pipeline's `FilenameSanitizer` (so
  `/` becomes " - ", generic names like "Screenshot" are refused), the original extension, `FileOrganizer` collisions
  ("Name 2.png"), an undo record, the index row moved and its title set to the new name (search finds it). If the undo
  record cannot be written, the file is put back (no-replace) and the error is reported.
- 2026-11-21 (`02e6420`): the toast's Undo reverts every record of that toast newest first (pipeline rename + any
  "Edit name" renames), so it always ends at the original screenshot name.
- 2026-11-21 (`02e6420`): the countdown resumes with what was left, but at least 1.5 s, so the toast does not vanish the
  instant the pointer leaves it.
- 2026-11-21 (`02e6420`): status dot: green = idle/processing, gray = paused, orange = offline or held ("Needs attention",
  e.g. token missing), red = hard failure (index did not open, local server gave up). The spec says "orange =
  offline/attention, red = error"; a held queue is the "attention" case because the user can fix it in Settings.
- 2026-11-21 (`02e6420`): `TimeLabel` words ("Yesterday", "today") are English like all UI text; times and dates come
  from `DateFormatter` templates with the injected locale. Tests normalize U+202F (ICU puts a narrow no-break space
  before AM/PM).
- 2026-11-21 (`02e6420`): `UserFacingError` maps every core error to a short phrase; retryable analyzer errors
  (offline, 429, 5xx) do not produce a toast because the queue retries them and the menu shows "Offline".
  `StatusText.describe` now falls back to it instead of `String(describing:)`.

### App
- 2026-11-21 (`83ba0ee`): the menu is an `NSStatusItem` + a borderless non-activating `MenuPanel` hosting SwiftUI,
  not `MenuBarExtra`. A `MenuBarExtra` menu cannot show the status dot, 22 pt thumbnails, right-aligned times or a
  progress bar, and its window style has no reliable way to close after an action. The panel closes on resign-key,
  Esc, or after any action; ↑/↓ move a highlight shared with the mouse, Return activates, ⌥Return reveals a recent
  file, ⌘Z/⌘,/⌘Q work while it is open. ⌥⌘S is shown but not bound in the panel: the global hotkey handles it.
- 2026-11-21 (`83ba0ee`): the menu bar glyph is drawn in code (`MenuBarGlyph`, template): 4 round-capped viewfinder
  corners + a filled 4-point sparkle. Idle shows the glyph; processing/paused/offline/attention keep the SF Symbols they
  had before, as the spec asks ("changes state the way it does today"). The pulse is 4 frames (bigger sparkle, normal,
  bigger, normal) over ~0.5 s after each rename or batch update.
- 2026-11-21 (`83ba0ee`): the toast goes to the screen under the mouse pointer (`ToastPlacement.screenForNewScreenshot`).
  macOS records no display in the screenshot file and has no API for it; after ⌘⇧4/⌘⇧5 the pointer is on the captured
  screen. The controller API takes the screen explicitly (`show(_:on:)`) so a better source can be passed later.
- 2026-11-21 (`83ba0ee`): the toast is placed in the screen's `visibleFrame` (above the Dock), 16 pt from the right and
  bottom edges. The spec says "of the screen"; using the full frame would put it under the Dock.
- 2026-11-21 (`83ba0ee`): focus: `ToastPanel` is `.nonactivatingPanel` + borderless, `canBecomeKey` only while editing.
  "Edit name" calls `makeKey()` (key without activating Shotkeeper). After Save/Cancel the panel is ordered out and
  back in so the window server gives key back to the front app. Esc is caught in `sendEvent` (not during IME
  composition); Return is the field's `onSubmit`. Hover uses an AppKit tracking area with `.activeAlways`, because
  Shotkeeper is never the active app. Buttons accept the first mouse click (`FirstMouseHostingView`).
- 2026-11-21 (`83ba0ee`): deviation: the toast's buttons are not reachable with the keyboard. The toast must never
  take focus from the front app (spec), so it cannot be tabbed into. Undo has a keyboard path through the menu (⌘Z);
  "Edit name" does not. VoiceOver users can still reach the buttons with the VoiceOver cursor (check on a Mac).
- 2026-11-21 (`83ba0ee`): while the user types a name, a new toast does not replace it; the newest waits and shows
  after Save/Cancel.
- 2026-11-21 (`83ba0ee`): error toasts show even with "Show a toast after each rename" off: the setting is about
  confirmations. With toasts off, the menu's ⌘Z Undo reports through the menu message instead.
- 2026-11-21 (`83ba0ee`): the sound is the system "Pop", at most once per 2 s so a batch is not a drum roll.
- 2026-11-21 (`83ba0ee`): indigo text in dark mode is #A5A4FF, a value not in the spec: both spec indigos are below
  3.3:1 on dark materials and the spec requires 4.5:1 for text (#A5A4FF gives 5.1–7.4:1). Light mode uses the spec's
  #4644C0. Fills (countdown bar, primary buttons) use #5856D6 / #5E5CE6 as specified.
- 2026-11-21 (`83ba0ee`): a move without a rename (rename off, move on) is labelled "Moved" instead of "Renamed".
- 2026-11-21 (`83ba0ee`): the indefinite "Pause" item left the menu (the spec lists only "Pause for 10 Minutes" /
  "Resume"); Settings still has it.
- 2026-11-21 (`83ba0ee`): "View in Search" opens the search panel (empty query = recent first). Filtering to the batch
  needs the PR 2 search window; the batch toast already carries the paths.

### What CI cannot check (Parag, on a real Mac)
Focus staying in the front app while a toast shows and after editing a name; placement on several screens; hover
pausing the countdown; the edit field selecting the whole name, Return/Esc and IME input; the first click on toast
buttons; the menu panel's hover highlight, keyboard navigation and closing; the glyph pulse; the sound; VoiceOver
reading the recent rows and icon buttons.

## PR 2: search window (branch `t3/ui-pr2-search`)

Core: `f713f00`. App, panel, Quick Look and snapshots: `590d438`; fixture compile fix `c45f342`; preview layout fix
after the snapshot review `c73d98e`. The first snapshots (run 44938009639) showed the preview's Source/Type/Taken/Folder
values clipped by the button row; spacing was tightened so a 2-line description plus the grid fits in 540 pt
(checked in run 44938734784, all 7 search states × light/dark).

### Core rules (`Sources/ShotkeeperCore/Search/`, `Index/ScreenshotIndex.swift`, Linux-tested)
- 2026-11-21 (`f713f00`): `ScreenshotIndex.search(ScreenshotQuery)` combines the FTS text, the chip's `content_type`
  and an optional list of batch paths with AND (paths go in as one JSON array via `json_each`, so a batch of hundreds
  of files is one binding). It returns the page plus `matchCount` and `totalCount` for the footer.
- 2026-11-21 (`f713f00`): search shows `done` rows only. `totalCount` is therefore the menu's "N screenshots in the
  index". Pending, failed and minimal restored-by-undo rows have no analysis to show. Before, the empty query listed
  them through `recent()`. `ContentType.other` has no chip and shows under All.
- 2026-11-21 (`f713f00`): the row and preview title is the file's current name (stem), like the menu's recent rows,
  not the model's title. After an Undo or with rename off, the user sees the name Finder shows. The model's title
  still matches in the search.
- 2026-11-21 (`f713f00`): `SearchWindowState` holds the window's rules:
  - Esc clears the text and the chip first and closes only when both are empty. The spec says "clears the query
    first". The chip counts as part of the query, matching "Clear search", which clears both.
  - Ignores stale answers.
  - A new query selects the best match; the same query run again (reopen) keeps the selected file.
- 2026-11-21 (`f713f00`): row time is relative ("Just now", "12 min ago", "3 h ago", then "Yesterday"/"Mon"/"Nov 14").
  The source falls back to the type name ("Receipt") when the model reported none. The VoiceOver name is the spec's
  "Tweet semiconductor flashcards, x.com, today 4:24 PM" (`TimeLabel.spoken`).
- 2026-11-21 (`f713f00`): the batch toast's "View in Search" shows that batch: "This batch · 37 screenshots", newest
  first, all of its files (up to 1000). Any edit of the text or chip leaves the batch and searches the whole index.
  Esc in the batch view closes. Hiding the window ends it. Files moved or undone since are no longer in the batch
  (their paths changed).
- 2026-11-21 (`f713f00`): Space vs typing. The field keeps focus (spec), so Space opens Quick Look only when the field
  is empty or the user just moved the selection (↑/↓ or a click). Otherwise it types a space; typing switches back.
  ⌘Y (the Finder shortcut) always toggles Quick Look.
- 2026-11-21 (`f713f00`): index errors are a real state, never the empty state. `UserFacingError` maps SQLite result
  codes ("the index file is damaged", "the disk is full", "the index is busy…"), never SQLite's own message (it can
  hold SQL or a path). The menu's "Could not open the index: …" uses the same text.

### App
- 2026-11-21 (`590d438`): `SearchPanel` is now borderless (no traffic lights) + non-activating, 880×540, radius 16,
  `.popover` material through `MaterialContainerView` (extracted from the toast's container). Not resizable, not
  movable by its background (a drag on a result drags the file).
- 2026-11-21 (`590d438`): placement. Horizontally centered on the screen under the pointer, with the panel's center
  one third down from the top of the visible frame, moved only as far as needed to stay on screen
  (`SearchPlacement`). "Upper third" cannot hold a 540 pt panel on most screens, so the center sits on that line.
- 2026-11-21 (`590d438`): the list is a `ScrollView` + `LazyVStack` with our own selection, not `List(selection:)`.
  A List draws the system accent selection, and clicking it moves the keyboard focus out of the field; the spec wants
  the indigo tint (14% / 34%) and ↑/↓ with the focus in the field. `scrollTo` without an anchor keeps the selection
  visible. Rows expose `.isSelected`, a select default action and an "Open" action to VoiceOver.
- 2026-11-21 (`590d438`): Quick Look is `QLPreviewPanel`, ordered front without taking the keyboard, one level above
  the floating panel. The search panel is its controller (informal protocol overrides on `SearchPanel`, `nonisolated`
  + `MainActor.assumeIsolated` because the category is not main-actor annotated). If the user clicks into Quick Look,
  that is not a focus loss: focus loss is checked on the next run-loop turn and ignores a key `QLPreviewPanel`.
- 2026-11-21 (`590d438`): keys. ⌘C copies the image unless the field has selected text (then the text is copied).
  Return and Space go to a focused button instead when Full Keyboard Access has moved focus out of the field. ⌘R
  reveal stays as an unlisted shortcut. The footer shows exactly the spec's five hints. The IME guard (`sendEvent`)
  also covers Space.
- 2026-11-21 (`590d438`): drag. A row or the preview image gives `NSItemProvider(contentsOf:)` for the file (Finder
  copies it, Mail attaches it).
- 2026-11-21 (`590d438`): Copy also posts a VoiceOver announcement "Copied"; the pill itself is hidden from
  accessibility. "Process Existing Screenshots…" in the empty state hides the panel and starts the scan (the batch
  toast reports progress).
- 2026-11-21 (`590d438`): when the index failed to open at launch, the search function throws `IndexUnavailableError`
  with the coordinator's `indexProblem`, and the window shows "The screenshot index could not be opened".

### Review fixes (review of `685c06c`, commit `544e24a`)
- 2026-11-21: ⌘ keys moved to `SearchPanel.performKeyEquivalent` (`commandKeyHandler`). AppKit routes ⌘ keys through key
  equivalents and the main menu (SwiftUI's Edit > Copy owns ⌘C), so the `sendEvent` key-down path could miss them.
  `sendEvent` now handles only unmodified keys (↑/↓/Return/Esc/Space). The IME guard is on both paths. A ⌘ shortcut
  matches the typed character when it is an ASCII letter or digit (QWERTY, Dvorak), else the physical key (Cyrillic
  and Greek layouts, AZERTY "&" for 1). ⌘C still copies text when the field has a selection.
- 2026-11-21: ⌘1…⌘7 select the chips (All…Design); the chip tooltips show the shortcut (core `SearchChip.help`).
- 2026-11-21: focus after Quick Look. A click into Quick Look's panel activates Shotkeeper.
  - `show()` remembers the front app, and hiding the window re-activates it when Shotkeeper is active.
  - The app delegate also answers Quick Look's controller lookup while the search panel is visible. When Quick Look
    is key, the search panel (never main) is not in the chain Quick Look searches.
  - Quick Look is shown with `orderFrontRegardless()`.
- 2026-11-21: Copy Image writes ONE pasteboard item with `.png` and `.fileURL`. A PNG file goes in as its own bytes;
  JPEG/HEIC/TIFF screenshots are converted to PNG. Before, the image was an NSImage (TIFF) plus a URL as two items.
- 2026-11-21: drag is an AppKit drag source (`FileDragArea`/`FileDragView`) over the row and the preview image.
  - It writes `public.file-url` (an `NSURL` writer) and offers only `.copy`, ignoring modifier keys, so Finder never
    moves the user's file (CODING_STANDARDS #1).
  - It replaces SwiftUI `NSItemProvider(contentsOf:)`, which becomes a file promise that Slack desktop and Chrome often
    refuse.
  - The same view handles clicks: select on the first mouse-down (no double-click delay) and open on the second.
    This replaces the SwiftUI tap gestures that the review's nit was about.
- 2026-11-21: Open, Copy and Reveal check that the file still exists. A file moved or deleted after indexing shows
  "This file is no longer there. It was moved or deleted after it was indexed." on the image for 3 s (VoiceOver
  announces it). A failed copy says "The image could not be copied.". The panel stays open.
- 2026-11-21: hiding a batch view searches again at once, so its rows are not what the next open shows first. The
  scroll-into-view follows the selected row's id. The preview title is no longer selectable (text selection took the
  keyboard focus from the field).
- 2026-11-21 (`f713f00`, deviation): with only a chip set, no match reads "No Tweet screenshots" / "Choose All to see
  every screenshot." The spec's "No screenshots match “<query>”" needs typed text; a chip alone has none.

### What CI cannot check (Parag, on a real Mac)
- ⌘C copies the image (paste into Preview or Slack), and copies the text when field text is selected. Same for ⌘R and
  ⌘Y, also on a Russian layout.
- ⌘1…⌘7 switch the chips.
- After clicking into Quick Look and closing search, the app that was in front gets the keyboard back.
- Dragging a row or the preview into Slack desktop and Chrome attaches the file. Into Finder it copies, never moves,
  even with ⌘ held.
- Focus: the panel takes the keyboard without activating Shotkeeper, and clicking another app hides it.
- Quick Look:
  - Space/⌘Y open it above the panel.
  - ↑/↓ update it.
  - Space/Esc close it.
  - Clicking into it does not hide search.
- Dragging a row or the preview into Finder/Mail.
- ⌘C pastes the image into Preview/Slack.
- Japanese/Chinese input with Return/Space.
- Multi-screen placement.
- VoiceOver reading rows, chips (selected state) and buttons.
- The material look (snapshots draw an opaque background).

## PR 3: first-run setup (branch `t3/ui-pr3-setup`)

Core: `6afa5aa` (`Sources/ShotkeeperCore/Setup/`, `Brand/IconGeometry.swift`). App, gate wiring and snapshots: `65add2b`.

### Core rules (Linux-tested, `SetupTests.swift`)
- 2026-11-21 (`6afa5aa`): `SetupFlow` is the step machine. Back on steps 2–4 only. Primary button per step:
  "Get Started"; "I Agree" (disabled until the box is ticked); step 3 "Continue" once the selected card's input is
  complete, else "Skip" (the spec names no step-3 button; "Skip" is the user's "Skip on step 3"); step 4 "Skip"
  while waiting or after a problem, "Continue" after a result or when no model is connected; "Finish".
  Step 3 is complete for Clairic with an account ID and a token (typed now or already in the Keychain), for local
  once the install was started (it finishes in the background).
- 2026-11-21 (`6afa5aa`): consent gate = core `BackendGate`. Clairic and custom endpoints need account/token or
  URL/model AND `hasSeenPrivacyNotice`; local needs nothing (nothing leaves the Mac). A custom endpoint on 127.0.0.1
  still needs consent (the app cannot tell where a URL ends up). `AnalyzerFactory` now asks the gate instead of
  repeating the checks. The flag keeps its name (no migration, so existing consents stay valid); it now means
  "accepted", and only step 2's "I Agree" sets it. Before, the old single-page setup set it on "Use …" for any
  backend, including local. *Superseded by the review fixes below (`4472f0b`): consent is per destination.*
- 2026-11-21 (`6afa5aa`): the Clairic card's cost is computed, not copied: `ClairicPricing` = the measured
  8,242 tokens for a 1280×800 screenshot ([clairic-field-schema](clairic-field-schema.md)) × $0.24/M (standard
  price after the promo ends 2026-12-01) = $1.98 → **"About $2 for 1,000 screenshots"**. Deviation: the spec's
  mockup says "$1"; the task said to compute it from the measured cost. It follows `maxImageLongSide`.
- 2026-11-21 (`6afa5aa`): `SetupCards` words the two cards from `BackendRecommender` (recommendation by RAM as
  before) and `ModelCatalog` (disk "about N GB" = download size rounded). 16–23 GB: Clairic [Recommended]
  "Best for this Mac (16 GB)…", local [Experimental] "Private, but slow and lower quality on 16 GB…". ≥ 24 GB: local
  [Recommended] (+ [Experimental] while the build is not verified with mlx-lm), Clairic "Fast, nothing to download…".
  Below 16 GB the local card is shown disabled with "Needs a Mac with at least 16 GB of memory. This Mac has 8 GB."
  A custom endpoint has no card; it stays in Settings → Model.
- 2026-11-21 (`6afa5aa`): `TryIt` maps the coordinator's pipeline events (the same `ScreenshotEvent`s the toast
  gets) to step 4: a processed file → result card (tags from the index row; a kept name shows "kept its name"
  instead of a struck-through old name); a failed file, an excluded or a paused one → a readable problem while it
  keeps waiting; missing/already indexed/restored files change nothing. A shown result stays.
- 2026-11-21 (`6afa5aa`): `ConnectionTestText` maps Test Connection errors to sentences ("Cloudflare did not accept
  the token. Check the account ID, and that the token has Workers AI Read and Edit permissions.", "Could not reach
  Cloudflare…", HTTP 404 → "could not find this account"). Server messages never reach the text. Settings' test
  buttons use it too.
- 2026-11-21 (`6afa5aa`): `IconGeometry` holds the icon shape as unit-square numbers: squircle radius 22.5%, corner
  stroke 5.6%, sparkle 27% (spec), corner inset 22% and arm 16% (not in the spec; chosen to match the mockup's
  proportions). The menu bar glyph's PR 1 numbers moved into `IconGeometry.menuBarGlyph` unchanged. The icon fill is
  #5856D6 in both appearances (an app icon does not follow dark mode). PR 4 should export the SVG and the asset
  catalog from this type.

### App
- 2026-11-21 (`65add2b`): **watching waits for a usable backend.** The coordinator starts the folder watcher (and
  re-queues `pending` rows) only when `BackendGate` says ready, re-checked after every settings or secret change.
  Before, the watcher ran from launch and screenshots taken before setup waited in a held queue, to be uploaded
  once credentials appeared. (Review fix `4472f0b`: a watcher started for Local still saw screenshots while the
  user switched to Clairic before consenting; those are now skipped, see below.) Once started it keeps running for the session, so a token removed later still shows
  "Needs attention" and the error toast. "Process Existing Screenshots…" also refuses before setup ("Finish setup
  first: …"). While not watching, the menu shows an orange "Not watching yet" + the reason, and "Finish Setup…"
  (also after consent when step 3 was skipped).
- 2026-11-21 (`65add2b`): setup is `SetupView` + `SetupModel` over `SetupServices` (closures; `live` wires the
  coordinator, snapshots pass fixed values). A fixed 720×520 window titled "Set Up Shotkeeper", opened at first
  launch while `hasSeenPrivacyNotice` is false (as before), from the menu's "Finish Setup…" and from Settings →
  General "Run setup again…" (moved there from the Model tab). Every open starts at step 1; a re-run pre-ticks
  step 2's box, preselects the configured card and shows the current login-item setting.
- 2026-11-21 (`65add2b`): the token is held only in the window's `tokenDraft` and goes to the Keychain on step 3's
  Continue (`AppCoordinator.saveClairicSetup`); the draft is then cleared. Test Connection sends the typed account
  ID and token with the generated test image only and stores nothing.
- 2026-11-21 (`65add2b`): step 4 listens through `AppCoordinator.addEventObserver` (called from `handle(_:)`, next to
  the toast), registered while the window is open. The rename toast still shows too. When step 3 was skipped (no
  usable backend), step 4 shows "No model connected" with "Go Back to connect one, or do it later in Settings →
  Model." and the primary button reads "Continue". With the local model downloading, the waiting zone shows the
  download progress. The dashed zone is not a drop target: the spec only describes its look, and the result must
  come from a real new screenshot.
- 2026-11-21 (`65add2b`): keys. Return = primary (when enabled), Esc = Back on steps 2–4 (deviation: steps 1 and 5
  have no Esc action; the window's close button closes). The cards are `Button`s with `.isSelected`; ←/→/↑/↓ switch
  the card that has focus. As in every Mac app, Tab reaches buttons, checkboxes and the cards only with System
  Settings → Keyboard → "Keyboard navigation" on; text fields are always in the Tab loop.
- 2026-11-21 (`65add2b`): "Change Shortcut…" opens Settings → General (where PR 4's recorder goes), which now shows a
  read-only "Search shortcut ⌥⌘S" row. `SettingsNavigation` switches the tab even when Settings is already open.
- 2026-11-21 (`65add2b`): "Open Shotkeeper when I log in" is applied on Finish through `updateSettings`, which calls
  `LaunchAtLogin` (SMAppService). It is on for a first run. A failure (app not in /Applications) shows as the menu
  message, not in the closed window.
- 2026-11-21 (`65add2b`): `AppIconView` (72 pt in step 1) and `MenuBarGlyphView` (step 5) are SwiftUI shapes over
  `IconGeometry`; `MenuBarGlyph` (the status item's template image) draws the same geometry with AppKit.
- 2026-11-21 (`65add2b`): text colours added for 4.5:1: error text light #C4281C / dark #FF7B72 (systemRed is 3.6:1
  on white), warning text (Experimental badge, local note) light #8A4600 / dark #FFB340.

### Review fixes (review of `80113d7`, commit `4472f0b`)
- 2026-11-21: **consent per destination.** *Superseded 2026-11-22 (consent re-review, below): grants with a time and
  an endpoint identity; step 2 grants nothing by itself.* New key `acceptedUploadDestinations` (`cloudflare`, `customEndpoint`) +
  `acceptedCustomEndpointHost`. `BackendGate` checks the selected backend's destination; a custom endpoint only for
  the allowed host (another host is asked again; the port does not matter). Step 2's "I Agree" grants `.cloudflare`
  only (its text names Cloudflare) and still sets `hasSeenPrivacyNotice`, which now only means "setup's privacy step
  was done" (setup opens at launch while false; the menu shows "Finish Setup…").
- 2026-11-21: **upgrade.** *Superseded 2026-11-22: a custom endpoint is no longer migrated.* A settings file without the new key is migrated once at load: the old flag counts only
  for the destination of the backend stored with it (Clairic → `.cloudflare`; custom → `.customEndpoint` for the
  stored URL's host; Local → nothing, because the old setup set the flag for Local too). Once the key exists it is
  never re-seeded. Test: `SettingsTests.testUpgradeSeedsConsentOnlyForTheStoredBackend`.
- 2026-11-21: **skip, don't hold.** Without consent for the destination, `ScreenshotProcessor` returns
  `.skipped(.awaitingConsent)` (like Pause: not indexed, file untouched) before reading the file. Before, the
  analyzer threw `.notConfigured`, the queue held the file, and "I Agree" resumed the queue and uploaded a screenshot
  taken before the consent (path: Local first so watching started, then Clairic). While watching with consent
  missing, the menu says "Skipping new screenshots: sending them is not allowed yet" + "Finish Setup…".
  A skipped file can still be processed later by an explicit "Process Existing Screenshots…" after consent.
- 2026-11-21: **Settings → Model confirmation.** While the selected backend's destination is not allowed, Model shows
  "Screenshots will be sent to gpu-box.lan. Nothing is sent until you allow it." + "Allow…", which opens a
  confirmation naming the destination (core `BackendGate.consentPrompt`). It opens by itself when the backend is
  switched; while a URL is typed only the row updates (no dialog per keystroke). Clairic can be allowed there too
  (the dialog names "your Cloudflare account"), for users who chose Local in setup and switch later.
- 2026-11-21: **step 4 timing.** `SetupFlow.tryItOpenedAt` is set when step 4 opens; `TryIt.apply` ignores a
  processed file whose index `capturedAt` (or a failed file whose creation date) is more than 5 s
  (`TryIt.slack`) before it, so a backlog file finishing then is not shown as "your" screenshot. An unknown date
  is not a reason to hide a result or a problem.
- 2026-11-21: **Return on step 3.** "Skip" is a secondary button without the default action
  (`SetupPrimaryButton.isDefaultAction`); Return in a field moves to the next empty field (Account ID → token).
  Once the card is complete, "Continue" is the default again.
- 2026-11-21: **re-run with a custom endpoint**: a third card "Custom endpoint — Keeps using <host>" is shown and
  preselected, and Continue keeps it, so Return no longer switches the backend to Clairic.
- 2026-11-21: nits. The VoiceOver announcement goes to the setup window (after ⌘⇧4 another app is key), else the
  app. Each Test Connection run is tagged; editing the account ID or token drops the running result. The Keychain
  is read once per `credentialsRevision`, not per render. On a re-run the login checkbox shows the real login item
  (`SMAppService` status), and Finish applies it every time (`LaunchAtLogin.apply`, no-op when it already matches).
  Space ticks the checkboxes on steps 2 and 5 (`keyboardShortcut(.space, modifiers: [])`; those steps have no text
  field). The unavailable card's reason is primary text (secondary measured ~3.9:1 on the card in light mode).
- 2026-11-21: **restart during a local download.** The download runs in the app; quitting stops it. After a
  restart the model shows "Not installed" (no completion marker), screenshots are held with "Needs attention: …not
  installed", and Settings → Model → "Install and download" continues: `hf download` resumes the files already on
  disk ([app-implementation](app-implementation.md)). Setup does not reopen for it. No automatic resume yet.
- 2026-11-21 (deviation, narrowed): without "Keyboard navigation", "Change Shortcut…" on step 5 and the Settings
  "Allow…" button are reachable only with the mouse or VoiceOver; Return, Esc, Space (checkboxes) and the text
  fields work without it.

### Snapshot review of the review fixes (run 44949751528, head `67c2f63`, first macOS compile of `4472f0b`: green)
- 2026-11-22: measured contrast in `setup-3-8gb` (pixels): the unavailable card's reason is now 14.3:1 light /
  11.7:1 dark. But system `.secondary` text measured 3.8–3.9:1 on white in light mode (welcome body 3.94, footer
  "Step 1 of 5" 3.81, selected card subtitle 3.84 on its indigo tint, unavailable card title 3.94), below the spec's
  4.5:1. Setup now uses `Brand.secondaryText` (primary label colour at 72%: ~6:1 light, ~8:1 dark) for secondary
  text; icons keep `.secondary` (non-text, 3:1). The toast, menu, search and settings views still use system
  `.secondary`: open for PR 4 (accessibility). *Superseded 2026-11-22 (PR 4, `4c4a860`): `Brand.secondaryText` is
  the one secondary text colour in the menu, toast, search, setup and Settings.*
- 2026-11-22: `setup-3-custom-rerun` fits three cards; the host wraps inside the narrow card ("gpu-box.lan").
  `menu-setup-unfinished` now shows a real reason ("Cloudflare account ID is not set") instead of a fixture string.

### Consent re-review fixes (review of `4472f0b`; commit `7a605ef`, macOS build fix `4202a98`, test fixes `9a57edc`; green run 44974939592)
- 2026-11-22: **one choke point with a grant time.** `AppSettings.uploadGrants` replaces the set: one
  `UploadGrant(destination, grantedAt, endpoint)` per destination. `ScreenshotProcessor` returns
  `.skipped(.awaitingConsent)` when the selected backend's destination is not allowed OR the file's `capturedAt`
  (creation date) is before the grant (`BackendGate.mayAnalyze`). This closes the blocker (jobs held by Local "not
  installed" resumed by the Clairic rebuild after "I Agree" + Continue, and uploaded; same for an offline custom
  endpoint A replaced by B) and the re-event path (a Preview save or moving the file back re-queues a file skipped
  before consent). Granting again keeps the first time; a new custom endpoint gets a new time.
- 2026-11-22: **Process Existing** is an explicit user action on existing files: the coordinator marks those paths
  (`explicitRequests`, removed once processed) and the processor skips the time rule for them
  (`explicitlyRequested`), never the destination rule. The confirmation text says so.
- 2026-11-22: **endpoint identity** = scheme + lowercased host + effective port (`CustomEndpointIdentity`); the prompt
  shows `host:port`, with `http://` when not TLS ("Screenshots will be sent to http://gpu-box.lan:8080"). "Allow"
  grants exactly the endpoint the dialog named (`granting(_:expectedEndpoint:)`); a mismatch grants nothing.
- 2026-11-22: **upgrade**: only `hasSeenPrivacyNotice` + a stored Clairic backend becomes a Cloudflare grant, dated
  `.distantPast`. A custom endpoint is not migrated (Settings asks once); Local grants nothing.
- 2026-11-22: **step 2 grants nothing.** "I Agree" records the privacy step (`hasSeenPrivacyNotice`); Cloudflare is
  allowed when step 3 then saves Clairic (`saveClairicSetup`, only after step 2). Chosen over skipping step 2 on a
  re-run because it is one rule for first runs and re-runs: picking Local or keeping Custom never grants Cloudflare.
  Deviation from the spec's "consent is stored only after this step": it is stored at step 3's Continue, which
  cannot be reached without step 2's "I Agree".
- 2026-11-22: step 4 slack is 1 s (`TryIt.slack`): the file is created after ⌘⇧4, so its date cannot be earlier than
  the step; 1 s only absorbs clock rounding.
- 2026-11-22: Test Connection's grants live on the candidate copy only; a test asserts nothing is saved.
- 2026-11-22: lessons from the first macOS run of `7a605ef`: a test that needs the local backend to *hold* a job
  must give it a real image (a 3-byte "PNG" fails in the image preparer, which is a final failure, not a hold);
  on a re-run step 2's box is ticked only when Cloudflare was allowed before, so a Custom user ticks it again.
  The re-run's custom card names the endpoint like the dialog ("Keeps using http://gpu-box.lan:8080").

### Consent choke point (review 3 of `9a57edc`; commit `a86feb3`, green run 44977927655)
Supersedes the consent entries of 2026-11-21 and 2026-11-22 above where they differ (they stay as the record).
- 2026-11-22: **one decision, one file.** `UploadConsent.decide(target:grants:capturedAt:processExisting:) ->
  UploadDecision` in `Sources/ShotkeeperCore/Setup/UploadConsent.swift` is the only place that decides whether a
  file may go to a destination. Pure: `.allow` for `UploadTarget.thisMac`; a cloud target only when a grant covers
  it (custom: same scheme + host + port) AND the file was taken at/after `grantedAt`, or a Process Existing request
  was made for that same target. `BackendGate.mayAnalyze` is gone; `BackendGate` (readiness, watcher gate, Settings
  prompt, granting) only drives the UI and matches grants through the same `UploadConsent.grant(for:in:)`. Kept as
  cheap defense in depth: the analyzer factory's "Needs attention" hold without a grant, `mayWatch`, Process Existing
  refused unless ready. Tests: `UploadConsentTests` (every review path, upgrade, clock edges).
- 2026-11-22: **atomic snapshot (B2).** The coordinator keeps `AnalyzerSnapshot(analyzer, settings)` in one
  `LockedValue`, replaced whole on every rebuild (and with the new settings on other changes). `ScreenshotProcessor`
  reads it once after hashing and preparing the image, decides on it, then analyzes with that pair's analyzer and
  uses its settings for rename/move/Finder; nothing is written for a refused file. An early decision on the snapshot
  at the start only avoids reading and indexing files that cannot go anywhere. Test: a preparer that switches Local →
  Clairic mid-job (`testSwitchingToACloudBackendWhilePreparingDoesNotSendTheFile`), plus revoke and Clairic → Local.
- 2026-11-22: **Process Existing (B1).** Each request is `ProcessExistingAuthorization(target:)`, the target selected
  at the click (`ProcessExistingRequests`, core). The queue handler `take`s the path's request when a run starts, so
  it is gone after that run whatever the outcome (processed, skipped, failed, held). All requests are cleared when
  the backend, endpoint URL or grants change; a `generation` check drops requests if that happens during the folder
  scan. Consequence: a Process Existing file that gets 429/5xx or a hold is retried under the normal time rule and
  skipped if it predates the grant; it stays unindexed, so the next Process Existing offers it again. Fails closed.
- 2026-11-22: **capture time for consent** = the earlier of the creation date and the time in the screenshot name
  (`ScreenshotDetector.captureDate(fromFilename:timeZone:)`: first `yyyy-MM-dd`, then `h.mm.ss`; AM/PM, 午前/午後,
  上午/下午, 오전/오후), so a copy, download or AirDrop of an old screenshot is not "new". Neither readable:
  `.distantPast` (fails closed). The index, toast and Pause keep the old best guess (creation, modification, now()).
- 2026-11-22: nits. Grants are rounded UP to the next whole second (settings store whole seconds). The Settings
  dialog presents the `ConsentRequest` captured on "Allow…" (`confirmationDialog(_:isPresented:presenting:)`), so
  its text and "Allow" do not follow later edits. `saveClairicSetup(accountID:token:agreedThisRun:)` grants Cloudflare
  only for this setup run's "I Agree" (`SetupModel.agreedThisRun`), not the saved `hasSeenPrivacyNotice`.

- 2026-11-22 (review 4 of `a86feb3`, approved; commit `0d844e4`, green run 44979988085): **a Process Existing request lasts the whole job.**
  Supersedes "taken when a run starts" above: `ProcessingQueue.enqueue(_:processExisting:)` carries the
  generation-stamped `ProcessExistingRequest` with the job and hands it to every attempt (a 429 retry or a hold no
  longer loses it); it is dropped when the job ends, and a running job does not take on a second request, so nothing
  is left for a later run (S1, S2). `ProcessExistingRequests.invalidateAll()` on a backend/endpoint/grant change makes
  every earlier request count as none at the next attempt. A change during the folder scan queues nothing: "The
  destination changed. Run Process Existing again." Capture time for consent now also includes the modification date
  (archives, `rsync -t`), the processor reads the dates again after preparing and uses the earlier read, and the name's
  time uses `TimeZone.autoupdatingCurrent`. `BackendGate.hasUploadConsent` derives from `UploadTarget`.
- 2026-11-28 (wave 2 ticket 01, `24d5560`): **the Process Existing entries above are superseded by name only.**
  `ProcessExistingAuthorization` is now `UserUploadAuthorization(target:)`, `ProcessExistingRequest(s)` is
  `UserUploadRequest(s)` (the coordinator's `userUploadRequests`), and every `processExisting:` parameter is
  `userRequest:`. The rule, the generation stamp, `invalidateAll()` and the per-job carrying are unchanged; Analyze
  Again will issue the same request. CODING_STANDARDS #2 is reworded to match. The entries above stay as the record.
  See [subfolders-and-retitle](subfolders-and-retitle.md).

### What CI cannot check (Parag, on a real Mac)
- First launch opens setup; the window is 720×520, not resizable, comes to the front, and the app stays a menu-bar
  app (no Dock icon) while it is open.
- Return = primary, Esc = Back; Return in the token field continues. With "Keyboard navigation" on: Tab reaches the
  cards, checkboxes and buttons, Space selects a card, ←/→ switch cards; VoiceOver reads "selected" on the chosen card,
  "Setup progress, Step 3 of 5" on the dots.
- Test Connection with a real account ID and token (success line), with a wrong token (red text).
- Continue: the token is in the Keychain (Keychain Access, service `dev.shotkeeper.Shotkeeper`), then a ⌘⇧4
  screenshot shows the result card in step 4 (and the toast). Before setup is done, a screenshot is not renamed
  and the menu says "Not watching yet".
- Local on a 16 GB Mac: Install and Download, progress, Cancel; Continue while it downloads; step 4's download line.
- "Change Shortcut…" brings Settings → General to the front over setup; "Run setup again…" there opens step 1.
- "Open Shotkeeper when I log in": with the app in /Applications, it appears in System Settings → General → Login Items.
- The 72 pt icon and the menu bar glyph in step 5 look sharp on a Retina screen.
- (review fixes) Step 3 with an empty token: Return in Account ID moves to the token field and does not skip.
  Space ticks the step 2 and step 5 checkboxes with "Keyboard navigation" off.
- (review fixes) Settings → Model → Custom with a URL: the "Screenshots will be sent to <host>" dialog appears;
  nothing is renamed before "Allow"; changing the host asks again.
- (consent re-review) Close setup without agreeing, pick Local in Settings (not installed), take a screenshot, then run
  setup: I Agree, Clairic, Continue. The earlier screenshot keeps its name; a new one is renamed.
- (consent re-review) Open a screenshot taken before Clairic was allowed in Preview and save it: it keeps its name.
  "Process Existing Screenshots…" does rename it (an explicit request).
- (choke point) Pick Local (not installed), choose "Process Existing Screenshots…" (all held "not installed"), then
  run setup: I Agree, Clairic, Continue. None of those screenshots is renamed. "Process Existing" again on Clairic
  renames them.
- (choke point) AirDrop or download an old screenshot (name keeps its date) after Clairic was allowed: it keeps its
  name. A new ⌘⇧4 screenshot is renamed.
- (choke point) Settings → Model → switch to Custom with a URL: the dialog opens by itself naming the endpoint;
  Cancel, then "Allow…" opens it again with the same text; "Allow" removes the orange row.
- (review fixes) Upgrade from a build with the old setup (upgraded users only): a Clairic user keeps working
  without being asked again; a user whose stored backend was Local or Custom is asked once when they use Clairic or
  their endpoint.
- (review fixes) A VoiceOver announcement "It works…" when the step 4 result appears while another app is in front.

### Snapshot review
- 2026-11-21: run 44945029445 (21 setup/icon images × light/dark) matched the spec except the 8 GB state: the
  unavailable local card was a disabled button, and its reason text was dimmed twice to unreadable. It is now a
  plain view with secondary text; VoiceOver reads "…, not available on this Mac. Needs a Mac with at least 16 GB…".
  The `menu-setup-unfinished` fixture now shows the "Not watching yet" header the real menu shows.

## PR 4: Settings, accessibility, filename style and hotkey (branch `t3/ui-pr4-settings`)

Core: `9eb452d`. App, Settings scene and snapshots: `4c4a860`; macOS compile fix `eb394fa`. The app icon assets are a
separate branch (`t3/ui-pr4-icon`), merged in before the PR.

### Core rules (Linux-tested: `FilenameStyleTests`, `HotKeyShortcutTests`, `DownloadStatsTests`, `SettingsTests`)
- 2026-11-22 (`9eb452d`): **filename style** = `FilenameStyle`, applied after `FilenameSanitizer` by the pipeline and
  by "Edit name" (`ScreenshotProcessor.rename`). The sanitizer and the collision rules are unchanged.
  - Sentence case (default) raises only the first letter, and only when the first word is all lowercase. It does
    not lower the other words: the model already writes sentence case with proper nouns ("Invoice from Acme"), and
    lowering would break names and acronyms.
  - Title Case raises all-lowercase words, except short joining words (a, the, of, for, …) that are neither first,
    nor last, nor right after a " - " separator. Words with capitals (iPhone, PDF, GitHub) or digits (v1.2) are kept.
  - kebab-case lowercases everything (acronyms too). It keeps letters and digits of every script, their combining
    marks and emoji, drops apostrophes, keeps "." between digits, and turns everything else into one "-".
  - Sentence case and Title Case never change caseless scripts (CJK, Arabic, Devanagari).
  - Date prefix: the capture day as `yyyy-MM-dd` (Gregorian, in the processor's time zone), then " " (or "-" in
    kebab-case). A date already at the start of the name is kept and only the rest is styled. So "Edit name" on
    "2026-11-21 Tweet…" never doubles the date, and a date the user typed wins. Room for the date is reserved, so
    the 80-unit cap holds.
  - "Edit name" takes the date from the index's capture time, else from the file's creation date.
- 2026-11-22 (`9eb452d`): **search shortcut** = `HotKeyShortcut`: a `kVK_*` key code + modifiers, with US key names.
  `HotKeyRules.problem(with:)` refuses:
  - keys without ⌘ or ⌃ (⌥ or ⇧ alone type characters);
  - ⌘ or ⇧⌘ + a key, which is a menu shortcut in most apps (⌘C, ⇧⌘N). F-keys are allowed;
  - Esc, which cancels recording;
  - a named list of macOS default shortcuts: Spotlight, input sources, screenshots, Force Quit, Lock Screen,
    Mission Control and Spaces, the ⌃F-key focus keys, VoiceOver, and others.

  A stored shortcut that the rules refuse decodes as ⌥⌘S.
- 2026-11-22 (`9eb452d`): `DownloadStats` measures speed over the last 10 s of bytes-on-disk samples. A resumed
  download starts with gigabytes already on disk, so an average since the start would be wrong. Fewer bytes than
  the last sample restart the measurement; no progress shows "Stalled".
- 2026-11-22 (`9eb452d`): `DiskSpaceCheck` needs this much free space on the runtime folder's volume
  (`volumeAvailableCapacityForImportantUsage`): the rest of the download, plus 1 GB for the Python environment
  (an estimate; only while it is not installed), plus a 2 GB margin. When the free space cannot be read, the
  download is allowed: `hf download` fails cleanly on a full disk.
- 2026-11-22 (`9eb452d`): the queue's "Needs attention" text for a rejected token is `UserFacingError` text ("the
  model backend rejected the token"), never the server's response body.
- 2026-11-22 (`9eb452d`): new settings keys `filenameCasing`, `filenameDatePrefix` and `searchShortcut`. A settings
  file from `7cf9df5` decodes with their defaults (tested).

### App
- 2026-11-22 (`4c4a860`): **Settings is the spec's SwiftUI `Settings` scene**: toolbar tabs, a grouped Form per tab,
  640×560. It replaces the `NSWindow` that PRs 1–3 used ([app-implementation](app-implementation.md), 2026-11-21).
  - Evidence: a CI probe on a deleted branch (runs 44981832999 and 44982578002, macOS 26.7). `showSettingsWindow:`
    no longer opens the scene; it logs "Please use SettingsLink for opening the Settings scene." An `openSettings`
    action captured from an `NSHostingView` does open it. This also worked after the helper window was ordered
    out, and after the Settings window was closed and opened again. The window had the toolbar tabs
    (`.preference` style).
  - `SettingsOpener` captures that action at launch from a 1×1 transparent off-screen helper window. To open
    Settings, it activates the app, runs the action, and brings the window (`com_apple_SwiftUI_Settings_window`)
    to the front.
  - Entry points: the menu, the toast's "Fix Settings…" (now opens the Model tab), setup's "Change Shortcut…", and
    ⌘, (from SwiftUI's app menu, while Shotkeeper is active).
  - CI cannot activate the app, so whether the window comes to the front must be checked on a real Mac.
- 2026-11-22 (`4c4a860`): **shortcut recorder** (General → Search shortcut).
  - "Change Shortcut…" starts recording. A local key monitor swallows the keys and shows the held modifiers. Esc or
    Cancel stops. The global hotkey is suspended while recording.
  - A new shortcut is checked by `HotKeyRules`, then registered with `RegisterEventHotKey` and
    `kEventHotKeyExclusive`, and saved only after it registered (`AppCoordinator.changeSearchShortcut`).
    *Corrected 2026-11-22 (review of `9552c66`): exclusive registration fails with `eventHotKeyExistsErr` only when
    the shortcut is already registered so that it cannot be shared. It does not catch a shortcut another app
    registered without that option, or one an app handles as a menu key, so the recorder says "Shortcuts another
    app uses may not register."*
  - The old hotkey stays registered until the new one registers (`SearchHotKey`). A refused shortcut keeps the
    recorder recording and shows the reason in error red.
  - "Use ⌥⌘S" appears while another shortcut is set.
  - If the saved shortcut cannot be registered at launch, the reason shows at the recorder and in the menu message,
    and the menu shows no shortcut. The menu and setup steps 1 and 5 show the registered shortcut.
- 2026-11-22 (`4c4a860`): setup's "Change Shortcut…" opens General, scrolls to the recorder, and starts recording.
  The request (`SettingsNavigation.recordShortcutRequest`) is taken once, so reopening General later does not
  start recording again.
- 2026-11-22 (`4c4a860`): **Model tab**: a segmented picker, Clairic / Local / Custom.
  - Account ID, URL and model name save as you type, as before.
  - Tokens and API keys save to the Keychain 1 s after the last keystroke, on Return, and when the field goes away.
    There is no Save button. Emptying the field never deletes the saved value; "Remove saved token…" asks first.
    The typed text stays in the field, so a pause while typing saves a partial token, which the next keystrokes
    replace.
  - Consent is unchanged: saving a field grants nothing. The confirmation, and its automatic opening when the
    backend is switched, moved from the row to the whole Form, because the row now shows only while consent is
    missing. Editing the URL only shows the row. A grant counts only for the same scheme + host + port.
  - Local: "Install and Download (about N GB)" runs the disk check first, and its message shows in error red under
    the button. While downloading, the tab shows a bar and "4.6 of 10.4 GB · 12.3 MB/s · About 8 min left"; the
    runtime now reports the bytes on disk every second.
  - "Remove Model…" asks first, stops the server, and deletes only that variant's folder under
    `Application Support/Shotkeeper/runtime/models`. That folder is app data; the Python environment stays.
  - Test, Stop Server and Remove show only while the model is installed or running.
  - "Longest image side" (1280 px) and the Clairic fields are unchanged. Requests per minute moved here from
    General.
- 2026-11-22 (`4c4a860`): **Exclusions**: the spec's empty state and "Add Rule". Rule rows have labelled pickers,
  fields and remove buttons ("Remove rule bank", tooltip "Remove this rule").
- 2026-11-22 (`4c4a860`): **About**: `AppIconView` (96 pt), "Version 0.1.0 (1)", links to the README
  (`github.com/paragrudani1/shotkeeper#readme`) and its Privacy section (`#privacy`), and "Open Log Folder".
  Decision: when `~/Library/Logs/Shotkeeper` does not exist yet (the local model has never run), the button creates
  it and opens it empty. So it always shows where logs will appear, instead of failing or opening another folder.
- 2026-11-22 (`4c4a860`): **contrast**: `Brand.secondaryText` (the label colour at 72%) replaces system `.secondary`
  for text in the menu, toast, search and Settings. Icons keep `.secondary` (non-text needs only 3:1). In Test
  Connection, error text uses `Brand.errorText`; success is primary text with a green icon, because systemGreen text
  is below 4.5:1.
- 2026-11-22 (`4c4a860`): **hide what does not apply**.
  - Menu: Pause/Resume only while watching or paused. "Process Existing Screenshots…" only when the backend is
    ready; before, it was shown and refused with a message. No shortcut hint while none is registered.
  - Settings: "Move into the organized folder" only when a folder is set. Filename style and minimum confidence
    only while rename is on. Pause buttons only while watching.
  - Deviation: the menu's "Undo" stays visible and disabled when there is nothing to undo, because PR 1b of the
    spec asks for exactly that.
- 2026-11-22 (`4c4a860`): **readable errors**. `StatusText.describe` maps every error the UI shows:
  - analyzer errors through `UserFacingError`, so no server response body reaches the UI;
  - Keychain statuses;
  - `LocalRuntimeError`, as "…failed (exit code 1)" instead of a Swift enum description;
  - process launch errors and file errors.

  The local server's messages no longer embed `\(error)`. A failed launch-at-login change shows one fixed sentence
  instead of the system's error description.

### Snapshot review (run 44984710067, head `534c1e9`: green)
- 2026-11-22: all 17 new images × light/dark checked against the spec: every tab under the drawn toolbar stand-in, the
  recorder (idle, custom, recording with held ⌃⌥, conflict, system shortcut), Model in each local install state
  (not installed, downloading with "4.7 of 10.4 GB · 12.3 MB/s · About 8 min left", no disk space, running), the
  Exclusions empty state, and step 5 with a custom shortcut. Two fixes in the follow-up commit: a grouped Form draws
  `LabeledContent` values in system secondary, so the folder names ("Desktop") were below 4.5:1 and are now primary;
  the picker inside "Filename style" repeated the section title and is now "Letter case".
- 2026-11-22: offscreen snapshots draw switches and the progress bar in the inactive-window grey; on a Mac they use
  the accent colour.

### Review fixes (review of `9552c66`; commit `d8f9e3f`, Swift 6 fix `f47d639`, green run 44988345419)

Snapshots checked in that run: the new partial-download, beyond-estimate and recorder-hint states.
- 2026-11-22 (B1): **a token being typed is saved but not used.** The 1 s pause writes the draft to the Keychain
  (`AppCoordinator.persistSecretDraft`) without rebuilding the analyzer, recomputing readiness, starting the watcher
  or resuming a held queue. The analyzer keeps reading the previous value of that key (`CommittedCredentialStore`)
  until a commit: Return, focus leaving the field, the field going away, the Settings window closing, or quitting
  (`commitSecretDraft`, `commitAllSecretDrafts`; `applicationWillTerminate` commits synchronously). Before, a pause
  mid-typing made Clairic "ready", and the next screenshot was sent with the partial token (401 toast). Test:
  `testAHalfTypedTokenIsSavedButNotUsedUntilCommitted`. A Keychain error shows in red under the field instead of
  "Saved" (S4).
- 2026-11-22 (S1, S2, N5): **filename style.**
  - A date at the start of the title is split off before sanitizing. Room is reserved only for a date that will
    really be there, so styling a styled name again changes nothing, also at the 80-unit cap (tested for every
    casing, with and without the date).
  - kebab-case backs off to the last "-" at the cap, and returns nil instead of "" when nothing is left.
  - Month and day may have one digit ("2026-11-2 foo" gets no second date).
  - **"Edit name" never adds a date**: the field starts with the current name, so the user's text is kept with or
    without one, and removing the date sticks. Supersedes the 2026-11-22 entry above that took the date from the
    index.
  - Sentence case leaves a first word with a dot or digits ("x.com", "v1.2") alone.
- 2026-11-22 (S3, N6): **local install.**
  - "Installing" comes from the runtime phase (installing or downloading), not from the view's task, so Cancel
    stays after leaving the Model tab and coming back. The variant picker is disabled meanwhile.
  - Once more bytes arrive than the catalog size, the bar turns indeterminate and the text reads "10.6 GB so far ·
    12.3 MB/s", without a time left.
  - A cancelled or failed download can be deleted: "Remove Download…" shows while bytes of a model that is not
    installed are on disk (`localDownloadBytesOnDisk`).
- 2026-11-22 (S5): the Test Connection success text and the confidence value force primary: a grouped Form draws
  `LabeledContent` values in system secondary.
- 2026-11-22 (N1): key names come from the current keyboard layout (`UCKeyTranslate`, `KeyboardLayout`; "⌥⌘Y" for
  the Z key on German), falling back to the US names. Shortcuts are still stored as key codes.
- 2026-11-22 (N2): ⌃ (± ⇧) + a letter is refused: those are text-editing keys in every text field (⌃A, ⌃E, ⌃K).
- 2026-11-22 (N4): the global hotkey is ignored while recording only while Shotkeeper is active, so a recorder that
  never got the keyboard cannot disable it elsewhere. Recording also stops when the Settings window closes. The key
  monitor lets keys through while an input method is composing (`hasMarkedText`).


## PR 4: app icon assets (branch `t3/ui-pr4-icon`, merged into `t3/ui-pr4-settings`)

Commits: `0145a1e` (core paths + SVG, CLI, script, asset catalog, app wiring, checks), `097e02d` (bundle test fix;
green run 44982471002, linux-core + macos-app).

### Decisions
- 2026-11-22 (`0145a1e`): one source of the shape: `Sources/ShotkeeperCore/Brand/IconGeometry.swift` (numbers) and
  `IconPath.swift` (the paths built from them: squircle, viewfinder corners, sparkle). `IconSVG.swift` writes them as
  SVG; `AppIconView` (SwiftUI) and `MenuBarGlyph` (AppKit) replay the same `IconPathElement` lists. No renderer builds
  its own shape any more (`RoundedRectangle(.continuous)` and the two copies of the sparkle code are gone).
- 2026-11-22 (`0145a1e`): the squircle's corner is our own continuous corner (line → transition cubic → circular arc
  of radius 22.5% → transition cubic → line; starts 1.528 radii from the corner; `ContinuousCorner`). It looks like
  Apple's continuous corners, but it is not Apple's exact curve (not published); the 45° point equals a plain
  22.5% rounded rectangle's. Tests check the arc radius, tangent continuity and 4-fold symmetry.
- 2026-11-22 (`0145a1e`): `design/icon/AppIcon.svg` is a 1024 canvas with the 824 px squircle at a 100 px
  transparent margin (Apple's macOS icon grid), so the icon has the same size as other apps in the Dock. The in-app
  `AppIconView` has no margin. No drop shadow in the artwork.
- 2026-11-22 (`0145a1e`): regenerate with `scripts/make-icons.sh`: `shotkeeper-cli icon-svg app|glyph` (in the
  Swift image) writes `design/icon/*.svg`, then `rsvg-convert` 2.58.5 in a throwaway `alpine:3.20` container (network
  only for `apk add`; the image is `docker rmi`'d if the script pulled it) renders the 10 PNGs of
  `App/Shotkeeper/Assets.xcassets/AppIcon.appiconset` straight from the vector at each size. Linux was chosen over
  rendering in macOS CI: the PNGs are committed, reviewable and reproducible without a Mac. `Contents.json` is
  static. `IconSVGTests.testCommittedSVGsMatchTheGeometry` fails when the SVGs are stale (it does not check PNGs).
- 2026-11-22 (`0145a1e`): the menu bar glyph stays code-drawn (`MenuBarGlyph`, template `NSImage` with a drawing
  handler, so it is vector-sharp at every backing scale) instead of a PDF/SVG asset: it already draws exactly
  `IconGeometry.menuBarGlyph`, and the PR 1 pulse needs a bigger sparkle that an asset cannot give.
  `design/icon/MenuBarGlyph.svg` is the exported design source of the same paths, not used by the app.
- 2026-11-22 (`0145a1e`): `App/project.yml` sets `ASSETCATALOG_COMPILER_APPICON_NAME: AppIcon`; actool adds
  `CFBundleIconFile`/`CFBundleIconName` = AppIcon. The old placeholder `assets/icon.svg` (purple "S") was removed;
  the README shows `design/icon/AppIcon.svg`.
- 2026-11-22: not done: an Icon Composer `.icon` (macOS 26 Liquid Glass layers). The appiconset is the legacy
  format; macOS 26 draws it with its own glass shading (see the snapshot review).
  Superseded 2026-11-22: `AppIcon.icon` added (see "macOS 26 layered icon" below); it replaces the appiconset.

### Checks
- 2026-11-22 (`0145a1e`): UI snapshot `app-icon-asset` shows the hosting app's `NSApp.applicationIconImage` at
  16–256 pt; `AppIconBundleTests` checks `CFBundleIconName`, `Assets.car` and `AppIcon.icns`; the CI step "Check the
  app icon in the bundle" lists the Release app's Resources, prints the plist keys, and copies the icns PNGs into the
  snapshot artifact as `bundle-icon_*.png`.
- 2026-11-22 (`097e02d`): Xcode 26.6 actool writes a small `AppIcon.icns` (16, 32, 128, 256 px incl. @2x of 16/128)
  and keeps all sizes in `Assets.car` (run 44982021205 failed on the test expecting 16–1024 in the icns). Since
  `0bcdb15` the icns is generated from `AppIcon.icon`, with the same sizes.

### Snapshot review (run 44982021205, head `0145a1e`)
- `app-icon` (vector view) and `menubar-glyph` unchanged from PR 3 apart from the continuous squircle; glyph
  normal/pulse correct in light and dark.
- `bundle-icon_*.png`: the committed artwork (indigo squircle with margin, 6% lighter top half, white corners and
  sparkle) as specified.
- `app-icon-asset`: the system's rendering on macOS 26 adds a glass look to the legacy icon (shaded white strokes,
  a light rim); the shape is kept, not put on a grey "jail" plate. At 256 pt it is soft because
  `applicationIconImage` uses the 256 px icns; the Dock/Finder read `Assets.car`.

### macOS 26 layered icon (Icon Composer `.icon`; commits `0bcdb15`, `223af9c`)
Facts and sources: `../research/icon-composer.md`.
- 2026-11-22 (`0bcdb15`): `App/Shotkeeper/AppIcon.icon` (`icon.json` + `Assets/1-corners.svg`, `Assets/2-sparkle.svg`)
  is generated by core `IconComposerBundle` from `IconGeometry` (`shotkeeper-cli icon-composer --list|<file>`,
  run by `scripts/make-icons.sh`, which rebuilds the folder from scratch). Background = the document `fill`
  (solid #5856D6), not a layer; two groups, sparkle in front (`223af9c`), corners behind; white SVG layers on the full
  1024 canvas with no margin (the system applies mask and grid). Only keys Icon Composer wrote in Apple's
  Landmarks sample are used; all glass settings are left at Icon Composer's defaults. The spec's 6% lighter top half
  is not in the `.icon` (Apple: leave lighting to the material). `IconComposerBundleTests` fails when the committed
  package differs from the generator, file for file.
- 2026-11-22 (`0bcdb15`, run 44986298454): Xcode 26.6 / actool 26.6 on `macos-latest` compiles `AppIcon.icon` +
  `Assets.xcassets` with no warnings; CI step "Compile the Icon Composer icon (actool)" fails on any warning and logs
  the output. XcodeGen 2.46.0 adds the package as one `wrapper.icon` resource.
- 2026-11-22 (run 44986298454): **the `.icon` wins on every macOS version.** With both named AppIcon, actool ignores
  the appiconset and generates the pre-26 `AppIcon.icns` (and the flat `Assets.car` images) from the `.icon` —
  byte-identical output with or without the appiconset, and with the undocumented
  `--enable-icon-stack-fallback-generation=disabled` (no effect in 26.6; community reports say it stopped working in
  Xcode 26.1). Apple documents this: "it replaces any existing icon asset catalog ... Xcode automatically generates a
  similar-looking version ... for previous releases" (research note). So the request "keep the AppIcon set as the
  fallback for macOS 14–25" cannot be met with a supported setup. The appiconset stays in the repo and the target
  (inert, no warning); deleting `AppIcon.icon` brings it back as the only icon. Decide with Parag.
  *Answered 2026-11-22: Parag chose option A (see "PR 4: icon decision" below).*
- 2026-11-22 (run 44986298454): the generated fallback icon (`bundle-icon_*.png` = `actool-*-icon_*.png`) shows the
  glass treatment baked in: white corners and sparkle with a soft highlight and a faint glassy triangle inside each
  corner's bend. `applicationIconImage` looks the same in light and dark; CI cannot render clear or tinted (no
  public API). The `Assets.car` carries Aqua, DarkAqua and `ISAppearanceTintable` renditions.
- Edit on a Mac: open `App/Shotkeeper/AppIcon.icon` in Icon Composer (Xcode → Open Developer Tool) to preview the
  looks. A change saved there is overwritten by the next `scripts/make-icons.sh` and fails the Linux test: carry
  any setting worth keeping into `IconComposerBundle` (only after checking it against the research note).

### What CI cannot check (Parag, on a real Mac)
- the icon in the light, dark, clear and tinted looks on macOS 26.
- On macOS 14/15 (if available): the generated fallback icon in Finder and the Dock (Apple's, not our appiconset).
- Dock (while Settings/setup is open), Finder (/Applications, Get Info) and ⌘Tab: the icon is the indigo viewfinder,
  same size as other apps, sharp at large Dock magnification, not on a grey plate. If Finder shows the old generic
  icon, run `touch /Applications/Shotkeeper.app` or `killall Dock` (icon cache).
- Menu bar glyph on a Retina and a non-Retina display: crisp 1.5 pt strokes, correct in light/dark menu bar and with
  a tinted/transparent menu bar; the pulse after a rename.
- Whether the hard 6% top-half edge (spec "lighter top half") looks right at Dock size, and whether the 16 px icon
  in list views still reads.

## PR 4: icon decision (2026-11-22)
- 2026-11-22: Parag chose option A: ship the layered Icon Composer icon (`App/Shotkeeper/AppIcon.icon`) on every macOS
  version. Xcode generates the macOS 14–25 icon from it; the flat `AppIcon.appiconset` stays in the repo but is not
  what ships (it is the icon again only if `AppIcon.icon` is removed). The spec's "keep AppIcon as the fallback for
  macOS 14–25" is superseded by this decision, because Xcode 26.6 cannot do it (see "PR 4: app icon assets").
- 2026-11-22: the glass highlight on the corners layer stays as generated for now; Parag may ask to turn it off after
  seeing it on his Mac. Source: Parag via the orchestrator, 2026-11-22.
