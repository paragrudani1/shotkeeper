#!/bin/bash
# Makes the one-item appcast.xml for a release with Sparkle's generate_appcast, then checks what it wrote. The
# release workflow's publish job runs it with Parag's key; CI's macos-app job runs it on every push with a throwaway
# key on a throwaway-signed copy of the app (auto-update spec, release flow job 2 step 5; ticket 09).
#
#   SPARKLE_ED_PRIVATE_KEY=... scripts/make-appcast.sh [--version <v> --build <n>] <generate_appcast> <archive.zip> \
#       <notes.html> <download URL prefix> <new appcast.xml>
#   scripts/make-appcast.sh --self-test     # fake generate_appcast; runs anywhere
#
# What it runs (Sparkle 2.10.1 generate_appcast/main.swift, docs/research/auto-update.md §3):
#   generate_appcast --ed-key-file - --embed-release-notes --download-url-prefix <prefix> -o <out> <folder>
# - The key goes in on stdin from $SPARKLE_ED_PRIVATE_KEY ("'-' can be used to echo the EdDSA key from a 'secret'
#   environment variable to the standard input stream"), never as an argument (-s is deprecated as insecure). It is
#   the base64 of the 32-byte seed that `generate_keys -x` exports (common_cli/Secret.swift). printf is a builtin, so
#   the key is in no process's argv.
# - <folder> is new and holds only the archive and its notes, named like the archive with .html: generate_appcast
#   looks for the archive's name with the extension swapped, .html first (generate_appcast/ArchiveItem.swift:419-446).
#   So the appcast has only the newest release (spec, "The appcast holds only the newest release").
# - It runs in an empty working directory: with `--ed-key-file -`, a file named "-" in the working directory would be
#   read instead of stdin (main.swift: `privateEdKeyPath == "-" && !FileManager.default.fileExists(atPath:)`).
#
# Checks, because generate_appcast exits 0 in cases that would ship a broken update:
# - If the app's SUPublicEDKey does not match the private key, it prints "Warning: SUPublicEDKey in the app … does
#   not match key EdDSA" and writes the item without a signature (generate_appcast/Appcast.swift:199-210). Sparkle
#   then refuses the update. Any "does not match" or "Error" line fails here.
# - The appcast must have exactly one <item> and one <enclosure>, whose url is <prefix><archive name>, whose length is
#   the archive's size, and whose sparkle:edSignature is an ed25519 signature (FeedXML.swift writes url, length, type,
#   sparkle:edSignature): 64 bytes in base64, so exactly 88 characters ending in "==", and it must decode to 64 bytes
#   (Sparkle 2.10.1 common_cli signs with ed25519, whose signatures are 64 bytes, RFC 8032 §5.1.6). Anything else,
#   e.g. a 32-byte value, is not a signature Sparkle can check. The notes must be embedded (<description> with CDATA). With --version/--build, the item's
#   <sparkle:shortVersionString> and <sparkle:version> must equal them.
# The appcast goes to the log (it is public); the key never does. The output file must not exist yet. Exit 1 on a
# failed check, 2 on a usage error. Runs under macOS's bash 3.2 and BSD tools.
set -euo pipefail

usage() {
  echo "usage: SPARKLE_ED_PRIVATE_KEY=... scripts/make-appcast.sh [--version <v> --build <n>] <generate_appcast>" \
    "<archive.zip> <notes.html> <download URL prefix> <new appcast.xml>" >&2
  echo "       scripts/make-appcast.sh --self-test" >&2
  exit 2
}

