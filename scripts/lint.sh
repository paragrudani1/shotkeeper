#!/usr/bin/env bash
# Mechanical rules from AGENTS.md and CODING_STANDARDS.md. CI runs this in linux-core and macos-app; run it locally too:
#   scripts/lint.sh               # check the repository; prints file:line per violation, exits 1 if any
#   scripts/lint.sh --self-test   # check that each rule catches a planted violation
#
# Rules (Swift sources only; tests only where a rule says so; lines that are only a comment are ignored):
#   core-imports  Sources/ShotkeeperCore imports only Foundation, FoundationNetworking, Dispatch, Darwin, Glibc,
#                 SQLite3 and CSQLite: no AppKit, SwiftUI, ImageIO, Security, CoreServices (core builds on Linux),
#                 and no AppIntents or CoreSpotlight (Shortcuts and Spotlight code lives in the app; spec
#                 docs/specs/shortcuts-spotlight-2026-11.md, "Where code lives").
#   file-op       FileManager removeItem/moveItem/replaceItem and POSIX unlink/unlinkat/rmdir/rename/renameat/
#                 renamex_np and module-qualified remove (`Darwin.remove(`) only in FileOrganizer, NoReplaceRename and
#                 UndoLog: user files are never deleted; moved to the Trash only by FileOrganizer.trash after the user
#                 confirmed (CODING_STANDARDS #1). A line that deletes or moves the app's own files (logs, PID file,
#                 downloaded model) says so with `// lint-allow: file-op (<why>)`.
#   trash         FileManager trashItem and NSWorkspace recycle only in Sources/ShotkeeperCore/Files/FileOrganizer.swift
#                 (the primitive behind FileOrganizer.trash; CODING_STANDARDS #1). Checks Sources, App and Tests, tests
#                 included. No allow marker: there is no "our own files" case for the Trash.
#   analyze       `.analyze(` (sending an image to a model) only in ScreenshotProcessor, after UploadConsent.decide
#                 (CODING_STANDARDS #2). Other callers that never send a user file mark the line with
#                 `// lint-allow: analyze (<why>)`.
#   deep-sign     (shell scripts in scripts/ and workflows in .github/workflows/, not Swift) a line that runs codesign
#                 with the deep option must be a `--verify` call: signing is inside-out, one item at a time
#                 (scripts/sign-app.sh; Sparkle "Sandboxing" > "Code Signing", Apple "Creating distribution-signed
#                 code for macOS"). Lines that are only a `#` comment are ignored; no allow marker.
#                 Also (build settings) an `OTHER_CODE_SIGN_FLAGS` line with the deep option in App/project.yml or in
#                 any `*.xcconfig` (outside .git, .build, build, DerivedData): Sparkle's "Sandboxing" page names that
#                 setting. Lines that are only a `#` or `//` comment are ignored.
#   sparkle-import  `import Sparkle` (any form: attributes, access level, `import class Sparkle.X`, after a `;`)
#                 only in App/Shotkeeper/Coordinator/UpdateChecks.swift, the one file that talks to Sparkle
#                 (auto-update spec, "Dependency"). Checks Sources, App and Tests, tests included. No allow marker.
#   test-await-loop  (Tests/ only) `for await`, `for try await` and `makeAsyncIterator(` only in
#                 Tests/ShotkeeperCoreTests/TestSupport.swift: read a stream with `collectOrFail`, which fails after a
#                 time limit. A bare loop whose expected element never comes hangs the whole run (PR 45, 2026-11-28).
#                 A sequence that is sure to finish may say so with `// lint-allow: test-await-loop (<why>)`.
#
# Allow markers must be the trailing comment of the line and give a non-empty reason in parentheses:
#   `// lint-allow: <rule> (<why>)`. A marker inside a string literal or without a reason does not count.
#
# Known blind spots (grep, not a parser): a line that starts with a comment is skipped entirely, so code after a
# closing `*/` on a `/* ... */ code` line is not checked; method references without a call
# (`let op = FileManager.default.trashItem`) are not caught; a call split so the name and `(` are on different
# lines is not caught (the trash rule is the exception: it matches the bare words on every line, comments included); test-await-loop does not see `.next()` on an iterator made outside Tests/. deep-sign sees
# one line at a time: a codesign call continued with `\` onto the next line, or codesign reached through a variable,
# is not caught; a line that holds both a deep signing call and a `--verify`
# call (`codesign --deep -s - A && codesign --verify A`) passes; scripts outside scripts/*.sh (subfolders, no `.sh`)
# are not checked; an `OTHER_CODE_SIGN_FLAGS` value on a later line (a YAML list under the key) is not caught.
#
# Needs GNU or BSD grep: busybox grep has no `--include`, so the self-test fails there (checked 2026-11-28 with
# BusyBox v1.38). CI runs it on Ubuntu (bash 5, GNU) and in macos-app under /bin/bash 3.2 with BSD grep/sed.
set -euo pipefail

