# Design: Shortcuts actions and the Siri phrase (wave 3, 2026-11-28)

This is the copy-only design pass for [../specs/shortcuts-spotlight-2026-11.md](../specs/shortcuts-spotlight-2026-11.md)
(the "wave 3 spec"), ticket
[01](../specs/shortcuts-spotlight-2026-11/tickets/01-action-copy-and-identifiers.md). It follows the frontend-design
skill's writing rules as adapted in [../wiki/workflow.md](../wiki/workflow.md) ("UI design step"). Wave 3 adds no
windows, so there is no HTML mockup. The text mock in section 2 stands in for one.

Inputs, as decided on 2026-11-28:

- Parag chose **rely on macOS** (D2). Shotkeeper adds nothing to system Spotlight, so this note covers the two Shortcuts
  actions and the Siri phrase only. There is no Settings row.
- The minimum is **macOS 15** (D1). The Find action still returns **plain files** (`[IntentFile]`), not `FileEntity`.
- On macOS 27, Shortcuts has no "Apps" sidebar. The actions appear in the **Shortcuts editor's action search**
  ("Search for apps and actions"). The main window's search only finds the user's own shortcuts.
- The vocabulary comes from [search-filters-and-text.md](search-filters-and-text.md) (the "wave 1 design"): the type
  chip names, the date presets, "app or site" for the source, and "Clear the words".

**File name.** Ticket 01 asks for `docs/design/shortcuts-spotlight.md`. The chief of staff's brief asks for this file,
`shortcuts-actions.md`, because nothing here is about Spotlight. Tickets 03 and 04 should cite this path.

Departures from the wave 3 spec or ticket 01 are marked **[Δ spec]**. Section 7 lists them again for Parag.

## 1. Brief, as I read it

- **Subject:** two steps that someone adds while building a shortcut. They see each step as one sentence in the
  editor, and look at it again months later when the shortcut stops doing what they expect.
- **Audience:** Shortcuts users who already use Shotkeeper. They know the search window, its type chips and date
  presets, but not the code's names.
- **Primary job:** make the sentence in the editor say exactly what the step returns, so that "Find screenshots of
  stripe invoice" followed by "Send" does what it reads like.
- **Fixed points:** both titles come from the spec. Every parameter is optional, so a blank Find action means "the
  newest screenshot". Saved shortcuts store the identifiers in section 6, so those can never change.

## 2. How it reads in the editor

### Find Screenshots

Collapsed, just after it is added from the action search (dimmed tokens shown in ‹ ›):

```
┌──────────────────────────────────────────────────────────────┐
│ [Shotkeeper icon]  Find screenshots of ‹Text›             ⌄  │
└──────────────────────────────────────────────────────────────┘
```

Filled in and expanded with the disclosure chevron:

```
┌──────────────────────────────────────────────────────────────┐
│ [Shotkeeper icon]  Find screenshots of [stripe invoice]   ⌃  │
│ ──────────────────────────────────────────────────────────── │
│   Type                                            Receipt ⌄  │
│   Date                                       Last 30 days ⌄  │
│   Source                                            Stripe   │
│   Limit                                           1   [−|+]  │
└──────────────────────────────────────────────────────────────┘
                          ↓ Screenshots
┌──────────────────────────────────────────────────────────────┐
│ [Mail icon]  Send [Screenshots] …                            │
└──────────────────────────────────────────────────────────────┘
```

With a variable as the text, it still reads as a sentence: "Find screenshots of [Clipboard]".

### Search in Shotkeeper

```
┌──────────────────────────────────────────────────────────────┐
│ [Shotkeeper icon]  Search in Shotkeeper for ‹Text›           │
└──────────────────────────────────────────────────────────────┘
```

### In the action search (macOS 27)

```
┌ Search for apps and actions ─────────────────────────────────┐
│ 🔍 screenshot                                                │
│ ──────────────────────────────────────────────────────────── │
│ [Shotkeeper icon]  Find Screenshots                          │
│ [Shotkeeper icon]  Search in Shotkeeper                      │
│ …                                                            │
└──────────────────────────────────────────────────────────────┘
```

