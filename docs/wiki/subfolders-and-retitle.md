# Wave 2: subfolders, Edit name and Analyze Again

Spec `../specs/subfolders-and-retitle-2026-11.md`, design `../design/subfolders-and-retitle.md` and tickets in
`../specs/subfolders-and-retitle-2026-11/tickets/` (all on `t3/roadmap-2026-11` until they merge). Integration
branch `t3/wave2`. API map: [../core-api.md](../core-api.md). Each ticket appends its dated lines here; the page is
not created twice.

## Decisions
- 2026-11-28 (`24d5560`, ticket 01): **consent: `UserUploadAuthorization`.** The Process Existing authorization is
  renamed, not duplicated: `UserUploadAuthorization(target:)` means "the user asked, while `target` was selected and
  allowed, to send these particular files" ("Process Existing Screenshots…", later "Analyze Again").
  `UserUploadRequest(s)` keep the generation stamp, `invalidateAll()` on a backend, endpoint or grant change, and
  `authorization(for:)`; `processExisting:` parameters are `userRequest:` (`ProcessingQueue.enqueue(_:userRequest:)`,
  `ScreenshotProcessor.process(_:userRequest:)`). There is no reason field: `UploadConsent.decide` never branches on why
  the user asked, and a user request never lifts `.destinationNotAllowed`. Later tickets only issue a
  `UserUploadRequest`. CODING_STANDARDS #2 now names the authorization. Tests: `UploadConsentTests`
  (`testAUserRequestNeverLiftsDestinationNotAllowed`, `testAUserRequestForAnotherTargetDoesNotCount`,
  `testAnInvalidatedUserRequestCountsAsNone`, `testAFileTakenBeforeTheGrantIsAllowedOnlyWithAUserRequest`).
- 2026-11-28 (ticket 01): **deviation: command identifiers keep "ProcessExisting".** The ticket's check
  `git grep -n ProcessExisting` over `Sources App Tests CODING_STANDARDS.md docs/core-api.md` still finds names of the
  user-facing command in `App/` (`beginProcessExistingRun`, `afterProcessExistingScan`, `onProcessExisting`,
  `showsProcessExisting`, and app test names such as `testProcessExistingWaitsForSetup`). They name the "Process
  Existing Screenshots…" command, not the authorization, and the ticket keeps the command and changes only type and
  parameter names. `Sources`, `Tests`, `CODING_STANDARDS.md` and `docs/core-api.md` have no match.
