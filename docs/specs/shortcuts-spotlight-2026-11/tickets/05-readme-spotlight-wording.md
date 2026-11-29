# 05: README and wiki: how screenshots show up in Spotlight

**What to build:** a user reading the README knows how ⌘Space finds their screenshots without any Shotkeeper code
(D2 = A): by the file name Shotkeeper gives them, and by Finder tags and the description in the Finder comment, which
"Write Finder tags and comment" controls. The text inside screenshots is mentioned **only if** the overnight check
proved Spotlight finds it.

**Blocked by:** the overnight image-text check (T3 scheduled task, 2026-11-29 08:00 UTC, through the Mac agent;
`docs/wiki/workflow.md` 2026-11-28 "Overnight Spotlight check"). No code ticket blocks it.

**Status:** done (2026-11-29; "Not found, or unclear" case; real-Mac check not run, covered by user feedback; no CI (docs only))

**Sources:** spec "System search: if D2 = A", "Privacy" (D2 = A), "Real-Mac checks" 7; stories 29–32, 40, 44;
research [MD1] [MD2] [SUP1]; workflow 2026-11-28 "Mac probe results" and Parag's rule "no README claim about image
text in Spotlight until an overnight check".

**Test seam:** none in code (docs only, no behaviour change, no new data leaves Shotkeeper). The proof is the real-Mac
check below.

- [ ] Before writing, read the overnight result in the wiki. Two cases:
  - **Found** (`mdfind` hit on the image word, and the `grep -rl` guard shows no text file caused it): the README may
    say Spotlight also finds words in the image, "as macOS reads them, which can take a while", with the delay seen.
  - **Not found, or unclear:** the README says nothing about image text in Spotlight and points to Shotkeeper's own
    search (⌥⌘S) and the Find Screenshots action for that. Story 31 gets a dated deviation in
    `docs/wiki/shortcuts-spotlight.md`, and the result goes to Parag (the spec allows no workaround such as copying
    text into the Finder comment).
- [ ] README "Spotlight" paragraph: file name; tags and comment, controlled by "Write Finder tags and comment";
      Shotkeeper adds nothing else to the system index (privacy, story 40). No wording about Core Spotlight items.
- [ ] Dated wiki line in `docs/wiki/shortcuts-spotlight.md` with the overnight result and the wording chosen.
- [ ] Nothing in this PR, its description or the wiki claims Spotlight finds image text unless the first case holds.
- [ ] **Done only when `macos-app` CI is green** on the PR.

**Real-Mac check** (Mac agent, no Parag needed; spec real-Mac check 7 with a Shotkeeper-written file): with the CI
artifact, process one generated test screenshot (never Parag's own) in a non-hidden test folder with "Write Finder
tags and comment" on, then:
- [ ] `mdfind` finds it by a word from its new file name, by its tag and by a word from its comment.
- [ ] With the setting off for a second test screenshot: the tag and comment words don't find it.
- [ ] Test files and the app removed afterwards.
