#!/bin/bash
# Downloads Sparkle's release zip, checks it against a pinned SHA-256 and unpacks it, so a job that holds a secret
# runs Sparkle's generate_appcast from a copy it fetched and verified itself, never one that another job produced.
# The release workflow's publish job runs it before the EdDSA key is used; CI's macos-app release rehearsal runs it
# on every push (ticket 09; PR 43 review, docs/wiki/auto-update.md 2026-11-28).
#
#   scripts/fetch-sparkle-tools.sh <new folder> <Shotkeeper.app>
#   scripts/fetch-sparkle-tools.sh --self-test     # fake curl, ditto and plutil; runs anywhere
#
# Then <new folder>/bin/generate_appcast is Sparkle's tool.
#
# The pin. Sparkle's own Package.swift at tag 2.10.1 (commit ab7d71291238df6e0492143b120c9b696a35f603,
# https://github.com/sparkle-project/Sparkle/blob/2.10.1/Package.swift ) declares its SwiftPM binary target as
#   let checksum = "4c2e48a3e50ebcc2c88a58a4c7264a1a99c3c31857ce754357afb9cdb323022a"
#   let url = "https://github.com/sparkle-project/Sparkle/releases/download/\(tag)/Sparkle-for-Swift-Package-Manager.zip"
# A binary target's checksum is the SHA-256 of that zip (`swift package compute-checksum`), and SwiftPM refuses the
# zip if it differs, so this is byte for byte the zip the build resolved for `exactVersion: 2.10.1` (App/project.yml).
# GitHub's release API lists the same digest for the asset ("sha256:4c2e48a3…", repos/sparkle-project/Sparkle/
# releases/tags/2.10.1), and a download on 2026-11-28 hashed to it. The zip holds bin/generate_appcast (research §3,
# "Tools in CI"). Updating Sparkle means updating App/project.yml and these three lines together; the version check
# below fails until both agree.
#
# Steps: the app's embedded Sparkle.framework must be SPARKLE_VERSION (so the tool matches the framework it signs
# updates for); curl the zip over HTTPS only; compare its SHA-256 with the pin and stop before unpacking if it
# differs; `ditto -x -k` (keeps execute bits); bin/generate_appcast must be an executable file. Nothing here is
# secret. Exit 1 on a failed check, 2 on a usage error. Runs under macOS's bash 3.2 and BSD tools.
set -euo pipefail

SPARKLE_VERSION="2.10.1"
SPARKLE_URL="https://github.com/sparkle-project/Sparkle/releases/download/2.10.1/Sparkle-for-Swift-Package-Manager.zip"
SPARKLE_SHA256="4c2e48a3e50ebcc2c88a58a4c7264a1a99c3c31857ce754357afb9cdb323022a"
ZIP_NAME="Sparkle-for-Swift-Package-Manager.zip"

usage() {
  echo "usage: scripts/fetch-sparkle-tools.sh <new folder> <Shotkeeper.app>" >&2
  echo "       scripts/fetch-sparkle-tools.sh --self-test" >&2
  exit 2
}

sha256_of() {
  if command -v shasum > /dev/null 2>&1; then shasum -a 256 "$1"; else sha256sum "$1"; fi | awk '{ print $1 }'
}

# check_app_sparkle <app> <version>: the Sparkle.framework embedded in the app is that version.
check_app_sparkle() {
  local plist="$1/Contents/Frameworks/Sparkle.framework/Resources/Info.plist" have
  if [ ! -f "$plist" ]; then
    echo "fetch-sparkle-tools: the app has no Sparkle.framework/Resources/Info.plist" >&2
    exit 1
  fi
  have="$(plutil -extract CFBundleShortVersionString raw -o - "$plist")" || {
    echo "fetch-sparkle-tools: no CFBundleShortVersionString in the app's Sparkle.framework" >&2
    exit 1
  }
  if [ "$have" != "$2" ]; then
    echo "fetch-sparkle-tools: the app embeds Sparkle $have, the pin is $2; update both together" >&2
    exit 1
  fi
  echo "fetch-sparkle-tools: the app embeds Sparkle $have"
}

