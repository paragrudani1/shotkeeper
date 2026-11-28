#!/bin/bash
# Checks the update keys in a built Shotkeeper.app's Info.plist. CI's `macos-app` job runs it after signing on every
# push; the release workflow's build job runs it with the planned versions (auto-update spec, release flow job 1
# step 4, and "The existing CI job uses the same signing script"; ticket 07).
#
#   scripts/check-app-plist.sh [--version <short version>] [--build <build number>] [--require-public-key] <App.app>
#   scripts/check-app-plist.sh --self-test     # fake plutil everywhere; on macOS also the real plutil
#
# Checks (Sparkle "Customizing Sparkle", https://sparkle-project.org/documentation/customization/ ):
#   SUEnableAutomaticChecks  a boolean, false: no automatic checks, and no "check automatically?" question (Sparkle
#                            asks it on the second launch only while the key is unset).
#   SUAutomaticallyUpdate    a boolean, false: no silent download and install (the default, set explicitly).
#   SUAllowsAutomaticUpdates a boolean, false: hides the "Automatically download and install updates" choice
#                            (Sparkle 2.10.1 SPUUpdaterSettings.m:301-317, SUUpdateAlert.m:385).
#   SUVerifyUpdateBeforeExtraction  a boolean, true: the EdDSA signature is checked before the archive is unpacked.
#   SUFeedURL                a string that starts with https:// (HTTPS feed: Sparkle docs,
#                            https://sparkle-project.org/documentation/ ; docs/research/auto-update.md §3).
#   --version / --build      CFBundleShortVersionString / CFBundleVersion equal the given values.
#   SUPublicEDKey            when present, the base64 of a 32-byte ed25519 public key: 43 base64 characters and one
#                            "=". Sparkle 2.10.1 decodes it and marks any other length invalid (Sparkle/SUSignatures.m,
#                            SUPublicKeys, lines 147-172), and then refuses to start with
#                            SUVerifyUpdateBeforeExtraction.
#   --require-public-key     SUPublicEDKey must also be present (CI's macos-app since ticket 08; the release build).
# Every failing check prints one line; the script exits 1 if any failed, 2 on a usage error. Nothing here is secret
# (the public key is public). Runs under macOS's bash 3.2 and BSD tools.
set -euo pipefail

usage() {
  echo "usage: scripts/check-app-plist.sh [--version <v>] [--build <n>] [--require-public-key] <path/to/App.app>" >&2
  echo "       scripts/check-app-plist.sh --self-test" >&2
  exit 2
}

self_test() {
  local self tmp mode out status
  self="$(cd "$(dirname "$0")" && pwd)/$(basename "$0")"
  tmp="$(mktemp -d)"
  trap 'rm -rf "$tmp"' EXIT

  # A fake `plutil -extract <key> raw|xml1 -o - <file>` for test plists written as one `<key>` line followed by
  # one value line (how make_app writes them). Exits 1 like plutil when the key is missing.
  mkdir -p "$tmp/bin"
  cat > "$tmp/bin/plutil" <<'EOF'
#!/bin/sh
[ "$1" = "-extract" ] && [ "$4" = "-o" ] && [ "$5" = "-" ] || { echo "fake plutil: unexpected call: $*" >&2; exit 64; }
value="$(awk -v k="<key>$2</key>" 'found { print; exit } index($0, k) { found = 1 }' "$6" | sed 's/^[[:space:]]*//')"
[ -n "$value" ] || { echo "No value at that key path or invalid key path: $2" >&2; exit 1; }
case "$3" in
  xml1) printf '<?xml version="1.0" encoding="UTF-8"?>\n<plist version="1.0">\n%s\n</plist>\n' "$value" ;;
  raw)
    case "$value" in
      "<true/>") echo true ;;
      "<false/>") echo false ;;
      "<string/>") echo ;;
      "<string>"*) printf '%s\n' "$value" | sed 's#^<string>##; s#</string>$##' ;;
      *) echo "fake plutil: unknown value $value" >&2; exit 64 ;;
    esac ;;
  *) echo "fake plutil: unknown format $3" >&2; exit 64 ;;
