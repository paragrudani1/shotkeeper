#!/bin/bash
# Creates a temporary keychain and imports a code-signing identity into it, for scripts/sign-app.sh --keychain. The
# release workflow's publish job runs it twice: first with a throwaway "Shotkeeper Release" identity (a rehearsal, so
# the keychain steps and the DR-shape check meet the real codesign before Parag's certificate does; docs/wiki/
# auto-update.md, ticket 09 notes), then with Parag's .p12. CI's macos-app job runs the rehearsal on every push.
# (auto-update spec, release flow job 2 step 1; ticket 09.)
#
#   P12_PASSWORD=... scripts/import-signing-cert.sh <new keychain file> <identity.p12>
#   scripts/import-signing-cert.sh --throwaway <new keychain file>
#   scripts/import-signing-cert.sh --self-test     # fake security and openssl; runs anywhere
#
# Steps, in the order of GitHub's "Signing Xcode applications" ([G1],
# https://docs.github.com/en/actions/how-tos/deploy/deploy-to-third-party-platforms/sign-xcode-applications ):
#   security create-keychain -p <pw> K; set-keychain-settings -lut 21600 K; unlock-keychain -p <pw> K;
#   import P -P <p12 pw> -A -t cert -f pkcs12 -k K; set-key-partition-list -S apple-tool:,apple: -k <pw> K;
#   list-keychains -d user -s K
# then `security find-identity -p codesigning K` must list exactly one "Shotkeeper Release" identity (its SHA-1 goes to
# the log; it is public). Untrusted is fine: a self-signed root is never trusted on a runner.
#
# Secrets: the keychain password is generated here (random, never stored; [G1]: it "can be any new random string")
# and, under GitHub Actions, registered with `::add-mask::`. The .p12 password comes only from $P12_PASSWORD and
# reaches `security import -P` as an argument, the form [G1] documents, on a single-tenant runner (spec, "Why none of
# them can leak"). Neither is printed. The .p12 file is removed as soon as the import has run, whether it worked or
# not. No `set -x`.
#
# --throwaway: makes a one-day self-signed "Shotkeeper Release" code-signing certificate and key with the system's
# /usr/bin/openssl (LibreSSL, whose PKCS#12 files `security import` reads), with a random password, and imports it
# the same way. Nothing from it is kept.
#
# The keychain file must not exist yet. The caller deletes it (`security delete-keychain K`) in an `if: always()`
# step. Runs under macOS's bash 3.2 and BSD tools.
set -euo pipefail

IDENTITY="Shotkeeper Release"

usage() {
  echo "usage: P12_PASSWORD=... scripts/import-signing-cert.sh <new keychain file> <identity.p12>" >&2
  echo "       scripts/import-signing-cert.sh --throwaway <new keychain file>" >&2
  echo "       scripts/import-signing-cert.sh --self-test" >&2
  exit 2
}

random_password() {
  # head reads a fixed count from a file, so no SIGPIPE under pipefail.
  head -c 24 /dev/urandom | base64 | tr -d '/+=\n'
}

# import_identity <keychain> <p12>; the password in the unexported $P12_PW (CODING_STANDARDS #2: P12_PASSWORD is unset
# before any child runs; `security import` takes the password only as -P, see [G1] in docs/research/auto-update.md).
import_identity() {
  local keychain="$1" p12="$2" keychain_password identities count
  keychain_password="$(random_password)"
  if [ "${GITHUB_ACTIONS:-}" = "true" ]; then
    echo "::add-mask::$keychain_password"
  fi
  security create-keychain -p "$keychain_password" "$keychain"
  security set-keychain-settings -lut 21600 "$keychain"
  security unlock-keychain -p "$keychain_password" "$keychain"
  if ! security import "$p12" -P "$P12_PW" -A -t cert -f pkcs12 -k "$keychain" >/dev/null; then
    rm -f "$p12"
    echo "import-signing-cert: security import failed (wrong .p12 password, or not a PKCS#12 file)" >&2
    exit 1
  fi
  rm -f "$p12"
  echo "import-signing-cert: imported; .p12 removed"
  # It prints every key's attributes; nothing secret, but noise.
  security set-key-partition-list -S apple-tool:,apple: -k "$keychain_password" "$keychain" >/dev/null
  security list-keychains -d user -s "$keychain"
  identities="$(security find-identity -p codesigning "$keychain")"
  count="$(printf '%s\n' "$identities" | { grep -Eo "[0-9A-F]{40} \"$IDENTITY\"" || true; } | sort -u | wc -l | tr -d ' ')"
  if [ "$count" != 1 ]; then
    echo "import-signing-cert: expected one \"$IDENTITY\" identity in the keychain, found $count:" >&2
    printf '%s\n' "$identities" >&2
    exit 1
  fi
  printf '%s\n' "$identities" | grep -Eo "[0-9A-F]{40} \"$IDENTITY\"" | sort -u | sed 's/^/import-signing-cert: identity /'
}

