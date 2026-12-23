#!/usr/bin/env bash
# Contract tests for lib/theme-sections.sh.
set -uo pipefail
script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=lib/theme-sections.sh
source "$script_dir/lib/theme-sections.sh"
test_root=$(mktemp -d "${TMPDIR:-/tmp}/theme-sections.XXXXXX")
trap '[[ "$test_root" == */theme-sections.* ]] && rm -rf -- "$test_root"' EXIT
export TMPDIR="$test_root"
fail() { echo "FAIL: $*" >&2; exit 1; }

changed=1 skipped=("before") reload=("keep")

# Each waits for the other's marker, so both succeed only when they overlap.
await() { local n; for (( n = 0; n < 100; n++ )); do [[ -e "$1" ]] && return 0; sleep 0.05; done; return 1; }
first() {
  : >"$test_root/first"
  await "$test_root/second" || { skipped+=("not concurrent"); return; }
  sleep 0.2
  echo "first out"; reload+=("$1"); ((changed++))
}
second() {
  : >"$test_root/second"
  await "$test_root/first" || skipped+=("not concurrent")
  echo "second out"; skipped+=("it's \"odd\" \$HOME" $'two\nlines')
}
crash() { echo "partial"; exit 3; }

theme_section_start first "a  b"
theme_section_start second
theme_section_start crash
theme_sections_finish >"$test_root/out"

[[ "$(<"$test_root/out")" == $'first out\nsecond out\npartial' ]] \
  || fail "output lost or out of order: $(<"$test_root/out")"
(( changed == 2 )) || fail "changed is $changed, want 2"
[[ "${reload[*]}" == "keep a  b" && ${#reload[@]} -eq 2 ]] || fail "reload not merged: ${reload[*]}"
(( ${#skipped[@]} == 4 )) || fail "skipped has ${#skipped[@]} entries: ${skipped[*]}"
[[ "${skipped[1]}" == "it's \"odd\" \$HOME" && "${skipped[2]}" == $'two\nlines' ]] \
  || fail "skipped text altered: ${skipped[*]}"
[[ "${skipped[3]}" == crash* ]] || fail "crashed section not reported"
compgen -G "$test_root/set-theme-sections.*" >/dev/null && fail "temporary files left behind"

# Nothing started, and reuse after a finish.
theme_sections_finish || true
(( changed == 2 && ${#skipped[@]} == 4 )) || fail "empty finish changed results"

# Without a temporary directory the section still runs.
inline() { ((changed++)); }
TMPDIR=/nonexistent theme_section_start inline 2>/dev/null
theme_sections_finish || true
(( changed == 3 )) || fail "section lost without a temporary directory"
echo "Theme section tests passed"
