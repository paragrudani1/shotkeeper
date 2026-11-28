# Changelog

Release notes for Shotkeeper, newest first. Every release needs a `## <version> (<date>)` section here: the release
workflow fails without one (`shotkeeper-cli release-plan`). The section becomes the GitHub Release text and the notes
in the app's update window. Write paragraphs and `- ` bullets; inline `code` works, other Markdown shows as plain text.

## 0.3.0 (unreleased)

Subfolders:

- Sort into subfolders in Settings › General, under "Move into the organized folder". Choose by type (Receipts,
  Code, Chats, Tweets, Articles, Designs, Other), by app or site (Slack, GitHub), or by type and then app or site
  (Chats › Slack). It is off until you turn it on, and Settings shows an example path for the choice.
- A folder you already have with the same name, in any letter case, is used instead of making a second one. A
  screenshot whose app or site is unknown goes to Other, or stays in its type folder.
- Moves never replace a file, and Undo puts a sorted screenshot back. Empty folders are left where they are.

Sort Existing Screenshots…:

- Screenshots already in your organized folder stay where they are when you turn sorting on. Sort Existing
  Screenshots… in Settings first says how many files it will move, how many are already in place and how many it can't
  find, then sorts them by what Shotkeeper already knows about them. Nothing is uploaded and no file is renamed.
- Files you moved or renamed yourself, and files you put back with Undo, are left alone. The menu shows "Sorting into
  subfolders: N left" with Stop Sorting, and one toast at the end offers Undo All. The menu's Undo is off while the
  sort runs and then takes back the whole sort.

Edit name:

- Rename the selected screenshot from the search window: the pencil button or ⌘E. ↩ saves and Esc cancels. Names
  follow your filename style, a name already taken gets a number, and the menu's Undo takes it back.

Analyze Again:

- Analyze the selected screenshot again with your current model: the sparkle button or ⇧⌘E. The search window shows
  when it is waiting, being analyzed or held, then the new title, description, tags and type. Analyze Again goes
  ahead of a long Process Existing run.
- A name you typed yourself is kept, and the model's suggestion is shown with Use This Name. A screenshot you put back
  with Undo keeps its name and place. A failed analysis leaves the screenshot as it was, and a rename or move can be
  undone.
- If your current model's destination isn't allowed yet, Shotkeeper asks first in the search window. Nothing is sent
  while Shotkeeper is paused (a request still waiting when you pause is dropped, not sent later) or for a screenshot
  that matches an exclude rule. The text read from the image stays on
  your Mac.

Shortcuts:

- Find Screenshots is a new Shortcuts action. Give it some words, and optionally a type, a date (today, yesterday,
  the last 7 or 30 days) and an app or site. It returns the matching screenshot files, best match first, in the same
  order as the search window. You get one file unless you raise the limit (up to 50). Leave the words empty to get
  the newest screenshots. The next step in your shortcut can mail, copy or open them.
- Find Screenshots runs in the background without opening a window. It only reads Shotkeeper's index on your Mac:
  nothing is uploaded and the files stay where they are. Only analyzed screenshots are returned, and files you moved
  or deleted yourself are left out.
- Search in Shotkeeper is a new Shortcuts action that opens the search window, with any text you give it typed into
  the search field. You can also say "Search screenshots in Shotkeeper" or "Open Shotkeeper search" to Siri.
- To add either action, open a shortcut in the Shortcuts editor and search for its name in the action search.

## 0.2.0 (2026-11-28)

The first release on GitHub Releases, signed with Shotkeeper's own certificate. It needs macOS 15 or later. The first
time you open it, choose Open Anyway in System Settings, Privacy & Security (see the README's Install section).

Search filters:

- Date and Source pills in the search window. Narrow the results to Today, Yesterday, the last 7 or 30 days or a
  custom range, and to the app or site a screenshot came from. ⌘D opens the date list and ⌘S the source list; type
  in the source list to narrow it. Clear filters resets type, date and source but keeps your words.

Text in your screenshots:

- Shotkeeper reads the text in each new screenshot on your Mac, with Apple's on-device Vision text recognition, and
  adds it to the search window's index, so you can find a screenshot by words that appear in it. The text never
  leaves your Mac: it is not sent to any model, not written into Finder tags or comments, and not logged.
- Copy Text (⇧⌘C in the search window, or the badge on the preview image) copies a screenshot's text as plain text.
  A screenshot whose text was not read yet is read when you ask for it.
- Read Text in Existing Screenshots… in the menu reads the text in screenshots indexed before this version, newest
  first. The menu shows "Reading text: N left", and Stop Reading Text stops it.

Updates:

- Check for Updates… in the menu bar menu, between About and Quit. Shotkeeper looks for a new version only when you
  choose it, shows the release notes, and installs nothing until you choose Install Update.
- Updates are downloaded from this repository's GitHub Releases and verified with the project's EdDSA signing key
  (Sparkle 2.10.1) before they are unpacked.