- 2026-11-28 (review of PR #17): `UserUploadAuthorization.init(target:)` is **internal**, so app code can only get an
  authorization from `UserUploadRequests.authorization(for:)`. An authorization built at the click would skip the
  generation check, and with it the rules "a request made before the destination was allowed never counts" and
  "dropped on a backend/endpoint/grant change, even X → Y → X". Left for ticket 08: make
  `request(for:madeIn:)` refuse a target that is not allowed at the click, so the "asks first" branch cannot be
  forgotten. Open for Parag: CODING_STANDARDS #2 could add "…and the destination has not changed since", which the
  code already enforces.
- 2026-11-28 (`1312ab1`, ticket 02): **index migration 4: `title_source`.** Claimed version 4 (wave 1 took 3; no
  other migration on `t3/wave2` or `t3/wave1-search` when pushed). `title_source TEXT`: NULL or `model` = the model's
  title (or the original name), `user` = typed by the user (`TitleSource`, `IndexedScreenshot.titleSource`). The
  same migration runs `UPDATE screenshots SET title_source = 'user' WHERE note = 'renamed by the user' OR note GLOB '*; renamed by the user'`
  (the note `rename(_:to:)` has appended at the end since `02e6420`; GLOB is case-sensitive; tightened in review), so names fixed in the
  toast before this feature count as the user's (spec decision 8). Every other row stays NULL. Not an FTS column, so
  FTS is untouched. No other column (no rule, folder, count, history or previous analysis). Test:
  `testVersionThreeDatabaseBackfillsTitleSourceFromTheRenamedByTheUserNote`.
- 2026-11-28 (`1312ab1`): **who writes it.** `process` builds every row with `.model`, so a path whose content
  changed starts again as the model's (failed rows too; nil and `model` mean the same). `rename(_:to:)` writes
  `.user` (toast and search window). A restored-by-Undo row renamed by hand keeps its flag. Confirming the unchanged
  name writes nothing, so the mark stays as it was.
- 2026-11-28 (`1312ab1`): **"Use This Name" is `rename(_:to:asSuggestedTitle: true)`** (default false), as the ticket
  recommends, not a string comparison. It writes `.model`, and the row's title is the suggestion as given (the
  model's title, as `process` stores it), not the sanitized file stem that a typed rename stores, because the spec
  says it "sets the title back to the model's". It adds no "renamed by the user" note. When the file already has
  that name, nothing moves and no undo record is written, but the mark is still cleared (the spec: a rename that
  matches the suggestion clears it). Test: `testRenamingToTheSuggestedTitleClearsTheUsersMark`. Checked by hand: dropping
  the unchanged-name branch fails it.
- 2026-11-28 (review of PR #20): the backfill matches the phrase only as the whole note or its last `; ` part,
  because `process` notes can quote an error that contains the model's title ("kept name: rename failed (…)").
  Undo after a hand rename leaves `title_source = user` with the typed title while the file is back at the model's
  name; this is harmless only because ticket 06 checks `restored_by_undo` **before** `title_source` (spec step 7),
  and ticket 06 must keep that order.
- 2026-11-28 (ticket 03): **queue: job kinds, front placement, per-kind dedupe.** `ProcessingQueue` jobs are
  `QueueJob.process(URL)` or `.reanalyze(rowID:)`; `enqueue(_:atFront:userRequest:)` replaces `enqueue(_:userRequest:)`
  and the `JobHandler` gets `(QueueJob, UserUploadRequest?)`, so the coordinator dispatches on the kind (its
  `.reanalyze` branch does nothing until ticket 08, since nothing enqueues that kind yet). A job is a duplicate only
  with the same kind and key: a second `.reanalyze` of a queued or running row does nothing (story 63), while
  `.process(a)` and `.reanalyze` of the row at `a` are different jobs. `atFront` puts the job after earlier front
  jobs (they keep their order) and before every other waiting job; it never pre-empts the running job and still
  takes a rate-limit token (story 52). A job already waiting keeps its place, and still takes on a later user
  request, as before. The user request lives as long as the job, either kind; consent stays in
  `UploadConsent.decide`. Tests: `ProcessingQueueTests` (`testAFrontJobBehindFiftyWaitingJobsRunsNextAndStillTakesAToken`,
  `testASecondReanalyzeOfARunningRowDoesNothing`, `testAReanalyzeJobKeepsItsRequestThrough…`).
- 2026-11-28 (ticket 03): **per-job state for the app.** `ProcessingQueue.jobStates` / `jobStateUpdates()` give each
  queued or running job's `QueueJobState`: `.queued`, `.running`, or `.held(QueueHold)` (`.needsAttention(text)`,
  `.paused(until:)`, `.offline`). An attempt already sent when the user pauses stays `.running`. Ended jobs are
  absent; done or failed comes from the handler (ticket 08 maps both to the row). The menu's `QueueStatus` is
  unchanged except `.processing(current:)` is now `URL?`: nil while a `.reanalyze` job is the one shown. `lastFailure`
  records `.process` failures only. The file-only `Handler` init fails a `.reanalyze` job at once
  (`QueueJobError.noReanalyzeHandler`).
- 2026-11-28 (ticket 03): **deviation: two existing tests changed beyond the enqueue call.** Their `jobHandler`
  closures now take a `QueueJob` (`ScreenshotProcessorTests.testAUserUploadRequestLastsTheWholeJobAcrossRetries`,
  `CoordinatorPartsTests.testStartWatchingRequeuesPendingRowsOnce`). The ticket has the handler dispatch on the kind,
  so that is the handler's call shape changing, not a weaker test.
- 2026-11-28 (`7569cb2`, ticket 06): **Analyze Again in core: `ScreenshotProcessor.reanalyze(rowID:request:)`** in
  `ScreenshotProcessor+Reanalyze.swift`. `request:` is a `UserUploadAuthorization?` like `process(_:userRequest:)`: the
  `.reanalyze` job (PR #25) passes `UserUploadRequests.authorization(for:)` of its request at each attempt. It keys on
  the row id (new `ScreenshotIndex.lookup(id:)`) and reads the path at each call. Order as the spec: missing →
  exclude/Pause → fingerprint + prepare → `decide` on the snapshot read once → `analyze` → apply → name → place →
  undo → Finder → `updatePath` → `save`. Nothing is written before the analysis succeeds, so a throw leaves the row
  byte-for-byte as it was. `restored_by_undo` is checked **before** `title_source`, as the PR #20 note asks.
- 2026-11-28 (`7569cb2`): **one send path.** `.analyze(` stays only in `ScreenshotProcessor.swift`: `process` and
  `reanalyze` both call `consentedJob(capturedAt:userRequest:)` (THE `decide` call on the snapshot it reads) and
  `send(_:context:with:)`, which takes only the `ConsentedJob` that `consentedJob` makes (fileprivate init). No
  `lint-allow`. They also share `destinationFolder(for:settings:)` (today `moveEnabled ? organizedFolder : nil`;
  replaced by 04's `destination(for:settings:)` when 04 merged, below): **ticket 04 puts the subfolder rule there**, and whichever of 04/06 merges second adds the "Analyze Again moves to
  the new type's folder" test (04 had not merged, so `testAnalyzeAgainAppliesTodaysMoveSettings` covers the
  organized folder only).
- 2026-11-28 (`7569cb2`): **choices the spec left open.**
  - Consent capture time for a re-analysis is the earliest of the file's dates, the time in its **original** name and
    the stored `capturedAt`: a renamed file has lost the time in its name, and earlier fails closed
    (`testARenamedFileIsJudgedByItsOriginalNameToo`).
  - A kept name (restored, your name, low confidence, unusable, rename failed) keeps the row's old title **and its
    confidence**, so the title still matches the file name. With renaming off, the row gets the model's title, as
    `process` stores it.
  - Restored rows are **index only**: no rename, no move, and no Finder tags/comment either (the user's "leave this
    file alone"). `suggestedTitle` is only returned for `.yourName`, and only when it gives a usable file name
    (otherwise "Use This Name" would throw `unusableName`).
  - The note keeps earlier parts, adds this run's notes (e.g. "kept name: rename failed (…)"), and ends with one
    "analyzed again" (not repeated on later runs). `text_status = pending` on a hash change leaves the old
    `recognizedText` until the runner reads it again, as the spec says.
  - "Same title as before" (design §5.3) is `.updated(renamed: false, titleKept: nil)`.
- 2026-11-28 (`7569cb2`): **deviation: `TitleKeptReason.renameFailed`**, a sixth reason beside the ticket's five.
  Without it a `FileOrganizer` failure (EIO, too many collisions) would look like "the title is the same as before".
  Ticket 08 needs wording for it (design §5.3 has none; "The name stays: it could not be renamed" fits the
  "Moved, name kept by rule" pattern). Test: `testARenameFailureKeepsTheNameAndTheOldTitle`.

- 2026-11-28 (`d885459`, review of PR #27): **reanalyze reads the row again after `analyze`.** The row read before
  `send` was saved with its old path, and `save` upserts by path, so a hand rename or an Undo during the analysis left
  two rows: one at the file, one at a path with no file. Now `reanalyze` looks the row up by id after `send` and runs
  the name rules on that fresh row: a name typed meanwhile is kept and the model's title is the suggestion
  (`.yourName`); a row restored meanwhile is index only (`.restoredByUndo`). If the row is gone, or its file is gone
  (moved outside Shotkeeper, the index could not follow), it returns `.refused(.missing)` and writes nothing.
  Remaining window: the steps after the second read are synchronous (no `await`), so a rename can only race them from
  another thread. Tests: `testARenameByHandDuringTheAnalysisKeepsTheTypedName`,
  `testAnUndoDuringTheAnalysisLeavesTheFileWhereUndoPutIt`, `testAFileMovedAwayDuringTheAnalysisIsNotWritten` (all
  three failed before the fix; saving the old row again fails the first two).
- 2026-11-28 (`d885459`): **status: refused in core.** New `ReanalysisRefusal.notDone(ProcessingStatus)`, checked
  before the send and again after it. Search shows only `done` rows, so the panel should never offer a pending or
  failed row. But a `process` run can take the path while the job waits or runs (it saves `pending`, then `done` or
  `failed`), and writing over its row would race it. Ticket 08 needs wording for `.notDone` (nothing was written).
  It may also disable Analyze Again for such a row, but core is what enforces the rule. Test:
  `testARowThatIsNotDoneIsRefusedBeforeOrAfterTheAnalysis`.
- 2026-11-28 (`d885459`): **a content change keeps `title_source = user` in reanalyze**, unlike `process`, which
  resets it to `model` (spec "Index schema"). `process` sees a path whose bytes were replaced, which is usually a new
  screenshot. Analyze Again is the user asking about *this* file, whose name they typed, and spec step 7 keeps a
  user's name and offers the model's title as `suggestedTitle`. Resetting it would rename their file unasked; "Use
  This Name" is one click away. Test: `testAUserNamedFileWhoseContentChangedKeepsTheUsersName`.
- 2026-11-28 (`d885459`): **notes are replaced, not piled up.** `ScreenshotProcessor.note(after:adding:touchedFile:)`
  drops earlier "kept name: …" parts (from `process` and from `place`'s "kept name: rename failed (…)") and, when this
  run wrote Finder metadata again (not restored rows), "Finder metadata not written (…)". Then come this run's notes
  and one "analyzed again". "renamed by the user" and "undo record not written" still hold, so they stay. The kept
  reason itself is in the outcome (`titleKept`); reanalyze does not write `process`'s "kept name: title confidence…"
  notes. Test: `testStaleNotePartsAreReplacedNotAppended`.
- 2026-11-28 (`d885459`): `UserUploadAuthorization.target` is `public let`, so an issued authorization cannot be
  pointed at another target. Nothing assigned it.
- 2026-11-28 (ticket 04): **sort new screenshots into subfolders.** `SubfolderRule` (`Files/SubfolderRule.swift`) is
  `AppSettings.subfolderRule` (default `.off`, unknown stored value → `.off`). The pure router
  `relativeFolder(contentType:source:existing:)` returns the folders below the organized folder; `existing(parent)`
  lists the names already there, so reuse is tested without a disk. The pipeline's destination and placement live in
  `Pipeline/ScreenshotProcessor+Subfolders.swift` (`destination(for:settings:)`, `place(_:stem:into:notes:)`), which
  Analyze Again must reuse. `ProcessingReport.sortedInto` / `RenamedToast.sortedInto` carry the subfolder to the toast.
  Tests: `SubfolderRuleTests`, `SubfolderSettingsTextTests`, `ScreenshotProcessorSubfolderTests`, `ToastTests`
  (`testASortedScreenshotSaysWhereItWent`, `testSortedLabelAndVoiceOver`), `SettingsTests`
  (`testSubfolderRuleIsOffByDefaultAndAnUnknownStoredValueIsOff`, `testEveryPropertyRoundTrips`).
- 2026-11-28 (ticket 04): **a new source folder is named from `SourceFacet.displayName`**, as wave 1 ticket 03 requires
  (`SourceKey.rawValue` is a matching key only), not from this screenshot's own spelling as the spec's "named from the
  raw spelling" reads: the pipeline looks up the facet with the source's key in `index.sources()` and uses its display
  name (the most common trimmed spelling), else this screenshot's trimmed spelling when the index has none. Once the
  folder exists it is reused by key, so the first name given still stays (spec: "the first spelling seen stays"). Test:
  `testANewSourceFolderIsNamedFromTheIndexDisplayNameNotTheKey`.
- 2026-11-28 (ticket 04): **folder-name cleaning beyond the spec's list**, for safety: a run of `/` and `:` becomes one
  " - " ("https://x" → "https - x", not "https - - - x"); runs of whitespace collapse; line separators and the
  bidirectional embeddings/isolates (U+202A–202E, U+2066–2069) are dropped with the control characters (other
  invisible format characters such as U+200E got through: fixed in the review of PR #30, below); the 60-character cap
  is also capped at 255 UTF-8 bytes (60 emoji can be 1500 bytes); a name left with only dashes, dots and spaces
  ("../.." → "-") counts as unknown, like an empty one (since the review: such a name trims to empty). macOS
  reserves no names besides `.` and `..`; a name a volume refuses falls back to the
  organized folder. Tests: `SubfolderRuleTests` "Folder names from hostile sources".
- 2026-11-28 (ticket 04): **the existing-name listing sees only real folders**: not hidden names, not symbolic links
  (`attributesOfItem`, which does not follow links), and a subfolder is created one level at a time below the organized
  folder, never through a link. A link or file with the folder's name → the organized folder itself, note `subfolder not
  created (“Receipts” is a file, not a folder)`. Type folders are reused in any letter case ("receipts"), like source
  folders, so Linux tests and case-sensitive volumes behave like APFS. Tests:
  `testAFileNamedLikeTheSubfolderSendsTheScreenshotToTheOrganizedFolder`,
  `testALinkNamedLikeTheSubfolderIsNotFollowedOutOfTheOrganizedFolder`, `testATypeFolderIsReusedInAnyLetterCase`.
- 2026-11-28 (ticket 04): **the fallback also covers a move into the subfolder that fails** after the folder exists
  (note `subfolder not used (…)`), not only a folder that can't be made: the spec's aim (story 15) is that the move
  still happens. If the organized folder fails too, today's rule: kept name and place, `kept name: rename failed (…)`.
  Test: `testWhenTheOrganizedFolderFailsTooTheFileKeepsItsNameAndPlace`. "Permission denied" is not tested on Linux: the
  Docker tests run as root; it takes the same path as the file in the way (real-Mac check).
- 2026-11-28 (ticket 04): **watching invariant** is kept by the existing code and now documented on `FolderWatcher` and
  `ExistingScreenshotScanner` ("a recursive watch/scan must exclude the organized folder"). Tests:
  `FolderWatcherTests.testEmitsRenamedScreenshotAndIgnoresHiddenAndNested` (existing),
  `ExistingScreenshotScannerTests.testScreenshotsInSubfoldersAreNotFound` (new, app, CI only).
- 2026-11-28 (ticket 04): **Settings and toast details the design leaves open.** With renaming off, the example shows
  the macOS name ("Screenshots › Receipts › Screenshot 2026-11-21 at 16.24.00.png"). A sorted file whose name was kept
  reads "Sorted into Receipts: <name>." in VoiceOver (no "Renamed and"); unsorted toasts now read "Renamed: <name>." /
  "Moved: <name>.", the label and name as one element. Copy uses the repo's straight apostrophe ("Can't find").
  `GeneralSettingsTab(organizedFolderStatus:)` is injectable because the snapshots' organized folder does not exist on
  the CI Mac. The "Sort Existing Screenshots…" row is left for ticket 05.
- 2026-11-28 (review of PR #30, merge with 06): **one placement path for `process` and Analyze Again.** Merging
  `t3/wave2` (PR #27) brought 06's `destinationFolder(for:settings:)` (organized folder only) and a second
  `place(_:stem:into: URL?, notes:)` returning `(url, undoRecordID, failed)`. Both are gone: `reanalyze` calls 04's
  `destination(for:settings:)` and `place(_:stem:into: Destination?, notes:)`, and `Placement.failed` carries the
  "every rename/move failed" signal that `reanalyze` turns into `TitleKeptReason.renameFailed`. So Analyze Again sorts
  into today's type or source folder (spec decision 10), and a file already in the right subfolder stays put with no
  undo record (`organize` returns the same URL). The stored properties' comment names both extensions. Tests:
  `ReanalyzeTests.testAnalyzeAgainMovesToTheNewTypesFolder` (the seam 1 test 06 left open),
  `testAReceiptAlreadyInReceiptsStaysThereWithoutAnUndoRecord`; the 06 tests (ghost rows, rename failure) pass as is.
- 2026-11-28 (review of PR #30): **folder names drop every invisible format character** (Unicode category Cf: U+200E/F,
  U+061C, U+FEFF, U+00AD, U+2060, U+200B, the bidi embeddings and isolates), so "\u{200E}Slack" no longer makes a
  look-alike second "Slack" folder. U+200C/U+200D stay: emoji ZWJ sequences (👨‍👩‍👧‍👦) and scripts such as Persian
  need them. Known limits: a ZWJ inside a word ("Sl\u{200D}ack") still gives a look-alike name, and the emoji tag
  characters (Cf) are dropped, so a subdivision flag such as England's becomes a plain black flag. Order: format
  characters first (Linux Foundation counts U+200B as whitespace), then whitespace collapses **before** control
  characters are dropped ("Google\nChrome" → "Google Chrome", not "GoogleChrome"). Dashes are trimmed at both ends
  with spaces and dots, again after the cut ("Mail:" → "Mail", "../../etc" → "etc").
  Tests: `SubfolderRuleTests` `testInvisibleFormatCharactersAreDropped`, `testAnLtrMarkBeforeSlackReusesTheSlackFolder`,
  `testAnEmojiZwjSequenceIsKept`, `testWhitespaceCollapsesBeforeControlCharactersAreDropped`,
  `testDashesSpacesAndDotsAreTrimmedAtBothEnds`.
- 2026-11-28 (review of PR #30, for Parag to revisit): **folder reuse inherits `SourceKey`'s top-level-domain drop.**
  A source folder is reused when its `SourceKey` matches, and `SourceKey` drops the TLD of a two-label host. So "x.ai"
  lands in an existing "x.com" folder, and a "Mail" screenshot in a user's own "Mail.backup" folder in the organized
  folder (key "mail"). Kept for now: it is the same merge the source filter makes (wave 1 ticket 03).
- 2026-11-28 (review of PR #30): **time-of-check window in `makeSubfolder`**, now commented at the real-folder check:
  another process could swap a checked folder for a link before the move. Closing it needs directory-descriptor calls
  (`openat`, `renameatx_np`). The move stays no-replace, so nothing is overwritten. Only a process running as the user
  could do it, and that process could move the file anyway.
- 2026-11-28 (ticket 07): **Edit name in the search window.** Core `Search/NameEditor.swift` (editor state, save,
  results) and `Search/SearchStatusLine.swift`; `SearchKeyMap` ⌘E `.editName` (character `e`, key code 14) and ⇧⌘E
  `.analyzeAgain`; `ManualRenameResult.takenStem` (the clash's wanted name). App: `FileActions+Retitle.swift`
  (`renameFromSearch`, `rename(_:to:)` off the main actor, then `refreshHistory()` for the menu's "Undo: <new title>"),
  `SearchResultActions.editName/saveName/cancelName`, `SearchPanelController.handleInNameEditor`, and the title row,
  editor, status line and icon button style in `UI/SearchTitleViews.swift` (`SearchView.swift` only hosts them). API
  map: [../core-api.md](../core-api.md). Tests: `SearchNameEditorTests`, `SearchKeyMapTests`
  (`testCommandEEditsTheNameOnEveryLayout`, `testShiftCommandEAnalyzesAgainOnEveryLayout`),
  `ScreenshotProcessorSubfolderTests` (`testARenameByHandKeepsASortedFileInItsSubfolder`,
  `testARenameByHandOntoATakenNameReportsTheTakenName`), app `SearchEditNameAppTests` (CI).
- 2026-11-28 (ticket 07): **`apply(_:for:)` keeps the selection by row id, not by path** (spec "Search state"), so a
  renamed row stays selected after the change feed's refresh wherever its new name ranks it. A renamed row that no
  longer matches gives its place to the row now at its index (the last row's place goes to the row before), with the
  status line "Renamed. It no longer matches your search, so the next screenshot is selected." on that row, announced
  once; a refresh that still shows the old path (started before the rename) waits for the next one. Moving the
  selection, a search or a filter before the refresh drops this. `SearchWindowStateTests`' result helper now gives each
  name its own id (real rows always have distinct ids; all rows had id 0 there).
- 2026-11-28 (ticket 07): **the status line for ticket 08.** `SearchWindowState.statusLines` (by row id: it stays with
  the row and comes back with it, cleared on hide) and `statusLine` for the selection. A line is a value
  (`symbol`, `tone` secondary/brand/warning/error, `lead`, `detail`, `button`, `clearsWhenLeft`; `text` is the tooltip
  and the VoiceOver label); each state is a factory on `SearchStatusLine`. 08 adds factories, cases to the empty
  `SearchStatusLineAction` (Use This Name, Fix Settings…; `SearchStatusLineView(onButton:)` already renders a button),
  cases to `SearchRowActivity` (waiting, analyzing) and a spinner symbol if it needs one. `clearsWhenLeft` marks a
  line about the moment (the "no longer matches" line) that must not come back with its row.
- 2026-11-28 (ticket 07): **choices the design leaves open.** Typing after an error brings the key hint back. Saving
  the unchanged name closes the editor with no pill (nothing was renamed). `FileOrganizerError.invalidStem` gets the
  unusable-name line too. The 0.3 s spinner delay applies to the row indicator as well as the editor's hint (no
  flicker for a local rename); the row's ", renaming" VoiceOver suffix is immediate. When a renamed row leaves the
  results and none is left, it announces "Renamed. It no longer matches your search." (new copy, no status line: there
  is no preview). ⌘E without a selection is not consumed (like ⌘R). ⌘E and ⇧⌘E with Quick Look's own panel key are
  not handled (the editor needs the search panel's keyboard). A result arriving after the editor was cancelled (the
  panel hid while saving) updates the row but opens no editor, sets no line and never touches an editor opened since.
  The disabled ✦ keeps its tooltip on a container's shape, like the disabled Source pill.
- 2026-11-28 (ticket 07): **Dvorak ⌘. is Edit name.** The existing rule matches a non-letter, non-digit character by
  the physical key, so on Dvorak the QWERTY E key (".") gives ⌘E as well as the key labelled E; AZERTY's "&" for ⌘1
  works the same way. Kept: changing it would change ⌘1–7 on AZERTY. Test: `testCommandEEditsTheNameOnEveryLayout`.
- 2026-11-28 (ticket 07): **recorded keyboard deviation (design §9, departure 10):** Use This Name and Fix Settings…
  in the panel's status line have no key (appkit-gotchas: "every control works with the keyboard"). Use This Name is ⌘E
  plus pasting the suggestion; Fix Settings… is ⌘, from the menu. Ticket 08 adds both buttons.
- 2026-11-28 (ticket 07): tests wait for the change feed's refresh with `SearchViewModel.waitForSearch(where:)`: the
  condition is checked again after each applied answer (no polling); its timeout is only a backstop, cancelled when
  the waiter resumes (PR 42 review fix).
- 2026-11-28 (ticket 07, PR 42 review fixes): **⇧⌘ falls back to the physical key only for a non-ASCII character.**
  Dvorak ⇧⌘. types ">" on the QWERTY E key; with the ⌘ rule it fired `.analyzeAgain`, which uploads in ticket 08,
  and Finder users press ⇧⌘. by habit. Now ASCII punctuation with ⇧⌘ does nothing; Russian ⇧⌘E ("У") still works by
  the physical key, and plain ⌘. stays Edit name (entry above). Test:
  `testShiftCommandFallsBackToThePhysicalKeyOnlyForNonASCII`.
- 2026-11-28 (ticket 07, PR 42 review fixes): **Save renames the file where it is now.** `NameEditorState` no longer
  keeps a path; `commitEdit()` takes the row's current path from `items` by `rowID`, so a refresh while the editor is
  open (Analyze Again in ticket 08 renaming the file) no longer makes Save report "no longer there". Test:
  `testSavingUsesTheRowsCurrentPathAfterARefreshWhileEditing`.
- 2026-11-28 (ticket 07, PR 42 review fixes): **a result after the editor went shows nothing.** Esc, Cancel or hiding
  while saving closes the editor at once (the rename can't be stopped); `finishEdit` then returns
  `NameEditFeedback.notShown` and the app shows no pill and announces nothing. The row still gets its new name. Tests:
  `testAResultAfterTheEditorWasCancelledLeavesNoEditorOrLine`, app `testEscapeWhileSavingShowsNoResult`.
- 2026-11-28 (ticket 07, note for ticket 08): **"Use This Name" needs its own route.** `finishEdit(_:renamed:)` sets
  the status line and the pending rename (the selection following the row after the refresh) only when the name
  editor is open and saving that row; with no editor it returns `.notShown` and only updates the row. Use This Name
  runs with no editor, so 08 must set its own line and pending rename (or add a core entry point for it) rather than
  call `finishEdit`.
- 2026-11-28 (ticket 07, open, found in PR 42 review fixes): **a refresh between the rename's two index writes.**
  `ScreenshotProcessor.rename` writes the path (`updatePath`) and then the title (`recordTitle`) in two transactions.
  A search that reads between them sees the new path with the old title; if it is applied after `finishEdit`, it
  clears the pending rename (path matches), and the next refresh that drops the row (title no longer matches) neither
  moves the selection by the "no longer matches" rule nor announces it. The window is microseconds (debounce 0 in
  tests); not worked around. Fix: one index write for path and title.

### Ticket 07 real-Mac checks (open for ticket 10)
- ⌘E is not taken by the field ("Use Selection for Find") or the SwiftUI default menus; ⌘E and ⇧⌘E on QWERTY, Dvorak
  and Russian.
- The editor in the non-activating panel takes the focus with the name selected, and the search field gets it back on
  Save, Cancel, Esc, a click on another row and hide; the panel stays key and Shotkeeper is never activated.
- Japanese IME in the editor: ↩ in the candidate list commits and doesn't save; the next ↩ saves.
- ⌘A, ⌘C, ⌘V, ⌘X and ⌘Z edit the field's text; ↑/↓ move the caret; Space types.
- After an unusable name the field has the focus and the text is selected again.
- Esc order: editor → picker → clear → close. VoiceOver: "Renamed to …", the unusable-name message, the "no longer
  matches" line, ", renaming" on the row; "New name, …, text field" when the editor opens.
- Full Keyboard Access order: … Copy Text badge → Edit name → Analyze Again → (status line button) → tags → Open …;
  in the editor Field → Cancel → Save. The disabled ✦ shows its tooltip on hover.
- (added 2026-11-28, PR 42 review) Clicking back into the search field while editing: ↩ then saves the name (not
  Open), and ↑/↓ move the caret in the field rather than the selection.
- (added 2026-11-28, PR 42 review) A rename that only changes letter case ("invoice" → "Invoice") on a
  case-insensitive volume: the file gets the new case, no " 2" is added, and the row shows the new name.
- (added 2026-11-28, PR 42 review) Dvorak ⇧⌘. is not Analyze Again; Dvorak ⌘. edits the name.

## Verification
- 2026-11-28 (`1312ab1`, ticket 02): `SCRATCH=.build/linux-w2-02 scripts/test-linux.sh` green, 433 tests;
  `scripts/lint.sh` ok.
- 2026-11-28 (ticket 03): `SCRATCH=.build/linux-w2-03 scripts/test-linux.sh` green after merging ticket 02, `scripts/lint.sh` ok;
  `ProcessingQueueTests` passed 15 runs in a row.
- 2026-11-28 (review of PR #25): `attempt` publishes job states when the attempt ends too, so a pause or hold set
  during an attempt that then fails (429/5xx) shows `.held` at once, not `.running` until resume
  (`testAnAttemptThatFailsAfterAPauseShowsAsHeldNotRunning`). `waitUntil` in the queue tests now fails loudly on
  timeout. For ticket 08: always pass `atFront: true` (a job already waiting at the back is not promoted), and look
  up `.process` jobs by standardized URL.
- 2026-11-28 (`7569cb2`, ticket 06): `SCRATCH=.build/linux-w2-06 scripts/test-linux.sh` green, 457 tests;
  `scripts/lint.sh` ok, no new `lint-allow`. Each key reanalyze test was checked to fail with its rule broken
  (order of restored/your name, `text_status` reset, original-name consent time, a write before `analyze`).
- 2026-11-28 (ticket 06, after merging `t3/wave2` with PR #25 and wave 1 03): green again, 548 tests; lint ok. PR #25's
  `QueueJob.reanalyze(rowID: Int64)` matches `reanalyze(rowID:request:)` as is. New
  `ReanalyzeTests.testAReanalyzeJobKeepsItsRequestAcrossRetries` runs a `.reanalyze` job with a user request through
  the real queue (429, then success). This is the handler shape ticket 08 puts in `AppCoordinator`.
- 2026-11-28 (`d885459`, review of PR #27): `SCRATCH=.build/linux-w2-06f scripts/test-linux.sh` green, 555 tests;
  `scripts/lint.sh` ok. Mutation checks, each restored afterwards: removing the second date read after prepare fails
  `testAFileReplacedWhilePreparingIsJudgedByItsOwnDates` (reanalyze's copy of the `process` test). Saving the
  pre-send row fails the rename and Undo tests. Dropping the post-send status check fails
  `testARowThatIsNotDoneIsRefusedBeforeOrAfterTheAnalysis`. Appending notes again fails
  `testStaleNotePartsAreReplacedNotAppended`. Resetting `title_source` on a hash change fails
  `testAUserNamedFileWhoseContentChangedKeepsTheUsersName`. The `macos-app` CI job is still pending.
- 2026-11-28 (ticket 04): `SCRATCH=.build/linux-w2-04 scripts/test-linux.sh` green after merging `t3/wave2` (ticket 03),
  562 tests; `scripts/lint.sh` ok (no new `lint-allow`). Real-Mac checks (Finder shows the folders; "slack" reused for
  "Slack" on APFS; Undo from the toast and the menu leaves the empty folder; Settings does not jump) are open for ticket
  10. Added in the review of PR #30: a folder blocked by macOS privacy settings (organized folder in Documents or
  Desktop without access) shows the Settings warning, and a screenshot then falls back as described above.
- 2026-11-28 (review of PR #30, after merging `t3/wave2` with PR #27): `SCRATCH=.build/linux-w2-04f
  scripts/test-linux.sh` green, 597 tests; `scripts/lint.sh` ok, no new `lint-allow`. Mutation check, restored
  afterwards: sending Analyze Again to the organized folder only (06's old rule) fails
  `testAnalyzeAgainMovesToTheNewTypesFolder` and `testAReceiptAlreadyInReceiptsStaysThereWithoutAnUndoRecord`. The
  `macos-app` CI job is pending.
- 2026-11-28 (merged `main` with PR #35 into `t3/wave2`): `ProcessingQueueTests` takes PR #35's event waits
  (`CallGate`, status stream, `awaitOrFail`) renamed to wave 2's API. Wave 2's own waits that gave up after about 2 s
  of real time are now event waits too: `waitUntil { recorder.isBlocked }` became `JobRecorder.waitUntilBlocked()`
  (the blocked attempt resumes the test when it parks), the job-state poll became `waitForJobStates` on
  `jobStateUpdates()`, `testJobStateUpdatesStreamEachChange` reads its stream until the job is gone and then awaits
  the reader, and `testCancellingTheIteratingTaskUnsubscribes` waits for a signal from the iterating task. Timeouts are
  backstops only (60 s). 622 tests green; 20 parallel `--filter ProcessingQueueTests` runs and 5 full-suite runs with
  16 workers: 0 failures, 0 hangs.
- 2026-11-28 (merged `t3/wave1-search` with PR #37 into `t3/wave2`): migration 3 now has wave 1's
  `text_status_before_run` (amended before release); migration 4 (`title_source`) follows it unchanged, and
  `ScreenshotIndex.columns` and `shippedColumns` list 3's columns before 4's. The rename paths' title write is one
  statement: `ScreenshotIndex.recordTitle(path:title:source:note:)` (wave 1's `recordManualRename` widened) sets
  `title`, `title_source` and appends the note (`CASE WHEN ? IS NULL THEN note …`) in one UPDATE, replacing wave 2's
  `lookup` + `save`, which could write back text columns a read or a Stop changed meanwhile. Edit name passes
  `(stem, .user, "renamed by the user")`, Use This Name `(proposedName, .model, nil)`; the `"; renamed by the user"`
  form stays, since migration 4's backfill GLOB depends on it. Analyze Again clears `textStatusBeforeRun` when the
  hash changes (the row's new content is no longer a "Read Text in Existing" run's, so Stop leaves it queued);
  unchanged content stays in the run. Tests: `testManualRenameWritesOnlyTitleAndNote` checks `.user`,
  `testSuggestedTitleWriteMarksModelAndKeepsNote`, and the two reanalyze/read-existing tests in `ReanalyzeTests`.
  Still a read-modify-`save`: reanalyze's final `save` of the row read after `analyze` (wave 2 behaviour); a Stop
  landing between that read and the save re-queues the row, and a read finishing then is read again.
- 2026-11-28 (ticket 07): `SCRATCH=.build/linux-w2-07 scripts/test-linux.sh` green, 715 tests; `scripts/lint.sh` ok, no
  new `lint-allow`. Mutation checks, each restored: consuming the pending rename on a refresh that still shows the old
  path, keeping it when the selection moves, keeping a `clearsWhenLeft` line, letting a late result touch a newer
  editor, typing without cancelling the edit, and keeping the selection by path each fail a `SearchNameEditorTests` or
  `SearchWindowStateTests` case. The app code and `SearchEditNameAppTests` compile only in CI (`macos-app`, pending).
- 2026-11-28 (ticket 07, PR 42 review fixes): `SCRATCH=.build/linux-w2-07f2 scripts/test-linux.sh` green, 718 tests;
  `scripts/lint.sh` ok. The clash snapshot's rows already had distinct ids (1…8, `Fixtures.searchRows`);
  `testTheEditNameClashSnapshotRenamesTheSelectedInvoice` now checks that the selected invoice is the row renamed.
  App changes (`testARenameOutOfTheTypedSearchMovesTheSelectionAfterTheRefresh`, `testEscapeWhileSavingShowsNoResult`,
  the waiter's timeout) compile only in CI (`macos-app`, pending).
