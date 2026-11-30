# Shotkeeper wiki

Historical record of decisions and lessons. Every claim is dated; claims about code cite a commit.
Lives at `docs/wiki/`, following the convention the user agreed for team-pulse on 2026-10-27 (adopted here 2026-11-21).

## Decisions
- [model-backend](model-backend.md): which model backend is primary, and how it changed during 2026-11-21.
- [architecture](architecture.md): core/app split, seams, and why (2026-11-21).
- [clairic-field-schema](clairic-field-schema.md): Clairic fields, pass/cost trade-offs, per-screenshot cost, `maxImageLongSide` (2026-11-21); live-call measurements and the switch to scalar fields (2026-11-21).
- [core-implementation](core-implementation.md): files/index/queue/pipeline/runtime choices, 3-bit catalog, open mlx-vlm question (2026-11-21).
- [app-implementation](app-implementation.md): macOS app phase 2: coordinator, settings file, analyzer selection, local runtime, pause, search; what needs a real Mac (2026-11-21).
- [openrouter-backend](openrouter-backend.md): Inkling 2 Mini through OpenRouter: shared OpenAI-compatible client,
  request options (reasoning off, json_schema, logprobs, zdr + data_collection deny), title confidence and rules,
  errors, consent as its own destination, setup checkbox, price hidden until measured (2026-11-22); review fixes:
  consent per model + `provider.only`, "Agree and Continue", account states hold the queue (2026-11-22).
- [prefactor-index](prefactor-index.md): index column table (one place per column, explicit migration versions, frozen
  295df83 schema test), `changes()` feed, settings every-property round-trip, `IndexedScreenshot.testRow` (2026-11-28).
- [search-filters-and-text](search-filters-and-text.md): wave 1 (search filters, recognized text): ticket 01's one
  index migration (3) for the text columns, FTS rebuild and filter indexes, a deviation from the spec's two;
  `ftsColumns` and weights; the conditional text write. Ticket 02's date filter: core `DateFilter`, picker state in
  core, Esc order, newest-taken order with a date, no-match buttons, the `screenshots_taken_at` query plan, one clock
  and calendar for index and panel, real-Mac checks (2026-11-28). Ticket 03's source filter: the `SourceKey`
  normalization rule (fold case, diacritics and width, drop `www.` and a lone top-level domain, no alias table).
  Ticket 04's text runner and its privacy rule: recognized text never leaves the Mac (never in a prompt, tags, logs or
  CLI output). Ticket 06's Copy Text: the badge on the image (a departure from a button), ⇧⌘C, the late-copy rule,
  the panel refreshing on index changes, the interim never-read behaviour until 07 (2026-11-28). Tickets 07 and 08:
  read on demand, "Read Text in Existing Screenshots…", column `text_status_before_run` (migration 3 amended before
  release), Stop and Copy Text (2026-11-28).
- [mac-checklist-wave1](mac-checklist-wave1.md): the consolidated real-Mac checklist for wave 1 (tickets 02–08), each
  item marked agent-checkable or needing Parag (2026-11-28).
- 2026-11-28: story 50 of the wave 1 spec ("as a user on macOS 14") is superseded by decision D1 (minimum macOS 15);
  see [architecture](architecture.md).
- [subfolders-and-retitle](subfolders-and-retitle.md): wave 2 (subfolders, Edit name, Analyze Again): consent
  generalized as `UserUploadAuthorization`, CODING_STANDARDS #2 reworded; index migration 4 `title_source` with the
  note backfill, `rename(_:to:asSuggestedTitle:)` (2026-11-28); ticket 05 Sort Existing: plan and run, Stop, one undo
  batch per sort with the menu's "Undo Sort", Undo All measured (25 s → 0.3 s with a one-read batch undo) (2026-11-28);
  ticket 09 Analyze Again asks first: the in-panel consent card, Allow through Settings' grant path only when nothing
  changed since the press, "The destination changed" otherwise, keys and Esc order (2026-11-28); ticket 10
  integration: main merged (auto-update), all 65 spec stories against the code, design §12 departures as implemented,
  snapshots checked, real-Mac checks in one list, not run (Parag: release 0.3.0, feedback instead) (2026-11-28); PR 48 final review:
  Pause refuses and drops Analyze Again, no menu Undo mid-sort, `place` reverts an unrecorded move, rule Off keeps
  subfolders, Sort Existing skips a watched folder inside the organized folder (2026-11-28).
