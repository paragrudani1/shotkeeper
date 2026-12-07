# Retro: wave 2 ticket 08 (Analyze Again, PR 45)

Retrospective on the implementer session for PR 45 (branch `t3/w2-08-analyze-again`). Sources: transcript
`~/.claude/projects/-root--t3-worktrees-shotkeeper-t3-bfa327f5-1d3f81f9ece14289/29feee80-….jsonl`, commits `6f6b7e5`,
`95e2c96` and `dccce6b`, and CI runs 46179882997, 46180250039 and 46182182456. Times are UTC. Related: [workflow](workflow.md),
[macos-ci](macos-ci.md), [environment](environment.md). Nothing was changed as a result of this note: these are candidates.

## What happened (2026-11-28)
- **18:20–19:08, hung Linux run.** The full run `timeout 2400 scripts/test-linux.sh 2>&1 | grep … | head -60` was started in
  the background. The pipe held all output back, so the output file stayed empty (0 bytes at 18:43). The agent checked it
  at 18:31, 18:36 and 18:38, saw nothing, and kept writing app code. At 18:44 it found the runner idle after 24 minutes and
  killed it. `ReanalyzeTests` alone hung again (18:45–18:51), so it bisected one test at a time with 25 s timeouts. That
  loop outlived the 600 s Bash limit and was moved to the background (18:54–19:08). Once the hung test was fixed, the whole
  suite took about 48 s (19:08:43 → 19:09:31).
- **Cause of the hang.** The agent never edited `testAReanalysisIsPublishedAsAnUpdate`. It hung because of review item 3:
  the move and the save became one index write (`saveAnalyzedAgain`), but the test still waited for a second change with
  an unbounded `for await change in feed`. A changed expectation hung instead of failing. The fix in `6f6b7e5` saves a
  sentinel row and breaks on it.
- **19:11–19:14, app tests didn't compile** (run 46179882997, `xcodebuild test (Debug)`, 2 min 20 s into the run). The
  run started on push. `ToastController.Handlers` gained `useSuggestedName`. At 18:37 the agent checked for callers with
  `grep -n 'ToastController.Handlers(\|Handlers(' -r App`, which found only `ShotkeeperApp.swift:60`. The three
  call sites in `App/ShotkeeperAppTests/ToastAndMenuTests.swift` build it as `ToastController(handlers: .init(...))`, so
  a type-name grep can't find them. The parent pushed the fix `95e2c96` at 19:15:46, and run 46180250039 was green after
  7 min 46 s.
- **CI time is shorter than assumed.** For this PR, macos-app reported the compile error 2 min 20 s after the push (warm
  cache). The two later full runs took 7.8 and 9.5 min, not 15–20 min. The bigger cost was the timing: the brief said
  "push and let CI run, but don't wait on it", and the push came last (19:11), so the error went to the parent. The app
  code was finished by 18:40, and a push then would have reported the error at about 18:43, inside the session.
- **Not a one-off.** On 2026-11-28, three PRs failed macos-app on app compile errors: `4e7aaff` (w1-03, escaping
  closure in `SearchView.swift:75`), `2caa57d` (w2-07, main-actor isolation in `SearchEditNameAppTests.swift`) and
  `6f6b7e5` (this one). Only the last kind is a stale call site that grep can see.

## Candidates, by severity

### 1. A watchdog and a log for the Linux tests in `scripts/test-linux.sh` (high)
- Linux XCTest has no per-test timeout. On 2026-11-28, `strings libXCTest.so | grep -c executionTimeAllowance` returned 0 in
  `shotkeeper-dev-swift:6.4.3`. Swift Testing (`.timeLimit`, minute granularity) is in the image, but moving the tests to it
  is out of proportion.
- Change: for `test`, run `swift build --build-tests` with no limit (a cold scratch build can take minutes), then
  `swift test --skip-build` under `timeout ${SHOTKEEPER_TEST_TIMEOUT:-300}`. Copy the full output with `tee` to
  `$SCRATCH/test.log`, and on exit 124 print the last `Test Case '…' started` that has no matching passed or failed line.