self_test() {
  local self tmp out status
  self="$(cd "$(dirname "$0")" && pwd)/$(basename "$0")"
  tmp="$(mktemp -d)"
  trap 'rm -rf "$tmp"' EXIT
  # Fake generate_appcast: checks its arguments, that the key came on stdin, and that the folder holds only the zip
  # and its notes; then writes an appcast like FeedXML.swift does. FAKE_MODE: ok, mismatch (warning, no signature),
  # nosig, shortsig (44 characters, 32 bytes), nopad (88 characters without "=="), badchar (88 characters with a
  # character outside base64), longsig (92 characters), twoitems, nonotes, wrongurl, wronglength, fail (exit 1).
  cat > "$tmp/generate_appcast" <<'EOF'
#!/bin/sh
set -eu
echo "$*" > "$FAKE_DIR/argv"
[ "$1 $2 $3 $4" = "--ed-key-file - --embed-release-notes --download-url-prefix" ] || { echo "fake: bad args $*" >&2; exit 64; }
prefix="$5"; [ "$6" = "-o" ] || exit 64; out="$7"; folder="$8"
[ ! -e ./- ] || exit 65
[ -z "${SPARKLE_ED_PRIVATE_KEY:-}" ] || { echo "fake: the key is in my environment" >&2; exit 68; }
key="$(cat)"
[ "$key" = "$FAKE_KEY" ] || { echo "fake: key not on stdin" >&2; exit 66; }
[ "$(ls "$folder" | tr '\n' ' ')" = "$FAKE_LISTING" ] || { echo "fake: folder holds $(ls "$folder")" >&2; exit 67; }
zip="$(ls "$folder" | grep '\.zip$')"
size="$(wc -c < "$folder/$zip" | tr -d ' ')"
mode="${FAKE_MODE:-ok}"
[ "$mode" = fail ] && { echo "Error generating appcast from directory $folder"; exit 1; }
# base64 of a 64-byte string, as an ed25519 signature is.
sig=' sparkle:edSignature="c2hvdGtlZXBlci1mYWtlLWVkMjU1MTktc2lnbmF0dXJlLTAxMjM0NTY3ODlhYmNkZWZnaGlqa2xtbm9wcXJzdA=="'
url="$prefix$zip"
desc='            <description><![CDATA[<p>Notes</p>]]></description>'
case "$mode" in
  mismatch) echo "Warning: SUPublicEDKey in the app $folder/$zip does not match key EdDSA in the Keychain. Run generate_keys and update Info.plist to match"; sig="" ;;
  nosig) sig="" ;;
  shortsig) sig=' sparkle:edSignature="c2hvdGtlZXBlci1mYWtlLWVkMjU1MTktc2lnLTMyYnk="' ;;
  nopad) sig=' sparkle:edSignature="c2hvdGtlZXBlci1mYWtlLWVkMjU1MTktc2lnbmF0dXJlLTAxMjM0NTY3ODlhYmNkZWZnaGlqa2xtbm9wcXJzdABC"' ;;
  badchar) sig=' sparkle:edSignature="c2hvdGtlZXBlci1mYWtlLWVkMjU1MTktc2lnbmF0dXJlLTAxMjM0NTY3ODlhYmNkZWZnaGlqa2xtbm9wcXJz-A=="' ;;
  longsig) sig=' sparkle:edSignature="QUJDc2hvdGtlZXBlci1mYWtlLWVkMjU1MTktc2lnbmF0dXJlLTAxMjM0NTY3ODlhYmNkZWZnaGlqa2xtbm9wcXJzdA=="' ;;
  nonotes) desc="" ;;
  wrongurl) url="https://example.com/other/$zip" ;;
  wronglength) size=$((size + 1)) ;;
