# ShotkeeperCore API map (for the macOS app)

What core gives you, what the app must implement, and how to wire it. Core is Foundation-only and is tested on Linux.
Decisions and their reasons: [wiki/core-implementation.md](wiki/core-implementation.md).

## The app implements
| Protocol | Where | macOS implementation |
|---|---|---|
| `ImagePreparer` | `Pipeline/ImagePreparer.swift` | ImageIO: downscale to `settings.maxImageLongSide`, encode PNG/JPEG, fill in pixel size. `PassthroughImagePreparer` is for tests/CLI only (sends the file as-is, PNG/JPEG/WebP; HEIC/TIFF throw `.unsupportedType`). |
| `FileMetadataWriter` | `Files/FinderMetadata.swift` | `getxattr`/`setxattr` on the given name; return nil for ENOATTR. Core builds the binary-plist payloads. |
| `CredentialStore` | `Settings/CredentialStore.swift` | Keychain (generic password, service `dev.shotkeeper.Shotkeeper` (the bundle id), account `key.rawValue`): `KeychainCredentialStore`. |
| `ScreenshotAnalyzer` | `Analysis/` (other task) | Built from settings + credentials; core ships `CloudflareClairicAnalyzer` and `OpenAICompatibleAnalyzer` (profile `.localServer` for local/custom endpoints, `OpenRouterBackend.configuration(apiKey:model:)` for OpenRouter). |
| Folder watching | app only | FSEvents on `settings.watchedFolderOverride` or the `com.apple.screencapture location` (default Desktop). For each created/renamed file, `ScreenshotDetector(customPrefix:).isScreenshot(url)` → `queue.enqueue(.process(url))`. |
| `TextRecognizer` | `Text/TextRecognizer.swift` | Vision: `VisionTextRecognizer` (`App/Shotkeeper/Platform/`), one `VNRecognizeTextRequest` revision 3 on the original file with `VisionTextSettings.current`. Linux and the CLI have none: rows stay `pending`. |
| Server process | app only | Run `MLXRuntimePlan` commands with `Process`; apply `IdlePolicy` and `RestartPolicy`. |

## Wiring
```swift
let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    .appendingPathComponent("Shotkeeper")
let index = try ScreenshotIndex(fileURL: support.appendingPathComponent("index.sqlite"))
let undoLog = UndoLog(fileURL: support.appendingPathComponent("undo.jsonl"))
let box = LockedValue(AnalyzerSnapshot(analyzer: makeAnalyzer(settings), settings: settings))  // replaced whole on rebuild
let requests = UserUploadRequests()
let processor = ScreenshotProcessor(
    snapshot: { box.value },                       // analyzer + the settings it was built from, read together
    imagePreparer: ImageIOPreparer(), metadataWriter: XattrWriter(),
    index: index, undoLog: undoLog)
let queue = ProcessingQueue(
    configuration: .init(concurrency: 1, requestsPerMinute: settings.requestsPerMinute),
    probe: { await localServerHealthy() },         // optional; e.g. GET MLXRuntimePlan.healthURL(port:)
    jobHandler: { job, request in                  // request: carried by the job, every attempt
        switch job {                               // dispatch on the kind
        case .process(let url):
            _ = try await processor.process(url, userRequest: requests.authorization(for: request))
        case .reanalyze(let id):                   // Analyze Again (wave 2 ticket 08)
            let report = try await processor.reanalyzeWithReport(rowID: id, request: requests.authorization(for: request))
            tracker.finished(id); search.finishAnalyzeAgain(rowID: id, .finished(report))  // on the main actor
        } })
// Process Existing: queue.enqueue(.process(url), userRequest: requests.request(for: target, madeIn: generationAtClick))
// Analyze Again:    requests.request(forSelectedIn: settingsAtClick, madeIn: requests.generation)  // nil: not allowed
//                   queue.enqueue(.reanalyze(rowID: id), atFront: true, userRequest: thatRequest)
for await status in await queue.statusUpdates() { menuBar.show(status) }
for await update in await queue.jobUpdates() { ended = tracker.update(update); search.setAnalyzeAgainJobs(tracker.jobs) }
```
For the toast, the handler calls `processor.processWithReport(url)` and feeds a `ScreenshotEvent` to a `ToastBatcher`
on the main actor; on a thrown error it sends `.failed(originalURL:problem:)` when `UserFacingError.shouldNotify(error)`,
then rethrows so the queue still decides about retries (see `AppCoordinator.buildQueue`).
At launch, re-enqueue `index.entries(withStatus: .pending)` and `.failed` if you want retries across restarts.

