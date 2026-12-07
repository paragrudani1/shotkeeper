# Auto-update: decisions and implementation notes (2026-11-28)

Dated deviations and implementation notes for the [auto-update spec](../specs/auto-update-2026-11.md) and its tickets
(`docs/specs/auto-update-2026-11/tickets/`). The spec's requirements are not edited; notes go here.

## Parag's decisions that win over the spec (2026-11-28)

Recorded in [workflow](workflow.md) ("Auto-update spec", 2026-11-28); copied here as the tickets README asks.
- **No required approval per release.** The `release` environment keeps its `v*` tag rule and its secrets, but has
  no required reviewer. Pushing the tag publishes the release. The tag ruleset (checklist P4.8) is now the main guard
  against a stray or moved tag. Spec lines that still say "approval" (story 22, story 23, "required reviewer: Parag",
  "Why none of them can leak", P4.2, the P5 intro, "Decisions Parag might disagree with" #4) are superseded.
- **The N → N+1 test uses the first two real releases** (0.2.0 → 0.2.1), not private test releases.

## Ticket 01: release plan in core and `shotkeeper-cli release-plan` (2026-11-28, `cadb9ef`)

- **Seam**: `ReleasePlan.make(tag:previousTag:changelog:)` in `Sources/ShotkeeperCore/Release/`, a pure function,
  tested in `Tests/ShotkeeperCoreTests/ReleasePlanTests.swift` with changelog fixtures `changelog-several.md` and
  `changelog-empty-section.md`. It returns `marketingVersion`, `buildNumber`, `tag`, `archiveName`, `title`,
  `notesMarkdown` and `notesHTML`, plus `outputFiles` and `githubOutput(directory:)` for the CLI.
- **Checks run in this order**, and the first failure is the only line: the tag, then the previous tag, then
  "higher than previous", then the changelog. So a bad tag never reports a changelog problem.
- **Error lines** (`ReleasePlanError.message`), as the release log shows them:
  - `Tag 0.2.0 does not start with v (expected vMAJOR.MINOR.PATCH)` (also `V0.2.0`)
  - `Tag v0.2 is not vMAJOR.MINOR.PATCH` (wrong number of parts, empty part, non-digits)
  - `Tag v0.2.0-beta.1 has a pre-release or build suffix; releases are vMAJOR.MINOR.PATCH only` (any `-` or `+`)
  - `Tag v0.02.0 has a leading zero`
  - `Tag v0.100.0: minor and patch must be 0-99 (build number MAJOR×10000+MINOR×100+PATCH)`
  - `Tag v0.0.9 is below v0.1.0, the first version a release may have`
  - `Tag v1000000000000000.0.0: major version is too large`
  - `Previous release: <one of the tag lines above>`
  - `v0.2.0 is not higher than the previous release v0.2.1`
  - `CHANGELOG.md has no section for 0.2.1`
  - `CHANGELOG.md section 0.2.1 is empty`
  - CLI only: `Cannot read the changelog at <path>`, `Cannot write the release notes into <dir>: <reason>`.
- **Changelog rules**: a section starts at a line `## <version> …` whose first word after `## ` is exactly the
  version (so `0.2.1` never matches `0.2.10`), and ends at the next `## ` line or the end of the file. `###`
  subheadings stay inside the section. The body is trimmed; whitespace only counts as empty. Windows line endings are
  accepted. The date in the heading is not checked. Section order is not checked either: the plan takes the
  section for the tag's version wherever it is.
- **HTML subset**: blank lines separate blocks; `- ` at the start of a line is a bullet, and an indented line under
  a bullet continues it; other lines form paragraphs (wrapped lines joined with a space). Backtick pairs become
  `<code>`, and an unpaired last backtick stays literal. `& < > " '` are escaped everywhere, inside code too.
  Everything else (`**`, `###`, links) shows as typed. The output has no DOCTYPE and no `<body>`, so
  `generate_appcast` embeds it as a fragment (Sparkle 2.10.1 `generate_appcast/ArchiveItem.swift:475-477`). The
  release job also passes `--embed-release-notes`, which embeds it either way.
- **File names** (CLI `--out <dir>`): `notes.md` (the section, for `gh release create --notes-file`) and
  `Shotkeeper-<version>.html`. The HTML name is settled from source: `generate_appcast` looks for the archive's name
  with its extension swapped, trying `.html`, `.txt`, `.md` and `.markdown` in that order (Sparkle 2.10.1
  [`generate_appcast/ArchiveItem.swift:419-446`](https://github.com/sparkle-project/Sparkle/blob/2.10.1/generate_appcast/ArchiveItem.swift#L419-L446),
  `releaseNotesPath`; the help text in `generate_appcast/main.swift:192` says the same). Ticket 09 puts that
  file next to `Shotkeeper-<version>.zip` in the appcast folder. `notes.md` doesn't match the zip's name, so it is
  never picked up as the notes, even if it ends up in that folder too. `SPUExtractReleaseNotesContent`
  (`Sparkle/SPUExtractSignedFeed.m:62`) only strips a leading `sparkle-sign-warning` comment, so the fragment
  passes through unchanged.
- **`$GITHUB_OUTPUT` keys**: `version`, `build_number`, `tag`, `archive_name`, `title`, `notes_markdown_file`,
  `notes_html_file` (the paths are under `--out` as given).
- **CLI** `release-plan --tag … --previous …|none --changelog … --out <dir>`: `none` → no previous release (core
  `nil`). The plan is made before anything is written, so a failed plan leaves no `--out` folder. Writes never
  replace a file (`.withoutOverwriting`), so a re-run into the same folder fails rather than mixing two plans.
  Errors go to stderr with exit 1; a usage error exits 2.
- `CHANGELOG.md` has its first section, `## 0.2.0 (2026-11-28)`. Ticket 11 sets the real date and may reword it.
- **Additions beyond the spec** (none change a requirement): `major version is too large` stops an `Int` overflow in
  the build number; it is not a version policy. A malformed previous tag fails with the `Previous release:` prefix.
  `outputFiles` and `githubOutput` live in core rather than the CLI, so the file names and keys are unit-tested.
- 2026-11-28 (review fix): release-notes HTML escapes per Unicode scalar, not per `Character`. The review showed
  `<`/`>`/`&` followed by a ZWJ or combining mark slipped through, and an unescaped `]]>` would end the appcast's
  CDATA (`generate_appcast` 2.10.1 `ArchiveItem.swift:475-477`). A duplicate `## <version>` section now fails the
  release ("CHANGELOG.md has more than one section for …") instead of silently using the first.

## Ticket 06: shared Xcode and inside-out signing scripts, ad-hoc in `macos-app` (2026-11-28)

- **Scripts**: `scripts/select-xcode.sh` (no arguments; the old "Select newest stable Xcode" step body, plus a
  "Selected Xcode: <path>" line; appends `version=` to `$GITHUB_OUTPUT` when set) and `scripts/sign-app.sh
  [--keychain <file>] <identity> <app>`. Both are `#!/bin/bash`, use only BSD-compatible `grep`/`sed`, and CI runs
  them with `/bin/bash` (3.2) on macOS. Ticket 09's release job calls both: `scripts/sign-app.sh --keychain
  "$KEYCHAIN" "Shotkeeper Release" <app>` after it has created and unlocked the temp keychain.
- *Superseded 2026-11-28 (PR 43 fixes, `34d86c7`): `sign-app.sh` accepts only `-` or a 40-digit certificate SHA-1;
  the name is refused.*
- **Identity**: only `-` or `Shotkeeper Release` is accepted (anything else exits 2 without echoing it). `--keychain`
  is refused with `-` (exit 2); a missing keychain file or a path that is not an app exits 1. The script never
  echoes the identity, the keychain path or the app path ("identity: ad-hoc" / "identity: release certificate");
  `codesign`'s own output names the app path, which is not secret. It never takes a password.
- **Order and flags** (from Sparkle's "Sandboxing" > "Code Signing" example,
  https://sparkle-project.org/documentation/sandboxing/ , cited in the script): `Installer.xpc` `-f -s ID -o runtime`,
  `Downloader.xpc` `-f -s ID -o runtime --preserve-metadata=entitlements` ("For Sparkle versions >= 2.6"),
  `Autoupdate`, `Updater.app`, `Sparkle.framework` each `-f -s ID -o runtime`, then the app with `-f -s ID` only
  (Hardened Runtime off, [S1] Library Validation; `ENABLE_HARDENED_RUNTIME: NO`). `--keychain <file>` goes right after
  the identity (codesign(1): "During signing, only search for the signing identity in the keychain file
  specified"). Inside-out and no `--deep` for signing: Sparkle's page ("please do not add --deep … when signing your
  application") and Apple's "Creating distribution-signed code for macOS"
  (https://developer.apple.com/documentation/xcode/creating-distribution-signed-code-for-the-mac: "Sign code from the
  inside out", "Don't pass the --deep option to codesign when you sign code", which it calls helpful "in verifying a
  code signature").
- **Skips and failures**: no `Contents/Frameworks/Sparkle.framework` → "skip: Sparkle.framework is not in the
  bundle", only the app is signed (today, until ticket 07). An XPC service that is missing is skipped with a line
  (Sparkle allows removing them). Sparkle present without `Versions/B`, `Autoupdate` or `Updater.app` fails before
  anything is signed: a new Sparkle layout must be a reviewed script change, not a silent skip.
  *Superseded 2026-11-28 (`081a8ec`): ticket 07 embeds Sparkle 2.10.1. The signing script (`805c9c7`) signs
  `Installer.xpc` and `Downloader.xpc` when present, then `Autoupdate`, `Updater.app` and `Sparkle.framework`, all
  with Hardened Runtime. It signs `Shotkeeper.app` last with Hardened Runtime off.*
- **Verification**: `codesign --verify --deep --strict --verbose=2`, then for each signed Sparkle item "Hardened
  Runtime on" and for the app "off" (from the `CodeDirectory … flags=…(…)` line of `codesign --display
  --verbose=1`; only the flags are printed), then `codesign --display -r -` to the log. With `-` the script prints
  "DR shape check skipped: an ad-hoc signature's DR is a cdhash by nature"; with the release identity the DR must
  contain `certificate leaf` and must not contain `cdhash` ("DR shape: ok"), else exit 1.
- **Self-test** (`scripts/sign-app.sh --self-test`, seam 3): everywhere, a fake `codesign` on `PATH` logs calls and
  the test compares the exact call list (order, flags, `--keychain` placement), the skip/fail layouts, the DR rules,
  the Hardened Runtime check (fake drops the flag / adds it to the app), a failing verify, usage errors and that
  neither the identity nor the keychain path is echoed. On macOS it then builds `Throwaway.app` with a Sparkle-shaped
  framework (`Versions/B` with `Sparkle` dylib, `Autoupdate`, `Updater.app`, `XPCServices/{Installer,Downloader}.xpc`,
  top-level symlinks) from tiny `cc` binaries, pre-signs `Downloader.xpc` with an entitlement, runs the script with
  `-` and the real `codesign`, and checks the entitlement survived `--preserve-metadata=entitlements`. Also passes
  under `bash:3.2` (Docker, busybox tools) on the Linux box.
- **Guard**: `scripts/lint.sh` rule `deep-sign` (see its header) fails on a `codesign` line in `scripts/*.sh` or
  `.github/workflows/*.y*ml` that has `--deep` and no `--verify`. One line at a time: continuation lines and
  `codesign` through a variable are blind spots. On adding it, it flagged the old `ci.yml` line, as intended.
- **Artifact**: still `Shotkeeper-unsigned`, ad-hoc, build 1 (the zip step now also prints `CFBundleVersion`). After
  the upload, `macos-app` downloads the artifact back, unzips it with `ditto -x -k` and verifies it with
  `codesign --verify --deep --strict --verbose=2`.
  Superseded 2026-11-29: the job verifies the zip before the upload and no longer downloads it back. GitHub's artifact
  service can miss a just-uploaded artifact (actions/download-artifact#505). See [macos-ci](macos-ci.md), 2026-11-29.
- **Not done here**: the Info.plist key check (feed URL, public key, automatic checks off) needs Sparkle's keys, so it
  lands with ticket 07/08, as the spec's seam 3 lists it next to the signing script.
- **First CI run** (2026-11-28, run 46139669834, head `805c9c7`, both jobs green): Xcode selection logged
  "Selected Xcode: /Applications/Xcode_26.6.0.app", Xcode 26.6 build 17F113, the same version and build as the inline
  step before (run 46132676249). The self-test ran under "GNU bash, version 3.2.57(1)-release (arm64-apple-darwin25)":
  the real `codesign` signed the throwaway bundle in Sparkle order, `Hardened Runtime on (flags: adhoc,runtime)` for
  the five Sparkle items, `off (flags: adhoc)` for the app, and "Downloader.xpc kept its entitlements". The real app:
  "skip: Sparkle.framework is not in the bundle", "valid on disk", "satisfies its Designated Requirement", DR
  `cdhash H"…"`, "DR shape check skipped". The downloaded `Shotkeeper-unsigned` (CFBundleVersion 1) was
  "valid on disk" after `ditto -x -k`. Note: the Release app arrives already linker-signed (codesign prints
  "replacing existing signature"), as it did before this ticket.

## Ticket 07: Sparkle 2.10.1 and "Check for Updates…" (2026-11-28, branch `t3/au-07-sparkle`)

- **Blocker: 07 merges together with 08, not before.** Sparkle 2.10.1 does **not** start without `SUPublicEDKey`
  while `SUVerifyUpdateBeforeExtraction` is true, which this ticket requires. In `Sparkle/SPUUpdater.m` (tag
  `2.10.1`, commit `ab7d712`), `startUpdater:` calls `checkIfConfiguredProperlyAndRequireFeedURL:` and returns NO when
  it fails. With no public key (`!hasAnyPublicKey`), that check fails with "For security reasons, updates need to be
  signed with an EdDSA key because SUVerifyUpdateBeforeExtraction is specified for Shotkeeper" (lines 340-352;
  without that key, an unsigned app fails at line 341 too). `SPUStandardUpdaterController.m` `startUpdater` (lines
  78-101) then logs "Fatal updater error" and, 1 s later, shows a modal alert "Unable to Check For Updates … The
  updater failed to start". `canCheckForUpdates` stays NO, so the row stays disabled. So a build from this branch
  shows that alert at every launch until 08 adds the key. Docs agree: `SUVerifyUpdateBeforeExtraction` "EdDSA
  signing is required to use this setting" ([S3]). No placeholder key was added. Per the ticket, 07 waits for Parag's
  key (ticket 03) and merges with 08.
- **Plist keys confirmed** in [S3] (Sparkle "Customizing Sparkle", read from `sparkle-project.github.io` at
  `597facd`, 2026-11-17) and the 2.10.1 source:
  - `SUEnableAutomaticChecks` NO: "disables automatic checking for updates by default, also without asking your users
    for permission". In source, `SPUUpdater.m:405-409` skips the permission prompt whenever the key has a value.
  - `SUAllowsAutomaticUpdates` NO: "disallow automatic updates and require manual installation every time". In
    source, `SPUUpdaterSettings.m:301-317` reads the Info.plist key, and `SUUpdateAlert.m:385` hides the
    "automatically download and install" checkbox when `allowsAutomaticUpdates` is NO.
    `currentAutomaticallyDownloadsUpdates` (line 327) is also NO then.
  - `SUAutomaticallyUpdate` NO (already the default), `SUVerifyUpdateBeforeExtraction` YES, `SUFeedURL` as in the
    spec.
- **Code**: `App/Shotkeeper/Coordinator/UpdateChecks.swift` (the only `import Sparkle`). `start()` creates one
  `SPUStandardUpdaterController(startingUpdater: false, …)`, observes `updater.canCheckForUpdates` (KVO, `.initial`),
  then calls `startUpdater()`. It returns at once under `RuntimeEnvironment.isRunningUnitTests`, because
  `SetupModelTests` calls `startServices()` on test coordinators. The KVO handler hops to the main actor with a
  `Task` instead of `assumeIsolated` (both Sparkle classes are `NS_SWIFT_UI_ACTOR`). `checkForUpdates()` calls
  `controller.checkForUpdates(nil)`. The coordinator owns it as `updates` and starts it first in `startServices()`.
- **Menu**: `MenuRowID.checkForUpdates`. The row "Check for Updates…" comes after the divider, between About and
  Quit, with no shortcut. It is always shown (also before setup) and disabled while
  `MenuViewState.canCheckForUpdates` is false (default false, the state before the updater starts). A disabled row
  is not in `rows`, so ↑/↓ and Return skip it. `AppDelegate.perform(.checkForUpdates)` runs after
  `StatusItemController.run` has closed the panel, calls `NSApp.activate()` as `.about` does, then
  `coordinator.updates.checkForUpdates()`.
- **Snapshots**: `menu-check-for-updates-enabled`, `-highlighted` and `-disabled` (light and dark). All other menu
  snapshots now show the row enabled, so they are one row taller.
- **Plist check**: `scripts/check-app-plist.sh [--version v] [--build n] [--require-public-key] <app>` reads values
  with `plutil -extract` (`xml1` for the boolean, so the string "false" fails). It checks `SUEnableAutomaticChecks`
  is the boolean false, `SUFeedURL` is a non-empty string, the versions if given, and `SUPublicEDKey` only with
  `--require-public-key` (ticket 08 adds that flag in `ci.yml`; ticket 09's build job passes the plan's versions).
  It lists every failure and exits 1, or 2 on a usage error. `--self-test` uses a fake `plutil` everywhere and, on
  macOS, the real one on the same generated plists. CI runs it in `linux-core`, in `macos-app` (bash 3.2), and on
  the signed Release app ("Check the update keys in Info.plist", `--version 0.1.0 --build 1`, which also logs the
  embedded Sparkle version).
- **Lint**: rule `sparkle-import` covers every form of `import Sparkle` outside `UpdateChecks.swift`, in Sources,
  App and Tests (tests included). The self-test has 6 planted cases plus `import SparkleLike` and a comment as
  non-matches.
- **First CI run** (2026-11-28, run 46143619062, head `081a8ec`). `linux-core` was green. In `macos-app`, every build,
  test, signing and plist step was green:
  - The XcodeGen package `exactVersion: 2.10.1` resolved and embedded Sparkle ("Sparkle.framework version: 2.10.1").
  - `scripts/sign-app.sh -` signed `Installer.xpc`, `Downloader.xpc`, `Autoupdate`, `Updater.app` and
    `Sparkle.framework` in that order, each "replacing existing signature" (Sparkle's own) and each "Hardened Runtime
    on (flags: adhoc,runtime)". It then signed the app ("off (flags: adhoc)"). `codesign --verify --deep --strict`
    validated all five Sparkle items, then "valid on disk" and "satisfies its Designated Requirement".
  - The plist check printed `SUEnableAutomaticChecks: false`, the feed URL, 0.1.0 and 1, then "check-app-plist: ok".
    The self-test passed with the real `plutil`.
  - `testCheckForUpdatesSitsBetweenAboutAndQuitAndIsSkippedWhileDisabled` passed, as did the menu snapshot test.
    The three new snapshots were checked by eye: the row sits between About and Quit with no shortcut, is shown
    before setup, and when disabled is greyed out and not highlighted.

  The job failed only at the ticket 06 step "Download the app artifact back": `download-artifact@v4` ran 10 ms after
  `upload-artifact@v4` logged "successfully finalized. Artifact ID 15262739119" and got "Artifact not found for name:
  Shotkeeper-unsigned". This looks like a timing race in that step, not this change. It was reported, not worked
  around (AGENTS.md); the next run is on the merged head.
  2026-11-29: not caused by that change. GitHub's artifact service lag (5 of 39 runs on 2026-11-28); fixed by not
  downloading in the uploading job. See [macos-ci](macos-ci.md), 2026-11-29.

- 2026-11-28 (main merged into `t3/auto-update`, wave 1 PR #40): the menu keeps both feature sets. Order: … Process
  Existing Screenshots…, then "Read Text in Existing Screenshots…" or "Stop Reading Text" (wave 1 design §5), divider,
  Search…, Settings…, divider, About, **Check for Updates…**, Quit. `MenuViewState.canCheckForUpdates` is declared after
  wave 1's `readingTextLeft`, so the memberwise init takes it last. `testReadTextRows` also checks both together.
  Wave 1's `menu-reading-text` and `menu-read-text-done` snapshots now show the Check for Updates… row too.

## Tickets 02–05: Parag's P1–P4 done (2026-11-28)

Done by the Mac agent on Parag's MacBook Air, with Parag's authorisation (see [workflow](workflow.md), 2026-11-28,
"Release secrets set up by the Mac agent"). Nothing secret is recorded here.
- **P1 (ticket 02)**: self-signed code-signing certificate "Shotkeeper Release", SHA-1
  `6F33B4F003EFC5CCBDD3946EB8FC437683A44B5B`.
- **P2 (ticket 03)**: Sparkle EdDSA key created; the public key went to ticket 08 (below).
- **P3 (ticket 04)**: offline backup made (where it is and how it is protected: workflow.md).
- **P4 (ticket 05)**: GitHub environment `release`, deployment tags `v*` only, **no required reviewer** (Parag's
  decision above). Environment secrets `SIGNING_CERT_P12_BASE64`, `SIGNING_CERT_P12_PASSWORD` and
  `SPARKLE_ED_PRIVATE_KEY`. Tag ruleset "release tags" (P4.8).
- **Secret names checked** against the spec's secrets table and release flow (`SIGNING_CERT_P12_BASE64` and
  `SIGNING_CERT_P12_PASSWORD` for the temporary keychain import, `SPARKLE_ED_PRIVATE_KEY` for
  `generate_appcast --ed-key-file -`): all three match. `scripts/sign-app.sh` reads no secret; it takes the identity
  name and `--keychain <file>`, so ticket 09's workflow imports the `.p12` and passes the keychain.

## Ticket 08: Parag's public EdDSA key in the app; CI requires it (2026-11-28, on PR #29 with ticket 07)

- **Key added**: `SUPublicEDKey` `Qaz+5CKOEA5FxThRdNJ78pS8D1dQ6bno0vGRRI+egOc=` in `App/project.yml` `info.properties`,
  exactly as given. It is Parag's public key from P2.6, created on 2026-11-28 by the Mac agent (the same value is in
  workflow.md, 2026-11-28). It is public. This resolves ticket 07's blocker: Sparkle now has a public key, so
  `SUVerifyUpdateBeforeExtraction` no longer stops the updater from starting. 07 and 08 merge together as PR #29.
- **Strict check**: `macos-app`'s "Check the update keys in Info.plist" passes `--require-public-key`, so a missing or
  empty key fails the build. The script now also checks the key's **format** whenever the key is present (with or
  without the flag): it must be 43 base64 characters plus one `=` on one line, that is the base64 of 32 bytes.
  Sparkle 2.10.1 decodes `SUPublicEDKey` and marks any other length invalid (`Sparkle/SUSignatures.m`,
  `@implementation SUPublicKeys`, lines 147-172), and the updater then refuses to start as it did with no key. The
  error line is "SUPublicEDKey is not the base64 of a 32-byte EdDSA public key: <value>" (the value is public).
- **Self-test cases added**: the key passes without the flag; 31-byte, 33-byte, unpadded, `_` in it, a space inside,
  and 64-byte (private-key-sized) keys each fail with and without the flag; a bad key doesn't hide other failures.
  Ran green under bash 5 and `bash:3.2` (busybox) on the Linux box; the real-`plutil` part runs only in CI.
- **Release build job (ticket 09)**: must pass `--require-public-key` too (the ticket asks for it once 09 exists).
- **CI**: pending at the time of writing; done only when `macos-app` is green on PR #29.
- 2026-11-28 (CI evidence): PR #29's last run 46168026023 (head `7a18c2d`) and the run on the merged `t3/auto-update`
  head, 46169045629 (`09e2182`), were green in both jobs. In 46169045629 "Check the update keys in Info.plist" (with
  `--require-public-key`) logged "Sparkle.framework version: 2.10.1", `SUEnableAutomaticChecks: false`, the feed URL,
  `SUPublicEDKey: Qaz+5CKOEA5FxThRdNJ78pS8D1dQ6bno0vGRRI+egOc=`, 0.1.0 and 1, and
  `testCheckForUpdatesSitsBetweenAboutAndQuitAndIsSkippedWhileDisabled` passed. The ticket 06 artifact
  download-back step passed in both runs.
- 2026-11-28 (review follow-up, ticket 09 PR): `check-app-plist.sh` also checks `SUAutomaticallyUpdate` is the boolean
  false, `SUAllowsAutomaticUpdates` the boolean false, `SUVerifyUpdateBeforeExtraction` the boolean true, and that
  `SUFeedURL` starts with `https://`, each with self-test cases (on, unset, a string). The outdated "until ticket 08"
  comments in `UpdateChecks.swift` and the script's self-test are fixed.

## Ticket 09: release workflow (2026-11-28, branch `t3/au-09-release`)

- **No required reviewer** (Parag, 2026-11-28, [workflow](workflow.md)): `publish` uses `environment: release` for its
  `v*` tag rule and secrets and runs without waiting. The tag ruleset "release tags" is the guard against a stray tag.
- **Two jobs** in `.github/workflows/release.yml`, trigger `push` of tags `v*` only, workflow permissions
  `contents: read`, concurrency group `release` without cancelling. Every `${{ }}` value reaches scripts through
  `env:`, never pasted into a script.
  - `build` (no environment, no secrets, no `actions/cache`): `select-xcode.sh`; previous release from `gh release
    view --json tagName` ("release not found" → `none`, any other error fails); `shotkeeper-cli release-plan` (release
    build of the CLI, run as a binary so SwiftPM's output never reaches `$GITHUB_OUTPUT`), and the plan's tag must
    equal the pushed tag; XcodeGen; Release build with `CODE_SIGNING_ALLOWED=NO` and the plan's `MARKETING_VERSION` /
    `CURRENT_PROJECT_VERSION`; `check-app-plist.sh --require-public-key --version --build`; one artifact
    `release-build` (1 day): the app and Sparkle's `bin/` each as a `ditto` zip (upload-artifact drops symlinks and
    execute bits), and the plan's `notes.md` and `Shotkeeper-<version>.html`. Job outputs carry version, build number,
    zip name, title and the notes file name. (Superseded 2026-11-28: no Sparkle `bin/` in the artifact; see "PR 43
    review fixes".)
  - `publish` (`environment: release`, `contents: write`): sparse checkout of `scripts/` only (the repository's own
    reviewed scripts at the tag, not from the build artifact, so the build job can't change what runs with secrets);
    unpack and re-run the plist check; **rehearsal** with a throwaway identity (below); import Parag's `.p12`; check
    the imported identity is SHA-1 `6F33B4F003EFC5CCBDD3946EB8FC437683A44B5B` (the app's DR pins that certificate);
    `sign-app.sh --keychain … "Shotkeeper Release"` (by SHA-1 since the PR 43 review fixes); `ditto -c -k --sequesterRsrc --keepParent`, then unzip and
    `codesign --verify --deep --strict`; `make-appcast.sh`; `gh release create --verify-tag --draft` with both assets
    and `notes.md`; each asset must be listed as `<name> <local size> uploaded`; `gh release edit --draft=false
    --latest`; `curl -fsSL` the app's own `SUFeedURL` and `cmp` with the uploaded appcast (6 tries, 10 s apart, for
    the redirect to catch up; a mismatch fails loudly and is fixed by a follow-up release); `if: always()` cleanup
    deletes both keychains and `$RUNNER_TEMP/release`.
- **Pinned actions** (full SHAs, same majors as `ci.yml`): `actions/checkout` v5.1.0
  `fbc6f3992d24b796d5a048ff273f7fcc4a7b6c09`, `actions/upload-artifact` v4.6.2
  `ea165f8d65b6e75b540449e92b4886f43607fa02`, `actions/download-artifact` v4.3.0
  `d3f86a106a0bac45b974a628896c90dbdf5c8093`.
- **`scripts/import-signing-cert.sh`**: the [G1] keychain steps in the spec's order. It generates the keychain
  password itself (random, `::add-mask::` under Actions, never stored or printed), takes the `.p12` password only
  from `$P12_PASSWORD`, removes the `.p12` right after the import (also when it fails), silences
  `set-key-partition-list`, and requires exactly one "Shotkeeper Release" identity in `find-identity -p codesigning`
  (its SHA-1 goes to the log). `--throwaway <keychain>` makes a one-day self-signed "Shotkeeper Release" code-signing
  certificate with `/usr/bin/openssl` (LibreSSL, whose PKCS#12 `security import` reads; Homebrew's OpenSSL 3 is
  first on the runner's `PATH`) and imports it the same way. Self-test with fake `security` and `openssl`.
- **`scripts/make-appcast.sh`**: `generate_appcast --ed-key-file - --embed-release-notes --download-url-prefix … -o …`
  on a fresh folder holding only the zip and `<zip name>.html`, run from an empty directory (a file named `-` in the
  working directory would be read instead of stdin, `generate_appcast/main.swift`). The key goes in by `printf` (a
  builtin) on stdin. **Found in Sparkle 2.10.1 source**: when the app's `SUPublicEDKey` doesn't match the private key,
  `generate_appcast` prints a warning, writes the item **without** `sparkle:edSignature` and exits 0
  (`generate_appcast/Appcast.swift:199-210`); Sparkle would then refuse the update. So the script fails on any "does
  not match" or "Error" line and checks the appcast: one `<item>`, one `<enclosure>` with url `<prefix><zip>`, length =
  the zip's size, a non-empty `sparkle:edSignature`, embedded notes, and `sparkle:version` /
  `sparkle:shortVersionString` equal to the plan. It never replaces an existing output. Self-test with a fake
  `generate_appcast` (mismatch, no signature, two items, no notes, wrong url or length, failure).
- **Secret format**: `SPARKLE_ED_PRIVATE_KEY` is what `generate_keys -x` exports, the base64 of the 32-byte ed25519
  seed; `generate_appcast` also accepts the old 96-byte form (Sparkle 2.10.1 `common_cli/Secret.swift`).
- **Release notes file name** (ticket 01 settled it from source): `Shotkeeper-<version>.html` next to the zip.
- **Rehearsal on every push** (in `macos-app`, after the plist check; beyond the spec): with a throwaway identity
  (`import-signing-cert.sh --throwaway`) and a throwaway EdDSA key from Homebrew OpenSSL 3 (`genpkey -algorithm
  ed25519`; the last 32 bytes of the PKCS#8 DER are the seed, of the SPKI DER the public key), on a copy of the app
  whose `SUPublicEDKey` is replaced by the throwaway public key: sign with `sign-app.sh --keychain`, zip,
  `make-appcast.sh`, then `openssl pkeyutl -verify -rawin` checks the appcast's signature over the zip. Then the app
  as built (Parag's key) must make `make-appcast.sh` fail. This proves the temporary keychain with the real codesign,
  the DR-shape check with a certificate, the path to `generate_appcast`
  (`$DERIVED_DATA/SourcePackages/artifacts/sparkle/Sparkle/bin/`, inferred in research §3), the notes name and the
  unsigned-item guard before a tag does. The release's `publish` job repeats the signing half with a fresh throwaway
  identity before importing Parag's certificate, as the PR #19 review asked.
- **Proposed step taken**: `macos-app` runs `release-plan` for the newest `CHANGELOG.md` section with `--previous
  none`, so a malformed changelog fails on push.
- **Feed URL**: `SUFeedURL` = `https://github.com/paragrudani1/shotkeeper/releases/latest/download/appcast.xml`; the
  download prefix is `https://github.com/<repo>/releases/download/<tag>/`. The post-publish check reads the URL from
  the signed app, so it checks what the app will fetch.
- **Re-running a failed release**: a failure before "Publish the GitHub Release" leaves no release; a failure after
  the draft was created leaves a draft for the tag, and `gh release create` then fails on a re-run. Delete that
  **draft** (never a published release) before re-running. A failure after publishing is fixed by a follow-up release.
  (Corrected 2026-11-28: `gh release create --draft` does not fail, it makes a second draft; `publish` now refuses to
  start instead, see "PR 43 review fixes".)
- Earlier notes, both done: the build job passes `--require-public-key` with the plan's versions (ticket 08), and
  `publish` rehearses `sign-app.sh --keychain` with a throwaway identity first (PR #19 review).
- **CI**: the workflow's first real run is ticket 11. Done only when `macos-app` is green on this PR.

## PR 43 review fixes (2026-11-28, branch `t3/au-09-release`)

- **2026-11-28: no build-job program runs with a secret.** The review's blocker: `publish` piped
  `SPARKLE_ED_PRIVATE_KEY` into the `generate_appcast` that the build job zipped, so a compromised tool in `build`
  (Homebrew, XcodeGen, SwiftPM, Xcode) could have swapped that binary and stolen the key. Now `build` uploads only the
  app and the plan, and `publish` runs `scripts/fetch-sparkle-tools.sh`: `curl --proto =https` Sparkle's
  `Sparkle-for-Swift-Package-Manager.zip` for 2.10.1, compare its SHA-256 with the pin
  `4c2e48a3e50ebcc2c88a58a4c7264a1a99c3c31857ce754357afb9cdb323022a` before unpacking, `ditto -x -k`, run
  `bin/generate_appcast` from there. The pin is the `checksum` of Sparkle's own `Package.swift` at tag 2.10.1 (commit
  `ab7d712…`; a SwiftPM binary target's checksum is the zip's SHA-256), so it is the same zip SwiftPM verifies in the
  build; GitHub's release API lists the same digest for the asset, and a download on 2026-11-28 hashed to it. The
  script also requires the app's embedded `Sparkle.framework` to be 2.10.1, so a Sparkle bump in `App/project.yml`
  without a new pin fails on the next push. The pin lives in the script, not in the two workflows, so `release.yml`
  and the CI rehearsal can't drift apart; the CI rehearsal runs the same script on every push, so the download,
  checksum and unpacked path are tested before a tag. Self-test with fake `curl`/`ditto`/`plutil`.
- **2026-11-28: what `publish` still takes from `build`, and why it is acceptable.** Only data, never a program: (1)
  the **app**. `publish` signs it with Parag's certificate. A tampered app gets signed, but the signature then covers
  exactly the bytes that ship, and a compromised build could ship malicious code in a correctly signed release
  anyway, so signing adds no new harm. `codesign`, `plutil` and `ditto` read the bundle; none of them runs it.
  `generate_appcast` also reads the app inside the zip (Info.plist, code signature) while it holds the EdDSA key:
  that parser is the one remaining place where build output meets a secret, and it is Sparkle's pinned tool reading
  our own app, which the spec accepts ("the pinned dependency we already trust to verify our updates"). (2) the
  **plan** (`notes.md`, the HTML notes, and the job outputs version, build number, zip name, title, notes name).
  Those become file paths and asset names next to secrets: a notes name like `../../release.keychain-db` would have
  put the keychain file into the public appcast. So `publish` re-derives every value from the tag (ReleasePlan's
  rules: `vMAJOR.MINOR.PATCH`, no leading zeros, minor and patch ≤ 99, build `MAJOR×10000+MINOR×100+PATCH`,
  `Shotkeeper-<v>.zip`, `Shotkeeper-<v>.html`, title `Shotkeeper <v>`) and stops on any difference, before it downloads
  the artifact.
- **Deviation from the spec's implementation notes** (requirements untouched): "Release flow" job 1 step 5 lists
  Sparkle's `bin/` in the artifact and job 2 uses "`generate_appcast` from job 1"; both are replaced by the above.
  Job 2 still runs "only system tools plus Sparkle's `generate_appcast`", now with `curl` and `plutil` too. Ticket 09's
  checkbox "one artifact (`ditto`-archived app, Sparkle `bin/`, plan output)" describes the old flow (the tickets are
  on `t3/roadmap-2026-11`, not on this branch; *on main since 2026-11-29, PR #51, `120b707`*).
- **2026-11-28: `sparkle:edSignature` must be an ed25519 signature.** `make-appcast.sh` used to accept any base64.
  Now the value must be exactly 88 characters, `[A-Za-z0-9+/]{86}==`, and decode to 64 bytes (an ed25519 signature
  is 64 bytes, RFC 8032). Self-test cases: 44 characters (32 bytes), 88 without `==`, a non-base64 character, 92
  characters. How a wrong key is caught: `publish` sees `generate_appcast`'s "does not match" warning **and** the
  missing signature (two independent failures in `make-appcast.sh`); it cannot check the signature itself because it
  has no public key other than the app's. The CI rehearsal checks both lines on its mismatch run, and on its good run
  also verifies the signature over the zip with OpenSSL (`pkeyutl -verify -rawin`) against the throwaway public key.
- **2026-11-28: signing by SHA-1.** `sign-app.sh` now takes `-` or a certificate's SHA-1 (40 hex digits; codesign(1):
  "If identity consists of exactly forty hexadecimal digits, it is instead interpreted as the SHA-1 hash of the
  certificate part of the desired identity"), not the name "Shotkeeper Release". `publish` signs with
  `$RELEASE_CERT_SHA1`, so another certificate with the same name can never be picked. Both rehearsals read their
  throwaway certificate's SHA-1 from `security find-identity -p codesigning <keychain>` (the import script already
  required exactly one "Shotkeeper Release" identity there) and sign by it.
- **2026-11-28: a second draft for a tag is refused.** `gh release create --draft` makes another draft when one with
  the same tag exists, so a re-run after a failed publish could leave two. The first `publish` step lists the
  releases (`gh api --paginate repos/<repo>/releases`) and stops if any has the pushed tag: a draft gets "Delete that
  draft on the Releases page (or `gh release delete <tag>`, which keeps the tag), then re-run"; a published release
  gets "fix with a follow-up release". It runs in `publish`, not `build`, because only a token with push access sees
  drafts (GitHub REST "List releases"); it runs before anything is signed or uploaded, but after the build, so a
  refused run costs one build.
- **CI rehearsal pairing** (comment added): the rehearsal signs CI's 0.1.0 / build 1 app but takes the zip name,
  notes and download prefix from the newest `CHANGELOG.md` section's plan, on purpose: `generate_appcast` reads the
  versions from the app, so `--version 0.1.0 --build 1` are the app's, and the plan only has to prove its zip name
  and notes file pair up.

## Ticket 10: README install, update and privacy (2026-11-28, same branch)

- "Install the CI build" became **Install** and **Update** with the spec's text, plus **Install a CI build
  (testers)** (today's steps, and: a CI build is build 1, so Check for Updates… moves it to the latest release) and a
  short **Releases (maintainers)** note. The line about dialogs after an update stays a visible placeholder until
  ticket 13 ("measured in the first two releases").
- Privacy bullet: a check downloads `appcast.xml`, an install the zip, both from github.com; nothing else is sent;
  nothing happens without the click. System profiling: Sparkle sends it only when `SUSendProfileInfo` is set, which
  reads as NO when unset (Sparkle 2.10.1 `SPUUpdaterSettings.m:349-352`, `currentSendsSystemProfile`), and the
  permission prompt that could turn it on never appears because `SUEnableAutomaticChecks` is set
  (`SPUUpdater.m:405-409`, see ticket 07).
- Known limits: "signed with a self-signed certificate, not notarized; the first open needs Open Anyway". Build
  from source: source builds include the updater and count as build 1. Status line: 0.2.0.
- `CHANGELOG.md` 0.2.0 describes what ships: wave 1's search filters, on-device text reading, Copy Text, Read Text in
  Existing Screenshots, and Check for Updates…. Not mentioned because 0.2.0 doesn't have them: Shortcuts, Spotlight
  search of screenshot text (wave 3). The date stays 2026-11-28 until ticket 11.
- 2026-11-28 (final review of PR 44): `make-appcast.sh`, `import-signing-cert.sh` and the release import step copy each
  secret into an unexported variable and unset the env var before running any tool, so no child process inherits it
  (CODING_STANDARDS #2). `security import` still takes the .p12 password as `-P`; it has no other non-interactive
  input. Sparkle 2 allows rotating the EdDSA key or the signing certificate, never both in one release.