ROOT="${LINT_ROOT:-$(cd "$(dirname "$0")/.." && pwd)}"

if [ "${1:-}" = "--self-test" ]; then
  tmp="$(mktemp -d)"
  trap 'rm -rf "$tmp"' EXIT
  mkdir -p "$tmp/Sources/ShotkeeperCore/Files" "$tmp/Sources/ShotkeeperCore/Pipeline" "$tmp/App/Shotkeeper"
  cat > "$tmp/Sources/ShotkeeperCore/Files/FileOrganizer.swift" <<'EOF'
import Foundation
#if canImport(Glibc)
import Glibc
#endif
func move() { try? FileManager.default.moveItem(at: a, to: b) }
func trash() throws { try FileManager.default.trashItem(at: u, resultingItemURL: &r) }
EOF
  cat > "$tmp/Sources/ShotkeeperCore/Pipeline/ScreenshotProcessor.swift" <<'EOF'
@preconcurrency import Foundation
internal import Dispatch
func run() async throws { _ = try await analyzer.analyze(payload, context: context) }
EOF
  cat > "$tmp/App/Shotkeeper/Allowed.swift" <<'EOF'
public import AppKit
func clean() { try? FileManager.default.removeItem(at: log) } // lint-allow: file-op (our own log)
// try FileManager.default.removeItem(at: userFile) is only a comment here
func test() async throws { _ = try await analyzer.analyze(image, context: c) } // lint-allow: analyze (generated image)
EOF
  mkdir -p "$tmp/App/Shotkeeper/Coordinator"
  cat > "$tmp/App/Shotkeeper/Coordinator/UpdateChecks.swift" <<'EOF'
import AppKit
import Sparkle
EOF
  cat > "$tmp/App/Shotkeeper/NotSparkle.swift" <<'EOF'
import SparkleLike
// import Sparkle is only a comment here
EOF
  mkdir -p "$tmp/Tests/ShotkeeperCoreTests"
  cat > "$tmp/Tests/ShotkeeperCoreTests/TestSupport.swift" <<'EOF'
func collectOrFail() async { for await element in stream { _ = element } }
EOF
  cat > "$tmp/Tests/ShotkeeperCoreTests/FineTests.swift" <<'EOF'
func wait() async { _ = await collectOrFail(changes, "a change") { $0.count == 1 } }
// for await change in changes { } is only a comment here
func finite() async { for await n in numbers { _ = n } } // lint-allow: test-await-loop (finishes after three)
let forward = 1; for item in await list() { _ = item }
EOF
  if ! LINT_ROOT="$tmp" "$0" >/dev/null; then
    echo "self-test: a clean tree failed"; LINT_ROOT="$tmp" "$0" || true; exit 1
  fi
  cat > "$tmp/Sources/ShotkeeperCore/Bad.swift" <<'EOF'
import AppKit
@preconcurrency import Security
import struct SwiftUI.Color
public import AppKit
package import SwiftUI
internal import CoreGraphics
import Foundation; import Security
import AppIntents
@preconcurrency import CoreSpotlight
func trash() { try? FileManager.default.trashItem(at: u, resultingItemURL: nil) }
func send() async throws { _ = try await analyzer.analyze(p, context: c) }
EOF
  cat > "$tmp/App/Shotkeeper/Bad.swift" <<'EOF'
func delete() { try? fm.removeItem(at: url) }
func gone() { _ = unlink(path) }
func recycle() { NSWorkspace.shared.recycle([url]) { _, _ in } }
func gone2() { _ = unlinkat(fd, path, 0) }
func gone3() { _ = rmdir(path) }
func gone4() { _ = Darwin.remove(path) }
func gone5() { _ = Glibc.remove(path) }
func gone6() { _ = Foundation.remove(path) }
func spaced() { try? fm.removeItem (at: url) }
func noReason() { try? fm.removeItem(at: url) } // lint-allow: file-op
func emptyReason() { try? fm.removeItem(at: url) } // lint-allow: file-op ()
func inString() { log("// lint-allow: file-op (x)"); try? fm.removeItem(at: url) }
func notTrailing() { try? fm.removeItem(at: url) /* lint-allow: file-op (x) */ ; f() }
func ask() async throws { _ = try await analyzer.analyze(p, context: c) } // lint-allow: analyze
func marked() { try? fm.trashItem(at: u, resultingItemURL: nil) } // lint-allow: trash (x)
func marked2() { NSWorkspace.shared.recycle([u]) } // lint-allow: file-op (our own file)
EOF
  cat > "$tmp/Sources/ShotkeeperCore/Files/UndoLog.swift" <<'EOF'
