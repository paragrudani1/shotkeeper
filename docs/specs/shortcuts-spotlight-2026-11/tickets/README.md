# Wave 3 tickets: Shortcuts actions and Spotlight (2026-11-28)

Tickets for the [spec](../../shortcuts-spotlight-2026-11.md), cut after Parag's wave 3 decisions
([workflow](../../../wiki/workflow.md), 2026-11-28): **D1 = require macOS 15** (PR #31, merged into main as `6805e4c`)
and **D2 = A, rely on macOS Spotlight** (no Core Spotlight items). Made with the to-tickets skill, local layout: one
file per ticket, blocking edges as text. The spec's requirements are not edited here. Where this README and the spec
disagree, the decisions above win, and ticket 06 records each difference as a dated deviation in
`docs/wiki/shortcuts-spotlight.md`.

Every ticket counts as done only when **`macos-app` CI is green** on its PR (AGENTS.md: a green Linux run does not
prove the macOS build), along with the Linux tests and `scripts/lint.sh`.

## Tickets

| # | Ticket | Blocked by | Area |
|---|---|---|---|
| 01 | [Action copy and permanent identifiers](01-action-copy-and-identifiers.md) | none | design note (copy only) |
| 02 | [`FindScreenshotsRequest` in core](02-find-screenshots-request.md) | none | core + lint |
| 03 | ["Find Screenshots" action, end to end](03-find-screenshots-action.md) | 01, 02 | app intents + launch + CI check |
| 04 | ["Search in Shotkeeper" action and the Siri phrase](04-search-in-shotkeeper-action.md) | 01, 03 | app intents + search panel |
| 05 | [README and wiki: how screenshots show up in Spotlight](05-readme-spotlight-wording.md) | overnight image-text check (2026-11-29) | docs + one real-Mac check |
| 06 | [Integrate wave 3 and verify on a real Mac](06-integrate-and-verify.md) | 01–05; wave 1 and wave 2 merged to main | integration |

```
01 ──┬──────────────> 03 ──> 04 ──┐
02 ──┘                            ├──> 06
overnight check (2026-11-29) ──> 05 ──┘
wave 1 + wave 2 merged to main ──────> 06
```

- **Now:** 01 and 02 in parallel. 05 waits only for the overnight result, not for code.
- 03 and 04 are chained because both add to the same intents folder, the same dependency registration and the same
  CI metadata check (04 adds its intent name to the check 03 pins).
- At most four agents at once (workflow, 2026-11-28).

## Integration branch: cut `t3/wave3` from `t3/wave2`

- Wave 3 needs wave 1's query: `ScreenshotQuery.date`/`.source`, `DateFilter`, `SourceKey`, the `recognized_text` FTS
  column and `search(_:limit:now:calendar:)`. All of it is already on `t3/wave1-search` (`ce535e1`, wave 1 ticket 01
  merged; ticket 04, reading text, is PR #18 and not needed by wave 3's code: tests seed recognized text directly).
- `t3/wave2` (`b413b1b`) contains the whole wave 1 tip and main (checked 2026-11-28: `t3/wave2..t3/wave1-search` and
  `t3/wave2..main` are empty). Main merges wave 1, then wave 2, so a branch cut from `t3/wave2` merges into main with
  no third integration step. The action searches the rows that wave 2's Sort Existing, Edit name and Analyze Again
  change, so ticket 06's real-Mac pass checks the action against those changes on one build.
- `t3/wave3` takes `t3/wave2`'s tip as it moves (merge, as `t3/wave2` takes wave 1's), and merges into main only after
  wave 2 has. Cost: if wave 2 stalls, wave 3 waits with it. Wave 3 adds no index migration, so it doesn't compete
  for a version number.
- Not from `t3/wave1-search`: wave 3's PR would then carry wave 1 into main a second way beside wave 2, and wave 2's
  later merge into wave 3 would be a bigger, riskier step than taking it now.

## Spec sections that no longer apply (D2 = A)

- **Open decisions D3 and D4** (what opening a Shotkeeper Spotlight result does; refusal by Core Spotlight): moot.
- **"System search: if D2 = B or C"**, all of it: `SpotlightItem`, `SpotlightSync`, the `SystemSearchIndex` port,
  the named `CSSearchableIndex`, the sync table, the launch rebuild, the `CSSearchableIndexDelegate`,
  `ScreenshotIndex.lookup(id:)`, the "Show screenshots in Spotlight" switch, opening a result, the refused state.
- **User stories 33–39, 41 and 45**, and the D2 = B/C halves of stories 44 and the Privacy section.
- **Testing seam 3** (`SpotlightSync` with a fake index), the Settings round-trip for `spotlightEnabled`, and the
  Settings-row snapshots (on, off, refused).
- **Build order items 04–07 under D2 = B/C**, real-Mac check 8, the `CoreSpotlight` adapter in "Where code lives".
  `CoreSpotlight` still joins the imports forbidden in core (ticket 02), as the spec asks.
- **Probe checks 4 and 6** (Core Spotlight items, duplicates) were not run and are no longer needed.
- **Probe (ticket 01 of the spec's build order):** done on branch `origin/t3/probe-shortcuts` (prior art under
  `probe/`; never merged). See "Gate status" below for what it did and didn't prove.

## Where D1 = macOS 15 changes the spec's macOS 14 assumptions

- **Headings and stories that say macOS 14:** "Shortcuts action: 'Find Screenshots' (macOS 14)", the Solution's "Both
  work on macOS 14", story 22 ("As a user on macOS 14…") and the probe's "macOS 14.0 target". Read them as macOS 15.
  The APIs the spec chose (`AppIntent`, `String` parameters, `AppEnum`, `ReturnsValue<[IntentFile]>`,
  `AppShortcutsProvider`, `AppDependencyManager`) all exist on 15 [AI1] [AI11] [AI14] [AI20].
- **`openAppWhenRun`** is still the API for "Search in Shotkeeper": `supportedModes` needs macOS 26 [AI16], and the
  target is 15. The spec's rule stands: if the SDK warns, keep the deprecated property, don't raise the target. The
  probe used the same (`OpenProbePanel`).
- **Spotlight actions (story 27):** macOS 26+ only [W25b]. Parag's Mac runs 27.0.1, so this check can run there.
- **Out of Scope, "`IndexedEntity`, `FileEntity` … unless D1 changes":** D1 changed, so this is decided here:
  - **`IndexedEntity`: no.** It exists to put entities into Spotlight [AI9] [CS12]. D2 = A rejected Shotkeeper items in
    Spotlight, so it would bring back exactly what was declined.
  - **`FileEntity` as the Find action's output: no, return `[IntentFile]` as the spec says.** Reasons:
    1. The action's files go straight into the next step (Mail, Quick Look, Save File). A bookmark-based ID that
       survives later renames and moves [W24a] matters when a shortcut *stores* a screenshot and uses it later, which
       no user story asks for.
    2. A `FileEntity` is an `AppEntity`: it needs an entity type, a query that resolves IDs, and its properties become
       visible to system intelligence features [W24a] [W25c]. The spec's Privacy section says that needs its own
       privacy review, outside this spec.
    3. The only discovery check that ran (probe, 2026-11-28) used `[IntentFile]`. `FileEntity` discovery and
       hand-off on an ad-hoc `LSUIElement` build are untested.
    4. **Cost of changing later:** the output type is part of what saved shortcuts store (inferred from [AI4]: action
       identifiers and types persist). Switching to `FileEntity` after the first release could break saved
       shortcuts, so this is a lasting choice. If Parag wants stored, rename-proof screenshot references, say so
       before ticket 03 merges; it becomes a new ticket with a privacy note.
  - **Transferable entities, `IndexedEntityQuery`:** not used (no entities; `IndexedEntityQuery` needs 27 [AI18]).

## Gate status (probe, 2026-11-28)

- **Passed:** check 1, for the ad-hoc signing. The CI-built probe (`LSUIElement`, macOS 15 target) installed on
  Parag's Mac (macOS 27.0.1) showed "Find Probe Screenshots" and "Open Probe Panel" in the Shortcuts editor's action
  search. **macOS 27 Shortcuts has no "Apps" sidebar**: app actions show in the shortcut editor's action search
  ("Search for apps and actions"), not in the main window's search, which finds only the user's own shortcuts. The
  spec's "Shortcuts → Apps" wording is wrong for macOS 27; every ticket here uses the editor's action search.
- **Passed for D2 = A:** Finder tags and the Finder comment are found by plain Spotlight (`mdfind`, within 20 s).
- **Not recorded in the wiki:** probe check 2 (the returned file stays in place and unchanged) and check 3 (the
  "open" intent brings the panel to the front from the background), and any run with the self-signed release
  identity. The spec's gate asked for checks 1–3 on the shipping signing before the app intents ticket. These
  tickets move checks 2 and 3 into 03's and 04's real-Mac checks on the real app, and the self-signed run into 06.
  **The chief of staff should confirm this with Parag**, since it changes the spec's gate order. If check 2 fails,
  03 returns copies in a temporary folder (the spec's recorded fallback).
- **Pending:** image text in plain Spotlight. Not found within ~12 minutes; the overnight check runs 2026-11-29 08:00
  UTC. Until it passes, **nothing (README, wiki, copy, PR text) claims that Spotlight finds text inside screenshots.**
  Shotkeeper's own search and the Find action do search recognized text (wave 1); that claim is fine.

## Real-Mac work: who does what

- Parag's Mac has no Xcode, so every app build comes from the `macos-app` CI artifact (ad-hoc signed). The Mac agent
  (T3 linked environment "Parag's MacBook Air") installs it in `/Applications` and removes it afterwards, under the
  workflow rules of 2026-11-28 (project and temp folders only, no system settings, never Parag's own screenshots).
- **Only Parag can add an action to a shortcut** (the editor is UI; `shortcuts run` runs saved shortcuts only). So
  each ticket names the shortcuts Parag builds once, by hand, with fixed names (`SK Find`, `SK Search`, …). The Mac
  agent then runs them with `shortcuts run "<name>"` and checks the output against test screenshots it generated
  itself, never Parag's real ones.

## Ownership rules

- **Identifiers** (intent type names, parameter names, `AppEnum` case identifiers): only 01 chooses them; 03 and 04
  use them as written. They are persisted in users' shortcuts [AI4]: never renamed after the first release.
- **Intents folder, dependency registration, CI metadata check:** 03 creates them, 04 extends them.
- **Wiki page `docs/wiki/shortcuts-spotlight.md`:** 02 creates it (pattern from wave 1: the first ticket creates a
  shared page, later tickets only append). 03, 04 and 05 append dated lines.
- **README:** 03 and 04 each add one line to a "Shortcuts" section (what the action does, where to find it); 05 owns
  the "Spotlight" paragraph. 05 merges first or rebases; they are different sections.
- **Wave 4 (clean-up) `trashed` rows:** not on `t3/wave2`. 02's test for "trashed rows are not returned" is added by
  whichever of 02 and clean-up's status ticket lands second on a shared branch; ticket 06 checks it exists.

## Snapshots

No new windows or views, so no new CI snapshots. "Search in Shotkeeper" opens the existing search panel through the
existing `show()` and `setText`; the existing search snapshots cover it. The app-side check is the CI
`Metadata.appintents` check (03, extended by 04).