# fetch_and_unpack <url> <sha256> <new folder>: errors are checked one by one (callers may run it where `set -e` is
# off).
fetch_and_unpack() {
  local url="$1" want="$2" dest="$3" have
  if [ -e "$dest" ]; then
    echo "fetch-sparkle-tools: $dest already exists; it must be new" >&2
    exit 1
  fi
  mkdir -p "$dest" || exit 1
  if ! curl -fsSL --proto '=https' --tlsv1.2 --retry 3 -o "$dest/$ZIP_NAME" "$url"; then
    echo "fetch-sparkle-tools: download failed: $url" >&2
    exit 1
  fi
  have="$(sha256_of "$dest/$ZIP_NAME")" || exit 1
  if [ "$have" != "$want" ]; then
    echo "fetch-sparkle-tools: SHA-256 mismatch for $url" >&2
    echo "  expected $want" >&2
    echo "  got      $have" >&2
    echo "fetch-sparkle-tools: not unpacked" >&2
    exit 1
  fi
  echo "fetch-sparkle-tools: $ZIP_NAME SHA-256 $have (pinned)"
  if ! ditto -x -k "$dest/$ZIP_NAME" "$dest"; then
    echo "fetch-sparkle-tools: unpacking failed" >&2
    exit 1
  fi
  if [ ! -f "$dest/bin/generate_appcast" ] || [ ! -x "$dest/bin/generate_appcast" ]; then
    echo "fetch-sparkle-tools: no executable bin/generate_appcast in the zip" >&2
    exit 1
  fi
  echo "fetch-sparkle-tools: ok, bin/generate_appcast from the verified zip"
}

self_test() {
  local self tmp out status good_sha
  self="$(cd "$(dirname "$0")" && pwd)/$(basename "$0")"
  tmp="$(mktemp -d)"
  trap 'rm -rf "$tmp"' EXIT
  mkdir -p "$tmp/bin"
  # Fake curl: logs its arguments and writes $FAKE_ZIP's bytes to the -o file (FAKE_CURL=fail exits 22).
  cat > "$tmp/bin/curl" <<'EOF'
#!/bin/sh
echo "$*" > "$FAKE_DIR/curl-args"
[ "${FAKE_CURL:-ok}" = ok ] || exit 22
prev=""; for a in "$@"; do [ "$prev" = -o ] && cp "$FAKE_ZIP" "$a"; prev="$a"; done
exit 0
EOF
  # Fake ditto -x -k <zip> <dest>: makes bin/generate_appcast (FAKE_DITTO=nobin: none; noexec: not executable).
  cat > "$tmp/bin/ditto" <<'EOF'
#!/bin/sh
[ "$1 $2" = "-x -k" ] || { echo "fake ditto: unexpected call: $*" >&2; exit 64; }
: > "$FAKE_DIR/ditto-ran"
case "${FAKE_DITTO:-ok}" in nobin) exit 0 ;; fail) exit 1 ;; esac
mkdir -p "$4/bin"; printf '#!/bin/sh\n' > "$4/bin/generate_appcast"
[ "${FAKE_DITTO:-ok}" = noexec ] || chmod +x "$4/bin/generate_appcast"
EOF
  # Fake plutil -extract CFBundleShortVersionString raw -o - <file>: prints the file's one line.
  cat > "$tmp/bin/plutil" <<'EOF'