esac
item() {
  echo "        <item>"
  echo "            <title>0.2.0</title>"
  echo "            <sparkle:version>200</sparkle:version>"
  echo "            <sparkle:shortVersionString>0.2.0</sparkle:shortVersionString>"
  [ -n "$desc" ] && echo "$desc"
  echo "            <enclosure url=\"$url\" length=\"$size\" type=\"application/octet-stream\"$sig/>"
  echo "        </item>"
}
{
  echo '<?xml version="1.0" standalone="yes"?>'
  echo '<rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle" version="2.0">'
  echo '    <channel>'
  item
  [ "$mode" = twoitems ] && item
  echo '    </channel>'
  echo '</rss>'
} > "$out"
echo "Wrote 1 new update, updated 0 existing updates, and removed 0 old updates in appcast.xml"
EOF
  chmod +x "$tmp/generate_appcast"
  mkdir -p "$tmp/in"
  printf 'zip bytes' > "$tmp/in/Shotkeeper-0.2.0.zip"
  printf '<p>Notes</p>\n' > "$tmp/in/notes.html"
  export FAKE_DIR="$tmp" FAKE_KEY="c2VlZC1zZWNyZXQtdGhpcnR5LXR3by1ieXRlcy1sb25n" FAKE_LISTING="Shotkeeper-0.2.0.html Shotkeeper-0.2.0.zip "
  prefix="https://github.com/o/r/releases/download/v0.2.0/"

  fail() {
    echo "make-appcast self-test: $1"
    printf '%s\n' "$out"
    exit 1
  }
  # run [env assignments via FAKE_MODE etc. set by caller] <args...>
  run() {
    rm -f "$tmp/appcast.xml" "$tmp/argv"
    status=0
    out="$(cd "$tmp" && SPARKLE_ED_PRIVATE_KEY="$FAKE_KEY" "$BASH" "$self" "$@" 2>&1)" || status=$?
  }
  good=("$tmp/generate_appcast" "$tmp/in/Shotkeeper-0.2.0.zip" "$tmp/in/notes.html" "$prefix" "$tmp/appcast.xml")

  # A file named "-" in the caller's directory must not matter (the script runs generate_appcast elsewhere).
  : > "$tmp/-"
  run --version 0.2.0 --build 200 "${good[@]}"
  [ "$status" = 0 ] || fail "good path: exit $status"
  [ -s "$tmp/appcast.xml" ] || fail "good path: appcast written"
  case "$out" in *"$FAKE_KEY"*) fail "the key is printed" ;; esac
  grep -q -- "$FAKE_KEY" "$tmp/argv" && fail "the key is an argument"
  case "$out" in *'<enclosure url="https://github.com/o/r/releases/download/v0.2.0/Shotkeeper-0.2.0.zip"'*) ;;
    *) fail "the appcast goes to the log" ;; esac
  case "$out" in *"make-appcast: ok"*) ;; *) fail "says ok" ;; esac
  [ -f "$tmp/in/notes.html" ] && [ -f "$tmp/in/Shotkeeper-0.2.0.zip" ] || fail "inputs are left as they were"
  run "${good[@]}"
  [ "$status" = 0 ] || fail "without --version/--build: exit $status"

  # Failures generate_appcast does not report with its exit code.
  for mode in mismatch nosig shortsig nopad badchar longsig twoitems nonotes wrongurl wronglength fail; do
    FAKE_MODE=$mode run "${good[@]}"
    [ "$status" = 1 ] || fail "$mode: expected exit 1, got $status"
    [ ! -e "$tmp/appcast.xml" ] || fail "$mode: no appcast is left behind"
    case "$out" in *"$FAKE_KEY"*) fail "$mode: the key is printed" ;; esac
  done
  FAKE_MODE=mismatch run "${good[@]}"
  case "$out" in *"does not match"*) ;; *) fail "mismatch: generate_appcast's warning is shown" ;; esac
  case "$out" in *"no sparkle:edSignature"*) ;; *) fail "mismatch: the missing signature is named" ;; esac
  for mode in shortsig nopad badchar longsig; do
    FAKE_MODE=$mode run "${good[@]}"
    case "$out" in *"is not an ed25519 signature"*) ;; *) fail "$mode: the bad signature is named" ;; esac
  done
  run --version 0.2.1 --build 201 "${good[@]}"
  [ "$status" = 1 ] || fail "wrong version: expected exit 1"
  case "$out" in *"sparkle:shortVersionString is not 0.2.1"*) ;; *) fail "wrong version is named" ;; esac
  case "$out" in *"sparkle:version is not 201"*) ;; *) fail "wrong build is named" ;; esac

  # Usage errors and refusals.
  out="$(env -u SPARKLE_ED_PRIVATE_KEY "$BASH" "$self" "${good[@]}" 2>&1)" && fail "a missing key is refused"
  case "$out" in *"SPARKLE_ED_PRIVATE_KEY is not set"*) ;; *) fail "a missing key says so" ;; esac
  run "$tmp/generate_appcast" "$tmp/in/Shotkeeper-0.2.0.zip" "$tmp/in/notes.html" "$prefix"
  [ "$status" = 2 ] || fail "four arguments: expected exit 2"
  run --version 0.2.0 "${good[@]}"
  [ "$status" = 2 ] || fail "--version without --build: expected exit 2"
  run "$tmp/generate_appcast" "$tmp/in/Shotkeeper-0.2.0.zip" "$tmp/in/notes.html" "http://x/" "$tmp/appcast.xml"
  [ "$status" = 2 ] || fail "http prefix: expected exit 2"
  run "$tmp/generate_appcast" "$tmp/in/Shotkeeper-0.2.0.zip" "$tmp/in/notes.html" "https://x" "$tmp/appcast.xml"
  [ "$status" = 2 ] || fail "prefix without a trailing slash: expected exit 2"
  run "$tmp/generate_appcast" "$tmp/in/notes.html" "$tmp/in/notes.html" "$prefix" "$tmp/appcast.xml"
  [ "$status" = 2 ] || fail "archive that is not a .zip: expected exit 2"
  run "$tmp/generate_appcast" "$tmp/in/missing.zip" "$tmp/in/notes.html" "$prefix" "$tmp/appcast.xml"
  [ "$status" = 1 ] || fail "missing archive: expected exit 1"
  echo existing > "$tmp/appcast.xml"
  status=0
  out="$(cd "$tmp" && SPARKLE_ED_PRIVATE_KEY="$FAKE_KEY" "$BASH" "$self" "${good[@]}" 2>&1)" || status=$?
  [ "$status" = 1 ] || fail "existing output: expected exit 1"
  [ "$(cat "$tmp/appcast.xml")" = existing ] || fail "an existing output file is never replaced"

  echo "make-appcast self-test: ok"
  exit 0
}

