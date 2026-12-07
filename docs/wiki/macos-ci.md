# macOS CI

Workflow: `.github/workflows/ci.yml` (added on branch `app/phase1`, 2026-11-21). 2026-11-21 (`faf6114`): read runs with
`/root/local-dev/shotkeeper-llm/bin/gh-shotkeeper run list|view --log-failed` (plain `gh` cannot see the repo).
*Superseded 2026-11-22 (`7cf9df5`): the repo is public, so plain `gh` can read runs; AGENTS.md still uses
`gh-shotkeeper` (plain `gh` with `GH_REPO` since 2026-11-28, [environment](environment.md)).*

## Jobs
- `linux-core`: container `swift:6.4.3-noble` + `libsqlite3-dev`; `swift build`, then `swift test`.
  2026-11-28 (`3e34e7f`): first step "Lint (scripts/lint.sh)": `--self-test`, then the rules (see
  [prefactor-app](prefactor-app.md)).
  2026-11-28 (ticket 06): lint rule `deep-sign` (a `codesign` line in `scripts/*.sh` or a workflow that has `--deep`
  must be a `--verify` call), and the step "Signing script self-test (fake codesign)" runs
  `scripts/sign-app.sh --self-test` with a fake `codesign` on `PATH` (order, flags, usage errors, nothing echoed).
- `macos-app` (`macos-latest`): newest non-beta `/Applications/Xcode_*.app` via `xcode-select`; package tests;
  `brew install xcodegen`; `xcodegen generate --spec App/project.yml`; `xcodebuild build` (Release) and
  `xcodebuild test` (Debug), both `CODE_SIGNING_ALLOWED=NO`; ad-hoc `codesign --sign -` of the Release app;
  `ditto -c -k --keepParent` → artifact `Shotkeeper-unsigned`.
  2026-11-28 (ticket 06, auto-update): Xcode selection is `scripts/select-xcode.sh` (same rule as before, now also logs
  "Selected Xcode: <path>" and `xcode-select -p`; the release workflow calls it too). `codesign --force --deep --sign -`
  is gone: "Sign the app inside-out (ad-hoc) and verify" runs `scripts/sign-app.sh - <app>` (Sparkle items first when
  present, then the app; verify `--deep --strict`; Hardened Runtime check per item; DR printed). "Signing script
  self-test (bash 3.2, throwaway bundle)" runs right after Xcode selection under `/bin/bash` (3.2) and, on macOS, also
  signs a throwaway app with a Sparkle-shaped framework built from tiny `cc` binaries with the real `codesign`.
  After the upload, the job downloads `Shotkeeper-unsigned` back, unzips it and runs
  `codesign --verify --deep --strict --verbose=2` on what a user gets. Details: [auto-update](auto-update.md).
  Superseded 2026-11-29 (branch `t3/ci-artifact-flake`): "Verify the zip that is uploaded" runs the same unzip and
  verify on `build/artifacts/Shotkeeper-unsigned.zip` before "Upload app" and logs its SHA-256. There is no
  download back (see the 2026-11-29 lines below).
  2026-11-28 (`t3/ci-lint-on-macos`): first step after checkout "Lint on macOS (bash 3.2, BSD grep/sed)" runs
  `scripts/lint.sh --self-test` and the rules under `/bin/bash`. Before this the step of that name ran in `linux-core`.
- Caches: SwiftPM `.build` only (keyed by Xcode version and source hashes). DerivedData is not cached.

## UI snapshots (added 2026-11-21, UI polish PR 1)
No agent has a Mac, so CI renders SwiftUI views to PNGs and uploads them as the artifact `Shotkeeper-ui-snapshots`.
- Where: `App/ShotkeeperAppTests/UISnapshotTests.swift`. `UISnapshotCatalog.all` lists the views; **adding a view is one
  line**: `UISnapshot("search-empty") { SearchView(...) },`. Each entry is rendered in light and dark mode
  (`<name>-light.png`, `<name>-dark.png`) at 2×, on a neutral backdrop with a soft shadow.
  2026-11-28 (`89a06df`): one file per screen: `ToastSnapshots.swift`, `MenuSnapshots.swift`, `SearchSnapshots.swift`,
  `SetupSnapshots.swift`, `SettingsSnapshots.swift`, each with its catalog (`<Screen>Snapshots.all`), its fixtures
  (`extension Fixtures`) and one test (`<Screen>SnapshotsTests`). Add a state with one line in that screen's `all`; a new
  screen gets a file and one term in `UISnapshotCatalog.all`. Shared code (renderer, `UISnapshotWriter`, `Fixtures.now`)
  stays in `UISnapshotTests.swift`; `UISnapshotCatalogTests` fails on a repeated name. PNG names are unchanged.