#!/bin/sh
[ "$1 $2 $3 $4 $5" = "-extract CFBundleShortVersionString raw -o -" ] || { echo "fake plutil: $*" >&2; exit 64; }
cat "$6"
EOF
  chmod +x "$tmp/bin/curl" "$tmp/bin/ditto" "$tmp/bin/plutil"
  export FAKE_DIR="$tmp" FAKE_ZIP="$tmp/fake.zip"
  printf 'not the real zip' > "$tmp/fake.zip"
  good_sha="$(sha256_of "$tmp/fake.zip")"
  make_app() { # <app> <Sparkle version>
    mkdir -p "$1/Contents/Frameworks/Sparkle.framework/Resources"
    printf '%s\n' "$2" > "$1/Contents/Frameworks/Sparkle.framework/Resources/Info.plist"
  }
  make_app "$tmp/Good.app" "$SPARKLE_VERSION"
  make_app "$tmp/Old.app" 2.9.0
  mkdir -p "$tmp/NoSparkle.app/Contents"

  fail() {
    echo "fetch-sparkle-tools self-test: $1"
    printf '%s\n' "$out"
    exit 1
  }
  # unpack <url> <sha> <dest>: runs fetch_and_unpack in a subshell with the fakes; sets out and status.
  unpack() {
    rm -f "$tmp/ditto-ran" "$tmp/curl-args"
    set +e
    # The fakes go on PATH only inside this subshell, on purpose.
    # shellcheck disable=SC2030
    out="$( (set -e; PATH="$tmp/bin:$PATH"; fetch_and_unpack "$@") 2>&1)"
    status=$?
    set -e
  }
  # run <args...>: runs the whole script with the fakes; sets out and status.
  run() {
    rm -f "$tmp/ditto-ran" "$tmp/curl-args"
    status=0
    # shellcheck disable=SC2031
    out="$(PATH="$tmp/bin:$PATH" "$BASH" "$self" "$@" 2>&1)" || status=$?
  }

  # The pin itself: version, URL and a 64-digit lowercase hex digest that agree with each other.
  case "$SPARKLE_URL" in "https://github.com/sparkle-project/Sparkle/releases/download/$SPARKLE_VERSION/$ZIP_NAME") ;;
    *) out=""; fail "the URL is not Sparkle's $SPARKLE_VERSION SwiftPM zip" ;; esac
  printf '%s\n' "$SPARKLE_SHA256" | grep -Eqx '[0-9a-f]{64}' || { out=""; fail "the pin is not a SHA-256"; }

  # Good path (the fake zip's own digest as the pin): https only, unpacked, tool executable.
  unpack "https://example.com/s.zip" "$good_sha" "$tmp/ok"
  [ "$status" = 0 ] || fail "good path: exit $status"
  [ -x "$tmp/ok/bin/generate_appcast" ] || fail "good path: generate_appcast unpacked"
  grep -q -- "--proto =https" "$tmp/curl-args" || fail "curl is limited to https"
  case "$out" in *"SHA-256 $good_sha (pinned)"*) ;; *) fail "the digest goes to the log" ;; esac

  # A wrong digest stops before unpacking.
  unpack "https://example.com/s.zip" "$SPARKLE_SHA256" "$tmp/bad"
  [ "$status" = 1 ] || fail "wrong digest: expected exit 1, got $status"
  [ ! -e "$tmp/ditto-ran" ] || fail "wrong digest: nothing is unpacked"
  case "$out" in *"SHA-256 mismatch"*"expected $SPARKLE_SHA256"*"got      $good_sha"*) ;;
    *) fail "wrong digest: both digests are named" ;; esac

  # Failed download, failed unpack, a zip without the tool or with a non-executable one, an existing folder.
  FAKE_CURL=fail unpack "https://example.com/s.zip" "$good_sha" "$tmp/nodl"
  [ "$status" = 1 ] || fail "failed download: expected exit 1"
  [ ! -e "$tmp/ditto-ran" ] || fail "failed download: nothing is unpacked"
  for mode in fail nobin noexec; do
    FAKE_DITTO=$mode unpack "https://example.com/s.zip" "$good_sha" "$tmp/$mode"
    [ "$status" = 1 ] || fail "ditto $mode: expected exit 1, got $status"
  done
  unpack "https://example.com/s.zip" "$good_sha" "$tmp/ok"
  [ "$status" = 1 ] || fail "existing folder: expected exit 1"
  case "$out" in *"must be new"*) ;; *) fail "existing folder: says so" ;; esac

  # The whole script: the real pin against the fake zip fails at the digest, after the version check passed.
  run "$tmp/main" "$tmp/Good.app"
  [ "$status" = 1 ] || fail "real pin with a fake zip: expected exit 1, got $status"
  case "$out" in *"embeds Sparkle $SPARKLE_VERSION"*"SHA-256 mismatch"*) ;; *) fail "real pin: version, then digest" ;; esac
  grep -q -- "$SPARKLE_URL" "$tmp/curl-args" || fail "the pinned URL is fetched"
  [ ! -e "$tmp/ditto-ran" ] || fail "real pin with a fake zip: nothing is unpacked"
  # An app with another Sparkle, or none, fails before anything is downloaded.
  run "$tmp/old" "$tmp/Old.app"
  [ "$status" = 1 ] || fail "other Sparkle version: expected exit 1"
  case "$out" in *"embeds Sparkle 2.9.0, the pin is $SPARKLE_VERSION"*) ;; *) fail "other Sparkle version: says so" ;; esac
  [ ! -e "$tmp/curl-args" ] || fail "other Sparkle version: nothing is downloaded"
  run "$tmp/none" "$tmp/NoSparkle.app"
  [ "$status" = 1 ] || fail "no Sparkle: expected exit 1"
  # Usage.
  run; [ "$status" = 2 ] || fail "no arguments: expected exit 2"
  run "$tmp/x"; [ "$status" = 2 ] || fail "one argument: expected exit 2"
  run --bogus "$tmp/x"; [ "$status" = 2 ] || fail "an option: expected exit 2"
  run --self-test extra; [ "$status" = 2 ] || fail "--self-test with an argument: expected exit 2"

  echo "fetch-sparkle-tools self-test: ok"
  exit 0
}

case "${1:-}" in
  --self-test) [ $# -eq 1 ] || usage; self_test ;;
  -*) usage ;;
esac
[ $# -eq 2 ] || usage
check_app_sparkle "$2" "$SPARKLE_VERSION"
fetch_and_unpack "$SPARKLE_URL" "$SPARKLE_SHA256" "$1"
