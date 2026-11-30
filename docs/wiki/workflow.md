# Workflow

How feature work and wiki upkeep are organised. Related: [index](index.md), [environment](environment.md).

## Specs and tickets
- 2026-11-28: Parag decided that specs stay as files in `docs/specs/` (requirements verbatim from Parag, never
  edited), not GitHub issues. Reason given in the question: the repo is public since 2026-11-22, so issues would be
  public. Prior art: `docs/specs/ui-polish-2026-11.md`.

## Wiki lint
- 2026-11-28: Parag approved a weekly wiki lint on **Gemini 4 Hydrogen** (T3 provider `antigravity`, model
  `gemini-4-hydrogen`, `thought_level: high`). T3 scheduled task `scheduled-task:dfd40791-3543-42be-9121-768973dc7f2d`,
  Mondays 09:00 (first run 2026-11-30 08:00 UTC). The task runs read-only and posts its report to a separate thread.
  It checks index coverage, contradictions, claims that have been overtaken but not marked superseded, undated code
  claims, answered open questions and broken links, all against `origin/main`. The scheduled run only hands the work
  to the Hydrogen delegate. If that model is unavailable, the run reports it and does not fall back to another model.
  The chief of staff turns the findings into wiki edits.

## Agent concurrency
- 2026-11-28: Parag set a cap of **at most 4 subagents at a time**. Five research agents had been started; the
  distribution research (signing, notarization, Sparkle) was cancelled and is re-run when a slot frees.

## Roadmap
- 2026-11-28: Parag approved all eight candidate features ("let's do all of it"): search filters, copying a
  screenshot's text, Shortcuts and Spotlight, sorting into subfolders, fixing or re-running a title, clean-up help
  (duplicates, old screenshots), more capture types (screen recordings, clipboard), and signed, notarized builds with
  auto-update. Plus a fix for the Clairic price before the promo ends on 2026-12-01. The research notes and the code
  survey come first ([roadmap-survey](roadmap-survey.md) once it is written), then specs in `docs/specs/`.
- 2026-11-28: disk had 14 GB free, below the 15 GB floor (see [environment](environment.md)). Most of the space is in
  other projects' T3 worktrees, which are not this project's to delete. Docker builds are on hold until Parag frees space.
  *Resolved the same day:* Parag chose to delete only stale worktrees. Of the 47 clean easysocial worktrees, 44 had a
  commit on 2026-11-27 or 2026-11-28, so they were probably in use. Only the 3 clean ones older than 3 days were removed
  (`git worktree remove`, which keeps their branches): easysocial-api `research/template-volume-by-source`,
  `research/meta-template-ttl-api` and `t3/triage-issue-1994`. Afterwards there was 19 GB free; the free space moves
  with other projects' activity, so check `df -h /` before starting parallel Docker builds.
- 2026-11-28: **Parag's decisions on scope.**
  - Feature 8 becomes **auto-update only**: there is no Apple Developer Program membership, so the build stays
    ad-hoc signed and is not notarized. Research: `../research/auto-update.md` (once written).
  - Clean-up: **move to Trash** after the user confirms a list they ticked, with Undo. This needs a written exception
    to the AGENTS.md rule "never delete or overwrite a user file"; the clean-up spec adds it. Moving to the Trash
    still never replaces a file.
- 2026-11-28: **Clairic price after the promo:** no code change is needed. At `295df83`, `SetupCopy.swift` already
  uses the standard $0.24 per M input tokens ($1.98 per 1,000 screenshots, shown as "About $2"). Only README and wiki
  wording that calls the promo current needs updating after 2026-12-01. Source:
  [../research/clairic/pricing-2026-11-28.md](../research/clairic/pricing-2026-11-28.md). The pricing page also lists
  `@cf/cloudflare/clairic-flash`, which stays at $0.10 per M; it is untested.