- How: `NSHostingView` in an offscreen borderless `NSWindow` with the appearance set, then
  `cacheDisplay(in:to:)` into a 2× `NSBitmapImageRep` (`SnapshotRenderer`). This draws AppKit-backed controls
  (TextField, ProgressView, buttons) too, which `ImageRenderer` does not. Behind-window materials cannot be captured
  offscreen, so views take an `opaqueBackground` flag that draws `windowBackgroundColor` instead of the panel's blur.
- Fake data only: `Fixtures` (fixed date 2026-11-21 16:24 UTC, en_US) and `FakeThumbnails` (generated images injected via
  the `thumbnailSource` environment value; `cached` returns them synchronously so the first render shows them).
- Output dir: env `SHOTKEEPER_SNAPSHOT_DIR`, which the workflow sets as `TEST_RUNNER_SHOTKEEPER_SNAPSHOT_DIR` (xcodebuild
  strips the prefix for the test process); fallback `/tmp/shotkeeper-ui-snapshots`, which the "Collect UI snapshots"
  step copies if the env did not arrive. The test fails if an image looks blank (fewer than 9 colors on a sample grid).
- Look at them: `mkdir -p /tmp/sk-snap-<run> && gh-shotkeeper run download <run-id> -n Shotkeeper-ui-snapshots -D
  /tmp/sk-snap-<run>`, open the PNGs with the Read tool, then delete the folder.
- 2026-11-22 (UI polish PR 4, `0145a1e`): the step "Check the app icon in the bundle" (after "Collect UI snapshots")
  fails if the Release app lacks `AppIcon.icns`/`Assets.car`, and adds the icns PNGs to the snapshot artifact as
  `bundle-icon_*.png`. Snapshot `app-icon-asset` is the hosting app's own icon.