# throwaway_p12 <dir> <p12 out>; P12_PASSWORD in the environment.
throwaway_p12() {
  local dir="$1" p12="$2" openssl_bin="${IMPORT_CERT_OPENSSL:-/usr/bin/openssl}"
  cat > "$dir/cert.cnf" <<EOF
[req]
distinguished_name = dn
prompt = no
x509_extensions = v3
[dn]
CN = $IDENTITY
[v3]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
subjectKeyIdentifier = hash
EOF
  "$openssl_bin" req -x509 -new -newkey rsa:2048 -nodes -days 1 -config "$dir/cert.cnf" \
    -keyout "$dir/key.pem" -out "$dir/cert.pem"
  "$openssl_bin" pkcs12 -export -name "$IDENTITY" -inkey "$dir/key.pem" -in "$dir/cert.pem" \
    -passout env:P12_PASSWORD -out "$p12"
  rm -f "$dir/key.pem"
  echo "import-signing-cert: made a throwaway \"$IDENTITY\" identity"
}

self_test() {
  local self tmp out status calls
  self="$(cd "$(dirname "$0")" && pwd)/$(basename "$0")"
  tmp="$(mktemp -d)"
  trap 'rm -rf "$tmp"' EXIT
  mkdir -p "$tmp/bin"
  # Fake security: logs each call (one line, arguments joined by |) and keeps the keychain password it was given in
  # a side file, so the test can check it never reaches the output. FAKE_SECURITY_IMPORT=fail fails the import;
  # FAKE_IDENTITIES=0|2 changes what find-identity lists.
  cat > "$tmp/bin/security" <<'EOF'
#!/bin/sh
log="$FAKE_DIR/calls"
[ -z "${P12_PASSWORD:-}" ] || { echo "fake security: P12_PASSWORD is in my environment" >&2; exit 68; }
line="$1"; shift
for a in "$@"; do line="$line|$a"; done
echo "$line" >> "$log"
case "$line" in
  create-keychain*) printf '%s' "$2" > "$FAKE_DIR/keychain-password"; : > "$3" ;;
  import*) [ "${FAKE_SECURITY_IMPORT:-ok}" = ok ] || { echo "security: SecKeychainItemImport: MAC verification failed" >&2; exit 1; } ;;
  set-key-partition-list*) echo "keychain: attributes: lots of noise" ;;
  find-identity*)
    echo "Policy: Code Signing"
    echo "  Matching identities"
    case "${FAKE_IDENTITIES:-1}" in
      1) echo '  1) 6F33B4F003EFC5CCBDD3946EB8FC437683A44B5B "Shotkeeper Release" (CSSMERR_TP_NOT_TRUSTED)'
         echo "     1 identities found" ;;
      2) echo '  1) 6F33B4F003EFC5CCBDD3946EB8FC437683A44B5B "Shotkeeper Release" (CSSMERR_TP_NOT_TRUSTED)'
         echo '  2) 1111111111111111111111111111111111111111 "Shotkeeper Release" (CSSMERR_TP_NOT_TRUSTED)'
         echo "     2 identities found" ;;
      *) echo "     0 identities found" ;;
    esac ;;
esac
exit 0
EOF
  # Fake openssl for --throwaway: writes the files it was asked for and logs the call.
  cat > "$tmp/bin/openssl" <<'EOF'
