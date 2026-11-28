# 03: "Find Screenshots" action, end to end

**What to build:** a Shortcuts user finds "Find Screenshots" in the Shortcuts editor's action search, adds it, sets
text and optional filters, and gets the matching screenshot files, best match first, ready for the next step. It
runs in the background with no Shotkeeper window, including when Shotkeeper isn't running.

**Blocked by:** 01 (copy and identifiers), 02 (`FindScreenshotsRequest`).

**Status:** ready-for-agent (real-Mac part needs Parag to build one shortcut by hand)

**Sources:** spec "Shortcuts action: 'Find Screenshots'" (all), "Where code lives" (App, CI), "Real-Mac checks"
1–4, "Decisions Parag might disagree with" 1–5; stories 1–23, 43; research [AI1] [AI4] [AI11] [AI13] [AI14] [AI15]
[AI20] [W23] [W25a]; probe prior art `origin/t3/probe-shortcuts` (`FindProbeScreenshots`, `probe.yml`'s metadata step).

**Test seam:** `FindScreenshotsRequest.run(...)` (02) holds all behaviour; the intent's `perform()` is a thin adapter
(parameters → request → `IntentFile`s) with no unit test beyond compiling. App-side proof is the CI metadata check
and the real-Mac checks below.

- [ ] An `AppIntent` in the app target (not core, not a package) with exactly 01's identifiers, titles and parameter
      summary; parameters Text, Type (`AppEnum`), Taken (`AppEnum`), Source, Limit, all optional; no
      `openAppWhenRun`.
- [ ] Output `ReturnsValue<[IntentFile]>`, each pointing at the screenshot in place, with its file name and UTType,
      `removedOnCompletion = false` set explicitly. Citation comments to `docs/research/` next to the API use
      (CODING_STANDARDS #3).
- [ ] Index can't be read → the intent throws an error with `UserFacingError.problem(for:)`'s short text; no path,
      raw error or recognized text.
- [ ] The app registers its `ScreenshotIndex` with `AppDependencyManager` at launch, before an intent can run [AI14].
- [ ] An intent-triggered launch shows no setup window and no search panel; with setup unfinished the action returns
      an empty list. If `applicationDidFinishLaunching` can't tell an intent launch apart, record what was found in
      the wiki and the chosen suppression.
- [ ] Logs: counts and timings only.
- [ ] CI (`macos-app`): after the Release build, a step fails if `Shotkeeper.app` lacks `Metadata.appintents` or if
      the extracted metadata doesn't name this intent. Pin the exact file read from the first run (the probe's
      `probe.yml` read action names from `Contents/Resources/Metadata.appintents/extract.actionsdata`; confirm it).
- [ ] README "Shortcuts" section: one line on the action and that it appears in the Shortcuts editor's action search.
- [ ] Dated line in `docs/wiki/shortcuts-spotlight.md`.
- [ ] **Done only when `macos-app` CI is green** on the PR.

**Real-Mac checks** (CI artifact; Mac agent installs it and generates test screenshots in a temporary watched folder,
never Parag's real ones; Parag builds once, in the editor's action search, `SK Find` = Find Screenshots → Quick Look
and `SK Find 3` = Find Screenshots with Limit 3 and Type set → Save File to a temp folder):
- [ ] The action appears in the Shortcuts editor's action search under Shotkeeper (not an "Apps" sidebar).
- [ ] `shortcuts run "SK Find"` with a word from a test image's title, then one from its recognized text, returns
      that file; the file is still in place and unchanged afterwards (probe check 2, never recorded). If it was
      copied, moved or removed, stop and report: the fallback is returning copies, a recorded deviation.
- [ ] Limit 3 with a missing file among the top matches still returns 3; an unmatched word returns nothing, no error.
- [ ] With Shotkeeper quit: the run launches it with no window and no setup window, and returns results.
- [ ] A test screenshot on the Desktop: note any privacy prompt from Shortcuts in the wiki.