func revert() { try? FileManager.default.trashItem(at: u, resultingItemURL: nil) }
EOF
  cat > "$tmp/Sources/ShotkeeperCore/Files/NoReplaceRename.swift" <<'EOF'
func rename() { try? FileManager.default.trashItem (at: u, resultingItemURL: nil) }
EOF
  cat > "$tmp/Tests/ShotkeeperCoreTests/TrashTests.swift" <<'EOF'
func realTrash() { try? FileManager.default.trashItem(at: u, resultingItemURL: nil) }
EOF
  cat > "$tmp/App/Shotkeeper/Sneaky.swift" <<'EOF'
func split() { try? FileManager.default.trashItem
    (at: u, resultingItemURL: nil) }
let reference = FileManager.default.trashItem
func ws() { _ = NSWorkspace.shared.recycle }
func tick() { try? fm.`trashItem`(at: u, resultingItemURL: nil) }
/* x */ func comment() { try? fm.trashItem(at: u, resultingItemURL: nil) }
func folder() { _ = try? fm.url(for: .trashDirectory, in: .userDomainMask, appropriateFor: nil, create: false) }
EOF
  mkdir -p "$tmp/App/ShotkeeperAppTests" "$tmp/Sources/shotkeeper-cli"
  cat > "$tmp/App/Shotkeeper/Sparkle.swift" <<'EOF'
import Sparkle
@preconcurrency import Sparkle
import class Sparkle.SPUStandardUpdaterController
import Foundation; import Sparkle
EOF
  cat > "$tmp/App/ShotkeeperAppTests/UpdateTests.swift" <<'EOF'
@testable import Sparkle
EOF
  cat > "$tmp/Sources/shotkeeper-cli/main.swift" <<'EOF'
internal import Sparkle
EOF
  cat > "$tmp/App/Shotkeeper/NotFileOps.swift" <<'EOF'
func fine() { items.remove(at: 0); _ = list.removeAll(); set.remove(x) }
EOF
  # deep-sign: built from pieces so this file itself holds no deep signing line.
  deep="--""deep"
  mkdir -p "$tmp/scripts" "$tmp/.github/workflows"
  cat > "$tmp/scripts/sign.sh" <<EOF
codesign --force $deep --sign - App.app
  codesign -f -s "\$ID" $deep x
codesign --verify $deep --strict --verbose=2 App.app
# codesign --force $deep --sign - is only a comment here
EOF
  cat > "$tmp/.github/workflows/ci.yml" <<EOF
      - run: codesign $deep -s - build/App.app
      - run: codesign --verify $deep --strict build/App.app
EOF
  mkdir -p "$tmp/App/Config"
  cat > "$tmp/App/project.yml" <<EOF
    OTHER_CODE_SIGN_FLAGS: "--timestamp $deep"
    OTHER_CODE_SIGN_FLAGS: "--timestamp"
    # OTHER_CODE_SIGN_FLAGS: "$deep" is only a comment here
EOF
  cat > "$tmp/App/Config/Release.xcconfig" <<EOF
OTHER_CODE_SIGN_FLAGS[config=Release] = \$(inherited) $deep
// OTHER_CODE_SIGN_FLAGS = $deep is only a comment here
OTHER_CODE_SIGN_FLAGS = ${deep}-not-an-option
EOF
  cat > "$tmp/Tests/ShotkeeperCoreTests/HangTests.swift" <<'EOF'