- 2026-11-28: **More decisions from Parag**, answering the survey's open questions
  ([roadmap-survey](roadmap-survey.md)):
  - Re-analyse (#5): an explicit "Analyse Again" on one screenshot is the user's request to upload it, **but only if
    the current backend's destination is allowed at that moment**. Otherwise it asks first. CODING_STANDARDS #2 is
    reworded once, in the consent prefactor PR (survey prefactor 6), before #5 and #7.
  - Auto-update (#8): **Sparkle is allowed** as the one exception to "no third-party dependencies" (2026-11-21), with a
    pinned version and the exception written into the docs.
  - Clipboard capture (#7): **on by default** (Parag chose this over the recommended opt-in). Folder and filename
    exclusions cannot match these screenshots. Open: whether the pasteboard privacy prompt on newer macOS makes on by
    default unworkable; see `../research/capture-types.md` once it is written.
  - Copy text (#2): **full on-device OCR with Apple Vision**. The text goes in the index, where it can be searched and
    copied, and can be added to existing screenshots on request. The model's `key_text` stays as it is.
  - Prefactor A (named index columns, settings round-trip test, index change feed, row builder) started 2026-11-28 on
    branch `t3/prefactor-index`.
- 2026-11-28: **Spotlight/Shortcuts/OCR research** ([../research/spotlight-shortcuts-ocr.md](../research/spotlight-shortcuts-ocr.md)).
  - The note worries that the CI artifact may be fully unsigned (`CODE_SIGNING_ALLOWED=NO`). It is not: as of
    `295df83`, `ci.yml:180-187` ad-hoc signs the Release app (`codesign --force --deep --sign -`) and verifies it.
    Whether Core Spotlight accepts an *ad-hoc* signature is still undocumented and needs a real-Mac check before the
    Spotlight spec is final.
  - OCR timing follows from Parag's choice that the text is searchable: OCR runs when a screenshot is indexed. The
    default minimum text height (1/32 of image height) and the speed per image need measuring on real screenshots.
  - Left for the Spotlight spec (wave 3), to ask Parag then: keep macOS 14 as the minimum (macOS 15+ for
    `IndexedEntity`/`FileEntity`)? A Shotkeeper section in Spotlight, given that plain Spotlight already finds the
    text, tags and comment (possible duplicate results)? What should opening a Spotlight result do?

## UI design step
- 2026-11-28: Parag asked that new UI be designed with the **frontend-design** skill
  (`/root/.claude/plugins/cache/anthropic-plugin-directory/frontend-design/1.1.1-0fbfda5a91f4/skills/frontend-design/SKILL.md`).
  How it fits:
  - Every spec with UI gets a design pass after the spec and before the tickets. A design agent reads the skill, the
    spec, `../specs/ui-polish-2026-11.md`, [appkit-gotchas](appkit-gotchas.md) and the latest CI snapshot PNGs, and writes
    `docs/design/<feature>.md`: layout as ASCII wireframes, hierarchy, every piece of copy, the states (empty, error,
    loading, many results) and keyboard behaviour. It also produces an HTML mockup, which I render for Parag to approve.
    Tickets cite the approved design note.
  - The skill's rule "where the brief pins down a visual direction, follow it exactly" applies: the ui-polish spec
    already fixes the identity (SF system font, semantic colours, indigo #5856D6/#5E5CE6 only for brand moments, light
    and dark). So the design pass makes choices about layout, hierarchy, copy and interaction within native macOS
    conventions. It does not invent a new palette or typeface. Its "spend boldness in one place" and writing rules
    (sentence case, plain verbs, an action keeps its name through the flow, errors say how to fix them) apply in full.
  - The HTML mockup is for review only. CI snapshot PNGs of the real SwiftUI views stay the acceptance check.
- 2026-11-28: **Capture research** ([../research/capture-types.md](../research/capture-types.md)). No backend accepts
  video, so recordings become still frames on the Mac (AVFoundation, app side, behind a seam). Four frames cost about
  3.5× a screenshot on Clairic; one tiled image costs the same as a screenshot. Clipboard: Apple documents no way to
  tell a screenshot from any other copied image, and from macOS 27.2 reading a copied image in the background
  probably shows a privacy alert until the user chooses "Always Allow". That conflicts with Parag's "on by default"
  decision (above), so it went back to Parag.
  - Side finding: OpenRouter's endpoint list for Inkling 2 Mini changed after 2026-11-22: six endpoints and $0.06/M
    input. `../research/openrouter.md`, the `provider.only` pin and the ZDR checks need re-checking.
- 2026-11-28: **Feature 7 dropped.** After the capture research, Parag dropped **both clipboard capture and screen
  recordings**: "Drop clipboard capture", "drop screen recording feature too". This supersedes the clipboard
  "on by default" decision above. `../research/capture-types.md` stays as the record of why. With only #5 left
  needing the consent change, it moves into the #5 (fix or re-run a title) work instead of a separate prefactor PR.
  The remaining roadmap is features 1–6 and 8 (auto-update only).
- 2026-11-28: **Auto-update research** ([../research/auto-update.md](../research/auto-update.md), from docs and
  Sparkle 2.10.1 source; not run on a Mac). Sparkle works on an ad-hoc build, but each update is a new code identity.
  That probably means up to 3 keychain dialogs per update (Cloudflare token, OpenRouter key, custom-endpoint key: the
  file-based keychain) and the Desktop privacy prompt again. Quarantine only affects the first install. The EdDSA
  private key can never be replaced without a Developer ID, so losing it ends auto-update for installed copies.
  `CURRENT_PROJECT_VERSION` is fixed at "1" (as of `295df83`) and must increase with every release. Went back to
  Parag: the prompts versus a self-signed certificate versus Developer ID.
- 2026-11-28: **Auto-update decisions (Parag):** use a **self-signed certificate, tested first**. Parag creates one
  certificate in Keychain Access, CI signs with it, and a build N → N+1 update is tested on Parag's Mac, counting the
  keychain and Desktop prompts. If prompts remain, the choice goes back to Parag. Update checks are **manual only**: a
  "Check for Updates…" menu item, no automatic checks. Parag also has to create the Sparkle EdDSA key (see the
  research note's checklist).
- 2026-11-28: **Lesson (process):** `git add docs` in the chief-of-staff's commit `0a5505f` swept in the wave 1 spec
  while its agent was still writing it. While agents write to the shared checkout, stage named paths only.
- 2026-11-28: **Wave 1 spec** written: [../specs/search-filters-and-text-2026-11.md](../specs/search-filters-and-text-2026-11.md)
  (first version in `0a5505f`). Test seams proposed: `ScreenshotIndex` public API, `SearchWindowState`, and a new
  `TextRecognizer` port behind `TextRecognitionRunner`. Went to Parag for confirmation together with the spec's
  judgement calls.
- 2026-11-28: **Prefactor A** opened as PR #9 (`e09b0eb`): `ScreenshotIndex.columns`, frozen-schema migration test,
  settings round-trip test, `changes()` feed, `IndexedScreenshot.testRow`. Details: [prefactor-index](prefactor-index.md)
  (on that branch).
- 2026-11-28: **OpenRouter re-check** ("Re-check 2026-11-28" in [../research/openrouter.md](../research/openrouter.md)):
  the consent text is still accurate and no privacy change is needed. The `provider.only` pin reaches
  `primeintellect/fp4`, `io-net/nvfp4` and the priority tier `primeintellect/fast`, all ZDR. The `fast` tier bills
  2.5× ($0.15/$0.60 per M), and `service_tier: "default"` would keep requests off it. Planned as a small PR together
  with the out-of-date README/wiki prices (Prime Intellect standard is now $0.06/$0.24) and the Clairic promo wording.
- 2026-11-28: Parag **confirmed the wave 1 test seams** and left all of the spec's judgement calls unticked, which
  accepts them: OCR always on with no setting, and Pause does not stop it; ⇧⌘C copies the text; OCR text is in the
  search match, weighted far below the title; Copy Text reads a never-read screenshot on demand; one source at a
  time; type filter = the seven chips; a tag click clears all filters.
- 2026-11-28: **Review of PR #9 (head `e09b0eb`): fix first.** The `macos-app` job failed: a test helper used
  `AsyncSequence.Failure` (macOS 15+) while the package targets 14. The author had reported done on a Linux run
  only, reasoning that no app code was touched. Also, two column PRs could still share migration 3 silently, because
  identical added lines merge cleanly. A fix agent was started the same day.
  - **Lesson → environment:** AGENTS.md gained a line saying Linux green does not prove a macOS build; core-only
    changes need `macos-app` green too (commit on `t3/roadmap-2026-11`).
- 2026-11-28: PR #9 fixes pushed (`bb786fe`; both CI jobs green, runs 46127211459/46127216459); a re-check was started.
  **PR #10** (prefactor B, head `06d1aea`, both jobs green) opened: `CaptureSources`, `FileActions` (+ one file per
  feature), `SearchResultActions`, `WorkspaceActions`, `SearchKeyMap` in core, `scripts/lint.sh` with per-line
  `lint-allow` comments, and per-screen snapshot tests ([prefactor-app](prefactor-app.md) on that branch). Note:
  `CaptureSources` was designed for feature 7, which Parag had dropped by then; the review was asked to judge it.
  **PR #11** (OpenRouter `service_tier: "default"` + README refresh, head `7edf4b0`) opened. Reviews of #10 and #11 were started.
- 2026-11-28: **Wave 1 design pass** done: [../design/search-filters-and-text.md](../design/search-filters-and-text.md) +
  mockup. Date/Source pills at the end of the chip row (⌘D/⌘S open in-panel pickers); Copy Text as a Live-Text-style
  badge on the preview image (the one bold choice). Departures from the polish spec: picker fields take focus while
  open, Esc order picker → clear → close, "Clear filters" button. Sent to Parag for approval. Practical note: the
  mockup's 880 px panel overflows the 728 px render frame; it was shown through a `body{zoom:.8}` copy in /tmp.
- 2026-11-28: Parag **approved the wave 1 design** and left all four polish-spec departures unticked, which accepts
  them: picker focus, Esc order, "Clear filters", menu bar items.
- 2026-11-28: **PR #9 merged** (`b5c2984`, head `bb786fe`) after a re-check verdict of "merge". That re-check
  simulated two column PRs merged with "keep both": the suite fails. Follow-up: `shippedColumns` is a dictionary
  literal, so a duplicate key crashes the run (signal 4) instead of failing the test. It should become ordered pairs
  with a uniqueness assert.
- 2026-11-28: **PR #10 review: fix first**, no blockers. Behaviour is preserved. The lint misses Swift 6 access-level
  imports (`public import AppKit`), `NSWorkspace.recycle` and POSIX deletes, and accepts a `lint-allow` marker with
  no reason or one inside a string. The `CaptureSources` docs still describe dropped feature 7; the reviewer advised
  keeping the type and rewording it. **PR #11 review: fix first**: README overstates shortcut-conflict detection;
  the research it cites must reach main first (this docs branch); it lacked a wiki line (added to
  [openrouter-backend](openrouter-backend.md)); `macos-app` failed once in the actool step, probably a flake.
- 2026-11-28: **Wave 2 spec** ([../specs/subfolders-and-retitle-2026-11.md](../specs/subfolders-and-retitle-2026-11.md),
  `d82de8d`). Parag **accepted all 15 recommended decisions**: sort modes Off / By type / By app or site / By type then
  app or site; fixed type folder names; unknown app → "Other" (or the type folder in two-level mode); subfolders only
  inside the organized folder; "Sort Existing" only touches files still where Shotkeeper put them, asks with counts
  first and uploads nothing; ⌘E edits the name, ⇧⌘E runs Analyse Again; when the destination isn't allowed, the
  existing Settings question (a lasting grant); a hand-typed name is kept (the model's title is offered as "Use This
  Name"); restored-by-undo files keep their name; Analyse Again applies current rename/move/sort settings; undo
  restores name and place only; exclusions and Pause refuse; Analyse Again jumps the queue; leaving the panel cancels
  a name edit; a failed Analyse Again leaves the row as it was. Consent: `ProcessExistingAuthorization` becomes
  `UserUploadAuthorization`, and CODING_STANDARDS #2 is reworded in the same PR.
- 2026-11-28: **PR #10 re-check: merge once `macos-app` is green.** Every fix was proven with planted files and a
  simulated "keep both" merge. The chief of staff fixed the remaining doc-comment nit directly (`903b3fc`).
- 2026-11-28: **Auto-update spec** ([../specs/auto-update-2026-11.md](../specs/auto-update-2026-11.md), `b87c047`).
  Parag's answers:
  - The N → N+1 prompt test uses **the first two real releases** (0.2.0 → 0.2.1). Recommended was private test
    releases; Parag chose real ones. They are public before the prompt count is known.
  - **No required approval per release**: Parag ticked "You approve each release" to change it. The `release`
    environment keeps its tag restriction (`v*`) and secrets, but has no required reviewer.
  - Accepted: feed on GitHub Releases (`releases/latest/download/appcast.xml`, redirect checked in the first
    release); `CHANGELOG.md` section required per release; tag `vMAJOR.MINOR.PATCH` with build number
    MAJOR×10000+MINOR×100+PATCH (no betas).
  - The spec's other calls stand (two jobs, build without secrets / sign without build tools; Sparkle pinned
    2.10.1; `SUAllowsAutomaticUpdates = false`; no design pass, since the UI is one menu row).
  - Before the app work: Parag must create the self-signed certificate and Sparkle's EdDSA keys (spec checklist P1/P2).
- 2026-11-28: **Wave 1 ticket 01** opened as draft PR #13 into `t3/wave1-search` (`3e6fb13`): migration 3
  (four text columns, FTS rebuilt with `recognized_text`, weights 10/6/3/1/2/0.5, three indexes),
  `setRecognizedText(…ifContentHash:)`, `newestPendingTextRow()`. Review started.
  - The worktree came from the parent's docs branch, not the integration branch; the brief's `git switch` step
    caught it. Keep that step in every implementer brief.
- 2026-11-28: **Bottleneck: macOS CI.** PRs #10, #12 and #13 all waited on `macos-app` at once, and every docs push
  to #12 restarted its run. Rule from now on: batch docs pushes to an open docs PR. Candidate improvement (after
  #10 merges, since it edits `ci.yml`): skip `macos-app` for docs-only changes (`paths-ignore` for `docs/**`, `*.md`).
- 2026-11-28: **PR #10 merged** (`000310c`, head `903b3fc`); `t3/wave1-search` fast-forwarded to it.
- 2026-11-28: **PR #13 review: merge into integration once `macos-app` is green**, no blockers or should-fix. Proven
  with a throwaway test: a 3,000-row v2 database with an injected failure after the FTS drop rolls back to v2 intact,
  and the retry migrates cleanly (FTS `integrity-check` passes after insert, update, delete and upsert). Query plans
  use the new indexes. Nits left for the wave 1 final review: migration 3 builds SQL from the live `ftsColumns` list
  (freeze a copy); a partial index on the pending sort; a note in ticket 08 that a failed re-read drops old text.
- 2026-11-28: **Auto-update tickets** (13, `docs/specs/auto-update-2026-11/tickets/`): 01 release plan + CLI +
  CHANGELOG and 06 signing scripts have no blockers; 02–05 are Parag's P1–P4; 07 Sparkle + menu row; 08 public key;
  09 release workflow; 10 README; 11 publish 0.2.0; 12 the P5 test with 0.2.1; 13 record the results. Ticket 05 asks
  Parag for a tag ruleset, which replaces the dropped reviewer as the guard against a wrong tag.
- 2026-11-28: **PR #12 merged** (`74a641f`, head `5eaac60`; docs), then **PR #11 merged** (`0e755e8`, head `92aa001`;
  OpenRouter `service_tier: "default"` + README). PR #13 conflicted with `t3/wave1-search` after the fast-forward to
  #10 (`shippedColumns` changed to pairs). The chief of staff resolved it (`49aef72`: pairs plus `(3, […])`; lint ok,
  429 Linux tests pass). Docs commits made after `5eaac60` stay on `t3/roadmap-2026-11` for the next docs PR.
- 2026-11-28: Parag **approved the wave 2 design** ([../design/subfolders-and-retitle.md](../design/subfolders-and-retitle.md))
  and left all departures unticked, which accepts them. **Spelling: American everywhere**, so the action is
  **"Analyze Again"**. The spec and design text say "Analyse"; Parag's quoted requirement stays verbatim, and
  everything else (synthesis, design strings, code) uses "Analyze".
- 2026-11-28: **Clean-up spec** drafted ([../specs/clean-up-2026-11.md](../specs/clean-up-2026-11.md)). Exact
  duplicates are found by size grouping, then a full hash, then a byte-for-byte compare before each move (size + mtime
  + 64 KiB would miss `cp` copies). A research note must come first: Finder "Put Back" with `trashItem` vs
  `NSWorkspace.recycle`, what updates `kMDItemLastUsedDate`, and the Trash URL `trashItem` returns. 12 decisions went
  to Parag.
- 2026-11-28: Draft PRs **#15** (auto-update 01: `ReleasePlan` + `release-plan` CLI + CHANGELOG, into
  `t3/auto-update`; Sparkle's release-notes naming confirmed at `generate_appcast/ArchiveItem.swift:419-446`) and
  **#16** (wave 1 02: date filter, into `t3/wave1-search`) opened; both wait on `macos-app`.
- 2026-11-28: Parag **accepted all 12 clean-up recommendations**: exact copies only (byte-compared before each
  move); a group needs at least one indexed screenshot; extra copies are pre-ticked, never-opened ones are not;
  "opened" = any Shotkeeper action on it or macOS's last-used date; opened once means never listed; with no macOS
  record it is listed with a note; "old" defaults to 3 months (1/3/6/12, counted from when taken); restored-by-undo
  files are never listed and are the copy kept; a trashed row stays marked trashed until the Trash is emptied;
  menu Undo takes back the whole last batch (also wave 2's Sort Existing); the Trash call follows the research;
  a separate Clean Up window from the menu bar.
- 2026-11-28: **PR #14 merged into `t3/wave1-search`** (`e25049c`; wave 1 ticket 05, the Vision measurement tool).
  `macos-app` type-checked it and ran it on two generated images, both green. Handed to Parag to run (instructions:
  `docs/research/vision-ocr-settings.md` "How to run (Parag)"). Ticket 04 waits for the results.
- 2026-11-28: **PR #13 merged into `t3/wave1-search`** (`be7e4ad`, head `49aef72`; wave 1 ticket 01). Tickets 04 and 06
  are now unblocked (04 still needs Parag's Vision numbers before it merges).
- 2026-11-28: **PR #15 review: fix first** (one should-fix). Release-notes escaping went per `Character`, so `<`+ZWJ and
  `]]>`+ZWJ slipped through and could break the appcast's CDATA. The chief of staff fixed it (`089ef62`: per-scalar
  escaping and a duplicate-section error, two tests, 439 Linux tests pass). Merge into `t3/auto-update` once CI is green.
- 2026-11-28: **PR #16 review: merge into integration**, no blockers. Should-fix: the index search and the panel
  could use different clocks and calendars after a time-zone change (pass `now`/`calendar` into `index.search`, use
  `Calendar.autoupdatingCurrent`). Nits: cross-year VoiceOver range, default calendar in `DatePicker`, picker 2 pt
  too high. All three new snapshots match the design. The merge was blocked by conflicts with tickets 01/05 now on
  the integration branch, so one agent resolves them and applies the review fixes on #16's branch.
  - **Pattern:** parallel tickets that each create the same wiki page (here `search-filters-and-text.md`) always
    conflict. Next time the first ticket creates the page and later tickets only append to it.
- 2026-11-28: **Wave 2 tickets** (10, `docs/specs/subfolders-and-retitle-2026-11/tickets/`): 01 consent
  (`UserUploadAuthorization` + CODING_STANDARDS #2), 02 `title_source` migration (version 4), 03 queue job kinds,
  04 sort new screenshots, 05 Sort Existing, 06 `reanalyze` in core, 07 Edit name, 08 Analyze Again, 09 Analyze
  Again asks first, 10 integration + real-Mac pass. The integration branch **`t3/wave2` is cut from
  `t3/wave1-search`**, not from main: migration 4 must sit on top of wave 1's migration 3, and the versions test
  requires contiguous numbers. `t3/wave2` takes wave 1's tip as it moves.
- 2026-11-28: **Trash research** ([../research/trash-and-last-used.md](../research/trash-and-last-used.md)): keep
  `FileManager.trashItem` in core `FileOrganizer`, behind `#if canImport(Darwin)` (Linux Foundation lacks it). Put
  Back is best-effort for batches (Apple bug r. 23153124 hits `recycle` too), so the confirmation promises Undo, not
  Put Back. Undo uses `renameNoReplace` from the stored Trash URL; "never opened" and "unknown" can't be told apart
  through `MDItemCopyAttribute`. The network-volume behaviour must be tested on a real Mac before clean-up ships.
  - **Environment idea:** real-Mac checks are piling up across specs (Spotlight with ad-hoc signing, Vision
    settings, Trash on network volumes, Sparkle prompts, date-field Return). Plan: one consolidated Mac checklist
    for Parag per release, built from the specs' real-Mac sections.
- 2026-11-28: **PR #15 merged into `t3/auto-update`** (`b59226b`, head `089ef62`; auto-update ticket 01). Next for
  auto-update: ticket 06 (signing scripts, ad-hoc in CI), then 07 (Sparkle + menu row); 08 waits for Parag's
  public key.
- 2026-11-28: **PR #17 review (consent): fix first**, no blockers. The truth table is unchanged and the new
  CODING_STANDARDS #2 is stricter than the old one. Should-fix: the public `UserUploadAuthorization.init` let app code
  bypass the generation check. The chief of staff made it internal (`d6ceef4`; lint ok, 433 Linux tests pass). The
  "issue only if allowed at the click" guard is assigned to ticket 08. Kept app identifiers that name the
  Process Existing command (accepted deviation).
- 2026-11-28: **PR #16 merged into `t3/wave1-search`** (`6841d92`, head `327a7a0`; wave 1 ticket 02). The chief of
  staff checked `search-date-custom-light.png` from run 46138812725: the picker sits below the row-2 divider, as the
  design says. Ticket 03 (source filter) and 06 (Copy Text) are next on the panel.
- 2026-11-28: Parag **approved the Clean Up design** ([../design/clean-up.md](../design/clean-up.md)) and left all
  departures unticked, which accepts them. One list with two sections; a "Keep" pill; a stack of the ticked
  thumbnails in the footer (the one bold element); a sheet alert with Cancel as the default; ⌘⌫ ignored for 0.5 s and
  on key repeat; rows that change are locked until Check Again; "Show Only Ticked" (⌘T); one "no record" note per
  section. The window has no default button, on purpose.
- 2026-11-28: **PR #18** (wave 1 04, reading text; provisional Apple-default Vision settings
  `vision-r3-accurate-h1/32-lc1`) opened. It cannot merge until Parag's measurement. `t3/wave1-search` took main
  (`c72dbdf`: research notes, docs, #11) so code can cite `docs/research/` on the integration branch.
- 2026-11-28: **Clean-up tickets** (10, `docs/specs/clean-up-2026-11/tickets/`). 01 migration (`last_opened_at`,
  `trashed_from`, `trashed`); 02 `FileOrganizer.trash` with the AGENTS.md exception, CODING_STANDARDS #1 and the lint
  `trash` rule in one PR; 03 undo batches; 04 record opens; 05 list duplicates (read-only); 06 never opened; 07 Move
  to Trash; 08 list out of date; 09 failed Undo and Put Back; 10 integration and the real-Mac pass. The SMB
  network-volume check must pass before clean-up ships.
- 2026-11-28: **PR #20** (wave 2 02, `title_source`, migration 4) opened; review started. **PR #21** (CI triggers:
  one run per PR push, docs-only changes skipped) opened; it carries out the macOS-bottleneck improvement noted above.
- 2026-11-28: **PR #17 merged into `t3/wave2`** (`0139f02`, head `d6ceef4`). **Mistake:** one of its four check runs
  had failed (`macos-app`, pull_request run 46139322159, the actool step), and the merge went ahead on T3's "all
  checks passed" without reading the `gh pr checks` output that was already printed. The same commit passed in
  push run 46139318397, and it is the same actool exception seen on PR #11, with a doubled path `App/App/Shotkeeper`.
  So the merged code is the tested code, but the rule was broken. **Rule:** before every merge, refuse if any line of
  `gh pr checks` is not `pass`. A diagnosis agent was started for the actool step (no retries, root cause only).
  - **Guard added:** `/root/local-dev/shotkeeper-llm/bin/merge-if-green <pr> <sha>` refuses unless the head matches
    and every `gh pr checks` line is `pass`, marks a draft ready, then merges with `--match-head-commit`. All merges
    go through it from now on.
- 2026-11-28: **PR #21 merged** (`117e2b2`): CI runs once per PR push, and docs-only changes are skipped. The PR
  itself showed one run per job instead of two. `main` was merged into `t3/wave1-search` (`d63be6a`), `t3/wave2`
  (`fce1069`) and `t3/auto-update` (`cf37f0d`) so their PRs get the new triggers. All were clean merges, done with
  `merge-if-green` for the PR.
- 2026-11-28: **actool flake: root cause found, in our script.** The step passed relative paths, and actool forwards
  the call to a long-lived `ibtoold` server. When the server that xcodebuild started (cwd `App/`) was still alive,
  it resolved the paths from `App/`, giving `App/App/Shotkeeper/AppIcon.icon`. Calls taking 0.03–0.2 s show the
  server was reused in the failing runs; 2–3 s calls show a new server in the passing one. Fix: absolute
  `$GITHUB_WORKSPACE/...` paths, no retries (PR #22, `7e839a2`). Evidence is in `macos-ci.md` on that branch.
- 2026-11-28: **PR #20 review: code ready**, blocked only by base conflicts (wiki add/add with #17). The reviewer
  proved migration 4 on a 20,000-row v3 database, with an injected failure and a mid-transaction crash snapshot.
  The chief of staff merged the base, combined the wiki page, and tightened the backfill to match the note only as
  the whole note or its last `; ` part, so a quoted error can't match. Tests were added and 437 Linux tests pass
  (`93a3dbb`). Recorded for ticket 06: check `restored_by_undo` before `title_source`.
- 2026-11-28: **PR #19 merged into `t3/auto-update`** (`219a902`, head `5ecddaa`; auto-update 06, signing scripts).
  The review found no blockers. Signing order and flags match Sparkle's live sandboxing page. Hardened Runtime is on
  for Sparkle's parts and off for the app, as the spec says. The downloaded artifact's SHA matched the upload. The
  review also found that the "Lint on macOS" step actually runs in the Linux job (from PR #10's fixes), so the bash
  3.2 claim was never true. Follow-ups: PR A (lint on macOS, against main) and PR B (`OTHER_CODE_SIGN_FLAGS --deep`
  check, `select-xcode.sh` message, a ticket 09 note to dry-run the real-identity path with a throwaway certificate).
- 2026-11-28: **PR #22 merged** (`e852070`): the actool step uses absolute paths (root cause of the flake). `main`
  was merged into the three integration branches again.
- 2026-11-28: **PR #20 merged into `t3/wave2`** (`b12dc4d`, head `93a3dbb`; wave 2 02, migration 4 `title_source`).
  Wave 2 ticket 06 (`reanalyze` in core) is unblocked and waits for a free slot.
- 2026-11-28: **PR #23 review (source filter): fix first.** `macos-app` didn't compile (an escaping closure in
  `SearchView`), so CI produced no snapshots. Should-fix before wave 2 relies on `SourceKey`: width folding and
  whitespace collapsing ("ＧｉｔＨｕｂ" ≠ "GitHub"), and documentation that `rawValue` is a matching key, never a folder or
  display name (use `SourceFacet.displayName`). The SQL, keyboard, strings and the author's four decisions were
  approved. A fix agent started.
  - **Pattern:** two implementers (PR #23 here, and PR #9 earlier) handed back with `macos-app` "pending" and it
    then failed. Fix briefs now say waiting for CI is part of the task.
- 2026-11-28: PRs **#24** (lint on macOS, against main), **#25** (wave 2 03, queue job kinds; under review) and
  **#26** (auto-update 06 follow-ups) opened.
- 2026-11-28: **PR #24 merged** (`f19156b`): lint runs in `macos-app` under `/bin/bash`. Job 140968794035 printed
  "GNU bash, version 3.2.57(1)-release", "lint self-test: ok" and "lint: ok". `main` still needs merging into the
  integration branches. For `t3/auto-update`, #26 also edits the `lint.sh` header, so merge #26 first, then main.
- 2026-11-28: **PR #25 review (queue kinds): fix first**, with one should-fix. A paused job whose attempt then got a
  429 kept showing `.running` (the reviewer proved it with a probe test). The chief of staff fixed it (`45f55b1`):
  job states are published when an attempt ends, `waitUntil` now fails loudly on timeout, and a pause-then-429 test
  was added (454 Linux tests pass). Consent carry is clean: the init is still internal, and the request is dropped
  when the job ends.
- 2026-11-28: Auto-update ticket 07 (Sparkle 2.10.1 + "Check for Updates…") started. It stops and reports if Sparkle
  needs `SUPublicEDKey` to start, which would make it wait for Parag's key (ticket 03/P2).
- 2026-11-28: **PR #26 merged into `t3/auto-update`** (`904283b`; the `OTHER_CODE_SIGN_FLAGS --deep` check, the
  `select-xcode.sh` message, and the ticket 09 note). Main (#24) was then merged into all three integration branches.
  `t3/auto-update` needed a hand resolution (`96e720a`): the old misnamed lint step was dropped from `linux-core`, the
  fake-codesign self-test kept, main's macOS lint step placed before Xcode selection, and both `lint.sh` header notes
  kept. YAML parses, and lint and its self-test pass. CI on the push run verifies the result.
- 2026-11-28: **PR #23 merged into `t3/wave1-search`** (`5bf635b`, head `94a055c`; wave 1 03, source filter). The fix
  agent resolved the build error and the `SourceKey` width/whitespace/URL issues, and checked the snapshots. The chief
  of staff read the `SourceKey` diff before merging. **Left open:** the Source pill always fills its 180 pt limit
  (`.frame(maxWidth:)` at `SearchFilterViews.swift:82`) instead of fitting its text, against the design. It is queued
  as a small polish fix before wave 1 merges to main. `t3/wave1-search` was then merged into `t3/wave2`
  (510 Linux tests pass; the wiki index conflict was combined), so wave 2 ticket 04 can use `SourceKey`.
- 2026-11-28: **PR #25 merged into `t3/wave2`** (`2c691eb`, head `45f55b1`; wave 2 03, queue job kinds with the
  pause/429 state fix). Wave 2 tickets 08–09 (panel) still wait for wave 1's panel tickets; 05 (Sort Existing)
  waits for 04.
- 2026-11-28: **PR #28** (wave 1 06, Copy Text) opened. Its app code had not compiled yet at handback; a review
  started in parallel. Notable deviation: the open panel refreshes on the index change feed (needed for "Reading
  text…" and the waiting copy).
  - **Process correction:** delegated agents refuse to wait on CI (T3 rule: children never watch or poll), so the
  "waiting for CI is part of the task" line in briefs does nothing. The chief of staff watches each PR's checks,
  and a red `macos-app` gets its own fix delegate.
- 2026-11-28: **PR #28 review (Copy Text): fix first**, no blockers. Privacy, the pasteboard (one `.string` item,
  `changeCount` compared in the same main-actor step), keys and badge clicks are all clean. Should-fix: the panel's
  change-feed refresh runs one search per change, which ticket 07's bulk reads would turn into a storm; missing tests
  that hiding unsubscribes and that unlisted rows don't refresh; scroll doesn't follow a re-sort; the badge tooltip is
  likely hidden under `FileDragView`. A fix agent took these plus the Source pill width polish from #23.
- 2026-11-28: PR #28 `macos-app` failed at `f1bcdef`: an old app test (`SearchKeyTranslationTests.testCommandKeys`,
  `AppLogicTests.swift:189`) still asserted that ⇧⌘C maps to nothing; it now maps to `.copyText`. The fix is a
  one-line change to the expectation. It gets applied after the running #28 fix agent pushes, to avoid a push race on
  the branch.
- 2026-11-28: PR #28 fixes pushed (`4e133b6`: debounced feed refresh, hide and unlisted-row tests, scroll follow,
  badge tooltip via `addToolTip`, white symbol, `HuggingMaxWidth` for pills plus a new `search-source-long` snapshot).
  The chief of staff updated the stale ⇧⌘C test (`98b2e4c`). Snapshots still need checking before the merge.
- 2026-11-28: Wave 1 is blocked on Parag's Vision numbers (04 → 07, 08). The Shortcuts and Spotlight spec (wave 3)
  was started so its four open questions can go to Parag early.
- 2026-11-28: **PR #27** (wave 2 06, `reanalyze(rowID:request:)`) opened, with both CI jobs green at handback. It
  refactors `process` into a shared `consentedJob` → `send` path, and the consent time is now the earliest of the file
  dates, the original-name time and `capturedAt`. This touches the privacy choke point, so a full review started
  before the merge. New `TitleKeptReason.renameFailed` needs wording in ticket 08.
- 2026-11-28: PR #28 `macos-app` failed on the new pill width test: a long name measured 170 pt, not 180. A truncated
  `Text` lays out to whole glyphs plus "…", and the design rule is "at most 180 pt". The chief of staff relaxed the test
  to ≤ 180 and > 160 (`6575064`).
- 2026-11-28: **PR #29** (auto-update 07: Sparkle 2.10.1 and the "Check for Updates…" row) is green but **parked**.
  Sparkle refuses to start without `SUPublicEDKey` when `SUVerifyUpdateBeforeExtraction` is on
  (`SPUUpdater.m:340-352` at 2.10.1) and shows an alert at every launch. It merges together with ticket 08 once
  Parag's public key exists. Confirmed keys: `SUEnableAutomaticChecks` false (no prompt), `SUAllowsAutomaticUpdates`
  false (hides the auto-install checkbox). The CI flake "Download the app artifact back" got "Artifact not found"
  10 ms after upload once; it is recorded, not worked around.
- 2026-11-28: **PR #27 review (reanalyze): fix first**, no blockers. The privacy choke point holds and `process`
  behaviour is unchanged (`ConsentedJob` has a `fileprivate` init). Should-fix: a hand rename or Undo during the
  analysis leaves a ghost row, because `save` upserts by path (proven with a probe); and the post-prepare consent date
  re-read is untested. Also make `UserUploadAuthorization.target` a `let`. A fix agent started.
- 2026-11-28: **Wave 3 decisions (Parag):** D2 = **rely on macOS** (no Shotkeeper items in system Spotlight; Shortcuts
  actions only), so D3/D4 are moot. D1 = **require macOS 15**, against the recommendation to keep 14: the app's minimum
  rises to macOS 15 (package, project, README, AGENTS.md availability note), and `FileEntity`/`IndexedEntity` become
  available. Probe: Parag said **"use my mac agent to do this yourself"**, so the real-Mac probe runs on Parag's MacBook
  Air through T3 linked environment `244d7f38-…` ("Parag’s MacBook Air", full access). The repo was cloned there to
  `/Users/paragrudani/Projects/shotkeeper` and registered as T3 project `mcp:e9fb7d29-…`.
  - **Environment, big change:** agents can now run real-Mac checks themselves. Use it carefully: it is Parag's
    personal Mac. Agents work only in the project folder and temporary folders, change no system settings, never touch
    Parag's own screenshots or files without asking, and clean up anything they install.
- 2026-11-28: **PR #27 merged into `t3/wave2`** (`b91ee04`, head `32f60a9`; wave 2 06, reanalyze in core). The fix
  agent closed the ghost row (re-read by id after `send`), added the consent re-read test, made
  `UserUploadAuthorization.target` a `let` and added a `.notDone` refusal, with each rule mutation-checked. PR #30
  (subfolders) will now conflict in `ScreenshotProcessor` property visibility and `destinationFolder`; it also owes the
  "Analyze Again moves to the new type's folder" test. Started: review of #30, the macOS 15 minimum PR (against main)
  and the Mac probe on Parag's MacBook Air.
- 2026-11-28: **PR #28 merged into `t3/wave1-search`** (`c4b239c`; wave 1 06, Copy Text). The chief of staff checked
  `search-text-copied-light`, `search-text-failed-dark` and `search-source-long-dark` from run 46145736511 before
  merging. The badge, the white warning symbol and the pills now hug their text; a long source is cut off with its ✕.
- 2026-11-28: **PR #31** (macOS 15 minimum, against main) opened. The chief of staff replaced an unverified API example
  in the AGENTS.md availability line (`defa6d8`). Known conflicts with the new minimum: wave 1 spec story 50 and
  ticket 04 mention macOS 14; specs stay verbatim, and the wiki records that D1 supersedes them.
- 2026-11-28: **PR #30 review (subfolders): fix first.** No path escape or overwrite. Symlinks at either level fall
  back to the organized folder's root, NFD/NFC and letter-case spellings reuse one folder, and the 255-byte cap holds.
  Blocker: it conflicts with #27, and Analyze Again would move a sorted file back to the root, so one `place` and
  `destination(for:)` are needed for both paths. Should-fix: invisible format characters (U+200E/F, FEFF, 00AD, 2060,
  061C) pass the sanitiser and create look-alike folders. `SourceKey.fold` has the same gap, fixed in a separate
  wave 1 PR. Two fix agents started.
- 2026-11-28: **PR #31 merged** (`6805e4c`): Shotkeeper's minimum is macOS 15. Main was merged cleanly into
  `t3/wave1-search` (`7b6a1c4`), `t3/wave2` (`1f57f2f`) and `t3/auto-update` (`ccc6a65`); their push runs check the
  result.
- 2026-11-28: **PR #32** (`SourceKey.fold` drops Cf format characters, keeps ZWJ/ZWNJ) opened against
  `t3/wave1-search`. The display name can still carry an invisible mark; folder names are covered by #30's sanitiser
  fix (same Cf rule). On Linux, Foundation's diacritic folding already strips U+200C; macOS is unchecked.
- 2026-11-28: PR #30 fixes pushed (`256abfc` merge with #27, `b16e40e` fixes). There is now **one placement path**:
  `destination(for:)` plus the `Destination`-based `place` with `Placement.failed`, used by both `process` and
  `reanalyze`. Analyze Again moves to the new type's folder (mutation-checked). The sanitiser drops Cf except
  ZWNJ/ZWJ and trims dashes at both ends ("../../etc" → "etc"). Known limits recorded in the wiki: a ZWJ inside a word
  can still make a look-alike name; subdivision flags lose their tags. 597 Linux tests pass.
- 2026-11-28: Parag: **"use my mac agent for the text measurement too."** The Mac agent runs it in two parts.
  Part A measures accuracy on ~20 synthetic screenshots rendered on the Mac with known strings. Part B measures
  speed and memory on Parag's 20 newest real screenshots, through symlinks, timing and memory only. **Privacy
  choice (chief of staff):** the agent must never open or view Parag's real screenshots or read text recognized from
  them, because anything an agent reads leaves the Mac through the model API. That is why accuracy uses synthetic
  images, not Parag's own as ticket 05 first planned. Results come back in the agent's message; the chief of staff
  writes them into `docs/research/vision-ocr-settings.md`.
- 2026-11-28: **Mac probe results** (Parag's MacBook Air: macOS 27.0.1, **no Xcode**, Command Line Tools 27.2 with
  Swift 6.4.2).
  - Shortcuts discovery is **blocked**. Actions are found only through the build-time `Metadata.appintents`, written
    by `appintentsmetadataprocessor`, which ships only with Xcode. `shortcuts run` takes only user shortcuts.
  - Plain Spotlight, using Shotkeeper's own xattr writer: the **Finder tag and Finder comment were found** by `mdfind`
    within 20 s. **The word drawn in the image was not found** within about 12 minutes (`kMDItemTextContent` null).
    So D2 (rely on macOS) holds for tags and comments, but any README claim that "image text is searchable in
    Spotlight" must wait for an overnight check.
  - Temp folders and hidden `.build/` are not indexed by Spotlight; non-hidden `build/` is. The agent cleaned up
    fully.
  - Next for Shortcuts: build the probe in the `macos-app` CI job (it has Xcode), then the Mac agent installs the
    artifact and Parag does one check by hand in Shortcuts → Apps. Or Parag installs Xcode. This went to Parag.
- 2026-11-28: Parag chose: **CI builds the Shortcuts probe, the Mac agent installs it, and Parag checks Shortcuts →
  Apps once**. Also: **no README claim about image text in Spotlight until an overnight check**. Throwaway branch
  `t3/probe-shortcuts` has its own `probe.yml`; it is never merged. The overnight check: two generated PNGs in
  `~/Projects/shotkeeper/build/spotlight-overnight/` on the Mac, and a one-off T3 scheduled task for
  2026-11-29 08:00 UTC that checks `mdfind` through the Mac agent and then deletes the folder.
- 2026-11-28: **PR #32 merged into `t3/wave1-search`** (`ce535e1`): `SourceKey.fold` drops Cf characters. `t3/wave2`
  still needs to take the wave 1 tip after #30 merges.
- 2026-11-28: Overnight Spotlight check set up on the Mac (18:56 IST). Both PNGs had no text and were not yet
  indexed at first reading. The agent stores the words reversed in `render.swift`, because the first run's `mdfind`
  matched the script itself, not the images. The scheduled check now also runs `grep -rl qzovernight .` to prove no
  text file caused a hit. **Parag's Mac is on IST (UTC+5:30).**
- 2026-11-28: **PR #30 merged into `t3/wave2`** (`59cfd16`; wave 2 04, subfolders). Then `t3/wave1-search` (Copy
  Text, #32) was merged into `t3/wave2` (`b413b1b`; the index conflict was combined, 622 Linux tests pass).
- 2026-11-28: **Shortcuts probe built in CI** (run 46149736973, `t3/probe-shortcuts` at `c1f3b4e`).
  `Metadata.appintents` lists `FindProbeScreenshots` and `OpenProbePanel`; the app is ad-hoc signed, bundle id
  `dev.shotkeeper.probe`, macOS 15. The Mac agent installs it, then Parag checks Shortcuts → Apps by hand.
- 2026-11-28: **Vision measurement** on the Mac (M4, 16 GB, macOS 27.0.1, battery), using a synthetic set of 20
  images. `.accurate` found 47–48 of 48 strings at about 0.1 s each; `.fast` was unusable (no code, no Japanese or
  Arabic). Language correction off (on breaks code with "URL (string:"). Automatic detection on. **Parag chose
  1/32** (Apple's default) over the spec rule's 1/128, because every lower height missed one spreadsheet number.
  One 28.9 s first-run outlier means no short timeout. Known errors: junk characters after table numbers, slashed 0
  read as ø. The real-screenshot timing run was skipped: the tool needs `strings.txt`, and the agent wouldn't print
  file names. Constants become `vision-r3-accurate-h1/32-lc0`; an agent is updating PR #18 with them.
- 2026-11-28: **Shortcuts gate passed.** With the CI-built probe (ad-hoc signed, `LSUIElement`, macOS 15 target)
  installed on Parag's Mac (macOS 27.0.1), the Shortcuts editor's action search lists **"Find Probe Screenshots"
  and "Open Probe Panel"** (Parag's screenshot, 2026-11-28). So App Intents work for Shotkeeper's signing; wave 3
  can go ahead. **macOS 27 Shortcuts has no "Apps" sidebar.** App actions show in the shortcut editor's action
  search ("Search for apps and actions"), not in the main window's search, which only finds the user's own
  shortcuts. The chief of staff's first instructions to Parag were wrong on this point. The probe app is being
  removed; branch `t3/probe-shortcuts` can be deleted after.
- 2026-11-28: PR #18 (ticket 04) got the measured settings, the shared "file missing" constant and a
  slow-first-read test (`aa0901b`), and CI is green. It had never been reviewed, so a review started before merge.
- 2026-11-28: Probe app removed from Parag's Mac (bundle id checked before deletion; `lsregister -u`; no process left).
  Branch `t3/probe-shortcuts` is kept as prior art until wave 3 lands, then deleted. Wave 3 tickets started.
- 2026-11-28: **Wave 3 tickets** (6, `docs/specs/shortcuts-spotlight-2026-11/tickets/`): 01 action copy and
  identifiers (Parag approves the copy), 02 `FindScreenshotsRequest` in core, 03 the Find Screenshots action, 04
  Search in Shotkeeper plus the Siri phrase, 05 README/Spotlight wording (blocked on the overnight check), 06
  integration and the real-Mac pass. Integration branch **`t3/wave3` cut from `t3/wave2`** (`b413b1b`).
  **Parag's decisions:** the Find action returns **plain files** (`[IntentFile]`), not `FileEntity`; the remaining
  probe checks (returned file stays in place, the open action brings the panel forward) happen **during the feature
  work**: Parag builds a test shortcut once and the Mac agent runs it.
- 2026-11-28: **Parag approved the Shortcuts wording** ([../design/shortcuts-actions.md](../design/shortcuts-actions.md))
  as recommended. "Find screenshots of ‹Text›" (using Parag's own "of"); parameter "Date" (not the spec's "Taken");
  first type option "Any"; Siri phrases "Search screenshots in Shotkeeper" and "Open Shotkeeper search" (replacing
  the spec's "Find a screenshot in Shotkeeper"); the action titled "Search in Shotkeeper". The permanent identifiers
  (`FindScreenshotsIntent`, `SearchInShotkeeperIntent`, parameters `text/contentType/date/source/limit`, …) are frozen
  from the first release. Tickets 03 and 04 cite `shortcuts-actions.md`, not `shortcuts-spotlight.md`.
- 2026-11-28: **PR #18 review (read text): fix first**, no blockers, and every privacy path was checked. Should-fix:
  an Undo or rename during a read writes a permanent `failed` with "file missing" (the conditional write doesn't check
  the path); a write that keeps throwing makes the runner re-read the same row in a tight loop. Also put tall images
  on the real-Mac list (1/32 is relative to image height). **New finding:** `ProcessingQueueTests` failed once and hung
  once in 6 parallel runs of the full suite (16 workers): `testOfflineHoldsWithoutUsingAttempts`,
  `testProcessingStatusReportsRemaining`. A diagnosis agent was started.
- 2026-11-28: **PR #33 merged into `t3/wave3`** (`5187852`; wave 3 02, `FindScreenshotsRequest`). The review found
  no should-fix items: results match the search window, the +20 lookahead edge is tested, and the request maps cleanly
  onto the frozen identifiers. Wave 3 ticket 03 (the Find Screenshots action) started.
- 2026-11-28: PR #18 fixes pushed (`f97143c`): `setRecognizedText(…ifPath:)` refuses a write after a rename or Undo,
  and the row is read again at its new path; a throwing write ends the pass instead of looping; stored text stays at
  or under 100,000 characters including the marker; a fractional height never reads the image header. Each bug was
  mutation-checked. 559 Linux tests pass. It merges once `macos-app` is green.
- 2026-11-28: **PR #18 merged into `t3/wave1-search`** (`ed0df9e`; wave 1 04, reading text with the measured
  settings). Wave 1 tickets 07 (read on demand) and 08 (Read Text in Existing Screenshots) started in parallel;
  they are the last two before wave 1's final review and merge to main.
- 2026-11-28: **Queue test flake: root cause in the tests, already on main.** Fixed waits counted `Task.yield()`s and
  then carried on: under load a release came before the handler waited, which caused the hang, and a cancelled
  `AsyncStream` reader dropped statuses, which caused the failure. No lost wakeup was found in the queue itself.
  PR #35 (tests only): stream-based waits, a `CallGate` helper, and a 60 s `awaitOrFail` so a hang fails with a
  message. It passed 60 parallel runs of the queue tests and 35 of the full suite with 0 failures. Main → `t3/wave2`
  will conflict in `ProcessingQueueTests.swift`; take the fix and rename to wave 2's API. Leftover risk: wave 2's
  `waitUntil` and `ScreenshotIndexTests:496` still give up after 2 s of real time.
- 2026-11-28: **PR #34** (wave 3 03, the Find Screenshots action) opened and its review started. Notable: a new
  `LaunchSetupGate` delays first-launch setup by 1 s, so a launch started by a shortcut shows no window. The review
  judges whether Parag should approve this.
- 2026-11-28: **PR #36** (wave 1 07, read on demand) opened; review started. The runner's `drain()` now prefers the
  latest requested pending row. The snapshot fixture rows changed from a NULL text status to `none` so existing images
  stay the same. The chief of staff accepts this without asking Parag: it is fixture data, and a never-read badge
  snapshot can be added separately. Watch the 07/08 interaction: 08's Stop must not revert a row the user asked for.
- 2026-11-28: **PR #34 review (Find Screenshots action): fix first**, no blockers. The frozen identifiers match, the
  files are returned in place, and privacy and error copy are fine. **Parag approved** the first-launch setup delay of
  1 s plus the "intent started" flag, with `isDefaultLaunch` dropped (Apple says it is also false after restoring
  state) and a new reopen path. Parag also **accepted the two copy departures**: no "App or site" placeholder on
  Source, and the result is not named "Screenshots". A fix agent is adding a CI assert on the frozen parameter names.
  Note: Apple documents `IntentFile.removedOnCompletion` as "`false` by default"; the research note had it as silent.
- 2026-11-28: **PR #35 merged** (`cc213c6`; queue test flake fix). Main merged into `t3/wave1-search` (`611f51c`)
  and `t3/auto-update` (`736cc11`) cleanly. Wave 2 needs a hand-resolved `ProcessingQueueTests` merge plus the
  conversion of its 2 s real-time waits; an agent is doing that and will then merge wave 2 into `t3/wave3`. PR #34's
  CI passed on its old head, but its fix agent is still pushing, so it isn't merged yet.
- 2026-11-28: **PR #36 review (read on demand): fix first**, with one should-fix. A request that throws left the
  waiting copy set, so a later read could copy text after "could not be read". It also found no lost or double reads
  and no starvation. Snapshot fixtures moved to `none`, which was accepted. A fix agent adds `cancelWaitingTextCopy`
  and records the reviewer's design for ticket 08's Stop (batch on the runner actor, `readNow` removes ids from the
  batch, a conditional revert by hash). The 08 review must check 08 against that design.
- 2026-11-28: PR #34 fixes pushed (`4aa7c99`). The launch gate no longer uses `isDefaultLaunch`; there is a reopen path
  (`showsSetupOnReopen`); the CI step asserts the frozen parameter names (`actions.<intent>.parameters[].name`). An
  already-open setup is brought to the front instead of restarted. 646 Linux tests pass. It merges once `macos-app` is
  green on that head.
- 2026-11-28: Main (#35) merged into `t3/wave2` (`c7b1012`), and `t3/wave2` into `t3/wave3` (`e045eeb`). Every 2 s
  real-time wait in wave 2's queue and index tests is now event-based (`waitUntilBlocked`, `waitForJobStates`, a
  signalling iterator), with 60 s loud backstops. 20 parallel runs of the queue tests and 5 of the full suite passed
  with 0 failures. The push CI runs on the two integration branches check `macos-app`.
- 2026-11-28: PR #36 fix pushed (`921c980`): `cancelWaitingTextCopy(id:)`, called when a request throws or returns
  false; mutation-checked. The ticket 08 Stop design is recorded in the feature wiki. It merges once `macos-app` is
  green.
- 2026-11-28: **PR #37** (wave 1 08, Read Text in Existing Screenshots) opened. It did not use #36's reviewer's
  design: Stop uses a marker in `text_error` plus `read-existing-text.json`, with no runner change and no migration.
  The review judges it on its own and trial-merges it with #36 (07/08 interaction, marker parsing, waiting copy), and
  decides which merges first.
- 2026-11-28: **PR #34 merged into `t3/wave3`** (`ee2cf23`; wave 3 03, Find Screenshots action, with the approved
  launch gate and the CI assertion on the frozen parameter names). Wave 3 ticket 04 (Search in Shotkeeper plus the Siri
  phrase) started. The real-Mac checks for 03 and 04 (Parag builds the test shortcuts once, then the Mac agent runs
  them) are batched into wave 3 ticket 06.
- 2026-11-28: **PR #37 review: fix first.** On its own it is correct. Combined with #36, Stop can throw away a row
  the user asked for and leave a Copy Text waiting forever (proven in a trial merge). Merge #36 first, then fix #37 on
  top. **Parag chose a proper column now** over the marker in `text_error` (recommended: marker now, column later).
  Chief of staff's call on how: amend **migration 3** itself, because it is wave 1's own and has never shipped (main
  is v2), so wave 2's migration 4 stays. A fix agent is doing the column and the 07/08 fixes (`requestText` takes a row
  out of the run, a ⇧⌘C wait calls `readNow`, Stop cancels waiting copies).
- 2026-11-28: **PR #36 merged into `t3/wave1-search`** (`785818a`; wave 1 07, read on demand). Only #37 (08) remains
  in wave 1. Its fix agent merges this tip.
- 2026-11-28: **PR #38** (wave 3 04, Search in Shotkeeper plus the Siri phrases) opened; review started. It adds a
  front-app tracker so that Esc after a Shortcuts-opened panel gives focus back to the previous app (⌥⌘S unchanged).
  The CI metadata check now also asserts `autoShortcuts` and `openAppWhenRun`.
- 2026-11-28: PR #37 fixes pushed (`f1950f1`). New column `text_status_before_run` (NULL, `not_requested` or
  `failed`), added by **amending the unshipped migration 3**; local v3 dev databases must be deleted. `requestText`
  takes a row out of the run, ⇧⌘C on any pending row calls `readNow`, and Stop returns ids so waiting copies are
  cancelled. Both of the reviewer's cases failed before the fix and pass after. New `recordManualRename` writes title
  and note in one statement. **Wave 2 merge hazard:** that statement must also set `title_source = 'user'`, or hand
  renames lose their mark. A re-check started.
- 2026-11-28: **PR #38 review: merge once `macos-app` is green**, no blockers. The frozen identifiers and copy are
  exact, `perform()` ordering is safe, ⌥⌘S is unchanged, and no text is logged. The chief of staff fixed the
  should-fix (`36bc3f0`): the comment and wiki wrongly said a cold launch leaves no previous app, but `start()` in
  `AppDelegate.init` probably records it, so a real-Mac check was added. **Nits left for the wave 3 final review:**
  print `supportedModes` in the CI metadata line (in case a future Xcode drops `openAppWhenRun`); the duplicated
  `milliseconds(_:)`; a rewrap in `ShortcutsAppAccess.swift:6`; a test seam for the tracker's fallback rule; an
  optional fix so Esc doesn't bury Settings when a Shotkeeper window was in front.
- 2026-11-28: **PR #37 merged into `t3/wave1-search`** (`d980231`). **Wave 1 is code-complete.** The re-check
  proved each part of the 07/08 fix by reverting it, and found two things. (1) Migration 3 also lives on wave 2/3
  (they merged an older wave 1), so **any v3 *or v4* dev database from a wave 1/2/3 build before `e6ff1f0`** lacks
  `text_status_before_run`. The fix is `ALTER TABLE screenshots ADD COLUMN text_status_before_run TEXT` (safe: reads
  are by name). Don't delete it, because re-indexing re-uploads screenshots. Parag runs `main` builds (v2), so they are
  probably unaffected. (2) Exact instructions for the wave 2 merger: a single-statement `recordTitle` with
  `title_source`, and reset `textStatusBeforeRun` in reanalyze. Started: the wave 1 → 2 → 3 merge with those
  instructions, and the final code review of wave 1 against main (implement-spec step 7), which also gathers one
  real-Mac checklist.
- 2026-11-28: **PR #38 merged into `t3/wave3`** (`ae7e644`; wave 3 04, Search in Shotkeeper plus the Siri phrases).
  Wave 3 code is done apart from 05 (README/Spotlight wording, blocked on the overnight check) and 06 (integration
  and the real-Mac pass). The wave 1 → 2 → 3 merge agent may need to merge this new `t3/wave3` tip before its push.
- 2026-11-28: **Wave 1 merged into `t3/wave2`** (`1c702bb`) **and on into `t3/wave3`** (`a1d7dfd`, including #38).
  `recordManualRename` became `recordTitle(path:title:source:note:)`, a single statement that also writes
  `title_source`. Reanalyze resets `textStatusBeforeRun` on a content change (mutation-checked). 691 and 719 Linux
  tests pass. **Open for the wave 2 final review:** reanalyze's last step is a read-then-save of the whole row, so a
  Stop landing in that gap re-queues the row.
- 2026-11-28: **Final review of wave 1 (`d980231` against main): ready to merge to main**, no blockers. Cross-ticket
  checks are clean: one "file missing" constant, no interim code left, migration 3 end to end, privacy, and the seams
  between filters, text, Copy Text, read on demand and Read Existing. Should-fixes are in progress: README, stale wiki
  lines, the macOS 14 comment in the Vision recognizer, one SQL constant for "queued by a run", and domain-and-code
  errors in the measure script. Story 5 (midnight rollover while the panel is open) is partial. The reviewer gathered
  a **34-item real-Mac checklist** (items 1–34 across tickets 02–08), which becomes docs/wiki/mac-checklist-wave1.md.
- 2026-11-28: **Parag's working preference (important for every future plan):** "I don't want to spend time on
  anything. just release and I'll provide you feedback if anything doesn't work." From now on there are **no manual QA
  passes for Parag**. Agents check what they can (CI, the Mac agent without UI clicks), releases go out, and Parag
  reports problems. The real-Mac checklists stay as a record of what is unverified, not as tasks for Parag. This
  supersedes the "P5 N → N+1 prompt test by Parag" plan: the first auto-update to 0.3.0 is that test, and Parag reports
  any prompts.
- 2026-11-28: **Parag authorised the Mac agent to set up the release secrets** on Parag's MacBook Air: the
  self-signed "Shotkeeper Release" certificate in the login keychain, Sparkle's EdDSA key, the GitHub `release`
  environment and secrets via Parag's logged-in `gh`, and an encrypted backup in `~/ShotkeeperSecrets` for Parag to
  move later. Secrets are never printed or sent anywhere except GitHub secrets. **Release plan (chief of staff):** ship
  0.2.0 from main as soon as wave 1 and auto-update are in; waves 2 and 3 follow as 0.3.0 through auto-update.
- 2026-11-28: **PR #39** (wave 1 final review fixes) opened against `t3/wave1-search`: README for wave 1, wiki lines
  marked superseded, one `queuedByRunCondition` SQL fragment, domain-and-code errors in the measure script, and story 5
  done (a midnight re-search while the panel is open). `docs/wiki/mac-checklist-wave1.md` has 33 items: 3 an agent
  can check, 30 that need a person (now only a record, per Parag's preference). Next: merge #39, then wave 1 → main.
- 2026-11-28: **Release secrets set up by the Mac agent (auto-update tickets 02–05, P1–P4 done, no clicks needed).**
  - Certificate "Shotkeeper Release": RSA-2048, SHA-1 `6F33B4F003EFC5CCBDD3946EB8FC437683A44B5B`, valid to 2046-11-23.
    It was proven to sign, including through a throwaway keychain with `--keychain` (the CI path).
  - **Sparkle public key `Qaz+5CKOEA5FxThRdNJ78pS8D1dQ6bno0vGRRI+egOc=`** (public; ticket 08 puts it in as `SUPublicEDKey`).
  - GitHub: environment `release` (id 28861705657, tag `v*` only, no reviewer); secrets `SIGNING_CERT_P12_BASE64`,
    `SIGNING_CERT_P12_PASSWORD`, `SPARKLE_ED_PRIVATE_KEY`; tag ruleset "release tags" (id 28298910, admin bypass).
  - Backup: `~/ShotkeeperSecrets` on the Mac (`backup.tar.enc` AES-256 with PBKDF2, a README). Passwords are in the
    login keychain under "Shotkeeper .p12 password" and "Shotkeeper backup passphrase". **The only copies are on that
    Mac:** Parag should move the backup off it some time.
  - The admin bypass on the environment and the ruleset is left as GitHub's default. Parag is the only admin, and
    tightening it would cost them time.
- 2026-11-28: **PR #39 merged into `t3/wave1-search`** (`b6f9f8a`). **PR #40 (wave 1 → main)** opened; it merges once
  CI is green. After that, main goes into `t3/wave2`, `t3/wave3` and `t3/auto-update`.
- 2026-11-28: PR #29 now carries auto-update 07 and 08 (`7a18c2d`). `SUPublicEDKey` is in, CI requires it, and a key
  that isn't 32 bytes fails the build (per Sparkle 2.10.1 `SUSignatures.m:147-172`). The secret names match the spec;
  ticket 09's release workflow imports the .p12 itself. #29 had never been reviewed, so a review started.
- 2026-11-28: **PR #29 review: merge once `macos-app` is green**, no blockers. Manual-only was verified against
  Sparkle 2.10.1 source: no scheduled check and no prompt (`SPUUpdater.m:405-409, 508`); automatic downloads off. An
  EdDSA signature is required. The key is exact, and signing is inside-out with hardened runtime on for the Sparkle
  items. Follow-ups for ticket 09: `check-app-plist.sh` should also assert `SUAllowsAutomaticUpdates=false`,
  `SUVerifyUpdateBeforeExtraction=true` and an https `SUFeedURL`; two out-of-date "until ticket 08" comments; the
  wiki CI evidence.
- 2026-11-28: **PR #41** (wave 2 05, Sort Existing) opened; review started. The batch undo `UndoLog.undo(ids:at:)`
  takes Undo All of 1,000 files from 25 s to 0.28 s. The agent asked whether the sort toast should follow "Show a
  toast after each rename". **Chief of staff decided (Parag does no manual decisions on small UX points):** a sort the
  user started always shows its result toast, the same as the approved Analyze Again departure. The review treats this
  as a should-fix.
- 2026-11-28: **PR #40 merged: wave 1 is on main** (`24d058f`). **PR #29 merged into `t3/auto-update`** (`09e2182`;
  auto-update 07 and 08). Main → `t3/wave2` (`6a60f33`, index conflict combined, 692 Linux tests). Main →
  `t3/auto-update` conflicts in the menu files ("Check for Updates…" against wave 1's read-text rows); an agent is
  resolving it and then building tickets 09 (release workflow) and 10 (README, CHANGELOG 0.2.0).
- 2026-11-28: **PR #41 review (Sort Existing): fix first**, no blockers. Should-fix: the always-show toasts, the batch
  undo flush failure misreporting, an Analyze Again vs sort race that can make a second, file-less row (the PR #27 bug
  by a new path), and a "Name 2" clash flipping the Moved-back wording. A fix agent started. **PR #42** (wave 2 07,
  Edit name): `macos-app` fails to compile its app tests (MainActor isolation in `setUp`); a fix agent started.
- 2026-11-28: PR #41 fixes pushed (`f0b593c`): `ToastContent.showsWhenRenameToastsAreOff` (errors and sort
  toasts always show); batch undo reports restored, failed and the log error separately, so the index follows every
  restored file; Analyze Again re-reads by id before writing and retries once at the new path (three race tests, the
  sort injected at exact moments); "Moved back" wording keyed by the sort batch; `rowsNotUpdated` counted. The fixes
  were mutation-checked. It merges once `macos-app` is green; no re-check, since every fix has a failing-first test.
- 2026-11-28: **PR #42 review (Edit name): fix first**, no blockers. The rename path, keys, focus and core state are
  sound, and no production rows share id 0. Should-fix: the clash snapshot fixture (all ids 0) renames the wrong row;
  the main app test doesn't exercise the refresh; the editor saves to the path it saw when it opened (it breaks once
  Analyze Again renames mid-edit); and Dvorak ⇧⌘. would fire Analyze Again, which uploads in ticket 08. A fix agent
  started.
