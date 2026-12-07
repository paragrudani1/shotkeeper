# Environment

- 2026-11-21: development happens on a shared Linux production box (Hetzner, Ubuntu 24.04). No Xcode. Host rules: `/root/local-dev/AGENTS.md`.
- 2026-11-21: no host Swift. Core builds/tests run in Docker image `shotkeeper-dev-swift:6.4.3` (from `swift:6.4.3-noble` + `libsqlite3-dev`)
  via `scripts/test-linux.sh`. Containers use `--network none` unless a live call needs network.
- 2026-11-21: disk at 93–95% used. User rule: keep ≥15 GB free at all times; delete large downloads and any images added for experiments.
  The pre-existing `ghcr.io/ggml-org/llama.cpp:server-b11669` image is not ours; leave it.
- 2026-11-21: `gh` authenticated as paragrudani1 (fine-grained PAT). User authorized a PRIVATE repo `shotkeeper`.
  *Superseded 2026-11-22 (`7cf9df5`): the repo is public.*
- 2026-11-21: Cloudflare credentials were absent (env and `.env.local`) at session start; still absent when the analyzers landed,
  so no live Clairic call has run. `shotkeeper-cli analyze` is ready for one (`SHOTKEEPER_DOCKER_NETWORK=bridge scripts/test-linux.sh run shotkeeper-cli analyze <png>`).
- 2026-11-21 (`f167ca1`): macOS app build/test happens only in GitHub Actions (`macos-latest`).
- 2026-11-21: the default `gh` PAT could not create repos. The user supplied a second token via a T3 secret file; with it the private
  repo https://github.com/paragrudani1/shotkeeper was created. Access for agents (token never printed):
  `git push` works through a credential helper in this clone's local `.git/config`; for API/CI use
  `/root/local-dev/shotkeeper-llm/bin/gh-shotkeeper <gh args>` (plain `gh` cannot see this repo).
  *Superseded 2026-11-22 (`7cf9df5`): the repo is public, so plain `gh` can read it. Superseded 2026-11-28 (below):
  the credential helper is gone and `gh-shotkeeper` is plain `gh` with `GH_REPO`.*
- 2026-11-21: pushing `.github/workflows/*` needs the token's **Workflows: Read and write** permission; without it GitHub rejects the push
  ("refusing to allow a Personal Access Token to create or update workflow … without workflow scope"). The user added it to the
  same token the same day; the credential helper and `gh-shotkeeper` now read a new secret-file path holding that token.
- 2026-11-21: T3 Code's PR tools (`pull_request_merge` etc.) use the default credential and cannot see this repo
  ("Could not resolve to a Repository"). PR #1 was merged with `gh-shotkeeper pr merge --match-head-commit` instead.
  *Superseded 2026-11-22 (`7cf9df5`): the repo is public, so T3's PR tools can read it (AGENTS.md).*
- 2026-11-21 retro (phase-1/2 app sessions): the token permission gap surfaced only at push time, and a CI workaround was built
  for a transient "no tests on main" state. Responses: `AGENTS.md` now names the repo tooling and a no-workarounds rule;
  `CODING_STANDARDS.md` added for reviewers.
- 2026-11-21 (later): Cloudflare credentials now live in the main checkout's `/root/.t3/projects/shotkeeper/.env.local`
  (`CLOUDFLARE_ACCOUNT_ID`, `CLOUDFLARE_API_TOKEN`, mode 600). Load them only inside the command that needs them:
  `(set -a; . /root/.t3/projects/shotkeeper/.env.local; set +a; SHOTKEEPER_DOCKER_NETWORK=bridge scripts/test-linux.sh run shotkeeper-cli analyze <png> --raw <out.json>)`.
  `--raw` scrubs both values from the saved JSON. Sample screenshots were made in a throwaway `python:3.12-slim` + Pillow
  container, which was removed afterwards.
- 2026-11-28: **`git push` via the clone's credential helper failed**: the helper reads
  `/root/.t3/userdata/secrets/files/32306658849bfc2f7a6de271ace37e97`, which no longer exists. The prefactor A agent
  pushed once with `gh-shotkeeper`'s token instead (AGENTS.md allows `gh-shotkeeper` for pushes). Reported to Parag;
  the helper is not fixed as of this date.
- 2026-11-28 (later): the scoped token file was gone too, so `gh-shotkeeper` had been silently falling back to the
  machine's general `gh` login (paragrudani1). Two pushes that day used it before anyone noticed (the docs branch, and
  the prefactor A/B pushes). **Parag decided: use the machine's gh login for Shotkeeper.** Changes: the repo-local
  `credential.https://github.com.helper` lines were removed from the clone's `.git/config`, so the global
  `gh auth git-credential` applies to the clone and all its worktrees. `/root/local-dev/shotkeeper-llm/bin/gh-shotkeeper`
  now runs plain `gh` with `GH_REPO`; the old version is backed up at `/tmp/gh-shotkeeper.bak` (mode 600). AGENTS.md
  was updated to match.
- 2026-11-28 (retro on PR 45, candidates 1 and 4): `scripts/test-linux.sh test` now builds the tests with no limit, then
  runs `swift test --skip-build` under `timeout` (`SHOTKEEPER_TEST_TIMEOUT`, default 300 s) with `stdbuf -oL` so a
  killed run keeps its lines. Output is copied to `$SCRATCH/test.log`; on timeout it prints the test that started and
  never finished and exits 124. Tests read async streams only through `collectOrFail` (TestSupport.swift); lint rule
  `test-await-loop` forbids `for await`/`makeAsyncIterator(` elsewhere in `Tests/`. Integration branches (`t3/wave2`,
  `t3/wave3`, `t3/auto-update`) need their new loops moved to `collectOrFail` when they merge main.
