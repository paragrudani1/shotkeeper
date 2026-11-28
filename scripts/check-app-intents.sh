#!/bin/bash
# Checks the App Intents metadata in a built Shotkeeper.app. Shortcuts finds the actions only through the build-time
# Metadata.appintents in the bundle (docs/research/spotlight-shortcuts-ocr.md [AI1] [W23] [W25a]), and saved user
# shortcuts store the identifiers pinned here (docs/design/shortcuts-actions.md §6: never rename). CI's `macos-app`
# job runs it after the Release build; the release workflow's build job (no secrets) runs it on the build it ships.
#
#   scripts/check-app-intents.sh <App.app>
#   scripts/check-app-intents.sh --self-test     # fake bundles; runs anywhere with bash and python3
#
# Layout of Contents/Resources/Metadata.appintents/extract.actionsdata (JSON):
#   - Files: extract.actionsdata and version.json (the probe's CI run 46149736973, 2026-11-28).
#   - actions.<intent type name>: one key per intent (same run). actions.<intent>.parameters[].name: the frozen
#     parameter names (run 46160170106 printed ['text', 'contentType', 'date', 'source', 'limit']).
#     actions.<intent>.openAppWhenRun: true for SearchInShotkeeperIntent (the probe's "OpenProbePanel" had it).
#   - autoShortcuts[]: one entry per App Shortcut with "actionIdentifier", "phraseTemplates"[].key
#     (\(.applicationName) written as ${applicationName}), "shortTitle".key and "systemImageName" (run 46149736973).
#   - enums[].identifier (the AppEnum type name) and enums[].cases[].identifier (the case identifier): from
#     apple-cross-toolchain/rules_applecross tests/appintentsmetadataprocessor/expected/enums_shortcuts_enum_param.json
#     at b2e7ea7ecc73d502b05a089269c3575885774ce0 (PR #228, which says that output is byte-identical to Xcode's),
#     where `enum Color: String, AppEnum { case red, green }` gives {"identifier": "Color", "cases":
#     [{"identifier": "red"}, {"identifier": "green"}]}. Shotkeeper's case names equal their raw values, so either
#     reading of "case identifier" gives the same strings. The check prints what it read, so a CI log shows the real
#     values. Added in the wave 3 final review (2026-11-28).
# Every failing check prints one `::error::` line; the script exits 1 if any failed, 2 on a usage error. Nothing here
# is secret. Runs under macOS's bash 3.2.
set -euo pipefail

EXPECTED_INTENTS="FindScreenshotsIntent SearchInShotkeeperIntent"
EXPECTED_PARAMETERS="FindScreenshotsIntent=text,contentType,date,source,limit SearchInShotkeeperIntent=text"
# The case lists are in declaration order (App/Shotkeeper/Intents/ShortcutsOptions.swift); compared as sets, as the
# order the metadata keeps is not pinned by the source above.
EXPECTED_ENUMS="ScreenshotTypeOption=any,tweet,article,code,chat,receipt,design DateOption=anyTime,today,yesterday,last7Days,last30Days"

usage() {
  echo "usage: scripts/check-app-intents.sh <path/to/App.app>" >&2
  echo "       scripts/check-app-intents.sh --self-test" >&2
  exit 2
}

check() {
  local app="$1" meta
  meta="$app/Contents/Resources/Metadata.appintents"
  if [ ! -d "$meta" ]; then
    echo "::error::$(basename "$app") has no Contents/Resources/Metadata.appintents"
    find "$app" -iname '*appintents*' -print 2>/dev/null || true
    return 1
  fi
  (cd "$meta" && find . -type f -print0 | xargs -0 ls -l)
  if [ ! -f "$meta/extract.actionsdata" ]; then
    echo "::error::Metadata.appintents has no extract.actionsdata"
    return 1
  fi
  # shellcheck disable=SC2086 # EXPECTED_INTENTS is a word list on purpose
  python3 -I - "$meta/extract.actionsdata" "$EXPECTED_PARAMETERS" "$EXPECTED_ENUMS" $EXPECTED_INTENTS <<'PY'
import json, sys
path, frozen, frozen_enums, expected = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4:]
data = json.load(open(path))
actions = data.get("actions") or {}
params = {}
for name in sorted(actions):
    action = actions[name] if isinstance(actions[name], dict) else {}
    params[name] = [p.get("name") for p in action.get("parameters") or [] if isinstance(p, dict)]
    print(f"action {name}: parameters {params[name]}, openAppWhenRun {action.get('openAppWhenRun')}")