- 2026-11-28: The auto-update agent merged main into `t3/auto-update` (`904817b`, CI run 46169686888 green; menu order:
  Process Existing, Read Text, Search, Settings, About, Check for Updates…, Quit) and opened PR 43 (tickets 09 and 10,
  head `c4f427f`). Release workflow: a secret-free `build` job and a `publish` job in the `release` environment that
  creates a draft first, then publishes. Found in Sparkle's source: `generate_appcast` only warns on a key mismatch and
  writes an unsigned item (`Appcast.swift:199-210`), so `make-appcast.sh` fails on that. `macos-app` now rehearses the
  whole release on every push with throwaway keys. A high-effort review started.
- 2026-11-28: PR 41 (wave 2 ticket 05, Sort Existing) merged into `t3/wave2` as `752c5ec` via merge-if-green at
  `f0b593c`, both checks green.
- 2026-11-28: The PR 42 fix agent pushed `92d7d8c`: all four should-fixes plus nits (`finishEdit` returns `.notShown`
  when the editor closed mid-save, so nothing is shown). It found that `ScreenshotProcessor.rename` writes path and
  title in two index writes, so a refresh in between can lose the selection and the "no longer matches" line. Decision
  (chief of staff): fix it in ticket 08, which changes rename anyway, by writing path and title in one statement.
  After PR 41 merged, PR 42 conflicted with `t3/wave2`; a merge agent started.
