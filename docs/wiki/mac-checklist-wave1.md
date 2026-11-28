# Wave 1: real-Mac checklist (2026-11-28)

Every check CI can't do for wave 1 (spec [../specs/search-filters-and-text-2026-11.md](../specs/search-filters-and-text-2026-11.md)),
collected on 2026-11-28 from the "Real-Mac checks" of tickets 02, 03, 04, 06, 07 and 08
(`../specs/search-filters-and-text-2026-11/tickets/`), the "Real-Mac checks" sections and PR review lines in
[search-filters-and-text](search-filters-and-text.md), and design §9
([../design/search-filters-and-text.md](../design/search-filters-and-text.md)). Duplicates are merged. Ticket 04's
"Vision runs on macOS 14" is dropped: the minimum is macOS 15 (decision D1, [architecture](architecture.md)).

- **(A)**: an agent with shell access to a Mac can check it without UI clicks (CLI, `sqlite3`, `ps`, generated files).
- **(P)**: needs Parag's hands, eyes or VoiceOver.

Record each result as a dated line under the ticket's section in [search-filters-and-text](search-filters-and-text.md).

## Ticket 02: date filter

1. (P) The date picker opens without activating Shotkeeper or taking key status from the panel; a click outside it
   (inside the panel) closes it; clicking another app hides the panel and the picker.
2. (P) Focus: the date list takes the focus when it opens (typed letters don't edit the search text behind it), the
   From field takes it when the custom range expands, and the search field gets it back when the picker closes.
3. (P) ⌘D on QWERTY, Dvorak and Russian layouts; ⌫ in the date list clears the date; ⌫ in the field still deletes.
4. (P) `DatePicker(.field)` editing inside the non-activating panel: digits, ↑/↓ on the focused part, Tab From → To →
   Apply, ↩ applies.
5. (P) ↩ applies a value just typed into a date field (type a day, press ↩ at once, without Tab): the range searched
   is the typed one.
6. (P) VoiceOver reads the pill as "Date, any time" / "Date, last 7 days", the ✕ as "Clear date", and announces "Date
   cleared", "Filters cleared" and "Search cleared".

## Ticket 03: source filter

7. (P) The narrow field takes the focus when the source picker opens (typed letters don't edit the search text), and
   the search field gets it back when it closes, by a choice, Esc, ⌘S or a click outside.
8. (P) Japanese IME in the narrow field: type "すらっく"; ↩ in the candidate list commits and does not choose a source;
   the next ↩ chooses the highlighted one.
9. (P) ⌘S on QWERTY, Dvorak and Russian layouts; ⌘S beeps when the pill is disabled; ⌘S ⌫ clears the source; ⌫ with
   text in the narrow field deletes a letter.
10. (P) VoiceOver: the pill reads "Source, any source" / "Source, Slack"; picker rows read "Slack, 64 screenshots"
    with the selected trait on the current one; "Source cleared" is announced.
11. (P) The disabled pill shows its tooltip on hover; a long name truncates at 180 pt and shows the full name on hover.
12. (P) The source list scrolls with ↑/↓ past the eighth row.

## Ticket 04: text reading for new screenshots

13. (A) A new screenshot's words become searchable within seconds: take one with `screencapture`, then poll
    `index.sqlite` for its row's `text_status = 'done'` (count only; never print `recognized_text`).
14. (P) The rename toast appears as soon as before (text reading must not delay it).
15. (A) Memory stays bounded while reading: sample the app's footprint (`footprint` or `ps -o rss`) while several
    new screenshots are read.
16. (A) A tall or scrolling capture (many screens tall; a generated one is fine): its text is still found at the 1/32
    minimum height, and peak memory while Vision reads it at full resolution.

## Ticket 06: Copy Text

17. (P) ⇧⌘C on QWERTY, Dvorak and Russian layouts copies the text; ⌘C still copies the image, or the field's selected
    text.
18. (P) The copy pastes as plain text only into TextEdit (rich text mode) and Slack, with line breaks kept.
19. (P) Late copy: press ⇧⌘C on a row still being read, then copy something else in another app before it finishes.
    The clipboard keeps the other copy, and the badge turns to "Copy Text".
20. (P) The badge over a light and over a dark screenshot. A click on it doesn't start a drag; a click on it and then
    on the image doesn't open the file.
21. (P) The badge's tooltip shows on hover ("Copy the text in this screenshot (⇧⌘C)", the reading and failed
    wording), and hovering the image outside the badge shows none.
22. (P) With the panel open while many rows are read (ticket 07 or a ticket 08 run), the list doesn't flicker or
    jump, and typing stays responsive.
23. (P) VoiceOver reads the badge as "Copy Text" / "Reading text" / "Read text again" (with its hint), and announces
    "Text copied", "No text found in this screenshot." and "The text could not be read.".
24. (P) Quick Look (Space): does macOS Live Text let the user select part of the text? Record the result (spec "Which
    key copies the text"; design §9).

## Ticket 07: read on demand

25. (P) Copy Text on an old (never-read) screenshot copies after a short wait; VoiceOver says "Reading text", then
    "Text copied".
26. (P) Switching rows during that wait leaves the clipboard alone.
27. (P) "Read text again" on a file that is back in place succeeds, and the badge reads "Copy Text" without copying.
28. (P) "Read text again" on a file that is still missing fails silently (Reading → Read text again); Parag confirms
    this is acceptable.

## Ticket 08: Read Text in Existing Screenshots

29. (P) The confirm alert comes to the front from the menu (the app is `LSUIElement`); ↩ starts and Esc cancels.
30. (P) Quit mid-run and relaunch: the status line continues the count ("Reading text: N left" goes on from where it
    was), and the last message counts reads from before the quit too.
31. (P) A large backfill (hundreds of screenshots) keeps the Mac responsive.
32. (P) "Stop Reading Text" while a big screenshot is being read: the item comes back with the right count.
33. (P) During a run, ⇧⌘C on an old screenshot still queued copies its text after a short wait, also when "Stop
    Reading Text" is chosen during that wait.

Total: 33 items, 3 (A) and 30 (P).