missing = [name for name in expected if name not in actions]
if missing:
    print(f"::error::extract.actionsdata does not name {', '.join(missing)}")
    sys.exit(1)
failed = False
for entry in frozen.split():
    name, _, names = entry.partition("=")
    want = names.split(",")
    if params.get(name) != want:
        print(f"::error::{name} parameters are {params.get(name)}, expected {want} (frozen names)")
        failed = True
# Search in Shotkeeper brings the panel forward; Find Screenshots runs in the background.
for name, want in (("SearchInShotkeeperIntent", True), ("FindScreenshotsIntent", False)):
    if actions[name].get("openAppWhenRun") is not want:
        print(f"::error::{name} openAppWhenRun is {actions[name].get('openAppWhenRun')}, expected {want}")
        failed = True
# The AppEnum types and their case identifiers (saved shortcuts store them).
enums = {}
for e in data.get("enums") or []:
    if isinstance(e, dict) and isinstance(e.get("identifier"), str):
        enums[e["identifier"]] = [c.get("identifier") for c in e.get("cases") or [] if isinstance(c, dict)]
for name in sorted(enums):
    print(f"enum {name}: cases {enums[name]}")
for entry in frozen_enums.split():
    name, _, names = entry.partition("=")
    want = names.split(",")
    if name not in enums:
        print(f"::error::extract.actionsdata has no enum {name} (frozen type name); enums are {sorted(enums)}")
        failed = True
    elif sorted(map(str, enums[name])) != sorted(want):
        print(f"::error::{name} cases are {enums[name]}, expected {want} (frozen identifiers)")
        failed = True
# The App Shortcut (docs/design/shortcuts-actions.md §5): exactly one, for SearchInShotkeeperIntent.
shortcuts = [s for s in data.get("autoShortcuts") or [] if isinstance(s, dict)]
print(f"App Shortcut provider: {data.get('autoShortcutProviderMangledName')}")
def key(value):
    return value.get("key") if isinstance(value, dict) else value
for s in shortcuts:
    phrases = [key(p) for p in s.get("phraseTemplates") or []]
    print(f"App Shortcut {s.get('actionIdentifier')}: {phrases}, {key(s.get('shortTitle'))!r}, {s.get('systemImageName')!r}")
want = {
    "actionIdentifier": "SearchInShotkeeperIntent",
    # Sorted: the probe had one phrase, so the order the metadata keeps is not pinned.
    "phrases": sorted(["Search screenshots in ${applicationName}", "Open ${applicationName} search"]),
    "shortTitle": "Search Screenshots",
    "systemImageName": "magnifyingglass",
}
got = [{"actionIdentifier": s.get("actionIdentifier"),
        "phrases": sorted(str(key(p)) for p in s.get("phraseTemplates") or []),
        "shortTitle": key(s.get("shortTitle")),
        "systemImageName": s.get("systemImageName")} for s in shortcuts]
if got != [want]:
    print(f"::error::autoShortcuts is {got}, expected [{want}]")
    failed = True
sys.exit(1 if failed else 0)
PY
}