The App Shortcut "Search Screenshots" appears as a ready-made tile under Shotkeeper in the Shortcuts app's App
Shortcuts, and on macOS 26 and later Spotlight may offer both actions (wave 3 spec; not a requirement).

## 3. Casing: where Apple's conventions require title case

| Element | Case | Why |
|---|---|---|
| Action titles | **Title Case** ("Find Screenshots", "Search in Shotkeeper") | Shortcuts lists every action in title case ("Get Contents of URL", "Find Photos"). A sentence-case title would look broken in the action list. |
| App Shortcut short title | **Title Case** ("Search Screenshots") | It is shown as a tile next to Apple's own tiles, which use title case. |
| Parameter titles | One word each ("Text", "Type", "Date", "Source", "Limit") | One-word titles look the same in both cases, so the question doesn't come up. |
| Parameter summary sentence | Sentence case ("Find screenshots of …") | Shortcuts' own summaries read as sentences ("Get contents of URL"). |
| Descriptions, help, prompts, errors | Sentence case | The skill's rule, and what Apple's own actions use. |
| Option labels | Sentence case ("Last 7 days") | They match the search window's date picker exactly. Each type name is one word. |
| Siri phrases | Spoken sentence ("Search screenshots in Shotkeeper") | Phrases are speech, not labels. |

## 4. Copy: Find Screenshots

### Action

| Element | Text |
|---|---|
| Title | Find Screenshots |
| Description | Finds screenshots by the words in their title, tags, description, app or site, or in the text in the image, ranked as in Shotkeeper's search window. Returns the screenshot files, best match first. Leave Text empty to get the newest screenshots. Returns nothing if no screenshot matches. Only analyzed screenshots are included. Everything stays on this Mac. |
| Parameter summary | Find screenshots of `\(\.$text)` |
| Under the disclosure | Type, Date, Source, Limit, in that order (Shortcuts puts the parameters that are not in the summary there) |
| Result name (the variable the next step sees) | Screenshots |

Notes:

- "of" is the word Parag used in the requirement ("Find screenshot of…") and the one the spec uses. The chief of
  staff's brief suggested "matching … from …". I kept "of" because it reads naturally with both typed text and a
  variable ("Find screenshots of Clipboard"). "Matching" is more literal, because the title, tags and source match
  too, and it is the fallback if Parag prefers it.
- **The summary has only Text.** A summary such as "Find screenshots of ‹Text› from ‹Source›" shows "Source" as a
  dimmed token when it's empty, which looks like a required blank, and listing all four filters makes a sentence too
  long to scan. A summary that changes depending on whether a value is set would fix that, but `docs/research/` has
  no source for it, so I didn't rely on it.