if [ "${1:-}" = "--self-test" ]; then
  [ $# -eq 1 ] || usage
  self_test
fi

WANT_VERSION=""
WANT_BUILD=""
while [ $# -gt 0 ]; do
  case "$1" in
    --version) [ $# -ge 2 ] || usage; WANT_VERSION="$2"; shift 2 ;;
    --build) [ $# -ge 2 ] || usage; WANT_BUILD="$2"; shift 2 ;;
    -*) usage ;;
    *) break ;;
  esac
done
[ $# -eq 5 ] || usage
if { [ -n "$WANT_VERSION" ] && [ -z "$WANT_BUILD" ]; } || { [ -z "$WANT_VERSION" ] && [ -n "$WANT_BUILD" ]; }; then
  usage
fi
GENERATE_APPCAST="$1"
ARCHIVE="$2"
NOTES="$3"
PREFIX="$4"
OUT="$5"
case "$PREFIX" in https://*/) ;; *) echo "make-appcast: the download URL prefix must start with https:// and end with /" >&2; usage ;; esac
case "$ARCHIVE" in *.zip) ;; *) echo "make-appcast: the archive must be a .zip" >&2; usage ;; esac
if [ -z "${SPARKLE_ED_PRIVATE_KEY:-}" ]; then
  echo "make-appcast: SPARKLE_ED_PRIVATE_KEY is not set" >&2
  exit 2
fi
# CODING_STANDARDS #2: no child process inherits the key; it reaches generate_appcast only on stdin.
ED_KEY="$SPARKLE_ED_PRIVATE_KEY"
unset SPARKLE_ED_PRIVATE_KEY
for f in "$GENERATE_APPCAST" "$ARCHIVE" "$NOTES"; do
  [ -f "$f" ] || { echo "make-appcast: no file at $f" >&2; exit 1; }
done
if [ -e "$OUT" ]; then
  echo "make-appcast: $OUT already exists; it is never replaced" >&2
  exit 1
