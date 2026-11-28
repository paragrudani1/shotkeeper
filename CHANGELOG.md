# Changelog

Release notes for Shotkeeper, newest first. Every release needs a `## <version> (<date>)` section here: the release
workflow fails without one (`shotkeeper-cli release-plan`). The section becomes the GitHub Release text and the notes
in the app's update window. Write paragraphs and `- ` bullets; inline `code` works, other Markdown shows as plain text.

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