- The description says "the text in the image" (Shotkeeper's own index reads it, wave 1). It says nothing about
  Spotlight (ticket 05).
- "Result name": the result's display name has to be a constant in the intent metadata. If Shortcuts on macOS 15
  offers no way to set it, the variable shows the action title. That still works. Ticket 03 checks the API and
  cites it.

### Parameters

| Parameter | Title | Default | Help (shown under the field, or in the action's info) | Prompt (only when the user picks "Ask Each Time") |
|---|---|---|---|---|
| Text | Text | empty | Words from the title, tags, description, app or site, or the text in the image. Leave empty to get the newest screenshots. | What are you looking for? |
| Type | Type | Any | The kind of screenshot, as in the search window's type chips. | Which type? |
| Date | Date | Any time | When the screenshot was taken. | Taken when? |
| Source | Source | empty | The app or site, like Slack or x.com. Capitals and spelling variants such as "X" and "x.com" count as the same source. | Which app or site? |
| Limit | Limit | 1 | How many screenshots to return, best match first. From 1 to 50. | How many screenshots? |

- **Date, not "Taken". [Δ spec]** The spec's table calls this parameter "Taken". The search window calls the same
  filter "Date" (the pill, its tooltip "Filter by the day it was taken", the VoiceOver label). One name for one thing
  means "Date" here too. The help text and the prompt keep the word "taken", which is what the values mean.
- **Source placeholder:** "App or site" (Shortcuts shows the placeholder in the empty field). It is the search
  window's phrase ("Filter by app or site").
- **Limit:** the stepper stops at 1 and 50. A variable outside that range is clamped by `FindScreenshotsRequest`,
  without an error, so there is no copy for it.

### Option labels

**Type** (`AppEnum`, in chip order)

| Option | Label |
|---|---|
| any | Any |
| tweet | Tweet |
| article | Article |
| code | Code |
| chat | Chat |
| receipt | Receipt |
| design | Design |

- The type names are the search window's chip names (`ContentType.displayName`), so the action and the window use
  the same words.
- **"Any", not "All".** The window's first chip says "All" because it sits in a row of buttons that show everything.
  A parameter value reads as "Type: Any", next to "Date: Any time", like the window's own pickers ("Any time", "Any
  source"). The ticket also asks for "Any".
- **The count. [Δ ticket wording]** Ticket 01 says "Any, then the seven chips". The window has seven chips, but one of
  them is All. So the list is Any plus six types: seven options. "Other" has no chip in the window, so it has no option
  here either. Those screenshots are found with Any, as in the window.
- **Enum type name in Shortcuts:** "Screenshot type". It shows where Shortcuts names the value's kind, for example
  when a variable holds one.

**Date** (`AppEnum`)

| Option | Label |
|---|---|
| anyTime | Any time |
| today | Today |
| yesterday | Yesterday |
| last7Days | Last 7 days |
| last30Days | Last 30 days |

- These are the window's date picker rows, in the same order, without "Custom range…" (out of scope in v1).
- **Enum type name in Shortcuts:** "Date".

### Result and empty result

| Situation | What the user sees |
|---|---|
| Matches | The files, best match first, as the variable "Screenshots". Shortcuts shows them as files (Quick Look works). There is no Shotkeeper text. |
| No match, including when setup isn't finished and the index is empty | An empty result, not an error (story 12). Shortcuts shows its own empty-result view. The description says "Returns nothing if no screenshot matches", so the user knows to add an "If Screenshots has any value" step. |
| A match whose file is missing | It is left out without a message (story 14). |

### Errors

The error appears in Shortcuts' own alert when the shortcut stops. Its first sentence says what failed. The second
is `UserFacingProblem.sentence` (`UserFacingError.problem(for:)`), the same short text the search window uses. The
last sentence says what to do. There is never a path, a raw error or any recognized text. These are the search
window's two failure messages (`SearchWindowState.fail`), with the steps changed for a shortcut.

| Situation | Message |
|---|---|
| The index never opened (`IndexUnavailableError`) | The screenshot index could not be opened. ‹Problem sentence› Your screenshots are not affected. Quit and reopen Shotkeeper, then run the shortcut again. |
| The search itself failed (any other error) | Search failed. ‹Problem sentence› Run the shortcut again, or quit and reopen Shotkeeper. |

Example: "The screenshot index could not be opened. The index file is damaged. Your screenshots are not affected. Quit
and reopen Shotkeeper, then run the shortcut again."

## 5. Copy: Search in Shotkeeper, and the App Shortcut

### Action

| Element | Text |
|---|---|
| Title | Search in Shotkeeper |
| Description | Opens Shotkeeper's search window. Any text you give it is typed into the search field. |
| Parameter summary | Search in Shotkeeper for `\(\.$text)` |
| Text: title | Text |
| Text: help | Typed into the search field. Leave empty to open the window as it is. |
| Text: prompt | What do you want to search for? |
| Result | None. The window comes to the front. |
| Error | None of its own. The search window shows its own messages, as when it is opened from the menu. |

- **The title keeps the app name.** Shortcuts already shows the app icon next to the action, so "Search in
  Shotkeeper" repeats it. But the title has to say that a Shotkeeper window opens, and keeping it apart from "Find
  Screenshots" matters more. The alternative is **"Open Search Window"**, which uses the README's name for the
  window. It is listed in section 7.
- The description doesn't name ⌥⌘S, because the shortcut can now be changed in Settings ("Search shortcut").
- "Leave empty to open the window as it is" is accurate whatever the window holds. It does not promise that the
  window is cleared, because the spec doesn't decide that.

### App Shortcut (Siri, and the tile in the Shortcuts app)

| Element | Text |
|---|---|
| Phrase 1 | Search screenshots in `\(.applicationName)` |
| Phrase 2 | Open `\(.applicationName)` search |
| Short title | Search Screenshots |
| SF Symbol | `magnifyingglass` (the symbol in the search field and the setup window's "Search by memory") |

- **Phrase 2. [Δ spec]** The spec's second phrase was "Find a screenshot in Shotkeeper". In this app, "Find" now
  means the action that returns files. If saying "find" opens a window instead, the same verb does two different
  things. "Open Shotkeeper search" says what happens. "Search Shotkeeper" was ruled out: Siri may treat it as a web
  search for the word "Shotkeeper".
- Phrases can't carry the search text (Apple, [W22b] in `docs/research/spotlight-shortcuts-ocr.md`). After either
  phrase, the window opens and the user types.
- Find Screenshots has no phrase (spec, decision 6).

## 6. Identifiers: never rename after the first release

Saved shortcuts store these ([AI4]: identifiers "may [be] save[d] … in a shortcut"; wave 3 spec, "Further Notes").
A renamed identifier breaks every saved shortcut that uses it, silently. Titles, descriptions and labels in sections
4 and 5 **can** change later. The strings below can't.

| What | Identifier |
|---|---|
| Find Screenshots intent type | `FindScreenshotsIntent` |
| Search in Shotkeeper intent type | `SearchInShotkeeperIntent` |
| Find: parameter properties | `text`, `contentType`, `date`, `source`, `limit` |
| Search in Shotkeeper: parameter property | `text` |
| Type enum type | `ScreenshotTypeOption` |
| Type enum cases (fixed string raw values, written out, **not** `ContentType.rawValue`) | `"any"`, `"tweet"`, `"article"`, `"code"`, `"chat"`, `"receipt"`, `"design"` |
| Date enum type | `DateOption` (not `DateFilter`, which is already the core type's name) |
| Date enum cases (fixed string raw values) | `"anyTime"`, `"today"`, `"yesterday"`, `"last7Days"`, `"last30Days"` |
| `AppShortcutsProvider` type | `ShotkeeperShortcuts` |
| App bundle id (already fixed; listed because saved shortcuts point at it) | `dev.shotkeeper.Shotkeeper` |

- The type is `contentType`, not `type`. That matches `ScreenshotQuery.contentType` and avoids a property that reads
  like Swift's `.Type`.
- The type cases happen to spell the same as today's `ContentType` raw values. They are still written out as string
  literals, so that renaming a `ContentType` case can't change them. Ticket 03's test should pin each case's raw value
  with a literal.
- A later addition, such as an "other" type or a "custom" date, adds a new case. It never renames an old one.
- Ticket 03 adds a comment next to each identifier: "Persisted in users' shortcuts. Never rename (docs/design/shortcuts-actions.md §6)."

## 7. For Parag to approve

Approve the note as a whole, plus these calls. Each one has a default; tick to accept it or write the alternative.

- [ ] **Summary wording:** "Find screenshots of ‹Text›" (your requirement's "of"). Alternative: "Find screenshots
      matching ‹Text›".
- [ ] **Summary holds only Text.** Type, Date, Source and Limit are under the disclosure. Alternative: "Find
      screenshots of ‹Text› from ‹Source›", where an empty Source shows as a dimmed "Source".
- [ ] **[Δ spec] "Date" instead of "Taken"** as the parameter name, to match the search window's Date filter.
- [ ] **"Any" for the first type option** (the window's chip says "All"). This list has seven options in total:
      Any plus six types, with no "Other". It corrects ticket 01's "Any, then the seven chips".
- [ ] **[Δ spec] Siri phrase 2:** "Open Shotkeeper search" instead of "Find a screenshot in Shotkeeper", so that
      "find" always means the action that returns files.
- [ ] **Title "Search in Shotkeeper"** (from the spec). Alternative: "Open Search Window".
- [ ] **Identifiers** in section 6. They are permanent after the first release.
- [ ] **Casing:** title case only for the two action titles and the App Shortcut short title. Everything else is in
      sentence case.

Once approved, Parag's decision gets a dated line in [../wiki/workflow.md](../wiki/workflow.md), as ticket 01 asks.
