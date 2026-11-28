# 01: Action copy and permanent identifiers

**What to build:** one approved table of everything a user sees in Shortcuts and Siri, and every identifier a saved
shortcut stores, so 03 and 04 build against fixed names. This is the spec's copy-only design pass (no new windows).

**Blocked by:** None (can start immediately).

**Status:** ready-for-agent (approval needs Parag)

**Sources:** spec "Shortcuts action: 'Find Screenshots'", "Shortcuts action: 'Search in Shotkeeper', and the App
Shortcut", "Build order" (design pass), "Further Notes"; `docs/wiki/workflow.md` "UI design step"; research [AI4]
[AI19] [W22b] [W25a] [W25b].

**Test seam:** none (a design note). Its tables are the input to 03 and 04.

- [ ] A design note `docs/design/shortcuts-spotlight.md` with:
  - [ ] each action's title, description and parameter summary ("Find screenshots of *Text*"), plus each parameter's
        title and short help;
  - [ ] the two App Shortcut phrases for "Search in Shotkeeper", its short title and SF Symbol;
  - [ ] the `AppEnum` display names: Type (Any, then the seven chips in chip order, matching the search window's
        chip names) and Taken (Any time, Today, Yesterday, Last 7 days, Last 30 days);
  - [ ] the error text when the index can't be read (from `UserFacingError.problem(for:)`'s short text; no path,
        no raw error).
- [ ] An identifier table, marked "never rename after the first release": both intent type names, every parameter
      property name, every `AppEnum` case identifier (fixed strings, not `ContentType` raw values), the
      `AppShortcutsProvider` type name.
- [ ] No copy claims that Spotlight finds the text inside screenshots (see 05). The actions may say they search "the
      text in the image", because Shotkeeper's own index does (wave 1).
- [ ] Says where actions appear on macOS 27: the Shortcuts editor's action search ("Search for apps and actions"),
      not an "Apps" sidebar.
- [ ] Parag approves the note (dated line in `docs/wiki/workflow.md`).
- [ ] **Done only when `macos-app` CI is green** on the PR (docs only, but the rule is the same for every ticket).
