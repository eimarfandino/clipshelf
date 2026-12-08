#!/bin/bash
# Checks tools/next-version.sh on a throwaway repo. Prints PASS or FAIL per case; exit 0 when all pass.
set -uo pipefail
script="$(cd "$(dirname "$0")" && pwd)/next-version.sh"
repo=$(mktemp -d)
trap 'rm -rf "$repo"' EXIT
cd "$repo"
git init -q
git config user.email t@example.com
git config user.name test
git config commit.gpgsign false

fail=0
check() { # name expected
  local got
  got=$("$script")
  if [[ $got == "$2" ]]; then echo "PASS $1"; else echo "FAIL $1: wanted '$2', got '$got'"; fail=1; fi
}
commit() { git commit -q --allow-empty -m "$1"; }

commit "Menu bar app"                  ; check "first release, no tag yet"           "0.1.0"
git tag v0.1.0
check "nothing new since the tag"                                                      ""
commit "docs: explain sync"            ; check "docs alone: no release"               ""
commit "chore: tidy"                   ; check "chore alone: no release"              ""
commit "fix: crash on empty clip"      ; check "fix: patch"                           "0.1.1"
commit "feat(menu): pin from menu"     ; check "feat beats fix: minor"                "0.2.0"
commit "perf: faster thumbnails"       ; check "feat still wins over perf"            "0.2.0"
git tag v0.2.0
commit "perf: faster thumbnails"       ; check "perf: patch"                          "0.2.1"
commit "refactor!: new store format"   ; check "bang: major"                          "1.0.0"
git tag v1.0.0
git commit -q --allow-empty -m "feat: rename settings" -m "BREAKING CHANGE: old preferences are ignored"
check "BREAKING CHANGE in body: major"                                                 "2.0.0"
git tag v2.0.0
commit "Fix: capitalised is not conventional"
check "non-conventional commit: no release"                                            ""

commit "feat: screenshot shortcut"
commit "fix: sync loop"
notes=$("$script" --notes)
[[ $notes == *"### New"*"Screenshot shortcut"* && $notes == *"### Fixed"*"Sync loop"* ]] \
  && echo "PASS notes group by type" || { echo "FAIL notes: $notes"; fail=1; }

exit $fail
