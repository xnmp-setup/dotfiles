#!/usr/bin/env bash

set -euo pipefail

test_root=$(mktemp -d "${TMPDIR:-/tmp}/hue-theme.XXXXXX")
cleanup() {
  [[ "$test_root" == */hue-theme.* ]] && rm -rf -- "$test_root"
}
trap cleanup EXIT

script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=lib/theme-colors.sh
source "$script_dir/lib/theme-colors.sh"
# shellcheck source=lib/hue-theme.sh
source "$script_dir/lib/hue-theme.sh"

fail() {
  echo "FAIL: $*" >&2
  exit 1
}

palette="$test_root/palette.css"
cat >"$palette" <<'CSS'
:root {
  --background-solid: #1e2326;
  --accent: #A7C080;
  --accent-light: #b8cf98;
}
CSS

# Stores lowercase 6-digit hex of --accent atomically in a new directory.
target="$test_root/state/hue-lighting/colour"
hue_write_theme_colour "$palette" "$target" || fail "write failed: $hue_theme_error"
[[ "$(cat "$target")" == "a7c080" ]] || fail "stored colour: $(cat "$target")"
[[ $(find "$test_root/state/hue-lighting" -type f | wc -l) -eq 1 ]] \
  || fail "temporary file left behind"

# Shorthand 3-digit hex is expanded.
cat >"$test_root/short.css" <<'CSS'
:root { --accent: #F80; }
CSS
hue_write_theme_colour "$test_root/short.css" "$target" || fail "short write failed"
[[ "$(cat "$target")" == "ff8800" ]] || fail "short hex stored as: $(cat "$target")"

# Failures name the problem and leave previous stored colour intact.
if hue_write_theme_colour "$test_root/missing.css" "$target"; then
  fail "missing palette accepted"
fi
[[ "$hue_theme_error" == "palette not found:"* ]] || fail "error: $hue_theme_error"
sed '/--accent:/d' "$palette" >"$test_root/no-accent.css"
if hue_write_theme_colour "$test_root/no-accent.css" "$target"; then
  fail "palette without accent accepted"
fi
[[ "$hue_theme_error" == *"accent"* ]] || fail "error: $hue_theme_error"
[[ "$(cat "$target")" == "ff8800" ]] || fail "failed write clobbered stored colour"

# Default location follows XDG_STATE_HOME.
[[ "$(XDG_STATE_HOME=/x hue_colour_file)" == "/x/hue-lighting/colour" ]] \
  || fail "colour file ignores XDG_STATE_HOME"

# Stub hue binary tests: dark ok, light off, absent (3), and auth (5).
stub="$test_root/hue-stub"
cat >"$stub" <<'STUB'
#!/usr/bin/env bash
case "${STUB_MODE:-ok}" in
  ok)
    [[ "$1" == "theme" && "$2" == "a7c080" && "$3" == "--mode" && "$4" == "dark" ]] || { echo "bad args: $*" >&2; exit 9; }
    echo "Hue Play 1, Hue Play 2"
    exit 0
    ;;
  light)
    [[ "$1" == "theme" && "$2" == "--mode" && "$3" == "light" ]] || { echo "bad args: $*" >&2; exit 9; }
    echo "Hue Play 1, Hue Play 2"
    exit 0
    ;;
  absent)
    echo "hue: no Hue light bars found on bridge" >&2
    exit 3
    ;;
  auth)
    echo "hue: Hue Bridge rejected credentials (HTTP 403)" >&2
    exit 5
    ;;
esac
STUB
chmod +x "$stub"

HUE_BIN="$stub" STUB_MODE=ok hue_apply_theme_colour "a7c080" dark || fail "ok apply failed: $hue_theme_error"
[[ "$hue_theme_targets" == "Hue Play 1, Hue Play 2" ]] || fail "targets: $hue_theme_targets"

HUE_BIN="$stub" STUB_MODE=light hue_apply_theme_colour "" light || fail "light apply failed: $hue_theme_error"
[[ "$hue_theme_targets" == "Hue Play 1, Hue Play 2" ]] || fail "light targets: $hue_theme_targets"

rc=0; HUE_BIN="$stub" STUB_MODE=absent hue_apply_theme_colour "a7c080" || rc=$?
[[ "$rc" -eq 3 ]] || fail "absent exit: $rc"

rc=0; HUE_BIN="$stub" STUB_MODE=auth hue_apply_theme_colour "a7c080" || rc=$?
[[ "$rc" -eq 5 ]] || fail "auth exit: $rc"
[[ "$hue_theme_error" == *"403"* ]] || fail "auth error: $hue_theme_error"

# Missing HUE_BIN returns 3 (quiet skip).
rc=0; HUE_BIN="$test_root/does-not-exist" hue_apply_theme_colour "a7c080" || rc=$?
[[ "$rc" -eq 3 ]] || fail "missing bin exit: $rc"

# Malformed colour rejected before invoking hue.
rc=0; HUE_BIN="$stub" hue_apply_theme_colour "not-hex" || rc=$?
[[ "$rc" -eq 1 ]] || fail "malformed colour exit: $rc"

echo "PASS hue-theme"