### Where the macOS app does it (2026-11-28)
`AppCoordinator` is the wiring point; its parts each have a file and a small host protocol the coordinator implements:
| Part | File | Owns |
|---|---|---|
| `FolderCapture` (`coordinator.capture`) | `App/Shotkeeper/Coordinator/FolderCapture.swift` | Folder watcher, `ScreenshotDetector`, re-queue of `pending` rows, Process Existing (a `UserUploadRequest` from `coordinator.userUploadRequests`). |
| `FileActions` (`coordinator.fileActions`) | `App/Shotkeeper/Coordinator/FileActions.swift` | `undoLast() async` / `startUndoLast() -> Task?` (the menu's Undo: `undoLastAction()`, a whole sort or one record), `undo(ids:) async -> ToastContent?` / `startUndo(ids:) -> Task?` (nil: another Undo runs, or quitting), both off the main actor with `undoActivity.isRunning` set meanwhile (final review of PR 65, S2); `isMovingFiles` and `finishForQuit()` for `applicationShouldTerminate` (S4); `rename(_:to:)` through `ScreenshotProcessor`. `FileActions+Retitle.swift` (wave 2 tickets 07, 08): `renameFromSearch(rowID:to:)` (Edit name) and `useSuggestedName(rowID:title:)` (Use This Name), both `ScreenshotProcessor.rename(rowID:to:asSuggestedTitle:)` off the main actor, then the menu's Undo; `useSuggestedName(_ toast:)` for the hidden-panel toast; `analyzeAgain(rowID:) -> String?` (issues `UserUploadRequests.request(forSelectedIn:madeIn:)` only when ready and allowed now, enqueues `.reanalyze` at the front; nil = queued, else the reason; an enqueue the queue ignored is taken back; also called after the consent card's Allow granted through `AppCoordinator.allowUploads`, ticket 09), through `AnalyzeAgainHost` (the coordinator); `undoFromSearch(recordID:) -> URL` (the not-saved line's Undo). |
| `SortExistingRun` (`coordinator.fileActions.sorting`) | `App/Shotkeeper/Coordinator/FileActions+Subfolders.swift` | "Sort Existing Screenshots…" (observable): `count(settings:folderName:)` (plan off the main actor, `showsSpinner` after 0.3 s, then `question` for the sheet alert), `start(_:)` (sort off the main actor, `phase`/`progress`, then the toast and last message), `stop()` (cancels the task; "Stop" and "Stop Sorting"). |
| `ExistingTextReading` (`coordinator.existingText`) | `App/Shotkeeper/Coordinator/ExistingTextReading.swift` | "Read Text in Existing Screenshots…" / "Stop Reading Text" over core `ReadExistingText`: `progress`, `countToRead`, `start()`, `stop()` (hands the put-back ids to `onRowsPutBack`, wired to the search panel), `resume()` (in `startServices()`, before the runner starts). |
| `textRunner` (private) | `App/Shotkeeper/Coordinator/AppCoordinator.swift` | `TextRecognitionRunner` with `VisionTextRecognizer`: `start()` in `startServices()`, `stop()` in `stopServices()`; `readTextNow(id:)` (ticket 07) calls `readNow(id:)` for the search panel. |
| `UpdateChecks` (`coordinator.updates`) | `App/Shotkeeper/Coordinator/UpdateChecks.swift` | "Check for Updates…" (auto-update): `start()` from `startServices()`, `canCheckForUpdates` (the menu row's enabled state), `checkForUpdates()`. The only file that imports Sparkle (lint `sparkle-import`); manual checks only. |
| Shortcuts actions (wave 3) | `App/Shotkeeper/Intents/`, `Platform/FrontAppTracker.swift` | `FindScreenshotsIntent` (core `FindScreenshotsRequest.files`), `SearchInShotkeeperIntent` (core `ShortcutSearchText`, then `AppDelegate.showSearchFromShortcut` → `SearchPanelController.show(typing:returningFocusTo:)`, the ⌥⌘S `show()`), `ShortcutsOptions` (the two `AppEnum`s), `ShotkeeperShortcuts` (the App Shortcut). `ShortcutsAppAccess` (index or its problem, the `LaunchSetupGate`, `openSearch`) is registered with `AppDependencyManager` in `AppDelegate.init`; `FrontAppTracker` remembers the last other app so Esc gives the keyboard back after the action activated Shotkeeper. Identifiers are frozen (`docs/design/shortcuts-actions.md` §6); CI's "Check App Intents metadata" pins them. |
| Test Connection | `App/Shotkeeper/Coordinator/ConnectionTest.swift` | `testConnection(settings:secrets:)` (generated image only). |
| `SearchResultActions` | `App/Shotkeeper/Platform/SearchResultActions.swift` | Open / Copy Image / Reveal / Copy Text on a search result; `clickCopyTextBadge()`; Edit name: `editName()`, `saveName()`, `cancelName()`, `rename` (wired to `renameFromSearch(rowID:to:)`); Analyze Again: `analyzeAgain() -> AnalyzeAgainPress`, `analyzeAgainJobsChanged(_:)`, `analyzeAgainFinished(rowID:_:)`, `statusLineButton(_:)` (Use This Name through `renameToSuggestion`, Fix Settings… through `fixSettings`), wired to `analyzeAgainAvailability` / `enqueueAnalyzeAgain`; the consent card (ticket 09): `allowConsent()` (core's check against the availability now, then `grantConsent`, wired to Settings' `AppCoordinator.allowUploads`, then `enqueueAnalyzeAgain`) and `cancelConsent()`; `SearchPanelController` routes every key to the card while it is open (`SearchWindowState.consentCardKey`), and `SearchConsentCardView.swift` draws it over the dimmed preview; `readText` (wired to `readTextNow(id:)`; ⇧⌘C on a queued row calls it too); `readsCancelled(_:)` (rows Stop put back drop their waiting copy). `WorkspaceActions`: the `NSWorkspace`/pasteboard calls. |
| Wave 2 views | `App/Shotkeeper/UI/SearchTitleViews.swift`, `UI/SettingsSubfolderSection.swift` | The search preview's title row, name editor, status line and icon buttons (Edit name, Analyze Again; `SearchView.swift` only hosts them); Settings › General's subfolder picker, example, note and Sort Existing row (`SubfolderSettingsText`, `SortExistingRun`). |
Change the rate with `queue.setRequestsPerMinute(_:)` (in place; queued jobs and pause/hold state are kept). Do not rebuild the queue for it.

## Types by folder
- **Files/**
  - `ScreenshotDetector`: `isScreenshot(filename:)`. Localized default names plus `customPrefix`; ignores the hidden (leading ".") temp file macOS writes first.
  - `ExcludeRules`: `rules: [Rule]` (`.filenameGlob`, `.filenameContains`, `.folder`), `pause(for:from:)`, `resume()`,
    `exclusion(for:capturedAt:now:)`. Pausing = screenshots captured or processed in the window are skipped (not held).
  - `FileOrganizer`: `organize(_:stem:into:) -> URL` (rename and/or move, "Title 2.png" on collision, never
    overwrites), `move(_:to:)` (exact target or `.destinationExists`). Errors: `FileOrganizerError`.
    `trash(_:) -> URL` (clean-up ticket 02): the only code that puts a user file in the Trash (CODING_STANDARDS #1
    exception; only Clean Up calls it, from ticket 07). Returns the item's URL in the Trash (renamed on a clash
    there). Never deletes: `.trashFailed(path:reason:code:)` with `TrashFailure` `.noTrashOnVolume` / `.permission` /
    `.other("<domain> <code>")` and `code` ("<domain> <code> / <underlying domain> <code>", never the message; ticket
    07 logs it) leaves the file at its path; `.trashedWithoutLocation` when the call succeeded with
    no URL (defensive); `.sourceMissing` before trying. Default primitive: `FileManager.trashItem` inside
    `#if canImport(Darwin)` (Linux: throws `.noTrashOnVolume`); tests inject `init(trashPrimitive:)`. Lint rule
    `trash` allows `trashItem`/`recycle` only in `FileOrganizer.swift`. Finder's Put Back is not promised.
    `putBackFromTrash(_:to:)` (ticket 07): one `renameNoReplace` from the Trash URL to the original path, the undo of
    a `.trash` record; no folder created, no copy; the file stays in the Trash on every error. Ticket 09 sorts
    `ENOENT` in research §3's order with `lstat` only: source `ENOENT` while the Trash folder (its parent) `lstat`s
    fine → `.sourceMissing` (the only "gone"); source `ENOENT` with that folder missing too (an unmounted disk) →
    `.io(operation: "lstat", path: the folder, …)`; source `EPERM` or other → `.io(operation: "lstat", …)`; folder `ENOENT`/`ENOTDIR` → `.io(operation: "rename", …,
    errno: ENOENT)`; something at the original path or `EEXIST` → `.destinationExists`; else `.io(operation:
    "rename", …)` (`EXDEV`, `EPERM`). The `lstat` is a seam (`init(renameNoReplace:trashPrimitive:lstat:)`, default
    `lstatErrno`); `itemStatus(atPath:)` and `trashItemStatus(atPath:) -> TrashItemStatus` (`.there`, `.gone`: `ENOENT`
    in a Trash folder that is there, `.unreachable(path:errno:)`: `EPERM`, or the Trash folder missing too) are the
    only ways reconcile reads the Trash (never a listing).
  - `FilenameStyle(casing:datePrefix:)` (`AppSettings.filenameStyle`): `stem(from:capturedAt:timeZone:)` = `FilenameSanitizer`
    then Sentence case (first letter only; default) / Title Case / kebab-case, plus the optional "2026-11-21 " date prefix.
    The pipeline and `ScreenshotProcessor.rename(_:to:)` (toast "Edit name") both use it.
  - `SubfolderRule` (wave 2 ticket 04; `AppSettings.subfolderRule`, default `.off`): `.byType`, `.bySource`,
    `.byTypeThenSource`. `relativeFolder(contentType:source:existing:) -> [String]` is the pure router (`[]` = the
    organized folder itself; `existing(parent)` lists the folder names already below `parent`, reused by `SourceKey`,
    first alphabetically; type folders in any letter case). `typeFolderName(_:)` (Tweets … Other), `unknownSources`
    (the non-answer list), `folderName(forSource:)` (the safe folder name, nil = unknown), `usesSource`.
  - `UndoLog`: `append(from:to:at:batch:)`, `appendTrash(from:to:at:batch:)` (a move to the Trash; `to` is the
    file's URL in the Trash), `records()` (neither undone nor gone, oldest first), `undo(id:)`, `undo(ids:at:)`
    (several, reading the log once; keeps going, returns `BatchUndo` with restored, failed and a best-effort
    `logError`; throws only before anything moved), `undoLast()`, `markGone(id:reason:at:)` (a `gone` line: the file
    is no longer where the record put it, `UndoGoneReason` `.leftTrash` (emptied or moved elsewhere) or `.putBack` (put
    back by hand, written `"back":true`), so the record leaves `records()` like an undone one and its undo throws
    `fileNotAtDestination`, or `alreadyBack(from)` for `.putBack` while something is at `from`; no-op when already
    undone or gone, `notFound` for an unknown id; moves nothing), `markGone(at:_:) -> [UUID]` (the same for every
    record the closure gives a reason, one read and one flush: reconcile's pass; `goneForGood:` also marks, `.leftTrash`,
    every older active record that brought each of those files to where it was trashed from, followed back by path,
    stopping where another file left that path or an undo took it away: final review of PR 65, S3). `UndoRecord.kind`: `.move` (renames
    and moves; the decode default for lines without a kind), undone by the no-replace `FileOrganizer.move`, or
    `.trash`, undone by `FileOrganizer.putBackFromTrash` (ticket 07, with no `fileExists` checks first: they answer
    false for `EPERM`); a missing folder throws `UndoError.folderGone(path)` (ticket 09), a Trash folder that can't be
    found (unmounted disk) `UndoError.trashUnreachable(trashPath, errno:)`, other errors than `EEXIST`
    `UndoError.cannotMoveBack(path, errno:)`, and the record stays undoable. `BatchUndo.failures`: each failed id with
    its record (a gone one too) and error.
    `UndoRecord.batch`: shared by one run (a sort, a clean-up Move to Trash; optional in the JSONL, old lines have
    none). JSONL lines: `move` and `trash` records (`id`, `timestamp`, `from`, `to`, optional `batch`), `undo` and
    `gone` (`id`, `timestamp`, optional `back`); 0.3.0's lines read unchanged. Errors: `UndoError`
    (`.originalPathOccupied`, `.fileNotAtDestination`, …). Prefer `ScreenshotProcessor.undoLast()`, which also fixes the index.
  - `FinderMetadata`: attribute names, `tagsPayload`, `commentPayload`, `decode*`, `mergedTags`, `apply(tags:comment:to:using:)`.
    Note: Finder's Get Info shows comments from `.DS_Store`, so an xattr-only comment may not appear there; Spotlight indexes it.
  - `_FilenameSanitizerStub.swift`: delete at merge (the analyzers task owns `FilenameSanitizer`).
- **Index/**
  - `ScreenshotIndex`: `save(_:) -> id` (upsert by path), `updatePath(from:to:)`, `lookup(id:)`, `lookup(byPath:)`, `lookup(byHash:)`,
    `recent(limit:)`, `recentProcessed(limit:)` (`done` only), `entries(withStatus:limit:)`, `search(_:limit:)` (empty → recent),
    `stats()`, `markRestoredByUndo(path:)`. Thread-safe. Schema version 5 (2 added `restored_by_undo`; 3 adds the
    recognized-text columns and `text_status_before_run`, rebuilds FTS with `recognized_text`, and adds the filter and
    pending-text indexes; 4 adds `title_source` and sets it to `user` where `note` is "renamed by the user" or ends
    with "; renamed by the user", other rows NULL; 5 adds `last_opened_at REAL` and `trashed_from TEXT`, NULL for
    existing rows; 6 adds the partial index on `trashed_from` for trashed rows, no columns). `lookup(byHash:)` skips
    trashed rows.
  - Clean-up (wave 4 ticket 01): `recordOpened(id:at:) -> Bool` sets `last_opened_at` to the later of the stored value
    and `at`, `done` rows only. `markTrashed(id:trashPath:) -> Bool`: a `done` row gets `trashed_from` = its path,
    `path` = `trashPath`, `status` = `.trashed` in one statement. `markPutBack(trashPath:originalPath:) -> Bool`: the
    trashed row at `trashPath` goes back to `done` at `originalPath`, `trashed_from` cleared (call after the file is
    back). Both replace a stale row at their target path, as `updatePath` does. `remove(id:ifTrashedAt:) -> Bool`
    deletes the row (index data only, never a file) only while it is still `trashed` at that path (ticket 09's
    reconcile); the unconditional `remove(id:)` is internal (tests only, final review of PR 65). Internal, for
    `process`'s put-back rule: `hasTrashedRows()` (on migration 6's partial index `screenshots_trashed_from`, `WHERE
    status = 'trashed'`) and `trashedRows(withHash:)` (trashed rows with that fingerprint, any folder, newest first;
    replaces `trashedRows(inFolder:)`). Each publishes `.updated` (`remove`: `.removed`; a replaced stale row: `.removed`
    first) only when it wrote. The upsert keeps the later of the stored and the saved `last_opened_at`, unless the
    content hash changed (then the saved value, nil for `process`'s fresh entry). Rule for every entry point that acts
    on a row: require `status == done` (trashed rows are out of search, counts, Recent, `lookup(byHash:)`,
    `newestPendingTextRow()`, `recordOpened` and Analyze Again).
  - `changes() -> AsyncStream<IndexChange>`: every committed row change from the call on, in commit order (unbounded
    buffer, also for a stream held but not iterated; one subscription per call, ended by dropping the stream or
    cancelling its iteration; finishes when the index is freed). `IndexChange`: `kind` (`.inserted` / `.updated`
    / `.removed`), `id` (stable across path changes) and `path` (after the change; for `.removed`, the path it had).
    `save` → inserted or updated (also for an identical row); `updatePath` → updated, plus removed for a stale row it replaced; `markRestoredByUndo`
    → updated; `recordOpened`, `markTrashed`, `markPutBack` → updated; `remove(id:)`, `remove(id:ifTrashedAt:)` → removed; `setRecognizedText` → updated, only when it applied; `requestText(id:)` → updated, only when it set
    `pending`. For Spotlight, search refresh and clean-up.
  - Recognized text (wave 1): `setRecognizedText(_ result: TextRecognitionResult, recognizedBy:id:ifContentHash:ifPath:)
    -> Bool` is the conditional write: it applies only while the row's `content_hash` equals `ifContentHash`, its
    `path` equals `ifPath` (the file that was read) and its `textStatus` is `.pending`, and sets `.text(s)` → `.done`, `.noText` → `.noText` (text nil), `.failed(reason:)` →
    `.failed` (reason in `textError`, never recognized text), plus `textRecognizedBy`. Nothing else in the row changes.
    `newestPendingTextRow()`: the runner's next row (newest `COALESCE(captured_at, processed_at)`, then id; trashed
    rows skipped).
    `lookup(id:)`. Read existing (ticket 08): `existingTextToReadCount()` (`done` rows with `textStatus` nil or
    `.failed`), `queueExistingForText() -> [Int64]` (marks them `.pending` and sets `textStatusBeforeRun`
    (`TextStatusBeforeRun` `.notRequested`/`.failed`, column `text_status_before_run`; `textError` keeps the old
    reason), `IndexedScreenshot.isQueuedByReadExisting`), `unqueueExistingText() -> [Int64]` (Stop: those still
    `.pending` with the column set go back to nil or `.failed` with their reason), `queuedExistingTextIDs()`. Each
    write publishes `.updated` per row. `setRecognizedText` clears the column.
    `requestText(id:) -> Bool` (ticket 07): sets `pending` on a `done` row whose `textStatus` is NULL or `.failed`
    (`textError` kept until the read writes over it); on a row a run queued it clears `textStatusBeforeRun` (the row
    leaves the run, so Stop leaves it); true when the row is `pending` now (also when it already was).
    `recordTitle(path:title:source:note:)`: a manual rename's title, `title_source` and note in one UPDATE (a nil note
    leaves the note; otherwise appended as "; <note>"). Edit name passes `.user` and "renamed by the user", Use This
    Name the model's title, `.model` and nil. `recordRename(from:to:title:source:note:)` (ticket 08): the same plus the
    new path in ONE transaction (a stale row at the new path is replaced, as `updatePath` does), so a search never
    sees the new path with the old title; one `.updated`.
    `saveAnalyzedAgain(_:ifUnchangedSince:) -> Bool` (ticket 08): Analyze Again's conditional write. Writes the
    analysis columns (`analyzedAgainColumns`; `text_status = pending` and a cleared `text_status_before_run` only when
    the hash changed) and the path, in one transaction, only if the row still has the path, hash, title,
    `title_source` and `restored_by_undo` it was read with and is `done`. Never writes recognized text, the mark or the
    restored flag.
    `updatePath(id:from:to:) -> Bool` (review of PR #45): `updatePath` for that row only, only while it still has
    `from`, in one transaction (Analyze Again's row following its own move after a conflict).
    `pendingTextRow(id:)`: the row while it is `pending`, else nil.
    Search matches recognized text too (AND over all FTS columns) at the lowest weight: `ScreenshotIndex.ftsColumns`
    holds the FTS columns and their bm25 weights (title 10, tags 6, description 3, key_text 1, source 2,
    recognized_text 0.5); the FTS table, triggers and `bm25Weights` come from it.
  - SQL indexes (migration 3): `screenshots_taken_at` on `COALESCE(captured_at, processed_at)` (date filter: use that
    exact expression), `screenshots_source_app_or_site`, and `screenshots_text_pending` (partial, `text_status = 'pending'`).
  - Columns (internal): `ScreenshotIndex.columns` declares each column once (SQL, migration, bind, read, and an
    optional `upsert:` merge expression, default `excluded.<name>`; `last_opened_at` is the first with one). Adding one:
    an entry with the next `addedIn`, `SQLiteMigration(version: n, statements: addColumns("new_column"))`, and
    `n: ["new_column"]` in the test-side `shippedColumns`.
  - `search(_ query: ScreenshotQuery, limit:now:calendar:) -> ScreenshotSearchResult` (search window): text +
    `contentType` chip + optional batch `paths` + optional `date: DateFilter`, AND-combined, `done` rows only; returns
    `rows`, `matchCount` and `totalCount` for the footer. The date filter compares
    `COALESCE(captured_at, processed_at)` (the `screenshots_taken_at` index) with `date.interval(now:calendar:)`, resolved
    on each call; the app passes the search model's `now()` and `time.calendar`. With a date or a source and no text:
    newest taken first. `source: SourceKey` is resolved to the raw `source_app_or_site` spellings with that key and
    filtered with `IN (SELECT value FROM json_each(?))` (the `screenshots_source_app_or_site` index); a key with no rows
    left finds nothing. `searchSQL(_:sourceSpellings:now:calendar:)` (internal) builds the statements, for query-plan tests.
  - `sources() -> [SourceFacet]` (wave 1 ticket 03): the source list, one facet per `SourceKey` over `done` rows
    (`key`, `displayName` = most common trimmed spelling, alphabetical tie-break; `count` over the whole index), sorted by
    count then name; rows without a source left out.
  - `IndexedScreenshot`: one row; `note` explains kept names / non-fatal problems. `ProcessingStatus`: pending/done/failed/skipped/trashed
    (trashed: `path` is the file in the Trash, `trashedFrom` where it was). `lastOpenedAt: Date?`, `trashedFrom: String?`.
    Text fields: `recognizedText`, `textStatus: TextStatus?` (nil = never requested; `.pending` / `.done` /
    `.noText` (stored `none`) / `.failed`), `textRecognizedBy`, `textError`. `save` writes them like every column, so a
    fresh entry without them clears old text.
    `titleSource: TitleSource?` (wave 2): `.user` = a name the user typed (Analyze Again keeps it), `.model` or nil =
    the model's title or the original name.
  - `ContentFingerprint.compute(for:)`: size + mtime + first 64 KiB (not a security hash).
  - `ContentDigest.compute(for:) -> UInt64` (`Files/ContentDigest.swift`, clean-up ticket 05): FNV-1a 64 over every
    byte, read in 1 MiB chunks. Groups exact copies for Clean Up; never stored, not the safety check (ticket 07
    compares bytes before a move). `ContentDigest.identical(_:_:) throws -> Bool` (ticket 07): streamed byte-for-byte
    comparison, the guarantee before a duplicate is moved to the Trash.
- **Text/** (wave 1, on-device text recognition; the text never leaves the Mac)
  - `TextRecognizer` (port): `recognizedBy` (what `text_recognized_by` records) and `recognize(_ url:) async throws ->
    [RecognizedLine]` (`text`, `confidence`, `boundingBox: NormalizedBox`, normalized with the origin at the bottom
    left, as Vision reports it).
  - `TextRecognitionRunner` (actor): `start()` reads the rows still `pending`, then each row that becomes `pending`
    (index `changes()`), one at a time, newest first, at utility priority; `stop()` (quit) starts no new row.
    `drain()` (internal, for tests) reads until none is left. Missing file → `.failed` "file missing" (`fileMissingReason`); a recognizer
    error → `.failed` "could not read the text (<domain> <code>)", never its description. Writes go through
    `setRecognizedText`, so a row whose content changed, or that was renamed or moved back by Undo, during the read is
    read again (at its new path). A write that throws ends the pass; the row stays `pending` until the next change or
    launch. Takes no settings (Pause does not stop it). `readNow(id:) throws -> Bool` (ticket 07): marks the row
    `pending` (`requestText`) and reads it next, before the rows already queued; a read in progress finishes first;
    the latest request is read first. The mark's `.updated` change wakes a started runner.
  - `ReadExistingText` (actor, ticket 08): `start() -> Int` queues the rows (no upload, no consent: the runner reads
    them on the Mac), `stop() -> [Int64]` puts unread ones back and returns their ids (the app drops a Copy Text
    waiting for one), `resume()` continues a run at launch (counts in `stateFile`),
    `progress` / `updates` (`ReadExistingTextProgress`: `phase` `.reading`/`.finished`/`.stopped`, `left`, `read`,
    `failed`). It uses the runner only through the index's change feed.
  - `RecognizedText.result(from:) -> TextRecognitionResult`: reading order (top to bottom; lines whose vertical
    centres are less than half the smaller height apart are one row, read left to right), whitespace-only lines
    dropped, joined with "\n", nothing left → `.noText`. Cap `maximumLength` (100,000 characters, marker
    included): whole lines that fit with room for the marker, then `truncationMarker` as the last line.
  - `VisionTextSettings`: `level`, `minimumTextHeight` (`.fraction(n)` or `.pixelFloor(px)`,
    `relativeHeight(pixelHeight:)`, an autoclosure evaluated only for a pixel floor), `usesLanguageCorrection`, `automaticallyDetectsLanguage` (accurate only),
    `recognizedBy` (e.g. `vision-r3-accurate-h1/96-lc0`). `current` is the measured `.accurate`, 1/32, language
    correction off (`vision-r3-accurate-h1/32-lc0`; `docs/research/vision-ocr-settings.md`).
- **Queue/**
  - `ProcessingQueue` (actor): `enqueue(_:atFront:userRequest:) -> Bool` (discardable; false when the same job is
    running, so the call was ignored), `pause(until:)`, `resume()`, `setRequestsPerMinute(_:)`,
    `statusUpdates()`, `status`, `jobStateUpdates()`, `jobStates`, `jobUpdates()` (`QueueJobUpdate`: the states plus
    the jobs the queue ended itself, `QueueJobEnd`), `waitUntilIdle()`, `succeededCount`, `failedCount`,
    `lastFailure` (`.process` jobs only). A Pause holds `.process` jobs but drops `.reanalyze` jobs
    (`.droppedByPause(until:)`, wave 2 story 50): waiting ones at once, one asked for while paused at once (`enqueue`
    returns true), a running one before its next attempt (an attempt being sent finishes) (2026-11-28, PR 48 review).
  - `QueueJob`: `.process(URL)` or `.reanalyze(rowID:)`. A job equal to one queued or running (same kind and key) is
    ignored; `.process(a)` and `.reanalyze` of the row at `a` are different jobs. `atFront: true` places it after
    earlier front jobs and before every other waiting job; it never pre-empts a running job and still takes a
    rate-limit token. The `JobHandler` gets `(QueueJob, UserUploadRequest?)`; the file-only `Handler` init fails a
    `.reanalyze` job at once (`QueueJobError.noReanalyzeHandler`).
  - `jobStates: [QueueJob: QueueJobState]`: `.queued`, `.running` (an attempt is out, or it waits between attempts),
    `.held(QueueHold)` (`.needsAttention(text)`, `.paused(until:)`, `.offline`; an attempt already out when the user
    pauses stays `.running`). Ended jobs are absent: the handler saw their result.
  - `QueueStatus`: `.idle`, `.processing(current:remaining:)` (`current` nil while a `.reanalyze` job is shown),
    `.paused(until:)`, `.offline`, `.error(message)`.
    `.error` means held on `unauthorized`/`notConfigured`: show "Fix settings", call `resume()` after the user fixes them.
  - `QueueClock`/`SystemQueueClock`, `BackoffPolicy`, `TokenBucket`.
- **Pipeline/**
  - `ScreenshotProcessor(snapshot:…)`: `process(_:userRequest:) -> ProcessingOutcome` (`.processed(finalURL:renamed:moved:)` or `.skipped(SkipReason)`; `.awaitingConsent` = `UploadConsent.decide` refused),
    `undoLast()`, `undo(id:)`. Throws analyzer/preparer errors after recording `failed` in the index; the file is untouched.
    A successful analysis saves the row with `textStatus = .pending` (old text cleared) for `TextRecognitionRunner`;
    the processor itself reads no text, and `AnalysisContext` carries none.
    - Opens (clean-up ticket 04): `recordOpened(rowID:after: ScreenshotAction) -> Bool` is the one entry point the app
      calls after a counted action succeeded. It writes now (the injected clock) through `ScreenshotIndex.recordOpened(id:at:)`
      (`done` rows only, keeps the later date), and writes nothing for an action whose `countsAsOpen` is false.
      `recordOpened(at: URL, after:)` finds the row by its file (the toast's Edit name). Index errors are not reported.
      `process`, `rename` and `undo` record nothing themselves.
    - `processWithReport(_:) -> ProcessingReport` (`originalURL`, `outcome`, `undoRecordID`, `sortedInto`,
      `putBackFromTrash`): what the toast needs. `sortedInto` is the subfolder used (`["Chats", "Slack"]`), empty when
      none (also on the fallback). `putBackFromTrash` is true when the put-back rule brought a trashed row back (outcome
      `.skipped(.alreadyIndexed)`); the app then tells an open Clean Up window its list is out of date (clean-up
      ticket 10).
    - Destination (`ScreenshotProcessor+Subfolders.swift`, internal, for `process` and Analyze Again):
      `destination(for:settings:)` = organized folder + `SubfolderRule` folders (new source folders named from
      `SourceFacet.displayName`, else the screenshot's own spelling); `place(_:stem:into:notes:)` makes the subfolder
      one level at a time (never through a link, never outside the organized folder), organizes, and writes the undo
      record. A subfolder it can't make or use → the organized folder itself, note "subfolder not created (…)" /
      "subfolder not used (…)"; if that fails too, the file keeps its name and place. An undo record it can't write
      moves the file back (`Placement.failed`, note "kept name: undo record not written (…)"); only when that fails
      too does the file stay where it went, noted "undo record not written (…)" (2026-11-28, PR 48 review).
    - `rename(_:to:asSuggestedTitle:) -> ManualRenameResult` (toast and search window "Edit name"): `FilenameSanitizer` +
      original extension + `FileOrganizer` collisions ("Name 2.png"), undo record, index path and title, marked
      `titleSource = .user`. `asSuggestedTitle: true` (default false) is "Use This Name": the title becomes the given
      model title, marked `.model` (the only path that clears the user's mark), also when the name is unchanged.
      Throws `ManualRenameError.unusableName`, `FileOrganizerError`. `ManualRenameResult.takenStem` (wave 2 ticket 07)
      is the cleaned name asked for when another file had it and the file got "Name 2"; nil otherwise. The index
      write is one `recordRename` (ticket 08). `rename(rowID:to:asSuggestedTitle:)` (ticket 08): the same at the path
      the index has for the row now (the search window; no row → `FileOrganizerError.sourceMissing`).
    - `process` writes `titleSource = .model` on every row it builds, so a path whose content changed starts again as
      the model's.
    - `reanalyze(rowID:request:) -> ReanalysisOutcome` (Analyze Again, `ScreenshotProcessor+Reanalyze.swift`): the
      only way past `.alreadyIndexed`. Keyed on the row id (`ScreenshotIndex.lookup(id:)`), the path read at each
      call, and again by id after `analyze` (the name rules apply to that fresh row, so a rename or Undo made meanwhile
      counts). `.refused(.missing | .notDone(status) | .excluded(rule) | .paused(until:))` (a trashed row is `.missing`) and
      `.skipped(.awaitingConsent)` write nothing (`.missing`/`.notDone` can also come after the send). `.updated(finalURL:renamed:moved:titleKept:suggestedTitle:)`: analysis applied to the row (still
      `done`, note gains "analyzed again", `textStatus = .pending` only when the content hash changed), today's
      rename and move rules, undo record, Finder, then one conditional `saveAnalyzedAgain` (a sort, Undo, Edit name,
      Use This Name or `process` that changed the row meanwhile makes the step run again on the row as it is now, once;
      a text read or a Stop of "Read Text in Existing Screenshots…" is never written over). A second conflict gives
      `.notSaved(movedTo:renamed:moved:)`: nothing of the analysis written; `movedTo` (with the report's
      `undoRecordID`) when this run renamed or moved the file and it is still there, else nil. `TitleKeptReason`: `.restoredByUndo` (index
      only, checked first), `.yourName` (with `suggestedTitle`, not stored; pass it to
      `rename(_:to:asSuggestedTitle: true)`), `.renameOff`, `.lowConfidence`, `.unusable`, `.renameFailed`. The kept
      reasons other than `.renameOff` keep the row's old title. `titleKept == nil && !renamed` = "the title is the
      same as before". `request:` is `UserUploadRequests.authorization(for:)` of the job's request. A throw from
      fingerprinting, preparing or analyzing leaves the row untouched (not saved as `failed`).
      `reanalyzeWithReport(rowID:request:) -> ReanalysisReport` (ticket 08): the outcome plus `before` (the row as it
      was: the panel's turn-over, the toast's "was:") and `undoRecordID` (the toast's Undo).
    - `process` and `reanalyze` share `consentedJob` (THE `decide` call, on the snapshot read once) and `send` (the
      one `.analyze(`), `destination(for:settings:)` (the move rule with the subfolder rule), `place` (organize +
      undo record; `Placement.failed` when the file kept its name and place) and `writeFinderMetadata`. So Analyze
      Again sorts into today's type or source folder, and a file already in the right subfolder stays (no undo record).
      With the subfolder rule Off, Analyze Again leaves a file that is inside the organized folder in its folder
      (`reanalysisDestination`: renamed in place, never moved out of a subfolder).
    - `undo(ids:) -> UndoBatchResult` (Undo / Undo All; newest first, keeps going, one log read; every restored file
      gets its index update, a log write problem is `logProblem`), `lastUndoable()`. The index update branches on
      the record's kind: `.move` flags `restoredByUndo`; `.trash` calls `markPutBack` (no flag, no row added for a
      rowless copy) and counts rows that came back in `UndoBatchResult.backInSearch`. `UndoBatchResult.failures`:
      `UndoFailure(record:reason:)` per failed record, `reason` a `MoveBackFailure` for a `.trash` record (ticket 09).
      `undo(id:)`, `undoLast()` and `undo(ids:)`: a `.trash` record no longer in the Trash (`fileNotAtDestination`)
      gets a `gone` line and only its row is settled by reconcile's rules (not a whole pass: the app's Undo runs on the
      main actor); one found back where it was is `.alreadyBack` (`undo(id:)`/`undoLast()` throw
      `UndoError.alreadyBack(from)`).
    - Clean-up ticket 09 (`ScreenshotProcessor+CleanUpPutBack.swift`): `reconcileTrash() -> TrashReconcileReport`
      (`putBack`, `removed`, `kept`, `inTrash` row ids). Per `trashed` row, by `lstat` of stored paths only: still in
      the Trash → nothing; gone and the row's fingerprint at `trashed_from` (or a Finder "keep both" name, "Invoice
      2.png"…"Invoice 9.png", when another file has the name) → `markPutBack`; `ENOENT` at both (or only other files
      there), or another row already at the path where it came back → `remove(id:ifTrashedAt:)`; the Trash folder
      missing too (unmounted disk), `EPERM` or any other error → kept. Put back or removed rows' records get `gone`
      lines (`.putBack` / `.leftTrash`), and a row removed because its file is gone for good also takes its older
      records (renames, moves) with it, one log read per pass. A
      row whose Trash path is its `trashed_from` (a `.trashedWithoutLocation` move) is checked at that path only.
      `process` runs the put-back rule first, before the exclusion, consent and hash checks: a file with a trashed
      row's fingerprint, in any folder under any name (the row from that exact path first, then rows from its folder,
      then the rest; another path only when the file's path has no row), no longer at the row's Trash path, puts the
      row back at the file's path and returns `.alreadyIndexed` without analyzing, renaming or moving it. A copy
      while the original is still in the Trash is analyzed as new.
      `lastUndoAction() -> UndoAction?` and `undoLastAction()` (`ScreenshotProcessor+Sort.swift`): the menu's Undo, the
      newest record or, when it has a `batch`, every undoable record of that run (a sort, or a clean-up Move to Trash),
      undone newest first in one action. `UndoAction.isBatch`, `.kind` (the newest record's). `undoKinds(of:)`: the
      kinds of the still-undoable records among some ids (read before an Undo, to word a failure).
      `MenuText.undoItem(action:)` labels it: "Undo Move to Trash: 12 screenshots" (one left: "Undo Move to Trash:
      <title>"), "Undo Sort: 180 screenshots", else `undoItem(for:)` ("Undo: <title>", "Undo Move: <title>",
      "Undo Move to Trash: <title>" for a trash record).
    - Sort Existing (`ScreenshotProcessor+Sort.swift`): `sortPlan(settings:watchedFolder:) -> SortPlan` (`moves` with
      row id, path and rule folder; `inPlace`; `missing`; empty for rule Off or moving off) over `done`, not restored
      rows inside the organized folder, from stored type and source; rows inside a watched folder that lies inside the
      organized folder are not candidates; `sort(_:progress:) async -> SortReport` (`movedPaths`,
      `undoRecordIDs`, `skipped`, `failures` with readable reasons and where the file is, `stopped`, `left`): names kept, one undo record per
      move in one batch, `updatePath`; a file not at its planned path (or restored meanwhile) is skipped; an undo record
      that can't be written moves the file back and fails it; cancelling the task stops between files. Never analyzes.
    - Undo flags the file in the index (`restoredByUndo`); `process` then returns `.skipped(.restoredByUndo)` for it forever,
      also after a restart and after the file changed.
    - Clean Up (`ScreenshotProcessor+CleanUp.swift`, clean-up tickets 05 and 06):
      `cleanUpPlan(scope:age:lastUsed:calendar:digest:progress:) throws -> CleanUpPlan` (`age` defaults to
      `CleanUpAge.default`, `calendar` to `.current`; `lastUsed` is required: the app passes `MetadataLastUsedDates`, Linux
      and tests `NoLastUsedDates()`). Read-only (no
      file, row, undo line or setting written; no analyzer). Walks the `CleanUpScope` (no folder with a "." name or,
      on macOS, Finder's hidden flag; hard links to one file kept once), groups by size, fingerprints then digests
      only sizes seen twice with a `done` copy (`digest` defaults to `ContentDigest.compute`; tests inject one; a
      file whose size changed since the walk is left out), lists a group only with a `done` copy. `CleanUpPlan`: `watched`/`organized` `FolderState` (`.notSet`, `.listed`,
      `.missing`, `.unreadable`), `duplicateGroups` (`CleanUpGroup`: `id`, `copies` in the default Keep order,
      `defaultKeep`, `keepReason: CleanUpKeepReason`, `size`; newest kept copy first), `skipped` (`unreadable`,
      `outsideScope`, `stillProcessing`), `filesChecked`, `knownScreenshots` (`done` rows), `checkedAt` (the injected
      clock). `CleanUpCandidate`: `url`, `rowID`, `size`, `capturedAt` (row, else file creation, else modification
      date), `fingerprint` (`ContentFingerprint` at listing, ticket 07's "changed" check), `location`
      (`CleanUpScope.Location`), `rowState` (`.rowless`, `.indexed`, `.restoredByUndo`, `.stillBeingNamed`), `title`,
      `indexRow: CleanUpRowSnapshot?` (the row as read for the list, nil when rowless; ticket 08), `canBeTicked`,
      `isDone`. Default Keep: restored by Undo, `done` row, inside the organized folder, oldest, shortest
      path then alphabetical. `progress` gets `CleanUpProgress.listing(files:)` every 100 files and
      `.comparing(done:total:)` per digest, then `.checkingOpens(done:total:)` per never-opened candidate (those past
      the row, open and age checks; one whose size changed since the walk is left out); a cancelled task throws `CancellationError` between files. Index read
      errors are thrown.
    - Move to Trash (`ScreenshotProcessor+MoveToTrash.swift`, clean-up ticket 07):
      `moveToTrashDryRun(_ selection: TrashSelection, scope:isInICloud:isOnLocalVolume:) async -> TrashReport` (checks
      only, writes nothing) and `moveToTrash(_ run: ConfirmedTrashRun, scope:isInICloud:isOnLocalVolume:progress:)
      async -> TrashReport`, which
      tries only `run.dryRun.moved` and reports the dry run's `left` files with their reasons, never trying them
      (design §7). A `ConfirmedTrashRun` (`selection`, `dryRun`, `total`) comes only from
      `CleanUpReviewState.startMoving(_:confirmed:)`, which drops the files the list locked or unticked since the dry
      run (ticket 08). `moveToTrash(_:confirmed:...)` and the unconfirmed `moveToTrash(_:dryRun:...)` are internal
      (tests). `TrashSelection.items`: `Item(candidate:reason:)`, `TrashReason` `.duplicate(keep:)` / `.neverOpened`. Per file,
      Stop checked between files: still at its path, in `scope()` (read per file; `lstat`, so a symbolic link is
      refused), fingerprint as listed, listed row still there, `done`, not restored, for a duplicate the Keep copy
      present, a regular file in scope, not in the selection, not the same file (`isSameFile`: resolved path or volume
      and file number) and byte-identical, for a never-opened file (no kept copy) a listed row; then, after the checks,
      a file whose disk isn't local (`isOnLocalVolume`, false) is left as `networkVolume` (ticket 10, dry run and run);
      then `organizer.trash`,
      `appendTrash` (one `batch`; on failure `putBackFromTrash`), `markTrashed`, or `updatePath` to the Keep copy when
      it has no row. `dryRun` checks only and writes nothing. `TrashReport`: `moved` (`from`, `trashPath`, `size`,
      `title`, `undoRecordID`, `inICloud`), `left` (`path`, `TrashLeftReason`, `errorCode`, `trashPath`), `stopped`,
      `notTried`, `batch`, `indexErrors` (domain and code of a failed `markTrashed`/`updatePath`), `undoRecordIDs`,
      `bytesMoved`, `iCloudCount`, `leftCounts`, `total` (moved + left + not tried). `TrashLeftReason`: the skips
      `changedSinceListed`, `missing`, `outsideFolders`, `keptCopyMissing`, `keptCopyDiffers`, `stillProcessing`,
      `restoredByUndo` (`isSkip`), and `noTrashOnVolume`, `networkVolume` (not tried: "on a network disk"),
      `permission`, `undoNotRecorded`,
      `undoNotRecordedStillInTrash`, `trashedWithoutLocation` (`isInTrash`; ticket 09: its row is marked trashed in
      place, for reconcile), `other(String)`. `TrashProgress`
      (`total`, `done`, `left`). `isInICloudDrive(_:)`: `isUbiquitousItem` on Darwin, false on Linux.
      `isOnLocalVolume(_:)`: `volumeIsLocal` on Darwin (false when unreadable), true on Linux. Never analyzes.
    - Never opened (ticket 06): walked files with a `done` row, not `restoredByUndo`, no `lastOpenedAt`, taken
      (`captured_at`, else file creation, then modification date) before `CleanUpAge.shortest`'s cutoff from `now()`,
      not in a listed group, and `lastUsed.lastUsed(url) == .noRecord`; each fingerprinted (a failure counts in
      `skipped.unreadable`). Rowless files are never listed. `CleanUpPlan.neverOpenedPool` holds them oldest first;
      `neverOpened` is the part taken before `age.cutoff(before: checkedAt, calendar:)` (strictly before: a screenshot
      at the cutoff is not old). `age`, `setAge(_:calendar:)` (re-cuts from the pool, reads nothing),
      `neverOpened(olderThan:calendar:)`, `removeNeverOpened(paths:)` (from the pool and the list: a Move to Trash
      run's moved files), `opensRecordedSince` (from the processor's settings snapshot). The init takes
      `neverOpenedPool:age:opensRecordedSince:calendar:` (all defaulted).
- **CleanUp/** (clean-up wave 4; the app renders `CleanUpReviewState`)
  - `CleanUpScope(settings:watchedFolder:detector:)` / `(watchedFolder:organizedFolder:detector:)`: where Clean Up
    looks. `location(of:hasRow:) -> Location?` (`.watched`, `.organized(subfolder:)`, nil = out of scope): a regular
    file (no symbolic link), image extension, not hidden, no hidden folder or package below the organized folder,
    symlink-resolved folder compared by path components; in the watched folder only with a row or a screenshot name.
    The walk never enters hidden folders, so `~/.Trash` and `.Trashes` are never listed. Ticket 07 calls
    `location(of:hasRow:)` again right before each move.
  - `LastUsedDates` (port: `lastUsed(_ url:) -> LastUsedRecord`, `.date(Date)` / `.noRecord`; the API can't tell
    "never opened" from "not tracked", research §2), `NoLastUsedDates`. App: `MetadataLastUsedDates`
    (`NSMetadataItem(url:)` + `NSMetadataItemLastUsedDateKey`; never `com.apple.lastuseddate#PS`, never the access
    time). Read only while listing, never stored.
  - `CleanUpAge` (`.oneMonth`, `.threeMonths` = `.default`, `.sixMonths`, `.oneYear`; `.shortest`): `months`, `title`
    ("3 months"), `cutoff(before:calendar:)` (calendar months back).
  - `CleanUpReviewState(watchedName:organizedName:sameFolder:format:age:)`: the window's state. `startCheck()`,
    `report(_:)`, `stopCheck()`, `failCheck()`, `finishCheck(_:)` (keeps ticks and Keep choices on files with the
    same path and fingerprint); `body` (`.checking`, `.checkStopped`, `.noFolders`, `.foldersUnavailable`,
    `.indexEmpty`, `.indexError`, `.list`), `headerLine`, `headerDetail`, `banners`, `checkingTitle`,
    `duplicatesSummary`, `groups` (`GroupRow` with `CopyRow`s: name, folder, date, Keep and its tooltip, tick,
    `canTick`, `note`, selection, VoiceOver label), `visibleRowPaths`, `tickedCount`, `tickedBytes`, `footerText`,
    `stackPaths`, `showingTickedLine`, `showsTickedToggle`, `canMoveToTrash` (ticked, listed, no dry run or run),
    `canSelectAll/None(_:)`, `selectedSection`; actions `toggleTick(_:) -> TickOutcome`, `keep(_:) -> KeepOutcome`
    (swaps the two copies' states), `selectAll/None(_:)`, `toggleShowOnlyTicked()`, `dropLingering()`, `select(_:)`,
    `moveSelection(by:)`; `announcement(for:)` for VoiceOver, `checkFinishedAnnouncement`. `CleanUpSection`:
    `.duplicates`, `.neverOpened`. Never opened (ticket 06): nothing pre-ticked; `age`, `setAge(_:)` (re-cuts the
    listed plan's pool, keeps ticks on files still listed, Duplicates untouched; before a list it sets the age the next
    list uses); `neverOpenedRows` (`NeverOpenedRow`: title, folder, date taken, size, tick, selection, VoiceOver
    label; Show Only Ticked applied), `neverOpenedSummary` (after the inline picker), `neverOpenedNote` (since when
    opens are counted, the "today" and unset variants; the one "no record" note), `neverOpenedEmptyText`,
    `showsNeverOpenedSelectButtons`, `section(_:)`, `candidate(_:)` (either section). Totals, Select All/None, ↑/↓,
    ⌘A, Show Only Ticked and Check Again's remembered ticks cover both sections.
    Move to Trash (ticket 07): `trashSelection` (ticked duplicate extras with
    `.duplicate(keep:)`, then ticked Never opened rows with `.neverOpened`, in list order), `trashRun` (`TrashRun`:
    `.none`, `.checking(count:)`, `.moving(TrashProgress)`, `.finished(TrashReport)`, `.movedBack(count:)`),
    `beginTrashCheck()`, `endTrashCheck()`, `confirmation(for:) -> TrashConfirmation?`, `nothingToMove(for:)`,
    `startMoving(_ selection:, confirmed dryRun:) -> ConfirmedTrashRun?` (after the question: keeps only files still
    listed, ticked and not locked; nil and nothing starts when none is left), `startMoving(total:)` (footer only, for
    snapshots), `report(_: TrashProgress)`, `finishMoving(_:)` (feed events held for the run's rows are judged then,
    except the moved files' own; moved rows and groups left with one copy
    leave the list, moved never-opened files leave the plan's pool too; left rows in either section get
    `Note.leftInPlace(reason)`: `CopyRow.note`, `NeverOpenedRow.note`), `noteMovedBack(count:)` (survives the next check),
    `isMoving`, `trashProgress`, `footerStatus`, `footerButton`, `finishedUndoRecordIDs`.
    The list goes out of date (ticket 08): `noteIndexChange(_: CleanUpRowChange)` (a listed row whose row now differs
    from `CleanUpCandidate.indexRow` in path, status, restored-by-Undo, title, content hash or `processedAt`, or for
    Never opened `lastOpenedAt`, or that is removed or gone, is unticked and locked; a duplicate locks its whole group;
    text-only writes and an open of a duplicate copy are not changes; an event for no listed row sets the "other
    changes" flag only for a new row or a `done` row analyzed after `checkedAt`; events during a check wait for its list;
    the Move to Trash run's own rows are ignored), `noteOtherChange()` (a scope setting changed), `noteChanged(by:
    TrashReport)` (a dry run's or run's `isSkip` reasons lock those rows; `finishMoving` calls it), `outOfDateBanner`,
    `lockedCount`, `isLocked(_:)`; `Note.changedSinceListed`, `CopyRow.canKeep`, `NeverOpenedRow.canTick`,
    `TickOutcome.changedSinceListed`, `KeepOutcome.changedSinceListed`. `startCheck()` clears the flags and remembers no
    tick or Keep for a changed file (the new list's defaults); a changed group's other copies keep their ticks from
    before the lock. `CleanUpRowChange(_: IndexChange, row: IndexedScreenshot?)` / `(kind:id:path:row:)`,
    `CleanUpRowSnapshot(_: IndexedScreenshot)` / `(path:status:restoredByUndo:title:contentHash:processedAt:lastOpenedAt:)`
    (`CleanUp/CleanUpRowChange.swift`).
  - `TrashText` (`CleanUp/TrashText.swift`): `reason(_:)` (one wording everywhere), `leftInPlaceNote`,
    `confirmation(_:copies:neverOpened:oneName:oneKeptFolder:) -> TrashConfirmation` (`title`, `what`, `wayBack`,
    Undo only, `surprises` incl. the iCloud Drive 30-day line, `stackPaths`, `message`), `nothingToMove(_:)`,
    footer lines (`checking`, `moving`, `done`, `backWhereTheyWere`), `status(left:)`, `stopItem`,
    `toast(_:) -> ToastContent?` (`.trashed(TrashToast)` or `.error` with `ErrorToast.Action.trash`).
  - `CleanUpText` (the window's words), `CleanUpFormat` (`size(_:)` in Finder's decimal units, `count(_:)` with
    grouping, `date(_:)`, `time(_:)` with an injected calendar and locale).
  - `CleanUpKeyMap` (added 2026-11-29): the window's ⌘ keys. `command(keyCode:modifiers:characters:) -> CleanUpKey?`
    with exact modifiers (⌘ or ⇧⌘ only): ⌘K ⌘Y ⌘R ⌘A ⌘T ⌘. ⌘Z (`.undo`, ticket 07) ⌘W, ⌘⌫ by key code,
    ⇧⌘A (`.selectNone`), ⇧⌘R (`.checkAgain`); typed ASCII character, else the physical key. The app matches them in
    `CommandKeyWindow.performKeyEquivalent` (`WindowPresenter.show(commandKeys:)`) and runs `CleanUpCheck.perform(_:close:)`.
  - App: `CleanUpCheck` (`coordinator.fileActions.cleanUp`, `App/Shotkeeper/Coordinator/FileActions+CleanUp.swift`)
    runs `reconcileTrash()` then `cleanUpPlan` off the main actor with `check()` / `stop()` (ticket 09; the
    coordinator also reconciles in `startServices()`, at launch) and applies the user's actions; the scope comes
    from `AppCoordinator` (`FolderCapture.cleanUpWatchedFolder` and the settings), the age from
    `AppSettings.cleanUpAge` (`ageSetting`; `setAge(_:)` re-lists Never opened and saves it through `saveAge`),
    macOS dates from `lastUsed` (`MetadataLastUsedDates`). Views: `UI/CleanUpView.swift`,
    `CleanUpRows.swift`, `CleanUpNeverOpened.swift`, `CleanUpStateViews.swift`; window id `clean-up` (`AppDelegate.showCleanUp()` →
    `WindowPresenter.showCleanUp`, which stops the check whenever the window closes; a Move to Trash run goes on;
    `presentCleanUp` shows it without a check and sets up the Move to Trash sheet). Quick Look and Reveal in this
    window never count as opened. Ticket 07: `moveToTrash()` / `confirmAndMove()`
    (dry run, `ask` → `CleanUpTrashAlert` sheet, run), `stopMoving()`, `undoAll()`, `movedBack(count:)`; failed
    Trash calls' `errorCode` go to the unified log (subsystem `dev.shotkeeper.Shotkeeper`, category `clean-up`).
    `FileActions.isRunGoing` turns the menu's Undo off during a sort or a Move to Trash.
    Ticket 08 (`FileActions+CleanUpOutOfDate.swift`): `watchIndexChanges()` (from `windowOpened()`, before the check)
    follows `index.changes()` off the main actor, looks each row up and calls `noteIndexChange`; `windowClosed()` ends
    it. `settingsChanged()` (from `AppCoordinator.updateSettings`) calls `noteOtherChange()` when `scope()` differs
    from the checked scope. VoiceOver announces the banner when its text changes. The dry run's skips are locked
    before the question.
- **Feedback/** (UI wording and rules for the toast and the menu; the app only renders)
  - `ToastBatcher`: `beginRun(_:)` (Process existing), `record(_ event: ScreenshotEvent, at:) -> ToastContent?`. One summary
    for > 3 counted files within 10 s or for a run; counts renamed/moved and excluded files.
  - `ToastContent`: `.renamed(RenamedToast)`, `.restored(RestoredToast)` (`fromTrash`, `backInSearch` for clean-up's
    "Moved back"), `.batch(BatchToast)`, `.trashed(TrashToast)` (clean-up 07), `.error(ErrorToast)`, each
    with its label/title/subline/button text; `announcement` (VoiceOver: "Moved back", a finished sort's title).
    `RestoredToast(restored:failedCount:)` says "Moved back" for records of one sort batch (`fromSort`) or when no undone record changed a name.
    `RestoredToast.nothingUndone(fromTrash:)`: the reason when every record of an Undo failed, by kind.
    `RestoredToast(restored:failedCount:backInSearch:failures:)`: with `failures`, a Trash batch's subline names each
    reason ("2 couldn't be moved back: one is no longer in the Trash, one's name is taken.").
    Clean-up ticket 09, `MoveBackText`: `errorToast(_ failures:) -> ErrorToast` (`.moveBack`: the title is the whole
    message, design §8's "Can't move back" sentences; `revealPaths`/`revealTitle` "Reveal in Finder" for files still in
    the Trash; `titleLineLimit`) and `partialSubline(_:)`. `MoveBackFailure`: `.noLongerInTrash`, `.nameTaken`,
    `.folderGone`, `.cantReachTrash` (`EPERM`/`EACCES`, or the Trash folder missing: unmounted disk), `.otherDisk`
    (`EXDEV`), `.other(errno:)`, `.alreadyBack` (put back by hand; not "couldn't" in the subline); `init?(_ error:)`
    from an `UndoError`; `canReveal`.
    `ToastContent.showsWhenRenameToastsAreOff`: errors, a sort's toasts and Analyze Again's show even with rename toasts off.
    `ToastContent.analyzedAgain(rowID:_:time:now:)` (ticket 08, design §7): `RenamedToast.analyzedAgain`
    (`AnalyzedAgainToast`: `movedInto`, `kept`, `suggestedTitle`, `notSaved` ("Analysis not saved" with Undo);
    `canEditName`, `useSuggestedNameTitle`) or an `ErrorToast` `.analyzeAgain` / `.notAnalyzed` /
    `.analyzeAgainDropped` / `.notSaved`. `BatchToast.kind`
    `.renamed` / `.sorted` ("Sorted 180 screenshots", `failedCount`, `stoppedLeft`, `undoHelp`). `RenamedToast.sortedInto` gives the label "Sorted into Chats › Slack"
    (else "Renamed" / "Moved") and `accessibilityLabel` ("Renamed and sorted into Receipts: <name>."). `ToastCountdown`: 4 s, `pause(at:)`/`resume(at:)`, `fraction(at:)`.
  - `RecentItems.make(from:)` (last 5 `done`, newest first) → `RecentItem` with `accessibilityLabel(now:time:)`.
  - `TimeLabel(calendar:locale:)`: `short` ("4:24 PM", "Yesterday", "Mon", "Nov 14"), `spoken` ("today 4:24 PM"), `timeOrDateTime`.
  - `MenuText`: `status(queue:watchedFolderName:indexedCount:failure:notWatchingReason:skippingForConsent:readingTextLeft:sortingLeft:now:time:)
    -> MenuStatusSummary` (`StatusDot` + two lines), `download(fraction:totalGB:)`, `undoItem(for:)` ("Undo Move:" for a
    move-only record), `undoItem(action:)` ("Undo Sort: 180 screenshots"), `screenshots(_:)`.
  - `SortText`: `alert(for:folderName:) -> SortAlert` (the question with counts, or one of three "Nothing to sort"),
    `progress(_:)`, `status(left:)`, `toast(for:)` (nil when nothing moved; error toast when every try failed),
    `result(_:)` (menu last message), `button`, `counting`, `stopButton`, `stopItem`.
    Read existing: `readExistingTextItem`, `stopReadingTextItem`, `readExistingTextConfirm(count:)`,
    `readingText(left:)`, `readExistingTextResult(_:)`.
  - `ExpiringMessage`: menu message that expires after 30 s or on `clearAfterSuccess()`.
  - `UserFacingError.problem(for:) -> UserFacingProblem` (short text, `needsSettings`; also `SQLiteError` codes → "the index file is damaged" etc.), `shouldNotify(_:)` (no toast for
    retryable errors). Use it instead of `String(describing: error)` anywhere in the UI.
- **Search/** (search window logic; the app renders `SearchWindowState` and runs the searches it asks for)
  - `SearchWindowState`: text, `SearchChip`, batch paths, items, selection, `phase` (`.loading`, `.results`,
    `.noMatch(SearchMessage)`, `.emptyIndex`, `.error(SearchMessage)`), `footerText`, `spaceOpensQuickLook`.
    Mutations (`setText`, `selectChip`, `clickTag`, `clearSearch`, `escape()`, `showBatch`, `windowHidden`) return
    true when `query` changed: run it with `resultLimit`, then `apply(_:for:)` or `fail(_:for:)` (stale answers are ignored).
  - `SearchResultItem`: title (file stem), `subtitle(now:time:)` ("x.com · 5 min ago"), `accessibilityLabel(now:time:)`,
    `hashtags`, `metadata(time:)` (Source / Type / Taken / Folder). `IndexUnavailableError` → the error state.
  - `TimeLabel.relative(_:now:)` ("Just now", "12 min ago", "3 h ago", then `short`), `dateTime(_:)`; date filter
    wording `days(_:_:now:)` ("Oct 3 – 17", "Dec 28, 2025 – Jan 4, 2026") and `day(_:now:alongside:spelled:)`.
  - Date filter (wave 1, 2026-11-28): `DateFilter` (`.today`, `.yesterday`, `.last7Days`, `.last30Days`,
    `.days(from:through:)` over `CalendarDay`); `interval(now:calendar:)` = whole local days `[start, end)`;
    `label`, `spokenValue`, `takenPhrase(now:time:)`. `SearchWindowState`: `date`, `setDateFilter(_:)`,
    `clearFilters()`, `datePicker: DatePickerState?` (highlight, custom range, From/To; `DatePickerState(today:current:calendar:)`),
    `noMatchButtons`, `now`/`time` for the wording. `SearchKeyMap`: ⌘D (`.dateFilter`) and ⌫ (`.deleteBackward`).
  - Source filter (wave 1 ticket 03, 2026-11-28): **`SourceKey`** (`Search/SourceKey.swift`), the one rule that two
    spellings are one source: `SourceKey(_ raw:)` (nil when blank) trims, folds case and diacritics, drops a leading
    `www.` and a lone top-level domain (`x.com` → `x`; `bbc.co.uk`, `docs.google.com` kept); no alias table.
    `SourceKey.fold(_:)` is the folding alone (the picker's narrow field uses it). `SourceFacet` (`key`, `displayName`,
    `count`). `SearchWindowState`: `source`, `sourceName`, `setSource(_ facet:)`, `sources` (nil until loaded) and
    `setSources(_:)`, Source pill wording (`sourcePillTitle`/`Value`/`Help`, `sourcePillIsDisabled`), the picker
    `sourcePicker: SourcePickerState?` (`narrowText`, `rows: [SourcePickerRow]`, `highlighted`, `noMatchMessage`,
    `deleteClearsSource`) with `toggleSourcePicker()` (false = disabled, beep), `setSourceNarrowText`,
    `moveSourceHighlight`, `chooseSource`, `chooseHighlightedSource`, `clearSourceFromPicker`; `isPickerOpen`,
    `closePickers()`. `SearchKeyMap`: ⌘S (`.sourceFilter`).
  - Copy Text (wave 1 ticket 06, 2026-11-28): `SearchResultItem` carries `recognizedText`, `textStatus`, `textError`.
    `SearchWindowState.copyTextOutcome: CopyTextOutcome` (`.copy(text)` for `done`, `.readFirst(id:)` for never read,
    `.noText`, `.failed(fileMissing:)`, `.wait(id:)` for `pending`, `.notAvailable`; `message` gives the pill text);
    `clickCopyTextBadge(pasteboardChangeCount:) -> CopyTextBadgeClick` (ticket 07: `.readAgain(id:)` on a failed row,
    else `.copyText(requestCopyText(...))`);
    `copyTextBadge: CopyTextBadge?` (`.copyText`, `.reading`, `.readAgain` with `title`, `shortcut`, `help`,
    `accessibilityLabel`/`Hint`; nil hides it; a never-read row shows `.copyText`); late-copy rule:
    `requestCopyText(pasteboardChangeCount:)` remembers a `.wait` or `.readFirst` as `waitingTextCopy` (only the last counts; moving the selection, a new query or hiding drops it), then after
    each refresh `resolveWaitingTextCopy(pasteboardChangeCount:) -> LateTextCopy?` (`.waiting`, `.dropped`,
    `.perform(outcome)`); `cancelWaitingTextCopy(id:)` drops a copy waiting for row `id` when its read will not happen
    (the request threw, or the runner did not queue the row); a copy waiting for another row is kept. `SearchKeyMap`: ⇧⌘C (`.copyText`, trigger `.shiftCommand("c")`).
  - Edit name (wave 2 ticket 07, 2026-11-28, `Search/NameEditor.swift`): `SearchWindowState.nameEditor:
    NameEditorState?` (`rowID`, `text`, `problem`, `isSaving`), `editingText`, `isEditingName`,
    `beginEditing()` (false without a selection or with a picker open), `setEditingText(_:)`, `cancelEdit()`,
    `commitEdit() -> NameEditCommit?`, `finishEdit(_:renamed:)` / `finishEdit(_:failed:) -> NameEditFeedback`
    (`.renamed(announcement:)`, `.unchanged`, `.editorStays(message:)`, `.fileMissing`). `escape()` returns
    `.cancelledEdit` first. Hide, a search, a chip, a filter, a tag, a batch, a picker or a selection change cancels.
    `apply(_:for:)` keeps the selection by row id; a renamed row that no longer matches gives its place to the next
    row (status line + `takeAnnouncement()`). Status line: `statusLines` by row id, `statusLine` for the selection,
    `SearchStatusLine` (`symbol`, `tone`, `lead`, `detail`, `button`, `clearsWhenLeft`, `struckTitle`,
    `detailOnOwnLine`, `showsSpinner`, `text`; factories per state; `SearchStatusLineAction` `.useSuggestedName(title)`,
    `.fixSettings`, `.undo(recordID)`). Row indicator: `activity(for:) -> SearchRowActivity?` (`.renaming`,
    `.waitingToAnalyze(held:)`, `.analyzing`), `rowAccessibilityLabel(_:now:)`.
  - Analyze Again (wave 2 tickets 08–09, `Search/AnalyzeAgain.swift`):
    `AnalyzeAgainAvailability(settings:readiness:generation:queueStatus:now:)` (UI only: `.paused(until:)` first, from
    the queue's status or the settings' pause window (a press shows "Not analyzed: Shotkeeper is paused…"; Allow on an
    open card grants nothing), `.available(AnalyzeAgainDestination)`,
    `.asksFirst(AnalyzeAgainConsent)` (set up, not allowed: Settings' `ConsentRequest` and the
    `UserUploadRequests.generation` at the press), `.unavailable(reason:)` (not set up), `.endpointUnidentified`,
    `.noIndex(reason:)`) in `SearchWindowState.analyzeAgainAvailability`; `analyzeAgainButton` (enabled,
    `looksDisabled`, `isPressed` while its card is open, tooltip, VoiceOver hint); `pressAnalyzeAgain() ->
    AnalyzeAgainPress` (`.noSelection`, `.alreadyQueued`, `.unavailable(announcement:)` with the "needs a model" or
    "is off" line, `.askConsent(AnalyzeAgainConsentCard)`, `.enqueue(rowID:announcement:)`);
    `analyzeAgainNotQueued(rowID:reason:)`. The consent card (ticket 09): `consentCard` (`title` = the prompt plus a
    period, `message`, `announcement`), `allowConsent(current:) -> AnalyzeAgainConsentAllow` (`.grant(rowID:request:
    announcement:)` only when `current` is still the captured question and generation, else `.dropped` with "The
    destination changed. Analyze again."; `.none` with no card), `cancelConsent()`, `analyzeAgainDropped(rowID:)`,
    `consentCardKey(_:keyCode:fieldHasFocus:) -> ConsentCardKey` (↩ allow, Esc cancel, Tab and a focused button's
    Space pass through, the rest ignored); `escape()` closes the card first (`.cancelledConsent`), and a selection
    change, `windowHidden()` or a failed search close it as Cancel. While the card is open nothing behind it acts:
    `beginEditing()`, the picker toggles, `useSuggestedName(_:)`, `undoFromStatusLine(_:)` and
    `fixSettingsFromStatusLine` say no. A typed custom endpoint URL without an identity is `.endpointUnidentified`
    even though the gate reads `.notConfigured` for it;
    `setAnalyzeAgainJobs(_:) -> String?` (queue states: "Waiting to analyze…", "Analyzing…", held, and the selected
    row's announcement); `finishAnalyzeAgain(rowID:_: AnalyzeAgainResult) -> AnalyzeAgainFeedback` (the outcome's
    line, the turn-over, the announcement); `isAnalyzing(_:)`. Use This Name's own route:
    `useSuggestedName(_:) -> SuggestedNameCommit?`, `finishUseSuggestedName(_:renamed:)` / `(_:failed:)`. The
    not-saved line's Undo: `undoFromStatusLine(_:) -> AnalyzeAgainUndo?`, `finishUndoFromStatusLine(_:restoredTo:)` /
    `(_:failed:)`.
    `AnalyzeAgainTracker` (the coordinator's): `enqueued`, `notEnqueued` (the queue ignored it), `attemptFailed`, `finished`, `update(_ states:) -> [rowID:
    problem]` (a job that left the queue without a result failed with its last attempt's problem), `update(_:
    QueueJobUpdate) -> [rowID: AnalyzeAgainResult]` (also a job a Pause dropped: `.refused(.paused)`, not a failure). Folder line: `organizedFolder`,
    `SearchResultItem.metadata(time:organizedFolder:)` (`SearchMetadataRow.help`, `accessibilityLabel`).
    `SearchKeyMap`: ⌘E (`.editName`), ⇧⌘E (`.analyzeAgain`, ticket 08).
  - `SearchKeyMap` (added 2026-11-28): the search window's key table. `bindings` (`SearchKeyBinding`: a `SearchKeyTrigger`
    `.plain(keyCode:)`, `.command(Character)` or `.shiftCommand(Character)` (⇧⌘ plus a letter; ⇧⌘C and ⇧⌘E are bound) → a
    `SearchKey`: up, down, open, close, space, copyImage, reveal, quickLook, `chip(_)`, dateFilter (⌘D), sourceFilter
    (⌘S), deleteBackward, copyText (⇧⌘C), editName (⌘E), analyzeAgain (⇧⌘E)), `plain(keyCode:modifiers:)` (no ⌘⌥⌃⇧), `command(keyCode:modifiers:characters:)` (typed ASCII
    letter/digit, else the ANSI physical key via `physicalCharacter(_:)`; with ⇧ only a non-ASCII character falls back, so Dvorak ⇧⌘. does nothing), `commandShortcutText(for:)` ("⌘C"),
    `shortcutHint(for:)` (" (⌘D)", the tooltip ending, built from `bindings`),
    `reservedCommandCharacters` (A V X Z H M Q stay free). `SearchKeyMapTests` fail when two actions share a key. The app
    only translates `NSEvent`s (`SearchPanel.swift`) and performs the action (`SearchPanelController.handle`).
  - `ScreenshotAction` (clean-up ticket 04): the rule for which actions count as opening one screenshot (`countsAsOpen`).
    These count: `.open`, `.quickLook`, `.reveal`, `.copyImage`, `.copyText`, `.dragOut`, `.editName` (Use This Name
    too) and `.analyzeAgain`. These don't: `.select`, `.shown`, `.filter`, `.undo` and `.cleanUp` (anything in the Clean
    Up window). `SearchKey.action` / `SearchKey.countsAsOpen` map a key to its action. Space, Esc and ⌫ map to nil: the
    panel passes `.quickLook` itself when Space opened Quick Look.
  - Find Screenshots (wave 3 ticket 02, 2026-11-28): **`FindScreenshotsRequest`** (`Search/FindScreenshotsRequest.swift`),
    the Shortcuts action's core. `init(text:contentType:date:source:limit:)` clamps `limit` to `limits` (1…50, default
    1); `query` is the search window's `ScreenshotQuery` (source through `SourceKey`, blank = none).
    `run(in:fileExists:now:calendar:) -> [URL]`: `index.search` for `limit + missingFileAllowance` (20) rows, rows
    whose file is missing dropped, the first `limit` paths in ranked order; no match → `[]`; index errors are thrown
    (show `UserFacingError.problem(for:)`). Reads only; sends and logs nothing. The app's intent (ticket 03) maps its
    parameters to it and wraps the URLs as `IntentFile`s.
    `files(in:indexProblem:fileExists:now:calendar:) throws(FindScreenshotsFailure)` (ticket 03) is what the app's
    `FindScreenshotsIntent` calls: `run`, with a nil index (never opened) or a search error turned into
    **`FindScreenshotsFailure.message`**, the approved Shortcuts error copy (design `shortcuts-actions.md` §4).
  - Search in Shotkeeper (wave 3 ticket 04, 2026-11-28): **`ShortcutSearchText.fieldText(from:)`**
    (`Search/ShortcutSearchText.swift`): the action's optional Text → the field text, or nil to open the window as it
    is (nil, empty or whitespace-only). Words are joined by single spaces (line breaks from a clipboard included). The
    app's `SearchInShotkeeperIntent` passes the result to `SearchPanelController.show(typing:returningFocusTo:)`, which
    calls `setText` and then the ⌥⌘S `show()`.
- **Setup/** (first-run setup; the app renders it)
  - **`LaunchSetupGate`** (`Setup/LaunchSetupGate.swift`, wave 3 ticket 03): `showsSetupAtLaunch(hasSeenPrivacyNotice:)`
    is false once an App Intent called `intentStarted()` in this process. The app asks it `intentGrace` (1 s) after
    launch, so a launch made to run Find Screenshots in the background opens no setup window. AppKit's
    `launchIsDefaultLaunch` is not an input (also false when saved state is restored). `showsSetupOnReopen(
    hasSeenPrivacyNotice:)` is for the user opening the running app again: true while setup is unseen, whatever
    intents ran. `launchFinished(at:)` / `launchFinishedInstant` record `applicationDidFinishLaunching` for the intent's
    log line.
  - **`UploadConsent.decide(target:grants:capturedAt:userRequest:) -> UploadDecision`** (`Setup/UploadConsent.swift`):
    THE consent decision (CODING_STANDARDS #2), pure. `.allow` for `UploadTarget.thisMac`; for a cloud target only
    when a grant covers the target AND (`capturedAt >= grantedAt` OR a `UserUploadAuthorization` made for the same
    target); else `.skip(.destinationNotAllowed)` (a user request never lifts this) / `.skip(.takenBeforeGrant)`.
    `UserUploadAuthorization(target:)` = the user asked, while `target` was selected and allowed, to send these
    particular files ("Process Existing Screenshots…", "Analyze Again"); it has no reason field, and `decide` never
    branches on why the user asked. `decide(settings:capturedAt:userRequest:)` for the selected backend.
    `effectiveCaptureTime(creationDate:modificationDate:nameDate:)` = the earliest, `.distantPast` when none (fails
    closed); the name time is `ScreenshotDetector.captureDate(fromFilename:timeZone:)`; the processor reads a file's
    dates (`effectiveCaptureTime(of:timeZone:)`) before and after preparing it and uses the earlier. `ScreenshotProcessor` is its
    only file-level caller: on the `AnalyzerSnapshot` read once after preparing the image, right before `analyze`.
    `UserUploadRequests` issues generation-stamped `UserUploadRequest`s and `invalidateAll()`s them on a
    backend/endpoint/grant change; `request(forSelectedIn:madeIn:)` (Analyze Again) issues one only when the selected
    destination is allowed at the click (local, or `grant(for:in:)` finds a grant; when it isn't, the panel asks first and Allow grants through `BackendGate.granting` before a request is issued with the new generation); `ProcessingQueue.enqueue(_:atFront:userRequest:)` carries one with its job (either kind) for every
    attempt (retries, holds) and drops it when the job ends; a running job does not take on a later request. `UploadConsent.grant(for:in:)` is the shared matching rule.
  - `BackendGate.readiness(settings:hasClairicToken:) -> BackendReadiness` (`.ready`, `.needsConsent`,
    `.notConfigured(reason)`): what the UI shows and offers (the analyzer factory's hold, `mayWatch` for the folder
    watcher, Process Existing refused unless ready). `consentRequest(for:) -> ConsentRequest?` +
    `granting(_:expectedEndpoint:in:at:)` (rounded up to the next whole second) for Settings' confirmation. Grants:
    `AppSettings.uploadGrants`, `CustomEndpointIdentity` (scheme + host + port).
  - `SetupFlow` (5 `SetupStep`s, `showsBack`, `primary` title/enabled/`SetupPrimaryAction`, `advance()`, `back()`,
    `choose(_:)`), `SetupCards.make(physicalMemoryBytes:)` (the two step-3 cards), `ClairicPricing.perThousandText()`,
    `TryIt.apply(_:entry:to:)` (step 4 from a `ScreenshotEvent`), `ConnectionTestText.failure(_:backend:)`.
- **Brand/**
  - `IconGeometry.appIcon` / `.menuBarGlyph`: unit-square corners and sparkle of the app icon and the menu bar glyph.
- **Settings/**
  - `AppSettings`: all settings with defaults; `encoded()` / `AppSettings.decode(_:)` (missing/bad keys → defaults).
    A new setting needs a `CodingKeys` case and an `init(from:)` line; `SettingsTests.testEveryPropertyRoundTrips` checks both.
    `showRenameToast` (default true) and `playRenameSound` (default false) drive the toast and the sound.
    Toggle Finder metadata with `writeFinderMetadata`. Show the Clairic privacy notice until `hasSeenPrivacyNotice`.
  - `subfolderRule: SubfolderRule` (default `.off`; an unknown stored value decodes as `.off`). Settings' words:
    `SubfolderSettingsText` (`title(for:)`, `example(rule:folderName:style:renameEnabled:capturedAt:timeZone:)`,
    `note(for:)`, `leftAlone`, `warning(_:folderName:)`); `OrganizedFolderStatus.check(_:)` → `.ok` / `.missing` /
    `.unreadable`.
  - `filenameCasing`, `filenameDatePrefix` (→ `filenameStyle`), `searchShortcut: HotKeyShortcut` (default ⌥⌘S; a stored
    shortcut that `HotKeyRules` refuses decodes as the default).
  - `opensRecordedSince: Date?` (clean-up ticket 04): when Shotkeeper started recording opens. It is nil in older
    files. `startCountingOpens(at:) -> Bool` sets it only when it is nil; the app calls it once the index opens at launch.
  - `cleanUpAge: CleanUpAge` (clean-up ticket 06, default 3 months): Clean Up's Never opened age, chosen in the
    window. Missing or unknown values decode as the default.
  - `HotKeyShortcut(keyCode:modifiers:)` (`kVK_*` key code + `Modifiers`): `displayString` ("⌥⌘S"), `spokenName`.
    `HotKeyRules.problem(with:)` → `HotKeyProblem?` (needs ⌘ or ⌃, plain ⌘ is left to apps, known macOS shortcuts);
    `registrationProblem(status:)` for a `RegisterEventHotKey` failure; `HotKeyProblem.message(for:)`.
  - `CredentialStore`, `CredentialKey.cloudflareAPIToken`, `.customEndpointAPIKey`, `InMemoryCredentialStore`.
- **Release/** (release job only, not the app; called by `shotkeeper-cli release-plan`)
  - `ReleasePlan.make(tag:previousTag:changelog:)` → `marketingVersion`, `buildNumber` (MAJOR×10000+MINOR×100+PATCH),
    `tag`, `archiveName` (`Shotkeeper-<version>.zip`), `title`, `notesMarkdown`, `notesHTML`; `outputFiles` (`notes.md`,
    `Shotkeeper-<version>.html`), `githubOutput(directory:)`. Throws `ReleasePlanError`, whose `message` is the log line.
- **Runtime/**
  - `ModelCatalog.all` (4-bit, 3-bit, 2-bit `ModelVariant`s with pinned revisions, sizes, min RAM, warnings).
  - `BackendRecommender.recommend(physicalMemoryBytes:)` (use `ProcessInfo.processInfo.physicalMemory`) →
    `BackendRecommendation(recommended:alternatives:notes:)` with ready-to-show titles, details, and warnings.
  - `MLXRuntimePlan(applicationSupport:uvPath:python3Path:)`: `installCommands`, `isSupportedPython(versionOutput:)`
    (needed only without uv), `downloadCommand(for:)`, `localModelDirectory(for:)`, `serverCommand(model:port:)`,
    `healthURL(port:)`, `chatCompletionsURL(port:)`. Commands are argv arrays: run them without a shell.
  - `DownloadStats(totalBytes:)`: `record(bytes:at:)` → `bytesText` ("4.1 of 9.1 GB"), `speedText`, `timeLeftText`, `summary`
    (speed over the last 10 s). `DiskSpaceCheck.evaluate(availableBytes:downloadBytes:alreadyOnDisk:needsRuntime:)` →
    `.enough` / `.notEnough` with a `message` (rest of the download + 1 GB runtime + 2 GB margin; unknown free space allows).
  - `IdlePolicy(idleTimeoutMinutes:)`: `shouldStop(lastActivity:now:inFlight:)`. `RestartPolicy`: `recordCrash(at:)` →
    `.restart(after:)` / `.giveUp`; `reset()` when the user retries.