#!/bin/sh
echo "openssl $*" >> "$FAKE_DIR/calls"
out=""; prev=""
for a in "$@"; do
  case "$prev" in -keyout|-out) echo fake > "$a" ;; esac
  prev="$a"
done
[ -n "$P12_PASSWORD" ] || { echo "fake openssl: no P12_PASSWORD" >&2; exit 1; }
exit 0
EOF
  chmod +x "$tmp/bin/security" "$tmp/bin/openssl"

  fail() {
    echo "import-signing-cert self-test: $1"
    printf '%s\n' "$out"
    [ -f "$tmp/calls" ] && cat "$tmp/calls"
    exit 1
  }
  # run <args...>: runs the script with the fakes; sets out and status.
  run() {
    rm -f "$tmp/calls" "$tmp/keychain-password" "$tmp/test.keychain-db"
    status=0
    out="$(FAKE_DIR="$tmp" IMPORT_CERT_OPENSSL="$tmp/bin/openssl" PATH="$tmp/bin:$PATH" "$BASH" "$self" "$@" 2>&1)" \
      || status=$?
  }
  expect_status() { [ "$status" = "$1" ] || fail "expected exit $1, got $status ($2)"; }

  unset GITHUB_ACTIONS
  export P12_PASSWORD="p12-secret-value-42"

  # The good path: the exact calls in [G1]'s order, the .p12 gone, nothing secret printed.
  echo fake > "$tmp/id.p12"
  run "$tmp/test.keychain-db" "$tmp/id.p12"
  expect_status 0 "good path"
  pw="$(cat "$tmp/keychain-password")"
  [ "${#pw}" -ge 20 ] || fail "the keychain password is random and long, got ${#pw} characters"
  calls="create-keychain|-p|$pw|$tmp/test.keychain-db