fi

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
NAME="$(basename "$ARCHIVE")"
mkdir "$WORK/feed" "$WORK/cwd"
cp "$ARCHIVE" "$WORK/feed/$NAME"
cp "$NOTES" "$WORK/feed/${NAME%.zip}.html"

status=0
(cd "$WORK/cwd" && printf '%s\n' "$ED_KEY" \
  | "$GENERATE_APPCAST" --ed-key-file - --embed-release-notes --download-url-prefix "$PREFIX" \
      -o "$WORK/appcast.xml" "$WORK/feed") > "$WORK/log" 2>&1 || status=$?
echo "--- generate_appcast output"
cat "$WORK/log"
if [ "$status" != 0 ]; then
  echo "make-appcast: generate_appcast failed (exit $status)" >&2
  exit 1
fi

failures=0
problem() {
  echo "make-appcast: $1" >&2
  failures=$((failures + 1))
}
if grep -qE 'does not match|Error' "$WORK/log"; then
  problem "generate_appcast reported a problem (see its output above)"
fi
if [ ! -s "$WORK/appcast.xml" ]; then
  echo "make-appcast: generate_appcast wrote no appcast" >&2
  exit 1
fi
echo "--- appcast.xml"
cat "$WORK/appcast.xml"
echo "---"

count() { { grep -o "$1" "$WORK/appcast.xml" || true; } | wc -l | tr -d ' '; }
[ "$(count '<item>')" = 1 ] || problem "expected one <item>, found $(count '<item>')"
[ "$(count '<enclosure ')" = 1 ] || problem "expected one <enclosure>, found $(count '<enclosure ')"
enclosure="$({ grep -o '<enclosure [^>]*>' "$WORK/appcast.xml" || true; } | head -n 1)"
size="$(wc -c < "$ARCHIVE" | tr -d ' ')"
case "$enclosure" in *" url=\"$PREFIX$NAME\""*) ;; *) problem "the enclosure url is not $PREFIX$NAME" ;; esac
case "$enclosure" in *" length=\"$size\""*) ;; *) problem "the enclosure length is not the archive's size, $size" ;; esac
# base64 decoder: GNU, BusyBox and macOS 13+ take -d; older macOS only -D.
decode_base64() { printf '%s' "$1" | base64 -d 2> /dev/null || printf '%s' "$1" | base64 -D; }
signature="$(printf '%s\n' "$enclosure" | sed -n 's/.* sparkle:edSignature="\([^"]*\)".*/\1/p')"
if [ -z "$signature" ]; then
  problem "the enclosure has no sparkle:edSignature: Sparkle would refuse the update"
elif ! printf '%s\n' "$signature" | grep -Eqx '[A-Za-z0-9+/]{86}=='; then
  problem "the enclosure's sparkle:edSignature is not an ed25519 signature (88 base64 characters ending in ==)"
elif [ "$({ decode_base64 "$signature" || true; } | wc -c | tr -d ' ')" != 64 ]; then
  problem "the enclosure's sparkle:edSignature is not an ed25519 signature (it does not decode to 64 bytes)"
fi
if ! grep -q '<description' "$WORK/appcast.xml" || ! grep -q '<!\[CDATA\[' "$WORK/appcast.xml"; then
  problem "the release notes are not embedded"
fi
if [ -n "$WANT_VERSION" ]; then
  grep -q "<sparkle:shortVersionString>$WANT_VERSION</sparkle:shortVersionString>" "$WORK/appcast.xml" \
    || problem "sparkle:shortVersionString is not $WANT_VERSION"
  grep -q "<sparkle:version>$WANT_BUILD</sparkle:version>" "$WORK/appcast.xml" \
    || problem "sparkle:version is not $WANT_BUILD"
fi
if [ "$failures" -gt 0 ]; then
  echo "make-appcast: $failures problem(s); no appcast written" >&2
  exit 1
fi
cp "$WORK/appcast.xml" "$OUT"
echo "make-appcast: ok"