- [clean-up](clean-up.md): wave 4 Clean Up (duplicates, Never opened, Move to Trash with Undo All), tickets 01–10
  (2026-11-28/29): the Trash choke point `FileOrganizer.trash` and the written exception (AGENTS.md, CODING_STANDARDS
  #1, lint rule `trash`); migrations 5 (`last_opened_at`, `trashed_from`) and 6 (partial index on `trashed_from`), the
  `trashed` status and the "every entry point requires `done`" rule; which actions count as an open; the plan, scope,
  hard links and hidden folders; the confirmed-dry-run rule; changed rows locked until Check Again; key routing through
  `CleanUpKeyMap`; Undo's error order and reconcile (`EPERM` and unmounted disks never count as emptied); ticket 10:
  main merged, every story and design departure checked, **network disks left in place instead of real-Mac check 4**,
  the put-back hook for an open window, alert snapshots at their real size, and every real-Mac check in one list, not
  run (Parag: release 0.4.0 without manual QA, user feedback instead).
- [shortcuts-spotlight](shortcuts-spotlight.md): wave 3 (Shortcuts actions, Spotlight): Parag's D1 = macOS 15
  and D2 = rely on macOS Spotlight (no Core Spotlight), `[IntentFile]` not `FileEntity`, the privacy rules (on the
  Mac, no `UploadConsent`, counts and timings only in logs); ticket 02's core `FindScreenshotsRequest`, the
  `limit + 20` missing-file rule, `AppIntents`/`CoreSpotlight` forbidden in core, the trashed-rows note; ticket 03's
  Find Screenshots intent (files in place, error copy, intent-launch setup suppression, CI metadata check pinned to
  `extract.actionsdata`, no placeholder/result-name API) (2026-11-28); ticket 04's Search in Shotkeeper (one show
  path with ⌥⌘S, `ShortcutSearchText`, focus back through `FrontAppTracker`, Siri phrases) (2026-11-28); ticket 06
  integration: main merged (PR 48), all 45 spec stories against the code, story 19's trashed test still owed, image
  text in Spotlight not claimed until ticket 05, real-Mac checks in one list, not run (Parag: release 0.3.0, feedback
  instead), `t3/probe-shortcuts` deletable after the merge (2026-11-28); PR 52 final review: Search in Shotkeeper
  cancels the consent card, `scripts/check-app-intents.sh` (also enums, also in the release build), core
  `IntentTiming`, launch Apple-event logging to remove after real-Mac feedback (2026-11-28).