set-keychain-settings|-lut|21600|$tmp/test.keychain-db
unlock-keychain|-p|$pw|$tmp/test.keychain-db
import|$tmp/id.p12|-P|$P12_PASSWORD|-A|-t|cert|-f|pkcs12|-k|$tmp/test.keychain-db
set-key-partition-list|-S|apple-tool:,apple:|-k|$pw|$tmp/test.keychain-db
list-keychains|-d|user|-s|$tmp/test.keychain-db
find-identity|-p|codesigning|$tmp/test.keychain-db"
  [ "$(cat "$tmp/calls")" = "$calls" ] || fail "calls differ from [G1]'s order"
  [ ! -e "$tmp/id.p12" ] || fail "the .p12 is removed after the import"
  case "$out" in *"$pw"*) fail "the keychain password is printed" ;; esac
  case "$out" in *"$P12_PASSWORD"*) fail "the .p12 password is printed" ;; esac
  case "$out" in *"lots of noise"*) fail "set-key-partition-list output is dropped" ;; esac
  case "$out" in *"identity 6F33B4F003EFC5CCBDD3946EB8FC437683A44B5B \"Shotkeeper Release\""*) ;;
    *) fail "the identity's SHA-1 goes to the log" ;; esac

  # Under GitHub Actions the keychain password is masked, and appears only in the mask command.
  echo fake > "$tmp/id.p12"
  out="$(GITHUB_ACTIONS=true FAKE_DIR="$tmp" PATH="$tmp/bin:$PATH" "$BASH" "$self" "$tmp/test2.keychain-db" "$tmp/id.p12" 2>&1)" \
    || fail "masked run failed"
  pw="$(cat "$tmp/keychain-password")"
  [ "$(printf '%s\n' "$out" | grep -c -- "$pw")" = 1 ] || fail "the password appears once"
  printf '%s\n' "$out" | grep -qx -- "::add-mask::$pw" || fail "the password is registered with ::add-mask::"
  rm -f "$tmp/test2.keychain-db"

  # A failed import: exit 1, the .p12 still removed, nothing after the import runs.
  echo fake > "$tmp/id.p12"
  FAKE_SECURITY_IMPORT=fail run "$tmp/test.keychain-db" "$tmp/id.p12"
  expect_status 1 "failed import"
  [ ! -e "$tmp/id.p12" ] || fail "the .p12 is removed after a failed import"
  case "$out" in *"security import failed"*) ;; *) fail "a failed import says so" ;; esac
  grep -q "^set-key-partition-list" "$tmp/calls" && fail "nothing runs after a failed import"

  # find-identity must list exactly one "Shotkeeper Release".
  for n in 0 2; do
    echo fake > "$tmp/id.p12"
    FAKE_IDENTITIES=$n run "$tmp/test.keychain-db" "$tmp/id.p12"
    expect_status 1 "$n identities"
    case "$out" in *"expected one \"Shotkeeper Release\" identity in the keychain, found $n"*) ;;
      *) fail "$n identities are refused" ;; esac
  done

  # --throwaway: openssl makes the certificate, then the same security calls; the throwaway .p12 is gone after.
  run --throwaway "$tmp/test.keychain-db"
  expect_status 0 "throwaway"
  grep -q "^openssl req -x509 -new -newkey rsa:2048 -nodes -days 1 " "$tmp/calls" || fail "throwaway: openssl req"
  grep -q "^openssl pkcs12 -export -name Shotkeeper Release " "$tmp/calls" || fail "throwaway: openssl pkcs12"
  grep -q "^import|.*throwaway.p12|-P|" "$tmp/calls" || fail "throwaway: imported with security import"
  grep -q "^find-identity|" "$tmp/calls" || fail "throwaway: identity checked"
  case "$out" in *"made a throwaway"*) ;; *) fail "throwaway: says so" ;; esac

  # Usage and refusals.
  run; expect_status 2 "no arguments"
  run "$tmp/test.keychain-db"; expect_status 2 "one argument"
  run --throwaway; expect_status 2 "--throwaway without a keychain"
  run --bogus "$tmp/x"; expect_status 2 "unknown option"
  echo fake > "$tmp/id.p12"
  out="$(env -u P12_PASSWORD FAKE_DIR="$tmp" PATH="$tmp/bin:$PATH" "$BASH" "$self" "$tmp/test.keychain-db" "$tmp/id.p12" 2>&1)" \
    && fail "a missing P12_PASSWORD is refused"
  case "$out" in *"P12_PASSWORD is not set"*) ;; *) fail "a missing P12_PASSWORD says so" ;; esac
  run "$tmp/test.keychain-db" "$tmp/missing.p12"; expect_status 1 "missing .p12"
  echo fake > "$tmp/id.p12"
  : > "$tmp/exists.keychain-db"
  run "$tmp/exists.keychain-db" "$tmp/id.p12"; expect_status 1 "existing keychain"
  case "$out" in *"already exists"*) ;; *) fail "an existing keychain is refused" ;; esac
  [ ! -f "$tmp/calls" ] || fail "nothing runs when the keychain exists"

  echo "import-signing-cert self-test: ok"
  exit 0
}

case "${1:-}" in
  --self-test) [ $# -eq 1 ] || usage; self_test ;;
  --throwaway)
    [ $# -eq 2 ] || usage
    KEYCHAIN="$2"
    ;;
  -*) usage ;;
  *)
    [ $# -eq 2 ] || usage
    KEYCHAIN="$1"
    P12="$2"
    ;;
esac

if [ -e "$KEYCHAIN" ]; then
  echo "import-signing-cert: the keychain file already exists; it must be new" >&2
  exit 1
fi

if [ "$1" = "--throwaway" ]; then
  WORK="$(mktemp -d)"
  trap 'rm -rf "$WORK"' EXIT
  P12_PASSWORD="$(random_password)"
  export P12_PASSWORD
  throwaway_p12 "$WORK" "$WORK/throwaway.p12"
  P12_PW="$P12_PASSWORD"
  unset P12_PASSWORD
  import_identity "$KEYCHAIN" "$WORK/throwaway.p12"
  exit 0
fi

if [ -z "${P12_PASSWORD:-}" ]; then
  echo "import-signing-cert: P12_PASSWORD is not set" >&2
  exit 2
fi
if [ ! -f "$P12" ]; then
  echo "import-signing-cert: no .p12 at the given path" >&2
  exit 1
fi
trap 'rm -f "$P12"' EXIT
P12_PW="$P12_PASSWORD"
unset P12_PASSWORD
import_identity "$KEYCHAIN" "$P12"