- 2026-11-28: PR 43 review (high effort, head `c4f427f`): fix first. Blocker: `publish` piped the Sparkle private key
  into a `generate_appcast` binary built by the secret-free `build` job, so a compromised build tool could steal the
  key. Fix: publish fetches Sparkle 2.10.1 itself against a pinned SHA-256. Should-fix: require an exact 64-byte
  ed25519 signature. Nits: sign by certificate SHA-1, refuse a re-run when a stale draft exists, comment on the
  rehearsal's version pairing. Verified OK: secrets only in `env:`, actions pinned to checked SHAs, draft then publish,
  monotonic builds (0.2.0→200, 0.10.0→1000), plist keys, README claims. A fix agent started.
- 2026-11-28: The merge agent merged `t3/wave2` into PR 42 (`a38be94`); only `docs/core-api.md` and the wave 2 wiki page
  conflicted, and 752 Linux tests passed. Remaining rough edge: if Sort Existing moves a file and the user saves the name
  before the search refresh arrives, the rename sees the old path and says the file is gone (nothing is lost). Follow-up
  for ticket 08: resolve the path from the index by row id at save time. Lesson: the agent briefly reset a local branch
  that another worktree had checked out, then restored it. Merge on a new local branch, never on a branch another
  worktree holds.
- 2026-11-28: PR 43 CI run 46171332297 at `c4f427f` passed, including "Release rehearsal (throwaway identity and EdDSA
  key)": a self-signed identity signs on the GitHub macOS runner, and the appcast signature verifies. Not merged yet;
  waiting on the review fixes.