- [ui-polish](ui-polish.md): UI polish PRs (spec `../specs/ui-polish-2026-11.md`): toast batching, restored-by-undo rule, status item menu, focus, deviations; PR 2 search window rules, Quick Look, batch view; PR 3 setup steps, consent and watch gate, computed Clairic cost, icon geometry (2026-11-21); the consent choke point `UploadConsent.decide` (2026-11-22); PR 4 Settings scene, shortcut recorder, filename style, contrast; app icon: one geometry source, SVG + asset catalog + Icon Composer `.icon` (shipped on every macOS, Parag's decision), glyph stays code-drawn (2026-11-22).

- [prefactor-app](prefactor-app.md): app prefactor before the eight features: `AppCoordinator` parts (`FolderCapture`, `FileActions`), search-panel action set, search key table in core (`SearchKeyMap`), shared app test harness and row builder, snapshots per screen, `scripts/lint.sh` in CI (2026-11-28).

- [auto-update](auto-update.md): auto-update spec deviations and implementation notes; Parag's decisions (no
  approval per release, the N → N+1 test on real releases); ticket 01 `ReleasePlan` seam, error lines, file names
  (`notes.md`, `Shotkeeper-<version>.html` from Sparkle's `generate_appcast` source) (2026-11-28); ticket 06 shared
  `scripts/select-xcode.sh` and inside-out `scripts/sign-app.sh` (ad-hoc on every push), `deep-sign` lint (2026-11-28);
  tickets 07/08 Sparkle and the public key; ticket 09 release workflow (`release.yml`, `import-signing-cert.sh`,
  `make-appcast.sh`, the unsigned-item trap in `generate_appcast`, rehearsal on every push); ticket 10 README
  (2026-11-28); PR 43 review: `publish` fetches Sparkle's tools against a pinned SHA-256 and re-derives the plan
  from the tag, strict ed25519 signature check, signing by SHA-1, a second draft is refused (2026-11-28).

## Standards
- [../../CODING_STANDARDS.md](../../CODING_STANDARDS.md): review checklist (2026-11-21).

## Process
- [roadmap-survey](roadmap-survey.md): code state at `295df83` for the eight approved features, hotspots, prefactors, waves (2026-11-28).
- [retro-2026-11-28-ticket-08](retro-2026-11-28-ticket-08.md): ticket 08 session: app tests broken by stale `.init(...)` call sites, a change-feed test that hung with no timeout, and candidate fixes (2026-11-28).
- [workflow](workflow.md): specs stay in `docs/specs/` (2026-11-28); weekly wiki lint on Gemini 4 Hydrogen (2026-11-28).

## Environment
- [environment](environment.md): Linux build box, Docker Swift image, disk limits, credentials (2026-11-21).
- [macos-ci](macos-ci.md): GitHub Actions for the macOS app: Xcode selection, signing, artifact, UI snapshot PNGs, gotchas (2026-11-21); the Shotkeeper-unsigned zip is verified before upload, not downloaded back, because of GitHub artifact lag (2026-11-29).
- [appkit-gotchas](appkit-gotchas.md): panel, keyboard, Quick Look, pasteboard and drag bugs CI cannot catch; read before AppKit UI work (2026-11-21).

## Research
- [../research/model-backends.md](../research/model-backends.md): Clairic REST schema and Inkling 2 Mini facts with sources.
- [../research/icon-composer.md](../research/icon-composer.md): Icon Composer `.icon` layout, `icon.json` keys (from Apple's Landmarks sample), which icon wins, actool facts (2026-11-22).
- [../research/openai-compatible-chat.md](../research/openai-compatible-chat.md): local server request shape (llama-server, mlx_lm.server, structured outputs).
- [../research/spotlight-shortcuts-ocr.md](../research/spotlight-shortcuts-ocr.md): App Intents by OS version, Core Spotlight and signing, Live Text in plain Spotlight, Vision OCR (2026-11-28).
- [../research/capture-types.md](../research/capture-types.md): screen recordings (naming, finishing, frames, cost) and clipboard screenshots (pasteboard, privacy alert from macOS 27.2) (2026-11-28).
- [../research/auto-update.md](../research/auto-update.md): Sparkle 2 on an ad-hoc build: EdDSA-only trust, keychain and privacy prompts after each update, quarantine, self-signed option, release flow (2026-11-28).
- [../research/app-intents-signing.md](../research/app-intents-signing.md): why Shortcuts can't run the actions (`linkd`
  `requiresValidatedBundle` needs a Team ID; self-signed and ad hoc have none), signing options ranked (Developer ID +
  notarization recommended), what a signing change does to Sparkle updates and privacy prompts, one real-Mac check
  (2026-11-30).
- [../research/trash-and-last-used.md](../research/trash-and-last-used.md): `trashItem` vs `recycle` (Put Back bug r. 23153124 hits both), `kMDItemLastUsedDate` reading, undo from the Trash, real-Mac tests (2026-11-28).
- [../research/openrouter.md](../research/openrouter.md): OpenRouter + Inkling 2 Mini: parameters per provider, reasoning switch, logprobs, headers, usage/cost, privacy routing, errors (2026-11-22).
- [../research/vision-ocr-settings.md](../research/vision-ocr-settings.md): Vision OCR settings sweep for ticket 04: `scripts/measure-vision.swift` (macOS only, type-checked and sample-run in `macos-app` CI), how Parag runs it; results and the chosen settings (`.accurate`, 1/32, language correction off), the 28.9 s first-read outlier, known errors (2026-11-28).

## Code map
- [../core-api.md](../core-api.md): public core types and how the macOS app wires them.
