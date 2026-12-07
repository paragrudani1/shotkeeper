# Wave 2: subfolders, Edit name and Analyze Again

Spec `../specs/subfolders-and-retitle-2026-11.md`, design `../design/subfolders-and-retitle.md` and tickets in
`../specs/subfolders-and-retitle-2026-11/tickets/` (all on `t3/roadmap-2026-11` until they merge; *on main: the
spec since 2026-11-28, PR #12 (`74a641f`), the design and tickets since 2026-11-29, PR #51 (`120b707`)*).
Integration branch `t3/wave2`. API map: [../core-api.md](../core-api.md). Each ticket appends its dated lines here; the page is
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
- 2026-11-28 (`ae27c87`, ticket 05): **Sort Existing in core: `ScreenshotProcessor+Sort.swift`.** `sortPlan(settings:)`
  reads `done`, not restored rows whose path is inside the organized folder (any depth), counts **missing** (no file
  at the path) and **in place** (parent folder = rule folder), and plans the rest. The rule folder comes from 04's
  helper, split so it takes a stored type and source: `destination(contentType:source:settings:facets:folderNames:)`
  (`destination(for:settings:)` calls it), with `index.sources()` and each folder listing read once per plan. A
  `done` row without a type counts as Other. Rule Off or moving off gives an empty plan: moving files back out of
  subfolders is out of scope. Tests: `SortExistingTests` (plan counts, Off, folder reuse in another spelling).
- 2026-11-28 (`ae27c87`): **the run.** Per file: the file must be at the planned path **and** its row (by id) still
  there, `done` and not restored, else it is skipped as missing (a Finder rename, a delete, an Undo or Analyze Again
  meanwhile). Then `makeSubfolder` (04's, now internal: one level at a time, never through a link), `organize(url,
  stem: nil, into:)`, undo record, `updatePath`. Unlike `place`, there is **no fallback to the organized folder**: for a
  file already somewhere in the organized folder that would be a pointless move, so a folder that can't be made fails
  that file with its reason ("“Receipts” is a file, not a folder"; `SubfolderProblem` now maps in `UserFacingError`).
  An undo record that can't be written moves the file back (no-replace) and fails it ("the undo record could not be
  written"); if even that move fails, the row follows the file so it is not lost. **Stop is task cancellation**,
  checked before each file, so every file is moved with its record and row, or untouched. Tests:
  `testStopEndsTheRunBetweenFilesAndLeavesTheRestWhereTheyAre` (cancels from the progress callback: no timing),
  `testAFileThatVanishesOrIsRenamedDuringTheRunIsSkippedNotFailed`,
  `testWhenTheUndoRecordCannotBeWrittenTheFileIsMovedBackAndCountsAsFailed`,
  `testAFolderThatCannotBeMadeFailsThatFileOnlyAndNamesTheReason`.
- 2026-11-28 (`ae27c87`): **one undo batch per sort.** `UndoRecord.batch` (the clean-up spec's optional `batch` UUID,
  used here first; old JSONL lines have none and decode as nil). Undo All undoes the toast's ids; the menu's Undo
  (`lastUndoAction()` / `undoLastAction()`) takes back every still-undoable record of the newest record's batch and
  reads **"Undo Sort: 180 screenshots"** (the clean-up design's §9 grammar; wave 2's design §8 has only "Undo Move:").
  A batch with one record left reads "Undo Sort: 1 screenshot". A batch has no kind yet, so wave 4 adds one before
  its trash batches reach the menu. Tests: `testTheMenusUndoTakesBackTheWholeLastSort`,
  `SortTextTests.testTheWholeLastSortReadsUndoSortWithItsCount`, `UndoLogTests.testABatchSurvivesRestartAndOldLinesWithoutOneStillRead`.
- 2026-11-28 (`ae27c87`): **Undo All measured, batch undo added.** Undo All of 1,000 sorted files took **25.07 s**
  with `undo(id:)` per record (each reads the whole log; Linux Docker test box), so `UndoLog.undo(ids:at:)` reads it
  once, with the same no-replace revert: **0.28 s**. Each undo line is still written right after its move, but the
  log is flushed to disk once at the end; a crash in between can only leave a record that looks undoable while its
  file is already back, and undoing it then fails without touching anything. `ScreenshotProcessor.undo(ids:)` uses it
  (toast Undo All, process batches too). `testUndoAllOfAThousandSortedFiles` keeps a loose 10 s backstop. The sort
  of those 1,000 files took about 13 s on the same box (an fsync per undo record, kept: CODING_STANDARDS #1); the
  real-Mac number is for ticket 10.
- 2026-11-28 (ticket 05): **deviation: the summary toast is not fed through `ToastBatcher.beginRun`.** `beginRun`
  turns each file's event into an updated batch toast as it arrives, so a sort would show a toast that changes with
  every file, while the design shows progress in Settings and the menu and one toast at the end. `SortText.toast(for:)`
  builds the toast from the `SortReport` instead (`BatchToast.kind = .sorted`, with `failedCount` and `stoppedLeft`).
- 2026-11-28 (ticket 05): **wording the design leaves open** (`SortTextTests`). Singular forms ("Sort 1 screenshot into
  subfolders?", "It moves into a folder … with its name unchanged", "1 is already…", "1 was moved … and is left
  alone", "The 1 screenshot in “S” is already in the right folder.", "1 of 2 screenshots is back"). A stopped run with
  failures: "Stopped, 119 left where they are · 1 could not be moved" (the batch subline may take two lines now).
  Nothing moved: no batch toast (nothing to view or undo); if every file tried failed, an error toast "Could not sort:
  <first reason>"; the menu says "No screenshots were sorted. …". The status line "Sorting into subfolders: N left"
  replaces Idle only, like "Reading text", and wins over it. "Moved back" for one file names the folder it is back in;
  "will not sort these files again" only when every record came from a sort, else "will not move these files again".
- 2026-11-28 (chief of staff, review of PR #41; replaces the open question "the sort toast follows the setting"):
  **a sort the user started always shows its result**, even with "Show a toast after each rename" off: the batch
  toast, "Could not sort: …", and "Moved back" after Undo All or the menu's "Undo Sort". That setting is about
  confirmations of automatic renames. The rule is `ToastContent.showsWhenRenameToastsAreOff` (true for errors, a
  `.sorted` batch and a restored toast `fromSort`), read by `AppCoordinator.showToast`. Rename batches, single renames
  and undone renames or non-sort moves still follow the setting. Tests: `SortTextTests`
  `testASortsToastsShowEvenWithRenameToastsOff`, `testRenameConfirmationsStillFollowTheSetting`; app
  `SortExistingAppTests.testASortShowsItsToastsWithRenameToastsOff`.
- 2026-11-28 (review of PR #41): **"Moved back" is decided by where the records came from.** `RestoredToast.fromSort`
  is true when the undone records share one `UndoRecord.batch`; `movedBack` is `fromSort` or every record move-only. A
  sort's "Name 2" clash renamed that file, and used to switch the whole Undo All toast to the rename wording. Until wave
  4 adds an undo record kind, a batch means a sort (commented at `UndoAction.isBatch` and `MenuText.undoItem(action:)`).
  Test: `SortTextTests.testUndoAllOfASortWithANameClashStillSaysMovedBack`.
- 2026-11-28 (review of PR #41): **batch undo reports what moved even if the log write fails.** `UndoLog.undo(ids:at:)`
  returns `BatchUndo(restored, failed, logError)` and throws only when the log can't be read (nothing moved yet). An
  undo line or the final flush that fails after a file is back goes into `logError`, best effort, and the record stays
  in `restored`. `ScreenshotProcessor.undo(ids:)` runs `recordRestored` for each one and passes the problem on as
  `UndoBatchResult.logProblem`. Before, a failed flush was caught with `try?` and every file counted as failed, so the
  index kept pointing at the sorted paths. The app ignores `logProblem` for now. The worst case is a record that looks
  undoable after a crash, and undoing it fails without touching anything. Tests:
  `UndoLogTests.testABatchUndoWhoseFlushFailsStillReportsTheRestoredFiles`,
  `SortExistingTests.testUndoAllWhoseLogFlushFailsStillUpdatesTheIndexForEveryRestoredFile` (the flush goes through an
  internal `synchronize` seam on `UndoLog`).
- 2026-11-28 (review of PR #41): **Analyze Again racing a sort.** After `place` and Finder metadata, and before any
  index write, reanalyze reads its row again by id. If the row's path changed and this run did not move the file (a
  sort or Edit name moved it after the post-analysis read), nothing is written. The whole update step runs once more
  on the row at its new path, with today's settings. A second move in that window gives `.refused(.missing)`. Before,
  `save` (an upsert by path) inserted a second row at the old path with no file. A per-row lock was not needed: every
  other writer moves the file and its row together, so a changed path is the signal. Tests (`ReanalyzeTests`):
  `testASortDuringTheAnalysisLeavesOneRowAtTheSortedPath`, `testASortBetweenTheRowReadAndThePlaceLeavesOneRowPerFile`
  (the sort runs on the first clock read after the analysis, between the read and `place`), and
  `testASortBetweenThePlaceAndTheSaveLeavesOneRowPerFile` (it runs from the Finder metadata writer). `sortOne` is
  internal so tests can run one sort step at an exact moment.
- 2026-11-28 (review of PR #41): a moved file whose `index.updatePath` fails is counted in `SortReport.rowsNotUpdated`.
  It is no longer dropped silently. The file is still in `movedPaths` with its undo record. New test
  `SortExistingTests.testAfterASortThenARenameTheMenusUndoTakesTheRenameFirst`: the menu's Undo takes the newer rename
  ("Undo: Acme Invoice"), then "Undo Sort: 2 screenshots".
- 2026-11-28 (ticket 05): **app.** `SortExistingRun` (`FileActions+Subfolders.swift`, `coordinator.fileActions.sorting`,
  observable) runs the plan and the sort in detached tasks; progress hops to the main actor and never goes back. The
  alert is a SwiftUI `.alert` on the Settings row (a sheet on the Settings window); "Nothing to sort" has OK only.
  VoiceOver: `ToastContent.announcement` is posted when the toast appears ("Moved back", "Sorted 180 screenshots").
  The `sort-confirm` and `sort-nothing` snapshots are drawn stand-ins of the alert (offscreen rendering can't show a
  native sheet), like the Settings toolbar stand-in; the real alert is a real-Mac check. App test:
  `SortExistingAppTests` (awaits each step; no polling).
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
  *Closed 2026-11-28 by ticket 08's review item 3 below (`ScreenshotIndex.recordRename`).*
- 2026-11-28 (ticket 08): **Analyze Again in the search window.** Core `Search/AnalyzeAgain.swift`:
  `AnalyzeAgainAvailability(settings:readiness:)` (UI only, from `BackendGate.readiness`: ready = set up and allowed, or
  local), the ✦ button state, `pressAnalyzeAgain()`, the queue states' lines (`setAnalyzeAgainJobs`), every outcome's
  line and announcement (`finishAnalyzeAgain`), and `AnalyzeAgainTracker` for the coordinator. App:
  `FileActions+Retitle.analyzeAgain(rowID:)` issues the request and enqueues `.reanalyze(rowID:)` with `atFront: true`;
  the coordinator's queue handler calls `reanalyzeWithReport` and passes the result to the panel, or to a toast when
  the panel is hidden. Tests: `SearchAnalyzeAgainTests`, `AnalyzedAgainToastTests`.
- 2026-11-28 (ticket 08, review item 1): **a request only for a destination allowed at the click.** New
  `UserUploadRequests.request(forSelectedIn:madeIn:)` returns nil unless the selected target is the local model or
  `UploadConsent.grant(for:in:)` finds a grant (the PR #17 note: the "asks first" branch can't be forgotten).
  `FileActions.analyzeAgain` also requires `readiness == .ready`. When either says no, the row shows the interim
  "**Analyze Again needs a model:** <reason>." with Fix Settings… (Settings › Model), and nothing is queued or sent.
  `request(for:madeIn:)` stays for Process Existing, which already refuses unless ready. `decide` is unchanged and is
  still the only place that decides. Test: `UploadConsentTests.testAnAnalyzeAgainRequestIsIssuedOnlyForAnAllowedDestination`.
- 2026-11-28 (ticket 08, review item 2): **Use This Name has its own route.** `useSuggestedName(_:)` /
  `finishUseSuggestedName(_:renamed:)` / `(_:failed:)` work with no editor open. Success is Edit name's: "✓ Renamed",
  the line cleared (or the clash line), the mark back to `model`, and the pending rename, so the selection follows the
  row after the refresh (or the "no longer matches" line). A missing file shows the missing-file pill; another error
  shows "Could not rename: …" on the line. Test: `testUseThisNameWorksWithoutTheEditor`.
- 2026-11-28 (ticket 08, review item 3, closes ticket 07's open item): **one index write per rename.**
  `ScreenshotIndex.recordRename(from:to:title:source:note:)` sets path, title, `title_source` and note in one
  transaction. A stale row at the new path is replaced, as `updatePath` does. `ScreenshotProcessor.rename` uses it
  (the unchanged-name paths keep `recordTitle`). Tests: `ScreenshotProcessorSubfolderTests.testARenameByHandIsOneIndexWrite`,
  `testUseThisNameIsOneIndexWrite` (exactly one `.updated` on the change feed).
- 2026-11-28 (ticket 08, review item 4): **Save renames the path the index has now.** The panel passes the row id;
  `ScreenshotProcessor.rename(rowID:to:asSuggestedTitle:)` looks the path up at save time. A sort that moved the file
  before the refresh no longer makes Save say the file is gone. `finishEdit` treats a result with no undo record as
  unchanged (the file may come back at a new path with the same name) and moves the row there. Test:
  `testRenameByRowIDUsesThePathTheIndexHasNow`.
- 2026-11-28 (ticket 08, review item 5): **the reanalyze read-then-save race was not covered; now it is.** Ticket 06's
  final step re-read the row by id, then (in a later statement) called `updatePath` and an upsert `save` of the whole
  row. Between those writes: a sort or its Undo All could move the row (ghost row), an Undo of this run's own rename
  had its `restored_by_undo` written back as false, a Use This Name had its mark and title written back, and a text
  read or a "Stop Reading Text" had its text columns written back (the PR #37 merge note). `TextRecognitionRunner`'s
  conditional write protects only the text columns, from the other direction. Now the step ends in
  `ScreenshotIndex.saveAnalyzedAgain(_:ifUnchangedSince:)`: one transaction that writes the analysis columns and the
  path only if the row still has the path, hash, title, mark and restored flag the step read (and is `done`). It never
  writes recognized text, the mark or the flag (it does set `text_status`/`text_status_before_run` when the hash
  changed; amended in the PR #45 review fixes). If anything changed, nothing is written and the step runs again on
  the row as it is now, once (the PR #41 retry). If this run had already moved the file and the file is still there,
  the row follows it first; if an Undo put it back, it doesn't. Tests (`ReanalyzeTests`): `testATextReadDuringTheWriteStepIsKept`,
  `testAReadExistingStopDuringTheWriteStepStaysStopped`, `testATitleWriteDuringTheWriteStepIsNotOverwritten`,
  `testAnUndoOfThisRunsRenameDuringTheWriteStepIsRespected`; the PR #41 sort tests pass unchanged.
- 2026-11-28 (ticket 08): **how a failure reaches the row.** The handler cannot tell a last attempt from one the queue
  will retry. It reports each thrown attempt (`AnalyzeAgainTracker.attemptFailed`) and rethrows. The tracker reports
  "Could not analyze again: <last problem>" when the job leaves `jobStateUpdates()` without a result, or "the analysis
  stopped before it finished" if no attempt said why. Results reach the main actor before the queue drops the job,
  and queue updates that arrive after a result are ignored until one no longer lists the job. Tests:
  `testTheTrackerFollowsTheQueueAndTheResults`, `testAJobThatLeavesTheQueueWithoutAResultFailedWithItsLastProblem`.
- 2026-11-28 (ticket 08): **wording the design leaves open.** Queue paused (a hold, not Pause's exclusion window):
  "Waiting to analyze: Shotkeeper is paused (until 3:42 PM)." `.refused(.notDone)`: "Not analyzed: this screenshot is
  being processed right now. Try again when it's done." `.renameFailed`: "The name stays: it could not be renamed."
  Kept your name without a usable suggestion: "Analyzed again. Kept your name. The model gave no usable title." (no
  button). Moved with the same title: "Analyzed again, now in Receipts. The title is the same as before." The
  exclude rule's display text is its pattern, as Settings › Exclusions shows it. `.skipped(.awaitingConsent)` (the
  request was dropped) uses the spec's "The destination changed. Analyze again." line already. Ticket 09 owns its
  snapshot. Toasts: "Kept the original name because you restored it with Undo." and "The title is the same as before."
  as the subline. Errors read "Not analyzed: …" / "Could not analyze again: … The screenshot is unchanged.".
- 2026-11-28 (ticket 08): **announcements.** A press: "Waiting to analyze". The job starting: "Analyzing" (selected
  row only; another row starting is not announced). Held: the line. Results: design §9 for renamed and kept your
  name; otherwise the line's full text. A result for a row that is not selected updates its line silently (the line
  comes back with the row). A hidden-panel toast announces its label and result
  (`ToastContent.announcement`).
- 2026-11-28 (ticket 08): **a disabled ✦ still explains itself.** When Analyze Again is not available, ✦ is drawn
  disabled (`PanelIconButtonStyle(looksDisabled:)`) but stays clickable, so a click shows the reason line, as ⇧⌘E
  does (with a beep). It is truly disabled only while the row waits or is analyzed. ⇧⌘E then beeps too.
- 2026-11-28 (ticket 08): **keyboard deviation, confirmed.** The status line's Use This Name and Fix Settings… have no
  key (design §9, departure 10; recorded for ticket 07, the buttons exist now). Use This Name = ⌘E plus pasting the
  suggestion; Fix Settings… = ⌘, from the menu. With Full Keyboard Access they are the stop after ✦.
- 2026-11-28 (ticket 08): **turn-over, as built.** A new title fades in where the old one was (`.id(title)` with an
  opacity transition). The status line, with the old title struck through, slides down from the title with a fade
  (`.move(edge: .top)` + opacity), over 300 ms, keyed to the view model's `turnOverCount`. That is bumped only when
  Analyze Again renames the selected row, so Edit name keeps its pill and doesn't animate. Reduce Motion: opacity
  only. This approximates the design's "moves down and shrinks from 18 to 12 pt"; a `matchedGeometryEffect` version
  is left for the real-Mac check.
- 2026-11-28 (ticket 08, PR #45 review fix 1): **a second write conflict is `.notSaved`, not `.refused(.missing)`.**
  The file is still there, so "this file is no longer there" was false, and the run's undo record went unused. New
  `ReanalysisOutcome.notSaved(movedTo:renamed:moved:)`: nothing of the analysis is written. If this run renamed or
  moved the file and it is still there, `movedTo` says where (the row follows it) and the report's `undoRecordID`
  undoes it; if an Undo already put it back, or nothing moved, `movedTo` is nil. New copy in design §5.3's form
  (lead "Not saved:"): "the screenshot changed while it was analyzed. It was renamed to “X” [and moved to Receipts],
  but its description and tags were not updated." with an Undo button (`SearchStatusLineAction.undo(recordID)`,
  `undoFromStatusLine` / `finishUndoFromStatusLine`: "Undone. The file is back as “…”." or "Could not undo: …."),
  else "… Nothing was updated. Analyze again to try once more." with no button. Hidden panel: "Analysis not saved"
  rename toast with that subline and Undo, or an error toast "Not saved: …". Tests (`ReanalyzeTests`):
  `testASecondConflictAfterARenameIsNotSavedAndCanBeUndone`, `testASecondConflictWithoutAMoveIsNotSavedWithNothingToUndo`;
  `SearchAnalyzeAgainTests` `testNotSaved…`, `testAFailedUndoFromANotSavedLineSaysWhy`;
  `AnalyzedAgainToastTests.testNotSavedToastsSayTheFileIsThereAndOfferUndoWhenItMoved`.
- 2026-11-28 (PR #45 review fix 3): **the row follows reanalyze's own move in one conditional write.**
  `ScreenshotIndex.updatePath(id:from:to:)` checks the row id and old path and moves it in one transaction, replacing
  the `lookup` + `updatePath` pair. Test: `ScreenshotIndexTests.testUpdatePathByIDMovesOnlyThatRowAndOnlyFromThatPath`.
- 2026-11-28 (PR #45 review fix 4): **a press right after a result is not "stopped before it finished".**
  `ProcessingQueue.enqueue` now returns false (discardable) when it ignored the job because the same job was still
  running; `FileActions.analyzeAgain` then calls `AnalyzeAgainTracker.notEnqueued`, which takes the press back (no
  job, no failure line; the user can press again). `enqueued` no longer forgets a finished job that the queue still
  lists, so those stale updates are ignored until one drops it; the queue publishes that drop before it lists the new
  job. Tests: `SearchAnalyzeAgainTests.testAPressRightAfterAResultIsNotReportedAsStopped` (fails with the old
  `enqueued`), `ProcessingQueueTests` (the return value).
- 2026-11-28 (PR #45 review fix 5): **✦ follows Settings while the panel is open.** `SearchPanelController`
  observes `resultActions.analyzeAgainAvailability()` with `withObservationTracking` (it reads the coordinator's
  observable `settings` and `readiness`) while the panel is shown, as `StatusItemController` does for the icon.
  App-only; real-Mac check below.
- 2026-11-28 (ticket 09): **Analyze Again asks first: the consent card.** Replaces 08's interim "needs a model" branch
  for a destination that is set up but not allowed. `AnalyzeAgainAvailability(settings:readiness:generation:)` gains
  `.asksFirst(AnalyzeAgainConsent)` (Settings' `BackendGate.consentRequest(for:)` plus `UserUploadRequests.generation`,
  both read at the press), `.endpointUnidentified` and `.noIndex(reason:)`; `.unavailable(reason:)` now means "not set
  up" only. A press opens `SearchWindowState.consentCard` over the preview (design §6): title = the prompt plus a
  period, the design's message (American spelling), Cancel and **Allow** (brand primary), `hand.raised.fill` in
  orange; no status line while asking, ✦ drawn pressed. Nothing is queued or sent before Allow.
- 2026-11-28 (ticket 09): **Allow grants only what was asked, through Settings' path.** `allowConsent(current:)`
  compares the availability read at the Allow click with the captured one: same `ConsentRequest` AND same generation
  (so any backend, endpoint, OpenRouter model or grant change counts, even X → Y → X), and still `.asksFirst` (so a
  backend that is no longer set up, or a destination allowed in Settings meanwhile, counts too). Only then does the app
  call `AppCoordinator.allowUploads` (Settings' confirmation path, `BackendGate.granting`: grant time now, rounded up,
  so new screenshots are covered too), and then `FileActions.analyzeAgain`, which issues the request with the
  generation after that grant (the grant change ran `invalidateAll()`). Otherwise nothing is granted and the row says
  "**The destination changed. Analyze again.**" (`analyzeAgainDropped`); the same line if the request can't be issued
  after the grant. A queued job whose request is invalidated is 08's `.skipped(.awaitingConsent)` line, unchanged.
  `UploadConsent.decide` is unchanged and still the only decider; no path enqueues without a `UserUploadRequest`
  from `request(forSelectedIn:madeIn:)`. Tests: `SearchConsentCardTests` (11), app `SearchConsentAppTests` (4).
- 2026-11-28 (ticket 09): **what counts as Cancel.** Cancel, Esc, a click anywhere outside the card (a transparent
  layer over the whole panel, so that click doesn't also select a row or press a chip), a selection change (including
  a refresh that drops the row; one that keeps it keeps the card), a failed search and hiding the panel. Cancel leaves
  no status line. Esc order: card → editor → picker → clear → close (`EscapeOutcome.cancelledConsent`). Opening the
  card closes an open picker or editor, so only one of the three is open.
- 2026-11-28 (ticket 09): **keys and focus.** The card is SwiftUI inside the panel, never a window, so the panel stays
  key and Shotkeeper is never activated. While it is open, `SearchPanelController` sends every key-down to
  `SearchWindowState.consentCardKey` before the usual table: ↩ (and keypad Enter) = Allow wherever the focus is, Esc =
  Cancel, Tab/Shift-Tab pass to AppKit (Full Keyboard Access: Cancel → Allow), Space passes only when a button has
  the focus, and everything else, typing and ⌘ keys included (⌘V, ⌘Z, ⇧⌘E), is consumed and ignored, so the query
  can't change under the question. Quick Look's own key handler routes ↩/Esc to the card too. VoiceOver: "<title>
  Allow or Cancel." when it opens; "Waiting to analyze" after Allow; the drop line's text when dropped.
- 2026-11-28 (ticket 09): **not available, as built.** Not set up: "**Analyze Again needs a model:** <gate reason>."
  with Fix Settings… (08's line). Unidentified endpoint: "**Analyze Again is off:** the custom endpoint's address is
  incomplete, so it can't be allowed. Check the URL in Settings › Model." with Fix Settings…; never asked. No index:
  new copy "**Analyze Again is off:** the index is not open." with no button (Settings can't fix it; 08 said "needs a
  model" here). All three draw ✦ disabled but clickable; a click or ⇧⌘E shows the line, ⇧⌘E beeps.
- 2026-11-28 (ticket 09): **spec departures 1–2, as implemented.** (1) The card's title is Settings' question word for
  word (`ConsentRequest.prompt` + "."), but its message is new: "Allow it to analyze this screenshot now. Shotkeeper
  then also sends each new screenshot there to name it. Older screenshots are sent only when you ask." The spec says
  "the same question Settings asks"; the title is that question, and the message says what happens to this
  screenshot, which Settings' message doesn't. (2) A disabled Analyze Again also explains itself in the status line on
  click or ⇧⌘E, not only in its tooltip (all three "not available" lines above). Small additions: the ✦ VoiceOver hint
  ends ". Asks first" while the destination isn't allowed; the card buttons' tooltips name their keys.
- 2026-11-28 (PR #47 review): **nothing behind the card acts.** With Full Keyboard Access, Space reached controls
  behind the card: Tab to ✎, Space opened the editor, and ↩ meant as Save was Allow. Core now ignores them while
  `consentCard` is set: `beginEditing()` returns false, `toggleDatePicker()` does nothing, `toggleSourcePicker()`
  returns false, `useSuggestedName(_:)` and `undoFromStatusLine(_:)` return nil, and `fixSettingsFromStatusLine` is
  false. The app disables everything behind the card except the search field (`SearchView.isAskingConsent`: the
  clear button, the chip row and pills, the list and the preview), so Tab cycles the field, Cancel and Allow, and the
  field takes the focus back when the card closes. ✦ keeps its pressed look under the disabled preview
  (`PanelIconButtonStyle`: `looksPressed` draws enabled).
- 2026-11-28 (PR #47 review): **an incomplete custom endpoint URL.** `BackendGate.readiness` checks the URL before
  consent, so a typed URL with no identity ("gpu-box.lan:8080", "ftp://…") reads `.notConfigured("Custom endpoint URL
  is not set")`, never `.needsConsent`; the gate is right to say so first (nothing can be processed either). So
  `AnalyzeAgainAvailability` maps "not ready, custom endpoint selected, a URL entered, no identity" to
  `.endpointUnidentified`, and design §5.3's "Analyze Again is off: the custom endpoint's address is incomplete…"
  line now shows for it. No URL at all keeps "Analyze Again needs a model: Custom endpoint URL is not set." Tests
  build these from real settings through `BackendGate.readiness` (`testTheCustomEndpointURLThroughTheGate`, app
  `testAnIncompleteEndpointURLIsOffAndExplainsItself`).
- 2026-11-28 (PR #47 review): **keys while an input method composes.** `SearchPanel` skips its key handlers while
  the field has marked text; with the card open it no longer does (`takesKeysWhileComposing`), so ↩ is Allow, Esc is
  Cancel and typing goes nowhere even if a composition was open when ✦ was clicked.
- 2026-11-28 (re-check of PR #47, superseding "↩ is Allow" above while composing): ↩ while the field has marked text is
  ignored, not Allow, because it is meant to commit the composition (CODING_STANDARDS #2). Esc still cancels the card,
  and a click or Space on Allow still grants (`consentCardKey(isComposing:)`, `testReturnWhileComposingIsNotAllow`).
- 2026-11-28 (PR #47 review): **app tests run the real Allow path.** `SearchConsentAppTests` call
  `FileActions.analyzeAgain` (processor and queue checks, readiness, the request, `analyzeAgainEnqueued`, the tracker,
  `analyzeAgainJobsChanged`) through a `RecordingHost` that forwards everything to the coordinator except the queue,
  whose handler records the job and its request instead of analyzing (no network).

- 2026-11-28 (`a40f0ee`, ticket 10): **main merged into `t3/wave2`** (auto-update PR 44, PR 46's `test-await-loop`
  lint). Conflicts kept both sides: the menu has Stop Sorting and Check for Updates… (`MenuViewState.sortingLeft` and
  `canCheckForUpdates`, `MenuRowID.stopSorting` and `.checkForUpdates`), the snapshot fixture `Fixtures.menu` takes
  both, and the coordinator's map lists `fileActions.sorting`, Analyze Again and `updates`. Wave 2's six bare `for
  await` loops in `Tests/` read through `collectOrFail` now (`ScreenshotProcessorSubfolderTests` ×3,
  `ReanalyzeTests`, `ProcessingQueueTests.waitForJobStates` and `testJobStateUpdatesStreamEachChange`);
  `testCancellingTheIteratingTaskUnsubscribes` takes wave 3's resolution (`d79d861`). Migrations: main has 1–3, wave 2's
  `title_source` is 4, and `shippedColumns` runs 1, 2, 3, 4.
- 2026-11-28 (`6441392`, ticket 10): **American spelling.** `git grep -i analyse` over `Sources App Tests
  CODING_STANDARDS.md docs/core-api.md` found 26 "analysed" in wave 1's text-reading comments and test names (on main),
  none in wave 2 code; all now "analyzed". This settles design §12's open point: the UI says "Analyze Again" /
  "Analyzed again" (tickets 08 and 09 already said "with 'Analyze'"), matching the older "The test image was analyzed."
- 2026-11-28 (ticket 10): **CHANGELOG `## 0.3.0 (unreleased)`.** `ReleasePlan`'s `Changelog.section` takes the first
  word after `## ` as the version and never reads the date, and CI's step takes `awk '/^## [0-9]/ { print $2 }'`, so
  the heading passes CI's release-plan step (tag `v0.3.0`, `--previous none`) and its rehearsal. Before tagging
  v0.3.0, replace "(unreleased)" with the date: the release would not fail, but the heading would stay wrong in the
  file. Wave 3 adds its own lines to this section.
- 2026-11-28 (ticket 10): **deviation (CODING_STANDARDS #7): the real-Mac pass is not run.** Parag chose on
  2026-11-28 to "just release" 0.3.0 and report problems as feedback, so there is no manual QA before the merge. The
  checks from tickets 04–09 and ticket 10's migration check are collected below under "Real-Mac checks", marked not
  run. They are covered by user feedback after 0.3.0. The CI snapshots (light and dark) and the app tests are the only
  macOS evidence until then.
- 2026-11-28 (ticket 10, follow-up, not fixed): `SearchEditNameAppTests.testAnalyzeAgainBeepsUntilItExists` and its
  comment date from ticket 07 ("beeps until ticket 08 performs it"). It still passes because the test harness has no
  usable backend, so ⇧⌘E beeps as "not available". It should be renamed for what it checks now. Left alone here
  because it is an app-only change that needs another `macos-app` run.

- 2026-11-28 (PR 48 final review, `31a4c8e`): **Analyze Again refuses while paused (story 50).** Before, the press
  never checked Pause: the queue held the job and sent it after the Pause ended, with no second click; core's
  refusal only covered a run inside the window. Now:
  - At the press: core `AnalyzeAgainAvailability.paused(until:)` comes first, whatever the backend, from the queue's
    status (either Pause in the menu, timed or until resumed) or the settings' pause window (set at the click, before
    the queue's status arrives). The line is design §5.3's "Refused, paused" ("Not analyzed: Shotkeeper is paused
    until 3:42 PM. Resume from the menu bar first.", "is paused." with no end time); ✦ stays enabled, as that row
    says. Allow on a consent card opened before the Pause grants nothing and shows the same line.
  - A job already waiting when the Pause starts: the spec says "refuse while Shotkeeper is paused" and decision 12
    "refuses while paused", nothing about held jobs. Read as: a job that has not been sent when the Pause starts is
    refused then, not sent after the Pause ends (Pause means "send nothing now", and sending later without a new
    click is the surprise story 47 rules out for destination changes). `ProcessingQueue.pause(until:)` drops
    `.reanalyze` jobs (`QueueJobEnd.droppedByPause`): waiting ones at once, one asked for while paused at once, a
    running one before its next attempt (an attempt being sent finishes; it can't be called back). `.process` jobs
    are held as before. The drop is reported in the same stream as the job states (`jobUpdates()`,
    `QueueJobUpdate.ended`), so the tracker never sees the job vanish first and call it a failure; it reports
    `.refused(.paused)`, shown as the line above (panel) or the error toast (panel hidden).
- 2026-11-28 (PR 48 final review): **the menu's Undo is off while a sort runs.** It enabled from `canUndo` alone, so
  mid-run ⌘Z undid the files moved so far while the run went on. Spec: "one Undo All"; design §4 shows only Stop
  Sorting meanwhile. `MenuViewState.canUndo` is false while `sorting.progress != nil` (the row is drawn disabled and
  ⌘Z skips it), and `FileActions.undoLast()` does nothing then. Chosen over "Undo stops the run first": that would be
  a second, partial Undo Sort the design doesn't have.
- 2026-11-28 (PR 48 final review): **`place` reverts a move it can't record.** It kept the move with a note, unlike
  `rename` and `sortOne`, and Analyze Again places through it. Now an undo record that can't be written moves the
  file back (no-replace) and counts as failed (note "kept name: undo record not written (…)"; Analyze Again reports
  `.renameFailed` and keeps the row's title). Only if the move back fails too does the file stay where it went,
  noted "undo record not written (…)", with the row following it. The rule "every move has an undo record or is
  reverted" holds in `process`, `reanalyze`, `rename` and Sort Existing.
- 2026-11-28 (PR 48 final review): **`SortReport.rowsNotUpdated` removed.** It was never shown or tested, and there
  is nothing for the user to do about it (the row was checked just before the move; a concurrent Analyze Again's
  conditional write follows the file). A sort failure whose move back also failed now names where the file is
  (`finalURL`), not where it was.
- 2026-11-28 (PR 48 final review): **subfolder rule Off: Analyze Again doesn't move a file out of a subfolder.** The
  spec conflicts: step 8 applies "the pipeline's move rule with today's settings" (organized folder root), while
  "Out of Scope" says nothing moves screenshots back out of subfolders when sorting is turned off, other than Undo.
  Safer reading: with the rule Off, a file anywhere inside the organized folder is renamed in place
  (`reanalysisDestination`). Files outside it still move into the organized folder as before. A watched folder
  inside the organized folder counts as inside, so its files also stay (Analyze Again doesn't know the watched
  folder); that is the no-move side.
- 2026-11-28 (PR 48 final review): **Sort Existing skips a watched folder inside the organized folder.** The path
  prefix filter took any `done` row below the organized folder, so with the watched folder inside it, files
  processed there (moving off, or a failed move) would be sorted out of it, against "Out of Scope". Now
  `sortPlan(settings:watchedFolder:)` (the app passes `FolderCapture.folderToWatch`) leaves out rows at any depth
  inside the watched folder when it lies inside the organized folder. When the two are the same folder, every file
  counts as the organized folder's (they can't be told apart).

## Spec stories against the code (ticket 10, 2026-11-28)
Each story of `../specs/subfolders-and-retitle-2026-11.md` and the test or code that meets it (core tests unless
marked "app"). A dated deviation is named where one applies. VoiceOver, focus and Finder behaviour are only checked
through the strings and states in tests; the real-Mac pass is open (deviation above).

Subfolders: setting and rule
1. `ScreenshotProcessorSubfolderTests.testByTypeMovesIntoTheTypeFolderAndReportsIt`.
2. `SubfolderRuleTests.testByTypeUsesFixedPluralFolderNames`, `ScreenshotProcessorSubfolderTests.testEachRuleRoutesEachType`.
3. `SubfolderRuleTests.testBySourceNamesANewFolderFromTheSpelling`; folder named from the index's display name
   (decision above, ticket 04).
4. `testEachRuleRoutesEachType` (`.byTypeThenSource`).
5. `SettingsTests.testSubfolderRuleIsOffByDefaultAndAnUnknownStoredValueIsOff`.
6. `SettingsView.swift` shows the section only while `moveEnabled` is on; snapshots `settings-general-subfolders-*`.
7. `SubfolderRuleTests.testExamplePerRule`, `testExampleFollowsTheFilenameStyle`. The example uses the design's
   breadcrumb ("Screenshots › Receipts › …") rather than the spec's slash form.
8. `testByTypeUsesFixedPluralFolderNames`.
9. `testEachRuleRoutesEachType` (`.other` → "Other").
10. `SubfolderRuleTests.testAnUnknownSourceGoesToOtherOrStaysInTheTypeFolder`, `testTheNonAnswerListIsFixed`.
11. `ScreenshotProcessorSubfolderTests.testAnExistingFolderIsReusedBySourceKeyAndInAnyLetterCase` (`SourceKey`).
12. `SubfolderRuleTests.testATypeFolderIsReusedInAnyLetterCase`, `testAnExistingFolderWithTheSameSourceKeyIsReused`.
13. `SubfolderRuleTests.testSlashesAndColonsBecomeADash`, `testLeadingDotsAndWwwAreDropped`,
    `testPathTraversalNeverLeavesTheFolder`, `testHostileSourcesRouteInsideTheOrganizedFolder`.
14. `ScreenshotProcessorSubfolderTests.testAKeptNameIsStillSorted`.
15. `testAFileNamedLikeTheSubfolderSendsTheScreenshotToTheOrganizedFolder`,
    `testWhenTheOrganizedFolderFailsTooTheFileKeepsItsNameAndPlace`.

Subfolders: safety and undo
16. `testAClashInASubfolderGetsANumberAndReplacesNothing` (moves through `FileOrganizer`; lint `file-op`).
17–18. `testUndoPutsASortedFileBackAndLeavesTheEmptySubfolder`.
19. app `ExistingScreenshotScannerTests.testScreenshotsInSubfoldersAreNotFound`,
    `FolderWatcherTests.testEmitsRenamedScreenshotAndIgnoresHiddenAndNested`.

Subfolders: existing screenshots
20. By construction: only new screenshots and the Sort Existing run move files; a rule change starts nothing. Settings
    says "Screenshots already there stay where they are." (snapshots).
21. app `SortExistingAppTests.testCountSortThenUndoSortFromTheMenu`.
22. `SortExistingTests.testThePlanMovesFilesNotInTheirRuleFolderAndCountsTheOthers`,
    `SortTextTests.testTheSortAlertNamesTheRuleAndTheCounts`, `testTheThreeNothingToSortAnswers`.
23. The plan reads stored `content_type` / `source_app_or_site`; the sort path has no analyzer
    (`ScreenshotProcessor+Sort.swift`).
24. `SortExistingTests.testAFileThatVanishesOrIsRenamedDuringTheRunIsSkippedNotFailed` and the plan's "missing" count.
25. `!row.restoredByUndo` in the plan and the run (`ScreenshotProcessor+Sort.swift`);
    `testUndoAllPutsEachFileBackAtItsOldOrganizedPathAndTheNextPlanSkipsThem`.
26. `testSortMovesEachFileWithItsNameUnchangedAndOneUndoRecordInOneBatch`.
27. `SortTextTests.testAFinishedSortShowsSortedWithViewInSearchAndUndoAll`, `testUndoAllOfAThousandSortedFiles`
    (deviation above: not fed through `ToastBatcher.beginRun`).
28. `testStopEndsTheRunBetweenFilesAndLeavesTheRestWhereTheyAre`, app `testTheMenuShowsTheRunAndStopSorting`.
29. Each move publishes `.updated` (`testTheMoveIsPublishedOnTheChangeFeed`; `docs/core-api.md` change feed).

Rename by hand from the search window
30. app `SearchEditNameAppTests.testCommandEThenReturnRenamesTheFileKeepsItSelectedAndTheMenuCanUndoIt`.
31. `SearchKeyMapTests.testCommandEEditsTheNameOnEveryLayout`.
32. `SearchNameEditorTests.testBeginEditingStartsWithTheSelectedFilesNameWithoutItsExtension`.
33–34. `testEscapeCancelsTheEditFirstThenTheWaveOneOrder`, app `testEscapeWhileEditingCancelsOnlyTheEdit`.
35. app `testWhileEditingOnlyReturnAndEscapeArePanelKeys`.
36. `ScreenshotProcessorSubfolderTests.testARenameByHandOntoATakenNameReportsTheTakenName`, app
    `testATakenNameGetsANumberAndAStatusLine` (the processor's `rename` sanitizes and applies the filename style).
37. `testAnUnusableNameKeepsTheEditorOpenWithTheMessage`, app `testAnUnusableNameKeepsTheEditorOpenAndIsAnnounced`.
38. `testAMissingFileClosesTheEditor`, app `testAFileMovedAwayClosesTheEditorWithTheMissingFilePill`.
39. `testASuccessfulRenameClosesTheEditorAndKeepsTheRowSelectedAfterTheRefresh`.
40. `ScreenshotProcessorSubfolderTests.testARenameByHandKeepsASortedFileInItsSubfolder` ("Undo: <title>"),
    app `testCommandEThenReturnRenamesTheFileKeepsItSelectedAndTheMenuCanUndoIt`.
41. `testHideSearchChipFilterOrSelectionChangeCancelsTheEdit`, app `testHidingThePanelCancelsTheEdit`.

Analyze Again
42. `ReanalyzeTests.testAnalyzingAgainUpdatesTheRowAndRenamesTheFile`.
43. ⇧⌘E: `SearchKeyMapTests.testShiftCommandEAnalyzesAgainOnEveryLayout`.
44. `SearchAnalyzeAgainTests.testAPressWithTheDestinationAllowedQueuesTheRowOnce`.
45. `ReanalyzeTests.testAFileTakenBeforeTheGrantIsAnalyzedAgainOnlyWithARequestForThatTarget`.
46. `SearchConsentCardTests.testAPressWithoutAGrantOpensTheCardAndSendsNothing`,
    `testTheCardNamesTheDestinationLikeSettings`. Deviation: spec departure 1 (ticket 09 line above), the message is new.
47. `testAllowAfterASettingsChangeGrantsNothingAndSaysTheDestinationChanged`, `testAnEndpointChangeWhileAskingIsDropped`,
    `UploadConsentTests.testAnInvalidatedUserRequestCountsAsNone`, app
    `SetupModelTests.testUserUploadRequestsAreInvalidatedWhenTheDestinationChanges`.
48. `SearchAnalyzeAgainTests.testAvailabilityComesFromTheGate` (local is ready without consent),
    `testTheButtonsTooltipsAndHints` ("…on this Mac").
49–50. `ReanalyzeTests.testMissingExcludedAndPausedAreRefusedWithoutAnUpload`, `testRefusalsSayWhyAndChangeNothing`;
  50 at the press and in the queue (PR 48 final review): `SearchAnalyzeAgainTests.testAPressWhilePausedRefuses…`,
  `testAvailabilityIsPausedWhileShotkeeperIsPaused`, `testTheTrackerReportsAJobDroppedByAPauseAsRefusedPaused`,
  `ProcessingQueueTests.testAPauseDropsWaitingReanalyzeJobsAndHoldsProcessJobs` and four more,
  `CoordinatorTests.testAnalyzeAgainIsRefusedWhilePausedAndAJobDroppedByAPauseSaysSo`.
51. `testQueueStatesShowOnTheLineAndTheRowAndAreAnnounced`, `ProcessingQueueTests.testJobStatesReportTheHoldReason`.
52. `ProcessingQueueTests.testAFrontJobBehindFiftyWaitingJobsRunsNextAndStillTakesAToken`.
53. `testAnalyzingAgainUpdatesTheRowAndRenamesTheFile`, `testAReanalysisIsPublishedAsAnUpdate`.
54. `testAnalyzeAgainAppliesTodaysMoveSettings`, `testNoTitleKeepsTheOldTitleAndRenameOffKeepsTheName`.
55. `testLowConfidenceKeepsTheCurrentNameAndTheOldTitle`, `testARenameFailureKeepsTheNameAndTheOldTitle`.
56. `testAnalyzeAgainMovesToTheNewTypesFolder`, `testAUserNamedFileKeepsItsNameButMoves`.
57–58. `testAUserTypedNameIsKeptAndTheModelsTitleIsSuggested`, `SearchAnalyzeAgainTests.testKeptYourNameOffersUseThisNameOnASecondLine`,
    `testUseThisNameWorksWithoutTheEditor`. No "Named by you" mark (spec departure 5).
59. `testARowRestoredWithUndoIsUpdatedInTheIndexOnly`.
60. `testAFailedAnalysisLeavesTheRowIdentical`.
61. `testFailuresSayWhyAndOfferFixSettingsOnlyWhenItApplies`, `testRefusalsSayWhyAndChangeNothing`,
    `testADroppedRequestSaysTheDestinationChanged`; spec departure 2 (reason line on click or ⇧⌘E).
62. `testTheRenameAndMoveAreUndoable`.
63. `ProcessingQueueTests.testASecondReanalyzeOfAQueuedRowDoesNothing`, `testASecondReanalyzeOfARunningRowDoesNothing`.
64. `testTheAnalyzerRequestCarriesNoRecognizedText`.
65. Announcement strings: `testRenamedTurnsTheTitleOverAndAnnouncesTheNewName`, `testQueueStatesShowOnTheLineAndTheRowAndAreAnnounced`,
    app `testAnUnusableNameKeepsTheEditorOpenAndIsAnnounced`, `ToastTests.testSortedLabelAndVoiceOver`. VoiceOver itself
    is a real-Mac check (not run).

## Design §12 departures, as implemented (ticket 10, 2026-11-28)
Against the polish spec: (1) ✎ and ✦ icon buttons on the preview title, four-button row unchanged
(`UI/SearchTitleViews.swift`; every `search-analyze-*` snapshot). (2) The status line and the "✓ Renamed" pill
(`Search/SearchStatusLine.swift`; `search-analyze-renamed`). (3) The name editor takes the focus from the field and
gives it back (ticket 07 lines; real-Mac check). (4) Esc order card → editor → wave 1
(`SearchConsentCardTests.testEscapeOrderStartsWithTheCard`, `testEscapeCancelsTheEditFirstThenTheWaveOneOrder`).
(5) "Sorted into Receipts" label and "Moved back" (`ToastTests.testASortedScreenshotSaysWhereItWent`,
`SortTextTests.testUndoingOneSortMoveSaysMovedBack`; `toast-sorted`, `toast-moved-back`). (6) Analyze Again result
toasts ignore the rename-toast setting (`ToastTests.testAnalyzedAgainToastsShowEvenWithRenameToastsOff`). (7) "Undo
Move: <title>", "Sorting into subfolders: N left" and Stop Sorting (`SortTextTests.testAMoveOnlyRecordReadsUndoMove`,
`testProgressAndTheMenuWhileSorting`; `menu-sorting`, `menu-undo-move`). (8) Folder value "Screenshots › Receipts"
(`testTheFolderLineShowsThePathInsideTheOrganizedFolder`). (9) The subfolder picker, example, note and Sort Existing
row in Settings › General (`UI/SettingsSubfolderSection.swift`; `settings-general-subfolders-*`). (10) Use This Name
and Fix Settings… have no key (keyboard deviation, tickets 07 and 08 above).
Against the wave 1 design: (1) Full Keyboard Access order gains ✎, ✦ and the status line button (real-Mac check).
(2) Esc order gains the card and the editor (as polish 4). (3) ⌘E and ⇧⌘E are ignored while a picker is open (app
`testEditNameIsIgnoredWhileAPickerIsOpen`, `testTheEditorAndAPickerAreNeverOpenTogether`).
Against the wave 2 spec: (1)–(2) as recorded for ticket 09 above. (3) The toast label "Sorted into Receipts" (as
polish 5). (4) Sort progress and Stop Sorting in the menu (app `testTheMenuShowsTheRunAndStopSorting`). (5) No "Named
by you" mark; the ✦ tooltip says "…Your name is kept." (`testTheButtonsTooltipsAndHints`). (6) "Undo Move: <title>"
(as polish 7).
Open point (spelling): settled as "Analyze" (American), see the ticket 10 line above.

## CI snapshots (ticket 10, 2026-11-28)
All 33 names from tickets 04, 05, 07, 08 and 09 are rendered in `App/ShotkeeperAppTests` and were present, light and
dark (66 PNGs), in the `Shotkeeper-ui-snapshots` artifact of PR #47's green run 46188048285 (head `3fc7f37`, the last
wave 2 head before this merge): 04 `settings-general-subfolders-off`, `-by-type`, `-by-app`, `-two-level`,
`-folder-missing`, `toast-sorted`; 05 `settings-general-subfolders-sorting`, `sort-confirm`, `sort-nothing`,
`toast-sort-batch`, `toast-sort-stopped`, `toast-moved-back`, `menu-sorting`, `menu-undo-move`; 07 `search-edit-name`,
`-error`, `-clash`; 08 `search-analyze-waiting`, `-analyzing`, `-held`, `-renamed`, `-kept-your-name`,
`-kept-restored`, `-excluded`, `-paused`, `-failed`, `search-row-indicators`, `toast-analyzed-again`,
`toast-analyzed-kept-your-name`; 09 `search-consent`, `search-consent-custom-endpoint`, `search-analyze-dropped`,
`search-analyze-unavailable`. Looked at (sample, both modes): `settings-general-subfolders-two-level-dark`,
`search-analyze-kept-your-name-light`, `search-consent-dark`, `toast-sort-batch-light`, which match the design. The menu
snapshots change with this merge (Check for Updates… row); the integration PR's own `macos-app` run renders them.

## Real-Mac checks (tickets 04–10): not run; covered by user feedback after 0.3.0
Deviation recorded above (2026-11-28, Parag: "just release"). Nothing below was run on a real Mac before the merge.

### Ticket 04 real-Mac checks
- Finder shows the subfolders after a few real screenshots (by type, then two-level).
- An existing "slack" folder is reused for "Slack" on APFS.
- Undo from the toast and from the menu puts the file back and leaves the empty folder.
- The Settings page doesn't jump when the picker changes.
- (added 2026-11-28, PR #30 review) An organized folder in Documents or Desktop without privacy access shows the
  Settings warning, and a screenshot falls back to the organized folder itself.

### Ticket 05 real-Mac checks
- The sheet alert over the Settings window; the progress row and Stop.
- Stop Sorting from the menu with Settings closed.
- Finder after a real sort of a few hundred files; Undo All of that sort and the "Moved back" toast.
- View in Search opens the batch.

### Ticket 07 real-Mac checks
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

### Ticket 08 real-Mac checks
- A live Analyze Again on Clairic and on the local model; it jumps a running Process Existing batch.
- Offline: "Waiting to analyze: you're offline…", then it resumes and finishes. Needs attention: Fix Settings… opens
  Settings › Model.
- The turn-over animation and Reduce Motion; the 45% dim while analyzing; the row's spinner and clock (warning color
  when held).
- Hide the panel while it runs: the toast shows ("Analyzed again", or Kept your name with Use This Name) even with
  "Show a toast after each rename" off. Edit name in that toast uses the toast's editor.
- ⌘Z undoes an Analyze Again rename ("Undo: <title>"); "Undo Move: <title>" for a move with the name kept.
- VoiceOver: "Waiting to analyze", "Analyzing", "Analyzed again. Renamed to …", "Analyzed again. Kept your name.
  Suggested name: …"; ", waiting to analyze" / ", analyzing" on the row; the ✦ hint names the destination.
- A click on the not-available ✦ shows the reason line (a disabled-looking but clickable button).
- (added 2026-11-28, PR #45 review) With the panel open and ✦ unavailable, Fix Settings… → enter the token or allow
  the destination: the ✦ tooltip and look change without closing the panel.
- (added 2026-11-28, PR #45 review) The not-saved line's Undo (hard to trigger: two writes to the row while the
  analysis is written) puts the file back and the line says "Undone."; the menu's Undo lists that rename meanwhile.

### Ticket 09 real-Mac checks
- The card never activates Shotkeeper (the frontmost app stays frontmost) and the panel doesn't hide while it is open
  or after Allow.
- ↩ and Esc reach the card with the search field focused; typing, ⌘V and ⌘Z change nothing; a click outside it
  cancels without selecting the row clicked.
- Full Keyboard Access: Tab from the search field reaches Cancel, then Allow, then the field again, never a control
  behind the card (they are disabled while it is open; PR #47 review), and Space presses the focused button. The
  field has the focus again after the card closes.
- ⌘Q and ⌘W are swallowed while the card is open (the app doesn't quit, the panel doesn't close); so is every other ⌘
  key. (added 2026-11-28, PR #47 review)
- With a Japanese or Chinese input method composing in the field, click ✦: ↩ does nothing (no grant), Esc is Cancel,
  and the composition doesn't reach the query. (↩ changed 2026-11-28, re-check of PR #47) (added 2026-11-28, PR #47 review)
- The controls behind the card look as before apart from ✎ (dimmed, under the dimmed preview); ✦ still looks pressed.
- Allow, then a live analysis on a fresh Cloudflare grant; Settings › Model then shows Cloudflare allowed.
- Switching the backend in Settings while the card is open, then Allow: "The destination changed. Analyze again." and
  no grant. Switching while a job waits gives the same line.
- VoiceOver reads "Screenshots will be sent to <destination>. Allow or Cancel." when the card opens.
- The dim (30% light, 40% dark) and the card's opaque background over a busy screenshot, in both modes.

### Ticket 10 real-Mac check
- Migration 4 on a real index from 0.2.0: every row kept, and names fixed earlier with the toast's Edit name now count
  as "your name" (`title_source = 'user'`, so Analyze Again keeps them).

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
- 2026-11-28 (ticket 05): `SCRATCH=.build/linux-w2-05 scripts/test-linux.sh` green, 716 tests; `scripts/lint.sh` ok, no
  new `lint-allow` (every move in `FileOrganizer`). Mutation checks, each restored afterwards: dropping the
  cancellation check fails the Stop test; dropping the row re-check fails the vanish test; dropping the move-back
  fails the undo-record test; the per-record undo took 25 s against the 10 s backstop. The app compiles only in CI:
  the `macos-app` job and the eight new snapshots are pending. Real-Mac checks (sheet alert over Settings, progress
  row and Stop, Stop Sorting with Settings closed, Finder after a few hundred files, Undo All and "Moved back", View
  in Search) are open for ticket 10.
- 2026-11-28 (review of PR #41, after merging `t3/wave2` with wave 1 from `main`; no conflicts):
  `SCRATCH=.build/linux-w2-05f scripts/test-linux.sh` green, 726 tests; `scripts/lint.sh` ok, no new `lint-allow`.
  Mutation checks, each restored afterwards: skipping reanalyze's re-read before writing fails both "between" race
  tests (two rows, one without a file). The analyzer-hook race test passes either way, because the read after the
  analysis already covers it. Deciding "Moved back" by names only fails the clash test. A throwing final flush fails
  both flush tests. The `macos-app` CI job (new app test `testASortShowsItsToastsWithRenameToastsOff`) is pending.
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
- 2026-11-28 (ticket 07, merged `t3/wave2` with PR #41, ticket 05): conflicts only in `docs/core-api.md` (the
  `FileActions` row keeps 05's menu Undo and 07's `FileActions+Retitle.swift`) and this page (both tickets' lines
  kept, 05's first); no code changes. `SCRATCH=.build/linux-w2-07-merge scripts/test-linux.sh` green, 752 tests;
  `scripts/lint.sh` ok. A sort that moves the row open in the name editor: the change feed gives the row its new path
  and Save renames it there; a Save before that refresh lands reports the file is no longer there. An Edit name during
  a sort makes the sort skip that file as missing.
- 2026-11-28 (ticket 08): `SCRATCH=.build/linux-w2-08 scripts/test-linux.sh` green, 786 tests; `scripts/lint.sh` ok, no
  new `lint-allow`. Mutation check, restored afterwards: dropping `saveAnalyzedAgain`'s condition fails
  `testAnUndoOfThisRunsRenameDuringTheWriteStepIsRespected`, `testATitleWriteDuringTheWriteStepIsNotOverwritten` and
  the PR #41 test `testASortBetweenTheRowReadAndThePlaceLeavesOneRowPerFile`. Changed test:
  `testAReanalysisIsPublishedAsAnUpdate` now expects one `.updated`, not two (the move and the analysis are one write).
  It hung at first, because it waited for a second change that never comes. The app code, the 12 new snapshots
  and `SearchEditNameAppTests` (now calling `renameFromSearch(rowID:to:)`) compile only in CI (`macos-app`, pending).
- 2026-11-28 (ticket 08, PR #45 review fixes): `SCRATCH=.build/linux-w2-08-fix scripts/test-linux.sh` green, 794
  tests; `scripts/lint.sh` ok, no new `lint-allow`. Mutation check, restored afterwards: `enqueued` forgetting the
  finished job again fails `testAPressRightAfterAResultIsNotReportedAsStopped` (4 assertions). The app changes (Undo
  on the line, `analyzeAgainNotEnqueued`, the availability observation) compile only in CI (`macos-app`, pending).
- 2026-11-28 (ticket 09): `SCRATCH=.build/linux-w2-09 scripts/test-linux.sh` green, 805 tests; `scripts/lint.sh` ok,
  no new `lint-allow`. Mutation check, restored afterwards: comparing only the `ConsentRequest` in `allowConsent`
  (not the generation) fails `testAllowAfterASettingsChangeGrantsNothingAndSaysTheDestinationChanged` (X → Y → X).
  The app code, `SearchConsentAppTests` and the four new snapshots (`search-consent`,
  `search-consent-custom-endpoint`, `search-analyze-dropped`, `search-analyze-unavailable`) compile only in CI
  (`macos-app`, pending).
- 2026-11-28 (PR #47 review fixes): `SCRATCH=.build/linux-w2-09-fix scripts/test-linux.sh` green, 809 tests;
  `scripts/lint.sh` ok, no new `lint-allow`. Mutation check, restored afterwards: dropping the `consentCard` guard
  from `beginEditing()` fails `testEditNameDoesNothingWhileTheCardIsOpen` (2 assertions). The app changes compile
  only in CI (`macos-app`).
- 2026-11-28 (ticket 10, `6441392`, main merged): `SCRATCH=.build/linux-w2-10 scripts/test-linux.sh` green, 828
  tests (twice: after the merge and after the spelling fix); `scripts/lint.sh` ok, no new `lint-allow`. Pushed to
  `t3/wave2` as a fast-forward; CI run 46189632922: `linux-core` and `macos-app` green. Its artifact has 266 PNGs;
  `menu-sorting-dark` shows Stop Sorting under Process Existing and Check for Updates… between About and Quit.
- 2026-11-28 (PR 48 final review, `31a4c8e`): `SCRATCH=.build/linux-w2-final scripts/test-linux.sh` green, 843 tests;
  `scripts/lint.sh` ok, no new `lint-allow`. Changed tests that used a Pause to keep `.reanalyze` jobs waiting now
  keep the queue busy with a blocked `.process` job instead (a Pause drops them); the 429-after-Pause and
  job-state-stream tests use a `.process` job. App tests added: `SortExistingAppTests.testTheMenusUndoIsOffWhileASortRuns`,
  `CoordinatorTests.testAnalyzeAgainIsRefusedWhilePausedAndAJobDroppedByAPauseSaysSo` (compile only in CI,
  `macos-app`).
