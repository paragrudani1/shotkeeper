# 04: "Search in Shotkeeper" action and the Siri phrase

**What to build:** a shortcut, a Siri phrase or (on macOS 26+) Spotlight opens Shotkeeper's search window, optionally
with text already typed in, and the window behaves exactly as it does after ⌥⌘S.

**Blocked by:** 01 (copy and identifiers), 03 (intents folder, dependency registration and CI metadata check exist).

**Status:** ready-for-agent (real-Mac part needs Parag)

**Sources:** spec "Shortcuts action: 'Search in Shotkeeper', and the App Shortcut", "Real-Mac checks" 5–6,
"Decisions Parag might disagree with" 6; stories 24–28; research [AI16] [AI19] [W22b] [W25b]; probe prior art
`OpenProbePanel` and `ProbeShortcuts`; `docs/wiki/appkit-gotchas.md` (panel focus).

**Test seam:** the existing core seam `SearchWindowState.setText` (already tested) plus `SearchPanel.show()`; the
intent is a thin adapter with no new unit test. If any new decision logic appears (for example, what to do with
whitespace-only text), it goes into core with a test, not into the intent.

- [ ] An `AppIntent` with 01's identifiers, one optional Text parameter, `openAppWhenRun = true` (`supportedModes`
      needs macOS 26 [AI16]; the target is 15). If the SDK warns about the deprecation, keep the property; don't
      raise the target.
- [ ] `perform()` sets the text through `SearchWindowState.setText` when given, then calls the same `show()` ⌥⌘S uses.
- [ ] One `AppShortcutsProvider` entry for this intent with 01's two phrases. Find Screenshots gets no phrase.
- [ ] The CI metadata check from 03 also requires this intent's name.
- [ ] README "Shortcuts" section: one line on the action and the Siri phrase.
- [ ] Dated line in `docs/wiki/shortcuts-spotlight.md`.
- [ ] No new snapshots (existing panel, existing states).
- [ ] **Done only when `macos-app` CI is green** on the PR.

**Real-Mac checks** (CI artifact via the Mac agent; Parag builds `SK Search` = Search in Shotkeeper with Text "invoice"
and `SK Search empty`, in the editor's action search):
- [ ] The action appears in the Shortcuts editor's action search under Shotkeeper.
- [ ] With Shotkeeper in the background behind another app, `shortcuts run "SK Search"`: the panel comes to the front,
      focused, with "invoice" in the field and results filtered (probe check 3, never recorded). Same without text.
      Esc, arrows, Return and Space behave as after ⌥⌘S.
- [ ] With Shotkeeper quit: the run launches it and shows the panel, with no setup window if setup is done.
- [ ] Parag says the Siri phrase: the panel opens.
- [ ] macOS 26+ (Parag's Mac is 27): typing the action's name in ⌘Space offers it as an action (bonus, spec probe
      check 7; record the result either way, not a merge gate).