self_test() {
  local self
  self="$(cd "$(dirname "$0")" && pwd)/$(basename "$0")"
  SELF_TEST_DIR="$(mktemp -d)"  # global: the EXIT trap runs after this function returns
  trap 'rm -rf "$SELF_TEST_DIR"' EXIT
  local tmp="$SELF_TEST_DIR"

  # make_app <name> <python expression that edits `d`, the good metadata>
  make_app() {
    local app="$tmp/$1.app"
    mkdir -p "$app/Contents/Resources/Metadata.appintents"
    echo '{}' > "$app/Contents/Resources/Metadata.appintents/version.json"
    python3 -I - "$app/Contents/Resources/Metadata.appintents/extract.actionsdata" "$2" <<'PY'
import json, sys
def param(n): return {"name": n}
def enum(name, cases): return {"identifier": name, "cases": [{"identifier": c} for c in cases]}
d = {
    "actions": {
        "FindScreenshotsIntent": {"parameters": [param(n) for n in ["text", "contentType", "date", "source", "limit"]],
                                  "openAppWhenRun": False},
        "SearchInShotkeeperIntent": {"parameters": [param("text")], "openAppWhenRun": True},
    },
    "enums": [enum("DateOption", ["anyTime", "today", "yesterday", "last7Days", "last30Days"]),
              enum("ScreenshotTypeOption", ["any", "tweet", "article", "code", "chat", "receipt", "design"])],
    "autoShortcuts": [{"actionIdentifier": "SearchInShotkeeperIntent",
                       "phraseTemplates": [{"key": "Search screenshots in ${applicationName}"},
                                           {"key": "Open ${applicationName} search"}],
                       "shortTitle": {"key": "Search Screenshots"}, "systemImageName": "magnifyingglass"}],
}
exec(sys.argv[2])
json.dump(d, open(sys.argv[1], "w"))
PY
    echo "$app"
  }

  expect() {  # expect <pass|fail> <label> <app>
    local out status=0
    out="$("$self" "$3" 2>&1)" || status=$?
    if { [ "$1" = pass ] && [ "$status" -ne 0 ]; } || { [ "$1" = fail ] && [ "$status" -ne 1 ]; }; then
      echo "check-app-intents self-test: $2: expected $1, exit $status"
      printf '%s\n' "$out"
      exit 1
    fi
  }

  expect pass "good metadata" "$(make_app good "pass")"
  expect pass "enum cases in another order" "$(make_app reordered "d['enums'][1]['cases'].reverse()")"
  expect fail "an intent missing" "$(make_app no-search "del d['actions']['SearchInShotkeeperIntent']")"
  expect fail "a parameter renamed" \
    "$(make_app param "d['actions']['FindScreenshotsIntent']['parameters'][1]['name'] = 'type'")"
  expect fail "openAppWhenRun off" "$(make_app open "d['actions']['SearchInShotkeeperIntent']['openAppWhenRun'] = False")"
  expect fail "an enum renamed" "$(make_app enum-name "d['enums'][1]['identifier'] = 'ContentTypeOption'")"
  expect fail "no enums" "$(make_app no-enums "del d['enums']")"
  expect fail "a case renamed" "$(make_app case "d['enums'][0]['cases'][3]['identifier'] = 'lastWeek'")"
  expect fail "a case added" "$(make_app case-added "d['enums'][1]['cases'].append({'identifier': 'meme'})")"
  expect fail "a case duplicated" "$(make_app case-dup "d['enums'][1]['cases'][6]['identifier'] = 'any'")"
  expect fail "a second App Shortcut" "$(make_app shortcuts "d['autoShortcuts'].append(dict(d['autoShortcuts'][0]))")"
  local bare="$tmp/bare.app"
  mkdir -p "$bare/Contents/Resources"
  expect fail "no Metadata.appintents" "$bare"
  echo "check-app-intents self-test: ok"
}

if [ "${1:-}" = "--self-test" ]; then
  [ "$#" -eq 1 ] || usage
  self_test
  exit 0
fi
[ "$#" -eq 1 ] || usage
check "$1"