- Cost: about 15 lines of bash and one line in AGENTS.md under Commands. Benefit: this session would have named the hung
  test after 5 minutes instead of about 48 minutes of hang, kill and bisect. The log also fixes the empty background
  output caused by the `| grep | head` pipe.

### 2. Push app edits early and read the CI result before handing back (high, workflow)
- Change, in the implementer brief and AGENTS.md: push as soon as the app edits are written, before the Linux test,
  docs and wiki steps. Read the macos-app result (`gh-shotkeeper run view <id> --json conclusion,jobs`) before handing back.
- Cost: one more push per PR and about 3–9 minutes of CI that overlaps other work. Benefit: it covers all three kinds of
  failure from 2026-11-28, including the two that grep can't see, and the implementer fixes them itself instead of the
  parent. The current brief's "don't wait on it" is the reason this one went to the parent.

### 3. A label-count check for app structs that gain a field (medium)
- `scripts/check-app-callers.sh [base]`: for each stored property without a default that the diff adds (`git diff base`)
  to a struct under `App/`, pick a sibling label of that struct (the one with the fewest repo-wide hits), and list the
  files where the sibling label appears more often than the new label.
- Checked against `6f6b7e5` on 2026-11-28 with `viewInSearch:` against `useSuggestedName:`. Only
  `ToastAndMenuTests.swift` was flagged (3 against 0), with no false positives. The other three files were 2 against 2.
- Listing the files that name the owning type (`ToastController`) would also have found the test file, but only among four
  files, and only if the script maps a nested `Handlers` to its owner. A grep for the type name, as the agent ran it,
  misses `.init(...)` calls.
- Cost: about 40 lines of bash. It works on a diff, so it doesn't fit `lint.sh`, which checks the whole tree. It is a
  heuristic: labels shared across types and calls split oddly over lines get past it. Benefit: one of the three failures
  on 2026-11-28. That is lower value than candidate 2, which covers all three.

### 4. Bounded change-feed waits in tests (medium)
- 12 `for await` loops in `Tests/` (at `dccce6b`: ProcessingQueue 4, ScreenshotIndex 3, ScreenshotProcessorSubfolder 3,
  ReadExistingText 1, Reanalyze 1) wait with no bound. Change: add a `TestSupport` helper that collects changes up to a
  sentinel or a count, with a timeout through `XCTestExpectation`/`fulfillment(of:timeout:)`, which Linux XCTest has. Add
  a lint rule that sends `for await` in `Tests/` through the helper. That is mechanical, so it goes in `lint.sh`, not
  `CODING_STANDARDS.md`. `lint.sh` currently skips tests. *Superseded 2026-11-28 (`f41b932`): done; lint rule
  `test-await-loop` checks `Tests/` and `collectOrFail` is the helper ([environment](environment.md)).*
- Cost: about 1 hour, mostly migrating the 12 sites. Benefit: a changed expectation fails in seconds with a message
  instead of hanging. With candidate 1 in place, the gain is smaller, so do candidate 1 first.

### 5. Run `xcodebuild build-for-testing` first in macos-app (low)
- In run 46179882997, the test target compiled only after `swift test (package)` and the Release build (about 1.5 min
  of steps before it). Moving a `build-for-testing` step to the front would report app-test compile errors about 1.5 min
  sooner. Cost: reordering steps in `ci.yml`. Benefit: small, because the run is already short.

### Not recommended
- A type-name grep step in AGENTS.md ("grep for callers of changed app types"): the agent already did this, and it failed
  on `.init(...)`. Another instruction would change nothing.
- `CODING_STANDARDS.md` rules for either problem: both are mechanical or environment problems (candidates 1, 3 and 4), and
  the reviewer only sees the diff after CI has already reported the failure.
