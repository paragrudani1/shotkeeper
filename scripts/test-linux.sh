#!/usr/bin/env bash
# Build and test the Linux-portable core in the shotkeeper-dev Swift image. No host ports, no host toolchain.
# Usage: scripts/test-linux.sh [swift args...]   (default: `test`)
#   SCRATCH=.build/linux-foo scripts/test-linux.sh build   # separate scratch dir per concurrent caller
#   scripts/test-linux.sh test --filter ReanalyzeTests     # arguments after `test` go to `swift test`
#   SHOTKEEPER_DOCKER_NETWORK=bridge scripts/test-linux.sh run shotkeeper-cli ...   # network only when a live call needs it
#
# `test` builds the tests first with no time limit (a cold scratch build takes minutes), then runs
# `swift test --skip-build` under a limit of SHOTKEEPER_TEST_TIMEOUT seconds (default 300; the whole suite took
# about 50 s on 2026-11-28). Linux XCTest has no per-test timeout, so one test that waits forever used to hang the
# run with no output (retro on PR 45, docs/wiki/retro-2026-11-28-ticket-08.md). The full output also goes to
# $SCRATCH/test.log. On timeout the script names the test that started and never finished, and exits 124.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
IMAGE="shotkeeper-dev-swift:6.4.3"
if ! docker image inspect "$IMAGE" >/dev/null 2>&1; then
  printf 'FROM swift:6.4.3-noble\nRUN apt-get update && apt-get install -y --no-install-recommends libsqlite3-dev && rm -rf /var/lib/apt/lists/*\n' \
    | docker build -q -t "$IMAGE" - >/dev/null
fi
SCRATCH="${SCRATCH:-.build/linux}"
[ $# -eq 0 ] && set -- test

in_image() {
  docker run --rm --network "${SHOTKEEPER_DOCKER_NETWORK:-none}" \
    -e CLOUDFLARE_ACCOUNT_ID -e CLOUDFLARE_API_TOKEN -e OPENROUTER_API_KEY \
    -v "$ROOT":/src -w /src "$IMAGE" "$@"
}

if [ "$1" != test ]; then
  in_image swift "$1" --scratch-path "$SCRATCH" "${@:2}"
  exit
fi

limit="${SHOTKEEPER_TEST_TIMEOUT:-300}"
case "$SCRATCH" in /*) log="$SCRATCH/test.log" ;; *) log="$ROOT/$SCRATCH/test.log" ;; esac
in_image swift build --build-tests --scratch-path "$SCRATCH"
mkdir -p "$(dirname "$log")"
# stdbuf: XCTest's stdout is block-buffered into a pipe, and a killed run would lose the lines that name the hung test.
set +e
in_image timeout -k 10 "$limit" stdbuf -oL -eL swift test --skip-build --scratch-path "$SCRATCH" "${@:2}" 2>&1 | tee "$log"
status=${PIPESTATUS[0]}
set -e
if [ "$status" -eq 124 ] || [ "$status" -eq 137 ]; then
  # Linux XCTest prints `Test Case 'Class.test' started at …` and later `… passed|failed|skipped (…)`.
  hung="$(sed -nE "s/^Test Case '([^']+)' (started|passed|failed|skipped).*/\2 \1/p" "$log" \
    | awk '$1 == "started" { open[$2] = NR; next } { delete open[$2] }
           END { for (t in open) print open[t], t }' | sort -n | tail -1 | cut -d' ' -f2-)"
  echo "test-linux: swift test did not finish within ${limit} s (SHOTKEEPER_TEST_TIMEOUT)." >&2
  echo "test-linux: still running: ${hung:-no test had started}" >&2
  echo "test-linux: full output: $log" >&2
  exit 124
fi
exit "$status"