- 2026-11-22 (`0bcdb15`): the step "Compile the Icon Composer icon (actool)" runs `xcrun actool` on
  `AppIcon.icon` + `Assets.xcassets` (the target's inputs) and fails on any warning/error; it also logs two
  informational variants and `assetutil --info`, and adds `actool-<variant>-icon_*.png` to the snapshot artifact.

## Lessons
- 2026-11-21: `swift test` fails with "no tests found" while `Tests/ShotkeeperCoreTests` holds no Swift files (true on
  main then). `scripts/ci-swift-test.sh` fell back to `swift build --build-tests` in that case only.
  Superseded 2026-11-21: core tests landed on main (169 tests at `6f1f98c`); the script was removed and CI runs plain `swift test`.
- 2026-11-21: the artifact is ad-hoc signed, not notarized. On a Mac: unzip, `xattr -dr com.apple.quarantine Shotkeeper.app`,
  then open. `SMAppService.mainApp.register()` needs the app in /Applications (else status `notFound`).
- 2026-11-21: unit tests run hosted in the app (`TEST_HOST`); `AppDelegate` skips hotkey/watch setup when XCTest is loaded.
- 2026-11-21 (PR #1, first compile of `App/`): the Release app built on the first try; only the test target failed.
  `bind(...)` inside an `XCTestCase` resolves to NSObject's KVO `bind(_:to:withKeyPath:options:)`; call `Darwin.bind`.
- 2026-11-21: `SearchPanel()` compiled but silently called NSWindow's inherited `init()` instead of the convenience
  `init(size: = default)`, so the panel was neither floating nor non-activating. An exact `init()` match beats a
  defaulted-argument init: give AppKit-subclass convenience inits a required label (`init(contentSize:)`).
- 2026-11-21: Swift 6 region isolation: inside an actor, `let fm = FileManager.default; a(fm) && b(fm)` fails with
  "sending 'fm' risks causing data races" (the `&&` autoclosure captures a non-Sendable value). Call
  `FileManager.default` per use. Region errors are SIL diagnostics: they appear only after type errors are fixed.
- 2026-11-21: the core test `testConcurrencyRunsJobsInParallel` was timing-based (`settle(50)` yields) and failed on the
  2-core Linux runner (run 44904349330); it now uses a rendezvous with a 5 s fallback (commit `64a0c85`).
  Superseded 2026-11-28: the fallback timer is gone (a starved second worker could miss it); `awaitOrFail` fails it.
- 2026-11-21: a full green `macos-app` run takes ~1.5–3 min (SwiftPM cache hit); app tests run hosted with a temp
  support folder and `InMemoryCredentialStore` (`AppDelegate.init` checks `RuntimeEnvironment.isRunningUnitTests`).
  The Keychain tests ran (not skipped) on `macos-latest`.
- 2026-11-21: `gh run view` lists ARTIFACTS a few seconds after the run completes; check the job log
  ("Artifact Shotkeeper-unsigned has been successfully uploaded") before concluding the upload failed.

- 2026-11-28 (prefactor-app runs 46127111976 and 46127989839, same app code): `search-results-light.png` drew the results
  list with a legacy-scroller gutter in one run and without it in the other; the other 169 PNGs were byte-identical to
  main (run 45052894155). The gutter is render timing, not a code change: when comparing snapshot runs, a width
  change of the list rows in `search-results-*` alone is this flake.
- 2026-11-28 (branch `t3/ci-actool-path`): the step "Compile the Icon Composer icon (actool)" failed in runs
  46129416874 (push, `7edf4b0`) and 46139322159 (pull_request, `d6ceef4`); push run 46139318397 at `d6ceef4` passed.
  All three ran the same image (`macos-26-arm64` 20261123.0526.1), Xcode 26.6 (17F113) and XcodeGen 2.48.0, so it
  was neither the event, the image nor Xcode. The failures log `The file "AppIcon.icon" couldn't be opened`, then
  `.../shotkeeper/App/App/Shotkeeper/AppIcon.icon: error: Exception while running actool: *** -[__NSPlaceholderArray
  initWithObjects:count:]: attempt to insert nil object` with a backtrace through `IBCLIServerRunSingleInvocation`
  (in ibtoold), and `Failed to read file attributes for ".../App/App/Shotkeeper/Assets.xcassets"`. The step passed
  relative paths (`App/Shotkeeper/...`), and xcodebuild runs actool with `cd .../shotkeeper/App` (its
  `CompileAssetCatalogVariant` log). Cause: actool forwards the call to an `ibtoold` server; when one that xcodebuild
  started is still alive, the relative paths resolve against its cwd `App/`. Timing fits: in the failures each actool
  call took ~0.03–0.2 s and started ~1m45 after xcodebuild's last actool call (server reused); in the pass each took
  2–3 s and started ~3m20 after (server had exited, a fresh one started in the step's cwd). The server lifetime is
  inferred from these logs, not documented by Apple. Fix: the step passes absolute paths, as Xcode does. Rule: give
  `xcrun actool` absolute paths only.
- 2026-11-28 (branch `t3/fix-queue-test-flake`): in 6 parallel full-suite runs (16 workers each), `ProcessingQueueTests`
  failed once (`testOfflineHoldsWithoutUsingAttempts`) and hung once (`testProcessingStatusReportsRemaining`, 40 min).
  The flake was already on `main`; wave 2 did not add it. Reproduced on `main` with the same load. The bug was in the
  tests, not the queue: they waited a fixed number of `Task.yield()`s and then carried on as if the condition had
  happened. Under CPU load the yields can run out first. The hang: the test "released" a handler that had not
  arrived yet, so nothing released the real one and `waitUntilIdle` waited forever. The failure: the test cancelled
  its status-stream reader too early, and a cancelled `AsyncStream` loop drops what it has not read yet. Fix: wait
  for the event itself (a status stream, `CallGate` for handler calls), plus `awaitOrFail`, a 60 s backstop that
  fails a lost wakeup with a message. Rule: use `settle()` only to check that something did *not* happen, and give
  queue tests no wall-clock deadline that decides pass or fail.
- 2026-11-29 (branch `t3/ci-artifact-flake`): **"Download the app artifact back" failures.** The step ran in 39
  `macos-app` jobs, from its first run (46139669834, 11:23Z) to 23:19Z on 2026-11-28. 5 failed: 46143619062,
  46185436563, 46199183050 (attempt 1), 46199821839 and 46199827968 (attempt 1). In each, "Upload app" logged
  "successfully finalized. Artifact ID …". `download-artifact@v4` started about 0.2 s later and failed 0.2–0.6 s after
  the finalize. Four failed with "Artifact not found for name: Shotkeeper-unsigned". In 46199183050 the name lookup
  found ID 15285451393 (its digest matching the upload), then failed with "No artifacts found for ID: 15285451393". The REST API lists
  all five artifacts, `expired=false`. Passing runs started the download just as soon (46185971303: 0.17 s), so the
  timing on our side is the same in passes and failures. Read with `gh-shotkeeper run view <id> --attempt <n> --log`
  and `gh-shotkeeper api repos/paragrudani1/shotkeeper/actions/runs/<id>/artifacts`.
  - Cause: GitHub's artifact service sometimes doesn't list an artifact yet right after upload-artifact
    finalizes it. Both errors come from the same internal call. In download-artifact v4.3.0 (`dist/index.js` at
    `d3f86a1`), `getArtifactInternal` (by name) and `downloadArtifactInternal` (by ID) each call the runner-token
    Twirp `ListArtifacts`, filtered to this run's backend IDs. They throw these two messages when it returns
    nothing. Others have reported the same thing upstream since about 2026-11-20:
    [actions/download-artifact#505](https://github.com/actions/download-artifact/issues/505) (opened 2026-11-24,
    open, no maintainer reply). It has three confirmations on upload v6/v7 + download v7/v8, by name and by ID, within
    one job and between jobs, on hosted and self-hosted runners. Also
    [actions/upload-artifact#830](https://github.com/actions/upload-artifact/issues/830) (the merge action's listing
    misses artifacts finalized seconds earlier). The fix proposed there,
    [download-artifact#506](https://github.com/actions/download-artifact/pull/506) (retries after 1, 2, 4 and 8 s),
    is unmerged.
  - Not the cause:
    - Downloading by `artifact-ids` instead of `name`: it goes through the same `ListArtifacts` call, and
      46199183050 failed on exactly that ID lookup.
    - Upgrading: none of upload-artifact v5–v7.0.2 or download-artifact v5–v8.0.2 retries a missing artifact; v7.0.2
      and v8.0.2 retry only HTTP 429 (release notes), and #505 reproduces on v8.0.2 + v7.0.2.
    - Node 24: GitHub has made Node 24 the default since 2026-06-16
      ([changelog](https://github.blog/changelog/2025-09-19-deprecation-of-node-20-on-github-actions-runners/)).
      Run 44904349330 (2026-11-21) already logged the warning, and all 34 passing runs had it too.
    - The concurrent push and pull_request runs of one commit: the lookup is filtered to the run, and 46143619062
      and 46185436563 had no twin run.
    - Out-of-order artifact IDs: passing runs have them too (46185971303: the app 15279762604 after the snapshots
      15280055907; 46142878793 likewise), so they don't separate failures from passes.
  - No GitHub doc gives a window to wait for: the artifacts docs, the toolkit FAQ and both actions' READMEs say
    nothing about it. So a retry or a sleep would be a workaround (AGENTS.md).
  - Fix: the job no longer reads back what it just uploaded. The ticket 06 check (`ditto -x -k`, then
    `codesign --verify --deep --strict --verbose=2`) runs on `build/artifacts/Shotkeeper-unsigned.zip`, the exact
    file "Upload app" uploads, before the upload. It then logs the zip's SHA-256. GitHub's artifact zip holds that file
    unchanged, and a user unzips the same bytes. The publish job of `release.yml` already checks its release zip this
    way. Lost: proof that a later download returns those bytes. The service stores the artifact's SHA-256
    (upload-artifact logs it) and download-artifact compares it (v4 warns on a mismatch, v8 fails). Rule: never download an artifact in the job that
    uploaded it; verify the file before the upload.
  - `release.yml`: `publish` downloads `release-build` from `build`, so it is still exposed (#505 reports failures between jobs too).
    Not changed. A failure there stops before the certificate import and before anything is signed or published.
    Re-run all jobs then. Its step now carries this note.
  - How to tell: none of the next 39 `macos-app` runs fails in "Verify the zip that is uploaded" or "Upload app" for
    this. If the old step's rate (5 in 39) had held, a clean run of 39 would have about a 0.4 % chance.

## Outages
- 2026-11-21 ~20:07 UTC: from run 44944596470 on, every job of every run failed in about 2 s with no runner and
  zero steps, including re-runs (PR #6, heads `80113d7` and `b9a7009`). The PAT gets 403 on billing and check
  annotations, so the cause could not be read; an exhausted Actions minutes/spending limit is suspected (private
  repo, macOS minutes count 10×). Reported to Parag; no workaround per AGENTS.md. Diagnose with the job's
  `runner_name` empty and `steps` length 0 in `gh-shotkeeper api repos/paragrudani1/shotkeeper/actions/runs/<id>/jobs`.
- 2026-11-28: **CI triggers changed** (branch `t3/ci-triggers`). Every push to a PR branch used to run the
  workflow twice (`push` and `pull_request`), and docs-only commits queued the slow `macos-app` job, which became the
  bottleneck when four agents had PRs open. Now: `pull_request` for PR branches, and `push` only for `main` and the
  integration branches (`t3/wave*`, `t3/auto-update`, `t3/clean-up`). Both skip changes limited to `docs/**` and
  `*.md`. A branch pushed without a PR gets no CI, so agents open a draft PR to get checks.