- 2026-11-28: PR 42 merged into `t3/wave2` as `756ada9` via merge-if-green at `a38be94`. Ticket 08 (Analyze Again)
  started with five extra requirements: consent checked at the click, its own route for "Use This Name", one index write
  for rename, the save path read from the index, and the reanalyze/Stop race. AGENTS.md gained a worktree rule after the
  branch-reset slip.
- 2026-11-28: PR 43 fix agent pushed `34d86c7`: publish fetches Sparkle 2.10.1 itself (`scripts/fetch-sparkle-tools.sh`,
  SHA-256 from Sparkle's `Package.swift`), the build artifact holds no Sparkle tools, publish re-derives every plan value
  from the tag (a tampered notes name could have put the keychain into the public appcast), there is an exact 64-byte
  signature check, signing is by certificate SHA-1, and a stale draft makes the run refuse. Ticket 09 got a dated
  "changed" note (the requirements are unchanged).
- 2026-11-28: PR 43 re-check of `34d86c7` (high effort): merge. The SHA-256 pin was verified against Sparkle's
  `Package.swift` at 2.10.1, the GitHub asset digest and a fresh download; the hash is checked before extraction; build
  output now reaches secret steps only as data. I fixed both nits myself in `fa971e3`: the `.p12` and keychain go in
  their own `$RUNNER_TEMP/keys` folder rather than the folder the build zip is unpacked into, and the identity check is
  a whole-string match. Waiting on CI.
- 2026-11-28: PR 43 merged into `t3/auto-update` as `426440c` via merge-if-green at `fa971e3`; CI run 46173836600 passed,
  including the rehearsal with the Sparkle fetch. Opened PR 44 (`t3/auto-update` → main, merges cleanly) and started a
  high-effort final review covering P1–P5, seams, the first release and future updatability. The `v0.2.0` tag follows
  merge.
- 2026-11-28: Final review of PR 44 (auto-update → main): merge. P1, P2 and P4 are met, checked against live repo
  settings. P3 is met by Parag's report. P5 waits for the 0.2.0 → 0.2.1 update. 0.2.0 → 0.3.0 stays updatable: the
  same feed and key, build 300 > 200, and a `certificate leaf` DR. I fixed the should-fix myself in `96c4e42` on
  `t3/auto-update`: secrets were inherited by every child process (CODING_STANDARDS #2). Each is now copied to an
  unexported variable and unset, and the self-test fakes fail if a secret reaches their environment (shown to fail
  with the unset removed). Other nits fixed: the "stops before signing" wording and the superseded identity line.
  Left as-is: the `gh` error-text and asset-state citations, and the repeated SHA-1 grep.
- 2026-11-28: PR 44 merged into main as `e97774f` via merge-if-green at `96c4e42`. I tagged `v0.2.0` (annotated) on
  `e97774f` and pushed it; release run 46176681894 started.
- 2026-11-28: **0.2.0 released.** Release run 46176681894 succeeded (build, then publish). Log: the identity is
  `6F33B4F0…4B5B` "Shotkeeper Release", the .p12 was removed after import, "DR shape: ok", and the DR is `certificate
  leaf = H"6f33b4f0…"`; the feed served the new appcast on attempt 1. Release
  https://github.com/paragrudani1/shotkeeper/releases/tag/v0.2.0 is published, not a draft, with `Shotkeeper-0.2.0.zip`
  (4,602,303 bytes) and `appcast.xml`. The live appcast has version 200, short version 0.2.0, minimum macOS 15.0 and
  an `edSignature`. No one has run it on a real Mac yet; Parag reports problems as feedback.
- 2026-11-28: Ticket 08 agent opened PR 45 (head `6f6b7e5`, 786 Linux tests). All five extra items are done. Rename is
  one index write; Save resolves the path from the index. The reanalyze final write is now conditional ("row unchanged
  since read", text columns never written, one retry), and it was not covered before. Departures: a simpler title
  turn-over, and a disabled-looking ✦ that can still be clicked to explain. A high-effort review started.
- 2026-11-28: PR 45 macos-app failed at `6f6b7e5`: the app tests were missing the new `useSuggestedName` toast handler.
  I fixed it myself in `95e2c96`. Review (high): merge once green, no blockers. Consent holds (readiness and grant
  checked at the click, generation checked on every attempt), the conditional write is correct, and one-write rename is
  safe for feed consumers. Should-fix: after a second conflict, a run that already moved the file says "no longer
  there" with no Undo. Nits: the "text columns" wording, lookup+updatePath in two statements, a press racing `.finished`,
  and a stale ✦ after Fix Settings…. A fix agent started.
- 2026-11-28: The PR 45 fix agent pushed `dccce6b` (794 Linux tests). Changes: a new `.notSaved(movedTo:renamed:moved:)`
  outcome with honest copy and an Undo through the run's record; `updatePath(id:from:to:)` as one conditional
  transaction; `enqueue` returns false when it ignores a job, and the tracker skips a finished job's late updates; the
  panel observes settings and readiness so ✦ refreshes. Waiting on CI.
- 2026-11-28: PR 45 (ticket 08) merged into `t3/wave2` as `af25cf0` via merge-if-green at `dccce6b`. Ticket 09 (asks
  first) started from `af25cf0`. A retro started on the ticket 08 session (app tests broken by a stale initializer call;
  a hung Linux test).
- 2026-11-28: Retro on ticket 08 ([retro-2026-11-28-ticket-08](retro-2026-11-28-ticket-08.md), `78e8581`). Decisions
  (chief of staff): candidates 1 (a time limit and log in `test-linux.sh`) and 4 (bounded change-feed waits plus a lint
  rule) go into an environment PR against main. Candidate 2 becomes a brief rule: implementers push app edits as soon
  as they are written, then read the macOS CI result before handing back if it has finished. They still never wait or
  poll, per the T3 rule. Candidate 3 (the label-count heuristic) is deferred until stale call sites happen again;
  candidate 5 is skipped.
- 2026-11-28: PR 46 (environment: test-run time limit plus `test.log`, the `collectOrFail` helper for 10 stream waits,
  and the `test-await-loop` lint rule) merged into main via merge-if-green at `f41b932`. The wave branches must move
  any new bare `for await` in tests to `collectOrFail` when they next merge main.
- 2026-11-28: Ticket 09 agent opened PR 47 (head `a6b91b6`, 805 Linux tests). The consent card grants through
  `AppCoordinator.allowUploads` only if the question and `UserUploadRequests.generation` are unchanged since the press.
  New copy: "Analyze Again is off: the index is not open". A high-effort review started. In parallel, an agent is
  merging main (auto-update plus PR 46) into `t3/wave3`.
- 2026-11-28: PR 47 review (high): fix first. The consent core is sound (exact `.asksFirst(request, generation)`
  match, the card cleared before any check, grant + re-read + enqueue in one main-actor step). Blocker: with Full
  Keyboard Access, Space reaches controls behind the card. Tab to ✎ and Space opens the editor, and the ↩ meant as Save
  then sends Allow and grants uploads. Should-fixes: the app test copies `FileActions.analyzeAgain` instead of calling
  it; the "is off" line is unreachable because readiness reports `.notConfigured` first. A fix agent started.
- 2026-11-28: The merge agent merged main into `t3/wave3` (`d79d861`; parents `a1d7dfd` and `f3a645b`). Conflicts were
  in `scripts/lint.sh` (both rule sets kept; the self-test expects 40), `docs/wiki/index.md` and one change-feed test.
  Four bare test loops moved to `collectOrFail`. 738 Linux tests passed. CI run 46185971303 passed on both jobs.
- 2026-11-28: The PR 47 fix agent pushed `8595d1f` (809 Linux tests). Core guards stop every background control while
  the card is open, and the app disables everything but the search field. The app test now runs the real
  `FileActions.analyzeAgain` through a fake host. An incomplete custom URL maps to `.endpointUnidentified` inside
  Analyze Again; the gate is unchanged. A high-effort re-check started because the blocker was a consent hole.
  Lesson: a second push cancels the first push's macos-app run, so pushing app code early only helps if later pushes
  wait for that run.
- 2026-11-28: PR 47 re-check of `8595d1f`: fix first. One blocker remained: with the card open, keys reached it while
  an input method was composing, so ↩ meant to commit Japanese or Chinese text granted uploads. The guards, the
  endpoint mapping and the fake host are OK. I fixed it myself in `3fc7f37`: `consentCardKey(isComposing:)` ignores ↩
  while composing, with a core test (15 consent tests and lint pass). Waiting on CI.
- 2026-11-28: PR 47 (ticket 09) merged into `t3/wave2` as `295f021` via merge-if-green at `3fc7f37`. Ticket 10
  (integration) started: merge main, run the checklist, add a CHANGELOG 0.3.0 section, open `t3/wave2` → main. The
  real-Mac pass is recorded as a deviation (Parag: release, then feedback). Order: wave 2 reaches main first, because
  `t3/wave3` contains wave 2 commits; wave 3 merges main after that. The clean-up wave is cut from main once wave 2
  lands.
- 2026-11-28: The ticket 10 agent merged main into `t3/wave2` (`a40f0ee`; migrations 1–4 contiguous). It changed 26
  "analysed" to "analyzed" (`6441392`), mapped all 65 stories in the wiki, found all 33 snapshots in light and dark,
  added CHANGELOG `## 0.3.0 (unreleased)` (the date must be filled in before the tag), and opened PR 48 (`t3/wave2` →
  main, head `e96f828`). Follow-up: `testAnalyzeAgainBeepsUntilItExists` still carries its ticket 07 name. The ticket
  files and design docs exist only on `t3/roadmap-2026-11`, so a docs PR to main is due after wave 2 lands. A
  high-effort final review started, focused on upgrade safety for 0.2.0 users.
- 2026-11-28: PR 48 final review (high, `e96f828`): merge, no blockers. Upgrade safety is clean: migration 4 is
  ADD COLUMN plus a backfill in one transaction, and the backfill matches 0.2.0's rename notes. `subfolderRule`
  defaults to off, each settings key decodes on its own, and nothing moves at launch. #1 and #2 are clean across the
  wave. Should-fixes, all being fixed before merge because there is no QA: Analyze Again while paused uploads after the
  Pause ends instead of refusing (story 50); the menu Undo stays enabled mid-sort; `place` keeps a move without an undo
  record while rename and sort move back; `rowsNotUpdated` is untested and never shown. A fix agent started.
- 2026-11-28: The PR 48 fix agent pushed `31a4c8e` to `t3/wave2` (843 Linux tests). Changes:
  - Analyze Again is refused while paused, and waiting Analyze Again jobs are dropped when a Pause starts.
  - Menu Undo is disabled mid-sort.
  - `place` moves the file back when it can't write the undo record.
  - `rowsNotUpdated` was removed.
  - With the rule Off, files inside the organized folder stay put.
  - `sortPlan` skips the watched folder.
  
  Its wiki and CHANGELOG commit `caa43cc` was held back so the macos-app run isn't cancelled. I push it after the run.
  A high-effort re-check started.
- 2026-11-28: PR 48 re-check of `31a4c8e` (high): merge. The Pause drop can't race a job starting because `pause()`
  never suspends. Only Analyze Again jobs are dropped. The move back in `place` can't overwrite, and the index row
  matches the file in every branch. Nits left: an open-ended Pause during a settings hold isn't refused at the press,
  and a job hit by Pause while offline shows "paused" until it's back online. In both cases the queue drops the job and
  nothing is sent. CI passed on `31a4c8e`, and I pushed the held docs commit `caa43cc` to `t3/wave2`. Merge follows
  that commit's CI.
- 2026-11-28: PR 48 (wave 2) merged into main as `08a677e` via merge-if-green at `caa43cc`. Plan change (chief of
  staff): wave 3 integrates now without the README Spotlight claim, ticket 05 follows the overnight check, and 0.3.0
  ships waves 2 and 3 as soon as wave 3 lands. That is sooner feedback, in line with Parag's "just release". The
  clean-up integration branch `t3/cleanup` was cut from main at `08a677e` rather than from wave 2 as the tickets README
  says, because wave 2 is on main now. Four agents started: wave 3 integration (ticket 06), clean-up 01 (migration 5),
  02 (trash choke point) and 05 (duplicates window). 03 starts when a slot frees.
- 2026-11-28: Clean-up 02 agent opened PR 49 (head `bb0edc2`, 850 Linux tests). `FileOrganizer.trash` is the only path
  to the Trash: `trashItem` behind `#if canImport(Darwin)`, every error leaves the file in place, and there's a fake
  Trash in tests. The exception wording in AGENTS.md and CODING_STANDARDS #1 comes from the spec's drafts. The lint
  `trash` rule has no allow marker. Unverified: "no Trash on this volume" arriving as `featureUnsupported` (real-Mac
  checks 3 and 4). A high-effort review started. I also merged main into the docs branch with no conflicts and opened
  docs PR 51 → main, so specs and tickets reach main and the integration branches.
- 2026-11-28: Clean-up 01 agent opened PR 50 (head `602fffa`, 857 Linux tests). Migration 5 adds `last_opened_at`
  and `trashed_from`; `ProcessingStatus.trashed`; the column table gains an optional `upsert:` rule (keep the later
  open date, reset when the hash changes); and there are `recordOpened`, `markTrashed`, `markPutBack` and `remove`.
  Trashed rows are filtered from search, counts, Recent, hash lookup, OCR and Analyze Again. Both 01 and 02 create
  `docs/wiki/clean-up.md`, so the second to merge appends. A high-effort review started, which also checks whether
  wave 3's Shortcuts search needs the trashed filter.
- 2026-11-28: PR 49 review (high): fix first. The rule text and `FileOrganizer.trash` are correct. Blocker: the `trash`
  lint rule matched only `name(` on one line, so split calls, method references, `NSWorkspace.recycle` without a call,
  backticked names and code after a leading `/* */` all passed. I fixed it myself in `ee570ea`: the rule matches the
  bare words `trashItem`, `recycle` and `trashDirectory` on every line, comments included, with 6 new self-test cases
  (49 violations). Nits for ticket 07: `trash` on a symlink moves the link, and the `featureUnsupported` wording.
  Clean-up 03 (undo batches) started.
- 2026-11-28: The wave 3 integration agent merged main into `t3/wave3` (`fe85426`) and added the ticket 06 checklist
  plus the CHANGELOG Shortcuts lines (`f49e7de`). 871 Linux tests passed. It opened PR 52 (`t3/wave3` → main). Two
  stories stay open: 19 (Shortcuts search must leave out `trashed` rows) is owed by whichever lands second of wave 3
  and clean-up 01, and 31 (a Spotlight text claim) waits on the overnight check. `t3/probe-shortcuts` can be deleted
  after the merge. T3 note: `pull_request_create` can't open a PR from a branch other than the worktree's, so the agent
  used `gh` and sent feedback. A high-effort final review started.
- 2026-11-28: PR 50 review (high): merge, no blockers. Migration 5 is safe; every read path filters on `done` or
  excludes trashed rows explicitly. Story 19 needs nothing at the wave 3 merge, because Shortcuts uses
  `search(ScreenshotQuery)`, which filters `status = 'done'`. I fixed the should-fixes myself in `e3b85ea`: the
  downgrade note was wrong (an older build doesn't re-queue the row), `markPutBack` now says it trusts its caller, and
  the `recordOpened` doc matches its return value. Ticket 09 must run the put-back rule before the hash lookup. Left:
  the long doc lines in `+Reanalyze.swift` (several predate this PR).
- 2026-11-28: PR 49 (clean-up 02) merged into `t3/cleanup` as `b444bc3` at `ee570ea`. Docs PR 51 merged into main as
  `120b707` at `0c6caa9`. It touches only docs plus the AGENTS.md worktree rule, and has no CI checks because of the
  paths filter, so I used a direct `--match-head-commit` merge instead of merge-if-green. PR 52 final review (high):
  merge, no blockers. Launch, privacy and no-upload are clean. Should-fix: `show(typing:)` changes the query under an
  open consent card. Nits: pin the `AppEnum` names in the CI metadata check, run the metadata check in the release
  build, de-duplicate the timing code. Story 19 needs only a test at the clean-up integration
  (`FindScreenshotsRequestTests`); `searchSQL`'s `s.status = 'done'` already filters. A fix agent started and merges
  main (with the docs) into `t3/wave3` first. PR 53 (clean-up 03, undo batches) opened; a review started.
- 2026-11-28: After PR 49 merged, PR 50 conflicted with `t3/cleanup` in `docs/wiki/clean-up.md` (both created it) and
  the wiki index. I merged the base myself (`077806a`): PR 49's header and Decisions first, then a "Ticket 01"
  section, and one combined index line. Lint ok.
- 2026-11-28: PR 53 review (high): merge after doc and test fixes. 0.3.0 skips `trash` and `gone` lines, gone records
  drop out of the menu's Undo, and the labels match design §9. I fixed the should-fixes myself in `69b558e`: the shared
  move back is now marked temporary, the old-lines test gains a 0.3.0 sort line with `batch`, and the test name no
  longer claims the contract (16 UndoLog tests pass). Owed by **ticket 07**: the `.trash` undo becomes
  `renameNoReplace` from the Trash URL (no `mkdir`, no copy, `EXDEV` reported), and records stop setting
  `restored_by_undo` (`ScreenshotProcessor.swift:308/315`). Owed by **ticket 09**: the error order (ENOENT on the
  source, folder gone, EEXIST, EPERM). The PR body's wiki lines go into `clean-up.md` after the merge.
- 2026-11-29: The clean-up 05 agent opened PR 54, the read-only duplicates window (head `ed3269b`, 885 Linux tests,
  13 snapshots). Departures: a pinned-header `ScrollView` instead of `List`, rows restored by Undo can't be ticked, a
  sixth Keep tooltip, the "N files checked" line shown from 1,000 files, and ⌘⌫ beeping until 07. Riskiest unrun
  real-Mac check: the hidden ⌘ buttons against the app menu's Select All and Close. A high-effort review started.
  Ticket 04 waits for PR 50.
- 2026-11-29: PR 54 review (high): fix first. Two blockers: closing the window (⌘W or the red button) doesn't stop the
  detached walk, and hard links are listed as duplicates because de-duplication is by path, not inode. Should-fixes:
  an autorelease pool per hashed file, fingerprint before digest, skip `isHiddenKey` folders (`~/Library` can trigger
  privacy prompts), and an app test for key routing against the main menu now rather than at ticket 10. A fix agent
  started.
- 2026-11-29: PR 50 (clean-up 01) merged into `t3/cleanup` as `e03dd3d` via merge-if-green at `077806a`. Clean-up 04
  (record opens) started from `e03dd3d`.
- 2026-11-29: The PR 52 fix agent pushed `635ac44` to `t3/wave3` (876 Linux tests). Changes:
  - `SearchWindowState.searchFromShortcut` cancels an open consent card and drops a name edit.
  - The App Intents check moved to `scripts/check-app-intents.sh`, which pins the `AppEnum` names. The enum layout is
    cited from a third-party golden file; Apple doesn't document it.
  - The release build job runs the same check.
  - New `IntentTiming`.

  The wiki commit `63796c4` is held until macos-app reports.
- 2026-11-29: PR 53 macos-app run 46199183050 failed only at "Download the app artifact back": `download-artifact@v4`
  reported "No artifacts found" for an artifact the same run had just uploaded. This is a GitHub flake, first seen
  here. I re-ran the failed job; if it comes back, look into it (a retry or a delay is a workaround). PR 54's
  macos-app failed to compile: `CleanUpSnapshots.swift:111` was too complex to type-check. Its fix agent should hit
  that on its own push. PR 54 also conflicts with `t3/cleanup` after PR 50.
- 2026-11-29: The artifact download-back failure is recurring, not a one-off. It hit 4 macos-app runs: 46185436563
  (main at `f3a645b`; I had missed that main push failing), 46199183050, 46199821839 and 46199827968. About 20 runs
  that day passed. I re-ran PR 52's macos-app to unblock 0.3.0, and started a high-effort root-cause agent (candidate
  causes: v4 actions forced onto Node 24; download by name instead of artifact id). Lesson: merge-if-green covers PRs,
  but nothing watches main's push runs. Check main's CI after every merge.
- 2026-11-29: PR 53's re-run (46199183050, attempt 2) failed a different test:
  `SearchDateFilterAppTests.testAnOpenPanelSearchesAgainAtLocalMidnight` (expected 23:00:01, got 22:59:30, at about
  23:15 UTC). That looks clock-dependent. I re-ran it again and started a fix agent (PR into main) to make it
  deterministic, or to fix the app if the midnight re-search is really wrong.
- 2026-11-29: The PR 54 fix agent pushed `0734d0c` (904 Linux tests) after merging `t3/cleanup`. Changes:
  - Every close path stops the check, with an app test.
  - Hard links are de-duplicated by volume and file number, keeping the indexed path.
  - Darwin gets an autorelease pool per chunk.
  - The fingerprint is taken before the digest.
  - `isHiddenKey` folders are skipped.
  - `CleanUpKeyRoutingTests` runs in a real `NSWindow` with the main menu.
  - The type-checker timeout in `CleanUpSnapshots` is fixed.

  It started no CI while the branch conflicted. Waiting on CI.
- 2026-11-29: The clean-up 04 agent opened PR 55 (head `42aa9e0`, 875 Linux tests). Core `ScreenshotAction` decides
  which actions count as an open, with one entry point, `ScreenshotProcessor.recordOpened`. `opensRecordedSince` is
  set once. Its docs commit `7876168` is held. It counts Quick Look and Reveal from the search panel, following the
  spec. My brief had wrongly said they never count, carrying over ticket 05's Clean Up window decision. A high-effort
  review is checking the spec wording. Lesson: quote the spec in briefs rather than paraphrasing another ticket's
  decision.
- 2026-11-29: PR 55 review (high): fix first. The spec's "Never opened" counts Quick Look and Reveal in the search
  panel and Recent; only the Clean Up window is excluded (design §5.4 "here"). So the agent was right and my brief was
  wrong. `opensRecordedSince`, recording only after success, and the races are all fine. I fixed it myself in
  `fe3ccf8`: pushed the held docs commit `7876168`, and a Recent row now records an open only if the file still
  exists. Nits left: `SearchKey.action` is used only by tests; a drag to the Trash counts as an open.
- 2026-11-29: PR 52's pull-request run passed at `635ac44`, but merge-if-green refused because the push run
  46199821839 had failed on the artifact flake. I re-ran that run's failed job.
- 2026-11-29: The midnight-test agent opened PR 56 (into main, head `5935891`). Root cause: a race in the test, not
  the clock. The fake midnight wait returned at once, so the first search and the midnight search ran concurrently and
  the stand-in recorded them in completion order. The app has no midnight bug, because the midnight search cancels the
  first one; a new app test forces that order. A new core test runs before and after local midnight in 6 time zones
  and on DST and New Year days. Lesson: a delegate worktree starts from my docs-branch HEAD, so every brief must name
  the base (`from origin/main`). This agent had to rebuild its branch, with one force-push before the PR existed.
- 2026-11-29: PR 53 (clean-up 03) merged into `t3/cleanup` as `6756d40` via merge-if-green at `69b558e`. Its "Wiki
  lines to add" are still owed to `docs/wiki/clean-up.md`; the ticket 07 brief carries them. Ticket 07 starts when
  PR 54 (05) merges.
- 2026-11-29: PR 54 (clean-up 05) merged into `t3/cleanup` as `0d5adf5` via merge-if-green at `0734d0c`. Clean-up 07
  (Move to Trash, the critical path) started from `0d5adf5`. Its brief carries every owed item: the `.trash` undo via
  `renameNoReplace`, no `restored_by_undo` on trash records, symlinks, logging the real "no Trash" error code, no menu
  Undo during a run, PR 53's wiki lines, and real-Mac check 4 (SMB) as a ship gate. Ticket 06 waits for PR 55.
- 2026-11-29: After PRs 53 and 54, PR 55 conflicted in the clean-up wiki and the index. I merged the base myself
  (`d73587e`), keeping both sides.
- 2026-11-29: The artifact-flake agent opened PR 57 (into main, head `80129b4`). Root cause: GitHub's artifact list
  call sometimes comes back empty just after upload. That's upstream actions/download-artifact#505, open with no fix,
  and it hits v4–v8 by name and by ID, within a job and between jobs. 5 of 39 download steps failed on 2026-11-28. No
  documented wait window exists, so retrying is out (AGENTS.md). Fix: drop the download-back step and verify the exact
  zip before upload, since GitHub's own digest covers the download. `release.yml` is still exposed between jobs; a
  comment says to re-run all jobs, which is safe because the failure lands before signing. Evidence it's fixed: 39 clean
  macos-app runs.
- 2026-11-29: PR 52 (wave 3) merged into main as `3999e45` via merge-if-green at `635ac44`, after a re-run of the push
  run's flaky job. Opened release PR 58 (docs only): it dates `## 0.3.0 (2026-11-29)`, fixes one wrap, and carries
  the held wave 3 wiki commit (cherry-picked as `11759f0`). Docs-only PRs get no checks, so the gate is main's push
  run 46202500417 at `3999e45`. Then PR 58 merges and `v0.3.0` is tagged on the merge.
- 2026-11-29: Main's push run 46202500417 at `3999e45` passed. Release PR 58 merged into main as `a378d91`
  (docs only, a direct `--match-head-commit` merge). I tagged `v0.3.0` (annotated) on `a378d91` and pushed it; the
  release run started. PR 56 (midnight test fix) merged after the tag.
- 2026-11-29: PR 57 (artifact flake fix) merged into main at `80129b4`. Integration branches (`t3/cleanup`) pick it
  up at their next merge from main. Count clean macos-app runs from here (target: 39).
- 2026-11-29: PR 55's macos-app hit the artifact flake again: `t3/cleanup` doesn't have PR 57 yet. I re-ran it, and
  started an agent to merge main into `t3/cleanup`. That brings in wave 3, the docs, PR 56 and PR 57, and closes wave 3
  story 19 with a test that trashed rows never reach Find Screenshots.
- 2026-11-29: **0.3.0 released.** Release run 46203216336 succeeded. The release at
  https://github.com/paragrudani1/shotkeeper/releases/tag/v0.3.0 is published with `Shotkeeper-0.3.0.zip`
  (5,040,879 bytes) and `appcast.xml`. The live appcast has version 300 and short version 0.3.0, with an
  `edSignature`. It's the first update an installed 0.2.0 can find through Check for Updates…, which makes it real-Mac
  check P5 (0.2.0 → 0.3.0) when Parag updates. Waves 2 and 3 are in; Parag reports problems as feedback.
- 2026-11-29: The merge agent merged main into `t3/cleanup` (`a720b4e`; lint self-test count 51) and closed wave 3
  story 19 with a test (`8e7ef1d`). 946 Linux tests passed. CI never ran, because `ci.yml`'s push trigger listed
  `t3/clean-up` while the branch is `t3/cleanup`. So every earlier merge into `t3/cleanup` also ran no push CI; only
  the PR runs covered it. I fixed the trigger on `t3/cleanup` directly (`b84c300`, run 46204139499) and opened PR 59
  for main. Lesson: when cutting an integration branch, check that `ci.yml`'s push trigger names it.
- 2026-11-29: PR 55 conflicted with `t3/cleanup` for the third time, again only in `core-api.md`, `clean-up.md` and
  the wiki index. I merged the base myself (`5b17426`), keeping both sides. Cause: every parallel ticket edits the same
  index line and appends to the same Verification list. Rule for the remaining clean-up briefs (06–10): a ticket adds
  lines only under its own `## Ticket NN` heading in `clean-up.md`, puts its verification line there too, and leaves
  the wiki index alone. Ticket 10 rewrites the index line once.
- 2026-11-29: The first push CI on `t3/cleanup` (run 46204139499, `b84c300`) failed one app test:
  `CleanUpKeyRoutingTests.testCommandAIsTheWindowsSelectAllNotTheMenus` (⌘A ticked nothing). It passed on PR 54
  before main (wave 3) was merged in. It could be a real regression or test order/timing. A high-effort agent started
  (PR into `t3/cleanup`).
- 2026-11-29: PR 59 (CI trigger fix) merged into main as `c1d216f`. PR 55 (clean-up 04) merged into `t3/cleanup` as
  `a087551` at `5b17426`. Its PR run includes main's wave 3, and `testCommandAIsTheWindowsSelectAllNotTheMenus`
  passed there, which points to order or timing rather than a regression; the ⌘A agent decides. Clean-up 06 (Never
  opened) started from `a087551`, using the new own-heading wiki rule.
- 2026-11-29: The clean-up 07 agent opened PR 61, Move to Trash (head `cba398b`, 993 Linux tests, 16 snapshots). All
  six owed items are done. Undo is a single `renameNoReplace` from the Trash URL; on `EXDEV` or a missing folder the
  file stays in the Trash. The run lives in `ScreenshotProcessor+MoveToTrash.swift`. No app test does a real Trash run
  on CI; core tests cover it with a fake Trash. The first macos-app run failed to compile (a non-exhaustive switch),
  fixed in `cba398b`. A high-effort review started.
- 2026-11-29: PR 61 review (high): fix first. Blocker: the run passes the full ticked selection rather than the files
  the dry run approved, so a file the confirmation said would stay could be trashed if it became eligible meanwhile.
  Should-fixes:
  - the kept-copy check compares unresolved paths, so a swapped-in symlink folder could make it the same file;
  - the undo-record-failed branch has no test;
  - copy pointing at Finder's Put Back;
  - stopped counts that don't add up;
  - a false "Moved back" subline.

  Checked sound: only `FileOrganizer.trash` calls `trashItem`, the record is written right after the move, Undo is one
  `renameNoReplace`, and logging is code-only. A fix agent started.
- 2026-11-29: The clean-up 06 agent opened PR 62, the Never opened section (head `1a86af2`, 979 Linux tests). It adds a
  core `LastUsedDates` port, read through `NSMetadataItem` only. A 1-month pool is cut by the chosen age (default 3
  months), so changing the age reads no files. `cleanUpAge` decodes safely. Owed by whichever of 06 and 07 merges
  second: the window test for ticked never-opened rows in a run, and removing trashed files from `neverOpenedPool`. A
  high-effort review started.
- 2026-11-29: PR 61's macos-app run at `cba398b` compiled but failed two app tests:
  - the new `CleanUpAppTests.testUndoIsOffWhileARunMovesFiles`: the menu status showed "Cloudflare account ID is not
    set" instead of "Moving to the Trash: 8 left", so the test host has no backend and a settings problem outranks
    the run line. Real app behaviour or a test fixture? To settle with the fix agent's report.
  - `CleanUpKeyRoutingTests` ⌘A again, a second time. The ⌘A agent is on it.
- 2026-11-29: PR 62 review (high): merge once green, no blockers. The five listing conditions hold, `NSMetadataItem`
  is the only source, and it runs off the main thread and can be cancelled. Should-fixes: progress for the Never
  opened pass, and `computeWithSize`. Nits: a required `lastUsed:` and a dead fallback. A fix agent started. Plan:
  PR 62 merges first; PR 61 then merges the base and does the integration: `trashSelection` includes never-opened
  rows; `finishMoving` removes paths from `neverOpenedPool` via a new mutator; `leftReasons` show on never-opened rows;
  06's `selectedSection` and `candidate(_:)` are kept; plus a window-level test and an age-change-after-run test.
- 2026-11-29: The PR 61 fix agent pushed `4d15b31` (999 Linux tests). The app now calls `moveToTrashDryRun` then
  `moveToTrash(_:confirmed:)`, which tries only the files approved at confirmation. The old selection-based run is
  internal and used only by tests. The kept copy is compared by resolved path and inode, summaries always add up, and
  the Put Back wording is gone. It reported that `test-linux.sh` might exit 0 on a failing test. I checked with a
  deliberate failing test on main: exit 1. The script is fine; the agent's own pipe probably hid the exit code.
- 2026-11-29: PR 62 (clean-up 06) passed both checks at `5c7c08e`, including the ⌘A test this time, and merged into
  `t3/cleanup` via merge-if-green. PR 61 now owes the 06/07 integration.
- 2026-11-29: The ⌘A failure was a real ticket 05 bug, not flakiness (PR 60, head `91c752d`). Two hidden SwiftUI
  buttons on "a" (⌘A and ⇧⌘A): in about a third of new windows SwiftUI fires the ⇧⌘A one for a plain ⌘A, and ⌘R and
  ⇧⌘R clash the same way. It reproduced in 5 of 15 Clean Up windows and in 7 of 20 bare SwiftUI windows. Fix: a core
  `CleanUpKeyMap` with exact modifier matching, checked before SwiftUI and the menu, with the hidden buttons removed.
  The new app test opens 8 fresh windows. The PR 54 review asked for exactly this CI test, which then caught the bug,
  but it passed once by chance before merge. Lesson: "passed once" doesn't clear a test that opens windows; for
  probabilistic UI behaviour, test over several fresh windows.
- 2026-11-29: The PR 61 integration agent merged `t3/cleanup` with 06 (`e77da3a`) and integrated in `3d163e4` (1032
  Linux tests). Never opened rows go through the same confirmed run without the kept-copy checks; a file with no
  listed row is refused. Trashed files leave the pool via `CleanUpPlan.removeNeverOpened`, and left rows show a note.
  It doesn't re-check "opened since listed", because the spec's check list doesn't include it. The menu test fix
  changed the fixture: a backend problem outranks "Moving to the Trash: N left", the same as Sort Existing, and Stop
  stays in the menu. A high-effort re-check of the fixes and integration started while CI runs.
- 2026-11-29: PR 60 (⌘A fix, `CleanUpKeyMap`) merged into `t3/cleanup` via merge-if-green at `91c752d`. PR 61 will
  conflict or need the base merged again.
- 2026-11-29: PR 61 re-check (high) of the fixes and the integration: merge. The blocker is closed (the selection run
  is internal; files left at confirmation are never tried). The identity check and the counts are right. Not
  re-checking never-opened files is right per the spec's check list. Stop is always reachable. The merge resolution
  dropped nothing. PR 61 then conflicted with PR 60 (`CleanUpView.swift` plus docs). An agent is merging and must route
  07's ⌘ keys (⌘⌫, ⌘., ⌘Z) through `CleanUpKeyMap`, with no hidden key-equivalent buttons.
- 2026-11-29: The merge agent merged PR 60 into PR 61 (`76387dc`, 1038 Linux tests). Changes:
  - 07's hidden ⌘Z button is now `CleanUpKey.undo`.
  - While a sheet is attached, no ⌘ key reaches the window under it.
  - The 8-window test now also covers ⌘Z, ⌘., and ⌘⌫ opening the real sheet then Cancel.
  - Esc stays SwiftUI `.cancelAction` (no letter, so no clash); accepted.

  Waiting on macos-app run 46211473760. Then 08 and 09 start in parallel.
- 2026-11-29: PR 61 macos-app at `76387dc` failed one new assertion in the extended 8-window test: the confirmation
  sheet's Cancel button had `keyEquivalent` "" instead of "\r". That's either a real "Cancel isn't the default" bug or
  the test reading before AppKit assigns it. A fix agent is checking which.
- 2026-11-29: The PR 61 sheet test was a test bug (`4bd8cdc`). `beginSheetModal` clears the default button's "\r"
  but keeps it as `defaultButtonCell`, which is what ↩ clicks. The test now asserts `defaultButtonCell === cancel.cell`.
  The ⌘⌫ guard rules moved into a testable `CleanUpTrashAlert.keyAnswer` with new tests. Found along the way: the two
  alert snapshots are 112×112 px, so they likely show nothing. That goes to ticket 10 (or a follow-up) to fix.
- 2026-11-29: PR 61 (clean-up 07, Move to Trash) merged into `t3/cleanup` as `49b5211` via merge-if-green at
  `4bd8cdc`. Clean-up 08 (out of date) and 09 (put back, reconcile) started in parallel from `49b5211`. 09 carries the
  six owed items: error order, put-back before hash lookup, `markPutBack` caller check, split "Moved back" wording,
  `.trashedWithoutLocation` rows, and no listing of the Trash. Next: ticket 10 integration, the final review, and the
  release as 0.4.0.
- 2026-11-29: The clean-up 09 agent opened PR 63 (head `e609c36`, 1063 Linux tests; macos-app green at `f7e4b43`).
  All six owed items are done. It found and fixed a real bug: `UndoLog` checked the Trash path with `fileExists`,
  which returns false on EPERM, so a TCC-blocked Trash looked emptied. Its decisions to review: a hand put-back also
  gets a `gone` line, Finder's "keep both" name is assumed to be "Invoice 2.png" (undocumented; real-Mac check 1), and
  it wrote its own wording for cases design §8 doesn't cover. A high-effort review started.
- 2026-11-29: The clean-up 08 agent opened PR 64 (head `33454dd`, 1055 Linux tests). The window follows the change
  feed, subscribing before the check. A real change to a listed row unticks and locks it (and its whole duplicate
  group), and a banner offers Check Again. Departure: it locks on a real difference from the stored row, not on every
  `.updated`, because the text reader publishes `.updated` for every row (spec story 43). Gaps: a Finder put-back
  while the window is open isn't flagged (09 could call `noteOtherChange()`), and the unwatched organized folder
  publishes no rename events, though the run still catches those. A high-effort review started.
- 2026-11-29: PR 63 review (high): fix first. Blocker: an unmounted disk looks like an emptied Trash (source and
  `trashed_from` both ENOENT), so reconcile drops the row and writes `gone`, and Undo says "emptied". The fix: ENOENT
  counts as gone only if the Trash folder itself is reachable. Should-fixes:
  - reconcile after a failed Undo runs on main at O(rows × log);
  - the wording after a manual put-back is wrong;
  - recognize put-backs by fingerprint and folder rather than guessing Finder's "Invoice 2" naming.

  Checked sound: no deletes, overwrites or uploads; the EPERM fix is complete; reconcile never lists the Trash. A fix
  agent started.
- 2026-11-29: PR 64 review (high): fix first. Blocker: the trash selection is taken before the dry run and never
  re-checked, so a row locked while the sheet is open (for example a Never opened file opened meanwhile) would still be
  trashed. The run doesn't re-check opens or titles. Should-fixes: events during a run are dropped rather than held,
  and a third known gap (a watcher rename of a rowless copy). The departure (lock only on a real difference) is
  confirmed right. A fix agent started.
- 2026-11-29: The PR 64 fix agent pushed `7c27c51` (1059 Linux tests); its first push failed on a test compile error.
  The blocker fix lives in core: `CleanUpReviewState.startMoving(_:confirmed:)` returns a `ConfirmedTrashRun`, which
  only core can create, and the processor's only public run takes it, so the app can't skip the lock filter. Events
  during a run are held and judged by `finishMoving`. Accepted gap: a lock that arrives during a run waits until it
  ends, so the run's file checks are the only guard while it moves (the user confirmed the run).
- 2026-11-29: PR 64 (clean-up 08) merged into `t3/cleanup` via merge-if-green at `7c27c51`. PR 63 (09) needs the base
  merged and, at the integration, a call to `noteOtherChange()` from the put-back rule.
- 2026-11-29: The PR 63 fix agent pushed `5683a47` (1074 Linux tests). A file missing from the Trash counts as gone
  only if its Trash folder still exists; otherwise it's "can't reach", with design §8's sentence, and the row is kept.
  Reconcile reads the log once per pass, and a failed Undo settles only its own rows. New "already back" wording. Put
  Back is recognized by fingerprint anywhere in the original folder, so the name guess is gone from `process`.
  Migration 6 is index-only, for trashed rows. Unverified: does emptying the Trash keep `.Trashes/501`? (real-Mac
  check 9).
- 2026-11-29: PR 63 (clean-up 09) merged into `t3/cleanup` as `40e9bf3` via merge-if-green at `5683a47`. All nine
  clean-up feature tickets are in. Ticket 10 started. **Decision (chief of staff):** research check 4 (SMB: `trashItem`
  must throw) is a ship gate, but Parag chose no manual QA, so instead network volumes are excluded by construction:
  Move to Trash leaves files on non-local volumes in place, using `volumeIsLocalKey` through a core seam, as a recorded
  deviation. Ticket 10 also adds the 08→09 `noteOtherChange()` hook, fixes the 112-px alert snapshots, and adds the
  CHANGELOG 0.4.0 section.
- 2026-11-29: The clean-up 10 agent merged main into `t3/cleanup` (`98fca52`, no conflicts; migrations 1–6) and
  opened PR 65 (`t3/cleanup` → main, head `739242a`, 1101 Linux tests). Changes:
  - The 08→09 put-back hook (`putBackFromTrash` → "Files changed…").
  - Network volumes are excluded via `volumeIsLocalKey`; an unreadable disk counts as not local.
  - All four alert snapshots were 112 px and empty. They're now attached as offscreen sheets, with a backdrop that
    grows to fit and a size test.
  - Every story is ticked or given a dated deviation.
  - One real-Mac list, marked not run.
  - CHANGELOG `## 0.4.0 (unreleased)`.

  A high-effort final review started.
- 2026-11-29: PR 65 final review (high): merge, no blockers. Every #1 invariant holds: one path to the Trash through
  `ConfirmedTrashRun`, network disks excluded per file, no-replace Undo, migrations in transactions, launch work
  detached. Correction to my brief: per the spec, a fresh copy of a trashed file is analyzed as new; only put-backs
  stay unanalyzed. Should-fixes, all being fixed before the 0.4.0 tag:
  - S1: a re-upload when a file comes back from the Trash into a different folder;
  - S2: Undo All on the main thread;
  - S3: the menu's Undo stuck on an older rename after the Trash is emptied;
  - S4: quitting mid-run, including Sparkle's relaunch, can lose the undo record.

  Nits N1–N5. A fix agent started.

- 2026-11-29: PR 65 final-review fixes pushed to `t3/cleanup` (head `6c728fc`). S1–S4 and N1–N4 are fixed. N5 (don't pre-tick network-disk files) is deferred to after 0.4.0 and recorded in clean-up.md. The fix agent's first push failed `macos-app` on a compile error in a new test; it pushed the fix and handed back without waiting for CI. That was within the brief, but it means the push still needs checking. S4 relies on `.terminateLater`, and Sparkle 2.10.1's relaunch goes through it; whether queued background work keeps running while AppKit waits is on the real-Mac list. Decision accepted: a twin file with no index row that comes out of the Trash after its indexed twin has left the Trash takes that row and is not analyzed. This errs toward not uploading. A high-effort re-check of the diff `739242a..6c728fc` started, running alongside CI.
- 2026-11-29: CI passed on `6c728fc`. The high-effort re-check said "fix first", with one should-fix: an S1 put-back took an unreadable Trash path (an unplugged disk, or EPERM) as gone. I fixed it myself because it was small: `0130fa6` on `t3/cleanup` uses `trashItemStatus` and adds `.cannotTell`, with 2 tests. 1111 tests pass, lint is ok. Nits N-a to N-g are recorded in clean-up.md for after 0.4.0. Lesson: a fix that widens the set of candidates (from the same folder to any folder) needs every edge case of the old status reads checked again, here unmounted disks and EPERM. That's why re-checks of safety fixes stay.
- 2026-11-29: PR 65 (`t3/cleanup` → main) merged as `ae72e69` with merge-if-green after CI passed on `0130fa6`. Main's push CI on `ae72e69` passed (run 46227700754). Release PR 66 (dates `## 0.4.0`, docs-only, no checks) merged as `273ed41`. I tagged `v0.4.0` (annotated) and pushed it through the "release tags" ruleset with admin bypass, as expected. Release run 46228591141 started.
- 2026-11-29: **0.4.0 released.** Run 46228591141 passed (build with no secrets, then publish). The release is not a draft. Assets: `Shotkeeper-0.4.0.zip` (5,586,537 bytes) and `appcast.xml`. The live feed (`releases/latest/download/appcast.xml`) shows `sparkle:version` 400, `shortVersionString` 0.4.0, a length matching the zip, and an edSignature. The real-Mac checks were not run; they're covered by Parag's feedback. Must-tests to watch for in that feedback: Move to Trash and Undo on a real Trash, TCC `EPERM` inside `~/.Trash`, quit and Sparkle relaunch during a run (S4 `.terminateLater`), and the first auto-update 0.3.0 → 0.4.0. Next after 0.4.0: N5 and the re-check nits N-a to N-g (clean-up.md), and wave 3 ticket 05 (README Spotlight) after the overnight check.
- 2026-11-29 (13:30 IST): **Overnight Spotlight check: Spotlight did NOT index the image text. The result is unclear, not a proven "no".** On Parag's Mac, in `build/spotlight-overnight/`, `mdfind qzovernightalpha` and `mdfind qzovernightbravo` returned no paths. `kMDItemTextContent` was `(null)` on both PNGs. The `grep -rl qzovernight .` guard came back empty (exit 1). But `_kMDItemIsInIndex` was also `(null)`, so the folder was probably never indexed (`build/` under ~/Projects); the run doesn't show whether Spotlight reads text in images. The Mac agent deleted the folder (README.txt, the two PNGs, render.swift) and the then-empty `build/`. `git status` was clean. For the README this is ticket 05's "Not found, or unclear" case: no claim that Spotlight finds text inside screenshots, as Parag decided 2026-11-28; it points to ⌥⌘S and the Find Screenshots action instead, and story 31 gets a deviation. No re-run in an indexed folder: the agent's allowed folders (the project and temp folders) give no indexed folder to test in.
- 2026-11-29: Wave 3 ticket 05 (README Spotlight) is done in PR 67, merged directly to main as `23fa0c5` (docs only, no checks). It takes the "unclear" wording: file name, tags and comment, with no claim about image text, and points to ⌥⌘S and Find Screenshots. Story 31 is recorded as a deviation (not met). I also replaced the README status line "version 0.2.0", stale since 0.3.0, with a link to the latest release, so it no longer needs a bump each release. Wave 3 is now complete. The roadmap through 0.4.0 is finished. What's left is follow-ups (clean-up.md N5 and N-a to N-g, plus the list in this log) and Parag's feedback.
- 2026-11-30: **First user feedback on 0.4.0: "Search in Shotkeeper" fails in the Shortcuts editor** with "could not run because Shortcuts couldn't communicate with the app" (Parag's screenshot, around 11:40 IST). The 2026-11-28 probe only proved that actions are *listed*. No intent was ever *run* on a real Mac (the wave 3 real-Mac checks were deferred to feedback). Step 1: the Mac agent is collecting read-only evidence (copies of the app known to LaunchServices, signatures, Shotkeeper crash reports, unified log around the failure). Step 2 will be a high-effort diagnosis on the VM using that evidence.
- 2026-11-30: Parag: **Find Screenshots fails with the same error.** So the cause isn't `openAppWhenRun` or the panel. It affects every intent: delivery to the app (LaunchServices/linkd finding or launching the right copy, signing, metadata after the Sparkle update) or a crash at intent start.
- 2026-11-30: **Shortcuts failure cause found (Mac agent's evidence).** The intent is routed and Shotkeeper (pid 795, 0.4.0) receives the Apple event. Then linkd rejects Shotkeeper's XPC connection to `com.apple.linkd.mediator`: "Rejecting invalid client due to requiresValidatedBundle", right after "Failed to generate bundleIdentity". Shortcuts shows that as error 1200, "couldn't communicate". Both intents are affected. There was no crash and TCC was not involved. Main suspect: the self-signed signature (no TeamIdentifier). An older ad-hoc 0.1.0 copy is still registered from ~/.Trash; nothing links it to the failure. Process lessons: (1) a probe that only *lists* actions doesn't prove they *run*, so future gates must run the feature end to end; (2) on the Mac, zsh's builtin `log` hides `/usr/bin/log`, so briefs must say `/usr/bin/log show`. A high-effort research task started: which signing lets App Intents run, with costs. It will likely need a decision from Parag (Developer ID costs money).
- 2026-11-30: **Research done** (`docs/research/app-intents-signing.md`, PR 69, merged directly, docs only). Since macOS 27, linkd's mediator accepts only apps whose signature has a Team ID, and `codesign` extracts Team IDs only from Apple-issued certificates. So self-signed and ad-hoc builds can never run App Intents. Evidence is from other projects hitting the same log lines; Apple documents none of it. Nothing in Shotkeeper's code causes it. Hardened Runtime is off for the app. Options: Developer ID plus notarization (recommended, 99 USD/yr, and it also removes Gatekeeper's "Open Anyway"); a free Personal Team (can't distribute, needs Xcode); ad-hoc or self-signed (never works). Switching identity keeps Sparkle updates working (EdDSA key unchanged), but brings keychain and Desktop prompts back once. Thaw saw an app launched for an intent quit about 30 s later; check this after the fix. Asked Parag: pay for Developer ID, or keep the self-signed build and take the actions out.
- 2026-11-30: Parag first read the Gatekeeper first-open prompt as "the app isn't signed". I explained: it is self-signed ("Shotkeeper Release", since 0.2.0; 0.1.0 was ad-hoc), but neither Apple-issued nor notarized. **Parag decided: leave it as is.** No Developer Program, the actions are not hidden, no code change. Both Shortcuts actions stay listed and fail with error 1200 until Parag revisits. Follow-up if they join later: Developer ID plus notarization per `docs/research/app-intents-signing.md`, then a real-Mac run of both actions, including the "app quits about 30 s after an intent launch" check. Until then, any user-facing claim that the Shortcuts actions work is wrong. A README "Known limits" line would be a docs change that doesn't hide anything; I haven't made it, because Parag said to leave it as is.