esac
EOF
  chmod +x "$tmp/bin/plutil"

  # make_app <name> <key>=<plist value line>...; `<key>=-` leaves the key out. Starts from a good app.
  make_app() {
    local app="$tmp/$1.app" pair key value
    shift
    mkdir -p "$app/Contents"
    {
      echo '<?xml version="1.0" encoding="UTF-8"?>'
      echo '<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">'
      echo '<plist version="1.0">'
      echo '<dict>'
      for pair in "CFBundleShortVersionString=<string>0.1.0</string>" "CFBundleVersion=<string>1</string>" \
                  "SUEnableAutomaticChecks=<false/>" "SUAutomaticallyUpdate=<false/>" \
                  "SUAllowsAutomaticUpdates=<false/>" "SUVerifyUpdateBeforeExtraction=<true/>" \
                  "SUFeedURL=<string>https://example.com/releases/latest/download/appcast.xml</string>" "$@"; do
        key="${pair%%=*}"
        value="${pair#*=}"
        # A later pair for the same key replaces the default one.
        if grep -q "<key>$key</key>" "$app/Contents/Info.plist.tmp" 2>/dev/null; then
          awk -v k="<key>$key</key>" 'skip { skip = 0; next } index($0, k) { skip = 1; next } { print }' \
            "$app/Contents/Info.plist.tmp" > "$app/Contents/Info.plist.tmp2"
          mv "$app/Contents/Info.plist.tmp2" "$app/Contents/Info.plist.tmp"
        fi
        [ "$value" = "-" ] && continue
        printf '\t<key>%s</key>\n\t%s\n' "$key" "$value" >> "$app/Contents/Info.plist.tmp"
      done
      cat "$app/Contents/Info.plist.tmp"
      echo '</dict>'
      echo '</plist>'
    } > "$app/Contents/Info.plist.body"
    rm "$app/Contents/Info.plist.tmp"
    mv "$app/Contents/Info.plist.body" "$app/Contents/Info.plist"
  }

  make_app good
  make_app checks-on "SUEnableAutomaticChecks=<true/>"
  make_app checks-unset "SUEnableAutomaticChecks=-"
  make_app checks-string "SUEnableAutomaticChecks=<string>false</string>"
  make_app no-feed "SUFeedURL=-"
  make_app empty-feed "SUFeedURL=<string></string>"
  make_app http-feed "SUFeedURL=<string>http://example.com/releases/latest/download/appcast.xml</string>"
  make_app auto-update-on "SUAutomaticallyUpdate=<true/>"
  make_app auto-update-unset "SUAutomaticallyUpdate=-"
  make_app allows-on "SUAllowsAutomaticUpdates=<true/>"
  make_app allows-unset "SUAllowsAutomaticUpdates=-"
  make_app allows-string "SUAllowsAutomaticUpdates=<string>false</string>"
  make_app verify-off "SUVerifyUpdateBeforeExtraction=<false/>"
  make_app verify-unset "SUVerifyUpdateBeforeExtraction=-"
  make_app verify-string "SUVerifyUpdateBeforeExtraction=<string>true</string>"
  make_app with-key "SUPublicEDKey=<string>pfIShU4dEXqPd5ObYNfDBiQWcXozk7estwzTnF9BamQ=</string>"
  make_app empty-key "SUPublicEDKey=<string></string>"
  # Malformed keys: 31 bytes, 33 bytes, no padding, a non-base64 character, a space inside, and the base64 of 64
  # bytes (an ed25519 private key's size). A key split over lines fails the line count; the one-line fake plutil
  # can't express it, so it has no case here.
  make_app short-key "SUPublicEDKey=<string>pfIShU4dEXqPd5ObYNfDBiQWcXozk7estwzTnF9Bam==</string>"
  make_app long-key "SUPublicEDKey=<string>pfIShU4dEXqPd5ObYNfDBiQWcXozk7estwzTnF9BamQA</string>"
  make_app unpadded-key "SUPublicEDKey=<string>pfIShU4dEXqPd5ObYNfDBiQWcXozk7estwzTnF9BamQ</string>"
  make_app bad-char-key "SUPublicEDKey=<string>pfIShU4dEXqPd5ObYNfDBiQWcXozk7estwzTnF9Bam_=</string>"
  make_app space-key "SUPublicEDKey=<string>pfIShU4dEXqPd5ObYNfD BiQWcXozk7estwzTnF9BamQ=</string>"
  make_app private-sized-key \
    "SUPublicEDKey=<string>pfIShU4dEXqPd5ObYNfDBiQWcXozk7estwzTnF9BamSl8hSFTh0Rep3lk5tg18MGJBZxejOTt6y3DNOcX0FqZA==</string>"
  make_app no-version "CFBundleShortVersionString=-"

  fail() {
    echo "check-app-plist self-test ($mode plutil): $1"
    printf '%s\n' "$out"
    exit 1
  }
  # expect <status> <text the output must contain, or ""> <args...>
  expect() {
    local want="$1" text="$2"
    shift 2
    status=0
    if [ "$mode" = fake ]; then
      out="$(PATH="$tmp/bin:$PATH" "$BASH" "$self" "$@" 2>&1)" || status=$?
    else
      out="$("$BASH" "$self" "$@" 2>&1)" || status=$?
    fi
    [ "$status" = "$want" ] || fail "expected exit $want, got $status for: $*"
    if [ -n "$text" ]; then
      case "$out" in *"$text"*) ;; *) fail "expected \"$text\" for: $*" ;; esac
    fi
  }

  for mode in fake real; do
    if [ "$mode" = real ] && [ "$(uname -s)" != Darwin ]; then
      echo "check-app-plist self-test: not macOS, real plutil part skipped"
      continue
    fi
    [ "$mode" = real ] && for f in "$tmp"/*.app/Contents/Info.plist; do plutil -lint "$f" >/dev/null; done

    expect 0 "SUEnableAutomaticChecks: false" "$tmp/good.app"
    case "$out" in *"SUFeedURL: https://example.com/releases/latest/download/appcast.xml"*) ;;
      *) fail "the feed URL goes to the log" ;; esac
    expect 0 "CFBundleVersion: 1" --version 0.1.0 --build 1 "$tmp/good.app"
    expect 0 "CFBundleShortVersionString: 0.1.0" --version 0.1.0 --build 1 "$tmp/good.app"
    expect 1 "SUEnableAutomaticChecks must be false" "$tmp/checks-on.app"
    expect 1 "SUEnableAutomaticChecks is missing" "$tmp/checks-unset.app"
    expect 1 "SUEnableAutomaticChecks must be a boolean" "$tmp/checks-string.app"
    expect 1 "SUFeedURL is missing or empty" "$tmp/no-feed.app"
    expect 1 "SUFeedURL is missing or empty" "$tmp/empty-feed.app"
    expect 1 "SUFeedURL must start with https://: http://example.com/" "$tmp/http-feed.app"
    expect 0 "SUAutomaticallyUpdate: false" "$tmp/good.app"
    expect 0 "SUAllowsAutomaticUpdates: false" "$tmp/good.app"
    expect 0 "SUVerifyUpdateBeforeExtraction: true" "$tmp/good.app"
    expect 1 "SUAutomaticallyUpdate must be false" "$tmp/auto-update-on.app"
    expect 1 "SUAutomaticallyUpdate is missing" "$tmp/auto-update-unset.app"
    expect 1 "SUAllowsAutomaticUpdates must be false" "$tmp/allows-on.app"
    expect 1 "SUAllowsAutomaticUpdates is missing" "$tmp/allows-unset.app"
    expect 1 "SUAllowsAutomaticUpdates must be a boolean false" "$tmp/allows-string.app"
    expect 1 "SUVerifyUpdateBeforeExtraction must be true" "$tmp/verify-off.app"
    expect 1 "SUVerifyUpdateBeforeExtraction is missing" "$tmp/verify-unset.app"
    expect 1 "SUVerifyUpdateBeforeExtraction must be a boolean true" "$tmp/verify-string.app"
    expect 1 "CFBundleShortVersionString is 0.1.0, expected 0.2.0" --version 0.2.0 "$tmp/good.app"
    expect 1 "CFBundleVersion is 1, expected 20000" --build 20000 "$tmp/good.app"
    expect 1 "CFBundleShortVersionString is missing, expected 0.1.0" --version 0.1.0 "$tmp/no-version.app"
    # Every failing check is reported, not only the first.
    expect 1 "SUFeedURL is missing or empty" --build 2 "$tmp/no-feed.app"
    case "$out" in *"CFBundleVersion is 1, expected 2"*) ;; *) fail "all failures are listed" ;; esac
    # SUPublicEDKey: optional by default (the self-test's plain apps have none); required with --require-public-key,
    # which CI's macos-app and the release build job pass since ticket 08.
    expect 0 "" "$tmp/good.app"
    case "$out" in *SUPublicEDKey*) fail "the public key is not checked without --require-public-key" ;; esac
    expect 1 "SUPublicEDKey is missing or empty" --require-public-key "$tmp/good.app"
    expect 1 "SUPublicEDKey is missing or empty" --require-public-key "$tmp/empty-key.app"
    expect 0 "SUPublicEDKey: pfIShU4dEXqPd5ObYNfDBiQWcXozk7estwzTnF9BamQ=" --require-public-key "$tmp/with-key.app"
    expect 0 "SUPublicEDKey: pfIShU4dEXqPd5ObYNfDBiQWcXozk7estwzTnF9BamQ=" "$tmp/with-key.app"
    # A malformed key fails with or without --require-public-key: Sparkle would refuse to start.
    for name in short-key long-key unpadded-key bad-char-key space-key private-sized-key; do
      expect 1 "SUPublicEDKey is not the base64 of a 32-byte EdDSA public key" --require-public-key "$tmp/$name.app"
      expect 1 "SUPublicEDKey is not the base64 of a 32-byte EdDSA public key" "$tmp/$name.app"
    done
    # Every failure is still listed next to a bad key.
    expect 1 "SUPublicEDKey is not the base64" --require-public-key --build 2 "$tmp/short-key.app"
    case "$out" in *"CFBundleVersion is 1, expected 2"*) ;; *) fail "a bad key does not hide other failures" ;; esac
    # Usage and missing files.
    expect 2 "usage:"
    expect 2 "usage:" --version
    expect 2 "usage:" --bogus "$tmp/good.app"
    expect 2 "usage:" "$tmp/good.app" "$tmp/good.app"
    expect 1 "no Info.plist" "$tmp/missing.app"
    echo "check-app-plist self-test ($mode plutil): ok"
  done
  exit 0
}

if [ "${1:-}" = "--self-test" ]; then
  self_test
fi

WANT_VERSION=""
WANT_BUILD=""
REQUIRE_KEY=0
APP=""
while [ $# -gt 0 ]; do
  case "$1" in
    --version) [ $# -ge 2 ] || usage; WANT_VERSION="$2"; shift 2 ;;
    --build) [ $# -ge 2 ] || usage; WANT_BUILD="$2"; shift 2 ;;
    --require-public-key) REQUIRE_KEY=1; shift ;;
    -*) usage ;;
    *) [ -z "$APP" ] || usage; APP="$1"; shift ;;
  esac
done
[ -n "$APP" ] || usage
PLIST="$APP/Contents/Info.plist"
if [ ! -f "$PLIST" ]; then
  echo "check-app-plist: no Info.plist at $PLIST" >&2
  exit 1
fi

failures=0
problem() {
  echo "check-app-plist: $1" >&2
  failures=$((failures + 1))
}
# The key's value as text (booleans as true/false); empty and exit 1 when the key is missing.
raw() { plutil -extract "$1" raw -o - "$PLIST" 2>/dev/null; }

# require_bool <key> <true|false> <why it must be so> [<why it must be set>]: the xml1 form tells a boolean from the
# string "false".
require_bool() {
  local key="$1" want="$2" why="$3" missing="${4:-}" xml other
  if [ "$want" = true ]; then other=false; else other=true; fi
  if ! xml="$(plutil -extract "$key" xml1 -o - "$PLIST" 2>/dev/null)"; then
    problem "$key is missing${missing:+ ($missing)}"
  elif printf '%s\n' "$xml" | grep -q "<$want/>"; then
    echo "$key: $want"
  elif printf '%s\n' "$xml" | grep -q "<$other/>"; then
    problem "$key must be $want ($why)"
  else
    problem "$key must be a boolean $want"
  fi
}
require_bool SUEnableAutomaticChecks false "update checks are manual only" \
  "Sparkle would ask to check automatically on the second launch"
require_bool SUAutomaticallyUpdate false "nothing is installed without the click"
require_bool SUAllowsAutomaticUpdates false "the user must not be offered automatic installs"
require_bool SUVerifyUpdateBeforeExtraction true "the signature is checked before the archive is unpacked"

# SUFeedURL: a non-empty https:// URL.
feed="$(raw SUFeedURL || true)"
if [ -z "$feed" ]; then
  problem "SUFeedURL is missing or empty"
else
  case "$feed" in
    https://*) echo "SUFeedURL: $feed" ;;
    *) problem "SUFeedURL must start with https://: $feed" ;;
  esac
fi

# SUPublicEDKey: required only with --require-public-key, but checked whenever it is there. 32 bytes in base64 are
# 43 characters plus one "=" (see the header).
key="$(raw SUPublicEDKey || true)"
if [ -z "$key" ]; then
  [ "$REQUIRE_KEY" = 1 ] && problem "SUPublicEDKey is missing or empty"
elif printf '%s' "$key" | LC_ALL=C grep -Eqx '[A-Za-z0-9+/]{43}=' && [ "$(printf '%s\n' "$key" | wc -l)" -eq 1 ]; then
  echo "SUPublicEDKey: $key"
else
  problem "SUPublicEDKey is not the base64 of a 32-byte EdDSA public key: $key"
fi

# Expected versions.
require_equal() {
  local key="$1" want="$2" have
  [ -n "$want" ] || return 0
  have="$(raw "$key" || true)"
  if [ "$have" = "$want" ]; then echo "$key: $have"; else problem "$key is ${have:-missing}, expected $want"; fi
}
require_equal CFBundleShortVersionString "$WANT_VERSION"
require_equal CFBundleVersion "$WANT_BUILD"

if [ "$failures" -gt 0 ]; then
  echo "check-app-plist: $failures problem(s)" >&2
  exit 1
fi
echo "check-app-plist: ok"
