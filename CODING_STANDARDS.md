# Coding standards (read during review)

Judgement calls a reviewer enforces. Mechanical rules belong in CI, not here.
Mechanical rules run in `scripts/lint.sh` (CI `linux-core`; run it locally before pushing): Foundation-only core imports,
user-file moves/deletes only in `FileOrganizer`/`NoReplaceRename`/`UndoLog`, `.analyze(` only in `ScreenshotProcessor`,
no `codesign` signing call with `--deep` in `scripts/` or workflows (`scripts/sign-app.sh` signs inside-out).
An exception is marked on its line with `// lint-allow: <rule> (<why>)`; review each new marker like a rule change.

1. **User files are sacred.** Every rename/move goes through `FileOrganizer` (no-replace primitives). No code path deletes a user file;
   on any error the file stays where it was, and the undo log is written as soon as a move happens.
   **One exception, moving to the Trash (Parag, 2026-11-28):** `FileOrganizer.trash` is the only call that puts a user file in the
   Trash, and only Clean Up calls it. It may run only when (a) the user ticked that file in Clean Up's list and confirmed, (b) the
   file is in the watched folder or anywhere below the organized folder, checked again right before the move, (c) its fingerprint
   still equals the one listed, and for a duplicate the kept copy still exists and is byte-identical, and (d) a `trash` undo record
   is written right after the move, or the file is put back. Nothing empties the Trash, removes a file from it, or falls back to
   deleting when a volume has no Trash. `scripts/lint.sh` (rule `trash`) allows `trashItem` and `recycle` only in
   `Sources/ShotkeeperCore/Files/FileOrganizer.swift`, with no `lint-allow` exceptions.
2. **Consent before upload.** No image is sent anywhere off the Mac unless the user allowed that destination
   and either the image was taken after the grant, or the user asked to send that image while that destination
   was selected and allowed (a `UserUploadAuthorization`: "Process Existing Screenshots…", "Analyze Again"). The
   only place that decides is `UploadConsent.decide`, called by `ScreenshotProcessor` on the same analyzer +
   settings snapshot that uploads. A new send path that does not go through it is a blocker; so is a second copy
   of the rule. Secrets never reach logs, settings JSON, error messages, argv or child-process environments.
3. **External APIs are cited, not guessed.** Request/response code for Clairic or OpenAI-compatible servers has a comment pointing at
   `docs/research/` or the live docs, and a fixture-backed test.
4. **Core stays portable and tested.** `ShotkeeperCore` imports Foundation only; each behaviour has a unit test that runs without network.
5. **Local processes stay local.** Anything the app launches binds `127.0.0.1`, is stopped on quit, and is identified before it is signalled.
6. **Decisions are recorded.** A behaviour change that a later agent must know about gets a dated line in `docs/wiki/`.
7. **UI works on a real Mac, not just in CI.** Panel, keyboard, Quick Look, pasteboard and drag code is checked against
   `docs/wiki/appkit-gotchas.md`. Every spec requirement in `docs/specs/` is met or has a dated deviation with a reason in the wiki.