func hang() async { for await change in changes { _ = change } }
func hang2() async throws { for try await line in lines { _ = line } }
func hang3() async { var it = changes.makeAsyncIterator(); _ = await it.next() }
func hang4() async { for  await _ in changes {} } // lint-allow: test-await-loop
EOF
  output="$(LINT_ROOT="$tmp" "$0" 2>&1 || true)"
  # core: 9 imports (AppKit, Security, SwiftUI.Color, public AppKit, package SwiftUI, internal CoreGraphics,
  # `; import Security`, AppIntents, CoreSpotlight) + analyze = 10; app: removeItem + unlink + unlinkat + rmdir +
  # 3 qualified remove + spaced removeItem + 4 bad file-op markers + 1 bad analyze marker = 13;
  # trash: trashItem in core Bad.swift + recycle in the app + trashItem with a trash marker + recycle with a file-op
  # marker + UndoLog + NoReplaceRename + a test = 7, plus Sneaky.swift: a split call, a method reference,
  # recycle without a call, a backticked name, code after a leading /* */, .trashDirectory = 13;
  # deep-sign: 2 in scripts/sign.sh + 1 in the workflow + 1 in App/project.yml + 1 in the xcconfig = 5;
  # sparkle-import: 4 in App/Shotkeeper/Sparkle.swift + 1 in a test + 1 in the CLI = 6;
  # test-await-loop: for await + for try await + makeAsyncIterator + 1 marker without a reason = 4
  expected=51
  found="$(printf '%s\n' "$output" | grep -c '^  ' || true)"
  if [ "$found" != "$expected" ]; then
    echo "self-test: expected $expected violations, got $found:"; printf '%s\n' "$output"; exit 1
  fi
  echo "lint self-test: ok"
  exit 0
fi

cd "$ROOT"
failures=0

# Lines of Swift code under the given paths matching the extended regex, as "file:line:text". Lines whose code
# starts with a comment are dropped.
code_matches() {
  local pattern="$1"; shift
  local existing=()
  for path in "$@"; do [ -e "$path" ] && existing+=("$path"); done
  [ ${#existing[@]} -eq 0 ] && return 0
  grep -rnE --include='*.swift' -- "$pattern" "${existing[@]}" \
    | grep -vE '^[^:]+:[0-9]+:[[:space:]]*(//|/\*|\*)' || true
}

# Extended regex for a valid allow marker: the line's trailing `//` comment, with a non-empty reason in parentheses.
allow_marker() {
  printf '%s' "//[[:space:]]*lint-allow:[[:space:]]*$1[[:space:]]+\\([[:space:]]*[^)[:space:]][^)]*\\)[[:space:]]*\$"
}

report() {
  local rule="$1" message="$2" hits="$3"
  [ -z "$hits" ] && return 0
  echo "lint [$rule] $message"
  printf '%s\n' "$hits" | sed 's/^/  /'
  failures=$((failures + $(printf '%s\n' "$hits" | wc -l)))
}

# core-imports
# Optional attributes and Swift 6 access level before `import`, at the start of the line or after a `;`.
import_regex='(^|;)[[:space:]]*(@[A-Za-z_]+[[:space:]]+)*((public|package|internal|fileprivate|private)[[:space:]]+)?(@[A-Za-z_]+[[:space:]]+)*import[[:space:]]+'
allowed_imports=" Foundation FoundationNetworking Dispatch Darwin Glibc SQLite3 CSQLite "
bad_imports=""
while IFS= read -r hit; do
  [ -z "$hit" ] && continue
  code="${hit#*:*:}"
  # Every `;`-separated statement on the line that is an import (trailing `//` comment dropped first).
  modules="$(printf '%s\n' "${code%%//*}" | tr ';' '\n' | grep -E "$import_regex" \
    | sed -E "s/$import_regex"'((struct|class|enum|protocol|typealias|func|var|let)[[:space:]]+)?([A-Za-z_][A-Za-z0-9_]*).*/\8/' || true)"
  for module in $modules; do
    case "$allowed_imports" in
      *" $module "*) ;;
      *) bad_imports+="$hit"$'\n'; break ;;
    esac
  done
done < <(code_matches "$import_regex" Sources/ShotkeeperCore)
report core-imports "ShotkeeperCore must build on Linux: Foundation-only imports, no AppIntents/CoreSpotlight (AGENTS.md)" "${bad_imports%$'\n'}"

# file-op
file_op_homes='^Sources/ShotkeeperCore/Files/(FileOrganizer|NoReplaceRename|UndoLog)\.swift:'
hits="$(code_matches '(^|[^A-Za-z0-9_])((removeItem|moveItem|replaceItem(At)?|unlink|unlinkat|rmdir|renamex_np|renameat2?)|(Darwin|Glibc|Foundation)\.(rename|remove))[[:space:]]*\(' \
  Sources App/Shotkeeper \
  | grep -vE "$file_op_homes" | grep -vE "$(allow_marker file-op)" || true)"
