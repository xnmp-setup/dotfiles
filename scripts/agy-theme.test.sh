#!/usr/bin/env bash
# Contract tests for lib/agy-theme.sh: set-theme switches agy's colorScheme
# to the theme mode, keeps every other setting and the file's permissions,
# and never replaces a settings file it cannot parse.

set -euo pipefail

test_root=$(mktemp -d "${TMPDIR:-/tmp}/agy-theme.XXXXXX")
cleanup() {
  [[ "$test_root" == */agy-theme.* ]] && rm -rf -- "$test_root"
}
trap cleanup EXIT

script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=lib/agy-theme.sh
source "$script_dir/lib/agy-theme.sh"

fail() {
  echo "FAIL: $*" >&2
  exit 1
}

json_eq() {
  python3 -I -c '
import json, sys
got, want = json.load(open(sys.argv[1])), json.loads(sys.argv[2])
sys.exit(0 if got == want else f"{got!r} != {want!r}")
' "$1" "$2"
}

perms() { stat -c '%a' -- "$1" 2>/dev/null || stat -f '%Lp' -- "$1"; }

# --- existing settings: only colorScheme changes ---
s="$test_root/a/settings.json"
mkdir -p "$test_root/a"
printf '%s\n' '{"colorScheme": "tokyo night", "trustedWorkspaces": ["/x", "/ü"], "statusLine": {"command": "s"}}' >"$s"
chmod 600 "$s"
agy_set_color_scheme light "$s" || fail "light: $agy_theme_error"
json_eq "$s" '{"colorScheme": "light", "trustedWorkspaces": ["/x", "/ü"], "statusLine": {"command": "s"}}' ||
  fail "light: other keys not preserved"
[[ "$(perms "$s")" == 600 ]] || fail "permissions changed to $(perms "$s")"
agy_set_color_scheme dark "$s" || fail "dark: $agy_theme_error"
json_eq "$s" '{"colorScheme": "dark", "trustedWorkspaces": ["/x", "/ü"], "statusLine": {"command": "s"}}' ||
  fail "dark: switch back"

# --- no settings yet (agy installed, never configured) ---
s="$test_root/new/sub/settings.json"
agy_set_color_scheme dark "$s" || fail "missing file: $agy_theme_error"
json_eq "$s" '{"colorScheme": "dark"}' || fail "missing file: wrong content"
[[ "$(perms "$s")" == 600 ]] || fail "new file is $(perms "$s"), not 600"

# --- an empty file counts as no settings ---
s="$test_root/empty.json"
: >"$s"
agy_set_color_scheme light "$s" || fail "empty file: $agy_theme_error"
json_eq "$s" '{"colorScheme": "light"}' || fail "empty file: wrong content"

# --- refusals leave the file byte-identical ---
for bad in '{"colorScheme": ' '["light"]' 'null' 'not json'; do
  s="$test_root/bad.json"
  printf '%s' "$bad" >"$s"
  if agy_set_color_scheme light "$s" 2>/dev/null; then fail "accepted malformed settings: $bad"; fi
  [[ -n "$agy_theme_error" ]] || fail "malformed settings: no error message"
  [[ "$(cat "$s")" == "$bad" ]] || fail "malformed settings rewritten: $bad"
done
s="$test_root/mode.json"
echo '{}' >"$s"
if agy_set_color_scheme sepia "$s"; then fail "unknown mode accepted"; fi
[[ "$(cat "$s")" == '{}' ]] || fail "unknown mode rewrote the file"

[[ -z "$(find "$test_root" -name '.settings.*')" ]] || fail "temporary file left behind"

echo "agy-theme: OK"
