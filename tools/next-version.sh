#!/bin/bash
# Works out the next release version from Conventional Commits.
#
#   tools/next-version.sh           print the next version (1.4.0), or nothing when no release is due
#   tools/next-version.sh --notes   print release notes for the commits since the last v* tag
#
# Rules, from the commits since the latest v<major>.<minor>.<patch> tag:
#   breaking change  ("feat!:" or "BREAKING CHANGE:" in the body)  -> major
#   feat:                                                           -> minor
#   fix: or perf:                                                   -> patch
#   anything else (docs, chore, ci, refactor, test, style, build)   -> no release
# With no tag yet, the first release is 0.1.0.
set -euo pipefail

mode=${1:-version}
tag=$(git describe --tags --abbrev=0 --match 'v[0-9]*.[0-9]*.[0-9]*' 2>/dev/null || true)
range=${tag:+$tag..}HEAD

subjects=$(git log --no-merges --format='%s' "$range")
bodies=$(git log --no-merges --format='%b' "$range")

bang_re='^[a-z]+(\([^)]*\))?!: '
type_of() { sed -nE 's/^([a-z]+)(\([^)]*\))?(!)?: .*/\1/p' <<<"$1"; }

if [[ $mode == --notes ]]; then
  declare -a breaking=() feats=() fixes=() perfs=() other=()
  while IFS= read -r s; do
    [[ -n $s ]] || continue
    t=$(type_of "$s")
    text=$(sed -E 's/^[a-z]+(\([^)]*\))?!?: //' <<<"$s")
    text="$(tr '[:lower:]' '[:upper:]' <<<"${text:0:1}")${text:1}"
    if [[ $s =~ $bang_re ]]; then breaking+=("$text"); fi
    case $t in
      feat) feats+=("$text") ;;
      fix) fixes+=("$text") ;;
      perf) perfs+=("$text") ;;
      docs|chore|ci|refactor|test|style|build) ;;
      *) [[ -z $t ]] && other+=("$s") ;;
    esac
  done <<<"$subjects"
  section() { local title=$1; shift; (($#)) || return 0; printf '### %s\n\n' "$title"; printf -- '- %s\n' "$@"; printf '\n'; }
  ((${#breaking[@]})) && section "Breaking changes" "${breaking[@]}"
  ((${#feats[@]})) && section "New" "${feats[@]}"
  ((${#fixes[@]})) && section "Fixed" "${fixes[@]}"
  ((${#perfs[@]})) && section "Faster" "${perfs[@]}"
  ((${#other[@]})) && section "Changes" "${other[@]}"
  exit 0
fi

# First release: nothing to compare with, so start at 0.1.0.
if [[ -z $tag ]]; then
  [[ -n $subjects ]] && echo "0.1.0"
  exit 0
fi

bump=""
if grep -qE '^[a-z]+(\([^)]*\))?!: ' <<<"$subjects" || grep -qE '^BREAKING[ -]CHANGE:' <<<"$bodies"; then
  bump=major
elif grep -qE '^feat(\([^)]*\))?: ' <<<"$subjects"; then
  bump=minor
elif grep -qE '^(fix|perf)(\([^)]*\))?: ' <<<"$subjects"; then
  bump=patch
fi
[[ -n $bump ]] || exit 0

IFS=. read -r major minor patch <<<"${tag#v}"
case $bump in
  major) echo "$((major + 1)).0.0" ;;
  minor) echo "$major.$((minor + 1)).0" ;;
  patch) echo "$major.$minor.$((patch + 1))" ;;
esac