report file-op "user files move only through FileOrganizer/UndoLog and are never deleted; moved to the Trash only by FileOrganizer.trash after the user confirmed (CODING_STANDARDS #1)" "$hits"

# trash: the bare words, not only calls, and comment lines too (no code_matches), so a split call, a method
# reference (`let f = fm.trashItem`), `NSWorkspace.recycle` without a call, a backticked name, code after a leading
# `/* */` and a hand-made path into the Trash folder (`.trashDirectory` + a move) are all caught (review of PR 49).
trash_dirs=(); for p in Sources App Tests; do [ -e "$p" ] && trash_dirs+=("$p"); done
hits="$(grep -rnE --include='*.swift' -- '(^|[^A-Za-z0-9_])`?(trashItem|recycle|trashDirectory)`?([^A-Za-z0-9_]|$)' \
  "${trash_dirs[@]}" | grep -vE '^Sources/ShotkeeperCore/Files/FileOrganizer\.swift:' || true)"
report trash "only FileOrganizer.trash puts a user file in the Trash, after the user confirmed; no lint-allow (CODING_STANDARDS #1)" "$hits"

# analyze
hits="$(code_matches '\.analyze\(' Sources App/Shotkeeper \
  | grep -vE '^Sources/ShotkeeperCore/Pipeline/ScreenshotProcessor\.swift:' | grep -vE "$(allow_marker analyze)" || true)"
report analyze "images go to a model only from ScreenshotProcessor, after UploadConsent.decide (CODING_STANDARDS #2)" "$hits"

# deep-sign
deep_files=()
for f in scripts/*.sh .github/workflows/*.yml .github/workflows/*.yaml; do [ -f "$f" ] && deep_files+=("$f"); done
deep_option='--''deep([^A-Za-z0-9_-]|$)' # split so this file holds no deep signing line
hits=""
if [ ${#deep_files[@]} -gt 0 ]; then
  hits="$(grep -nE -- 'codesign' "${deep_files[@]}" /dev/null | grep -E -- "$deep_option" \
    | grep -vE -- '--verify([^A-Za-z0-9_-]|$)' | grep -vE '^[^:]+:[0-9]+:[[:space:]]*#' || true)"
fi
report deep-sign "never sign with the deep option; sign inside-out with scripts/sign-app.sh (verifying may use it)" "$hits"

# sparkle-import
sparkle_home='^App/Shotkeeper/Coordinator/UpdateChecks\.swift:'
sparkle_regex="${import_regex}((struct|class|enum|protocol|typealias|func|var|let)[[:space:]]+)?Sparkle([^A-Za-z0-9_]|\$)"
hits="$(code_matches "$sparkle_regex" Sources App Tests | grep -vE "$sparkle_home" || true)"
report sparkle-import "Sparkle is imported only in App/Shotkeeper/Coordinator/UpdateChecks.swift (auto-update spec, Dependency)" "$hits"

# test-await-loop
hits="$(code_matches '(^|[^A-Za-z0-9_])(for[[:space:]]+(try[[:space:]]+)?await([^A-Za-z0-9_]|$)|makeAsyncIterator[[:space:]]*\()' Tests \
  | grep -vE '^Tests/ShotkeeperCoreTests/TestSupport\.swift:' | grep -vE "$(allow_marker test-await-loop)" || true)"
report test-await-loop "tests read async streams only through collectOrFail, which fails after a time limit (TestSupport.swift)" "$hits"

flag_files=()
[ -f App/project.yml ] && flag_files+=("App/project.yml")
while IFS= read -r f; do flag_files+=("${f#./}"); done < <(find . \( -name .git -o -name .build -o -name build \
  -o -name DerivedData \) -prune -o -type f -name '*.xcconfig' -print | sort)
hits=""
if [ ${#flag_files[@]} -gt 0 ]; then
  hits="$(grep -nE -- 'OTHER_CODE_SIGN_FLAGS' "${flag_files[@]}" /dev/null | grep -E -- "$deep_option" \
    | grep -vE '^[^:]+:[0-9]+:[[:space:]]*(#|//)' || true)"
fi
report deep-sign "OTHER_CODE_SIGN_FLAGS must not hold the deep option (Xcode would sign with it)" "$hits"

if [ "$failures" -gt 0 ]; then
  echo "lint: $failures violation(s). Rules and allow markers: scripts/lint.sh header."
  exit 1
fi
echo "lint: ok"
