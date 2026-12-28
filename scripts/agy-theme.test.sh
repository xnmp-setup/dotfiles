#!/usr/bin/env bash
# Contract tests for lib/agy-theme.sh:
# - agy_write_desktop_theme generates a live-reloaded custom theme for light and
#   dark modes without painting over the terminal background, and matches
#   chezmoi's create_desktop.json fallback.
# - agy_set_color_scheme selects desktop/light/dark while preserving every other
#   setting and the file's permissions, skips rewriting when already set, and
#   never replaces a settings file it cannot parse.
# - agy_supports_custom_themes gates custom themes on agy >= 1.6.1.

set -euo pipefail

test_root=$(mktemp -d "${TMPDIR:-/tmp}/agy-theme.XXXXXX")
cleanup() {
  [[ "$test_root" == */agy-theme.* ]] && rm -rf -- "$test_root"
}
trap cleanup EXIT

script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
repo_root=$(dirname -- "$script_dir")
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

# --- desktop.json generation for light and dark ---
theme="$test_root/themes/desktop.json"
agy_write_desktop_theme light "$theme" || fail "write light theme: $agy_theme_error"
json_eq "$theme" '{"name": "desktop", "base": "light", "light": true, "paintScreen": false, "chromaStyle": "github"}' ||
  fail "light theme JSON mismatch"
[[ "$(perms "$theme")" == 644 ]] || fail "theme permissions $(perms "$theme"), want 644"

agy_write_desktop_theme dark "$theme" || fail "write dark theme: $agy_theme_error"
json_eq "$theme" '{"name": "desktop", "base": "dark", "light": false, "paintScreen": false, "chromaStyle": "github-dark"}' ||
  fail "dark theme JSON mismatch"

# chezmoi's fallback matches the dark desktop theme byte-for-byte.
cmp -s "$theme" "$repo_root/dot_gemini/antigravity-cli/themes/create_desktop.json" ||
  fail "dot_gemini/antigravity-cli/themes/create_desktop.json differs from dark desktop theme"

# invalid mode leaves an existing theme file untouched
echo sentinel >"$theme"
if agy_write_desktop_theme sepia "$theme"; then fail "write theme accepted unknown mode"; fi
[[ -n "$agy_theme_error" ]] || fail "write theme unknown mode: no error message"
[[ "$(cat "$theme")" == sentinel ]] || fail "write theme unknown mode overwrote existing file"
[[ -z "$(find "$test_root/themes" -name '.desktop.*')" ]] || fail "theme temp file left behind"

# --- existing settings: only colorScheme changes, no-op when already set ---
s="$test_root/a/settings.json"
mkdir -p "$test_root/a"
printf '%s\n' '{"colorScheme": "tokyo night", "trustedWorkspaces": ["/x", "/ü"], "statusLine": {"command": "s"}}' >"$s"
chmod 600 "$s"
agy_set_color_scheme desktop "$s" || fail "desktop: $agy_theme_error"
(( agy_theme_reselected == 1 )) || fail "desktop: expected reselected=1"
json_eq "$s" '{"colorScheme": "desktop", "trustedWorkspaces": ["/x", "/ü"], "statusLine": {"command": "s"}}' ||
  fail "desktop: other keys not preserved"
[[ "$(perms "$s")" == 600 ]] || fail "permissions changed to $(perms "$s")"

# Repeating the same scheme leaves settings.json untouched and sets reselected=0.
printf '{"colorScheme": "desktop",  "statusLine": {"command": "s"}}\n' >"$s"
agy_set_color_scheme desktop "$s" || fail "idempotent desktop: $agy_theme_error"
(( agy_theme_reselected == 0 )) || fail "idempotent desktop: expected reselected=0"
[[ "$(cat "$s")" == '{"colorScheme": "desktop",  "statusLine": {"command": "s"}}' ]] ||
  fail "idempotent desktop rewrote settings.json unnecessarily"

agy_set_color_scheme light "$s" || fail "light: $agy_theme_error"
(( agy_theme_reselected == 1 )) || fail "light: expected reselected=1"
json_eq "$s" '{"colorScheme": "light", "statusLine": {"command": "s"}}' ||
  fail "light: switch from desktop"
agy_set_color_scheme dark "$s" || fail "dark: $agy_theme_error"
json_eq "$s" '{"colorScheme": "dark", "statusLine": {"command": "s"}}' ||
  fail "dark: switch back"

# --- no settings yet (agy installed, never configured) ---
s="$test_root/new/sub/settings.json"
agy_set_color_scheme desktop "$s" || fail "missing file: $agy_theme_error"
(( agy_theme_reselected == 1 )) || fail "missing file: expected reselected=1"
json_eq "$s" '{"colorScheme": "desktop"}' || fail "missing file: wrong content"
[[ "$(perms "$s")" == 600 ]] || fail "new file is $(perms "$s"), not 600"

# --- an empty file counts as no settings ---
s="$test_root/empty.json"
: >"$s"
agy_set_color_scheme light "$s" || fail "empty file: $agy_theme_error"
json_eq "$s" '{"colorScheme": "light"}' || fail "empty file: wrong content"

# --- UTF-8 under C locale and UTF-8 BOM (Windows) ---
s="$test_root/bom.json"
printf '\xef\xbb\xbf{"colorScheme": "dark", "trustedWorkspaces": ["/ü"]}\n' >"$s"
LC_ALL=C LANG=C agy_set_color_scheme desktop "$s" || fail "BOM + C locale: $agy_theme_error"
json_eq "$s" '{"colorScheme": "desktop", "trustedWorkspaces": ["/ü"]}' ||
  fail "BOM + C locale: content mismatch"

# --- unreadable file reports I/O error, not malformed JSON ---
if (( EUID != 0 )); then
  s="$test_root/unreadable.json"
  printf '{"colorScheme": "dark"}\n' >"$s"
  chmod 000 "$s"
  if agy_set_color_scheme desktop "$s" 2>/dev/null; then
    chmod 600 "$s"
    fail "accepted unreadable settings"
  fi
  chmod 600 "$s"
  [[ "$agy_theme_error" != *"not a JSON object"* ]] ||
    fail "unreadable file misreported as malformed JSON: $agy_theme_error"
fi

# --- refusals leave the file byte-identical ---
for bad in '{"colorScheme": ' '["light"]' 'null' 'not json'; do
  s="$test_root/bad.json"
  printf '%s' "$bad" >"$s"
  if agy_set_color_scheme desktop "$s" 2>/dev/null; then fail "accepted malformed settings: $bad"; fi
  [[ -n "$agy_theme_error" ]] || fail "malformed settings: no error message"
  [[ "$(cat "$s")" == "$bad" ]] || fail "malformed settings rewritten: $bad"
done
s="$test_root/mode.json"
echo '{}' >"$s"
if agy_set_color_scheme sepia "$s"; then fail "unknown mode accepted"; fi
[[ "$(cat "$s")" == '{}' ]] || fail "unknown mode rewrote the file"

[[ -z "$(find "$test_root" -name '.settings.*')" ]] || fail "temporary file left behind"

# --- runtime version detection for custom themes (>= 1.6.1) ---
make_fake_agy() {
  local path="$1" out="$2"
  printf '#!/usr/bin/env bash\nprintf "%%s\\n" %q\n' "$out" >"$path"
  chmod +x "$path"
}
fake_bin="$test_root/fake-agy"
for ver in "1.6.1" "1.6.4" "1.7.0" "1.10.0" "2.0.0" "agy version 1.6.1" "dev"; do
  make_fake_agy "$fake_bin" "$ver"
  agy_supports_custom_themes "$fake_bin" || fail "version '$ver' should support custom themes"
done
for ver in "0.9.9" "1.5.19" "1.6.0" "agy 1.6.0"; do
  make_fake_agy "$fake_bin" "$ver"
  if agy_supports_custom_themes "$fake_bin"; then
    fail "version '$ver' should not support custom themes"
  fi
done
agy_supports_custom_themes "$test_root/nonexistent-agy" || fail "missing binary should default to supported"
agy_supports_custom_themes "" || fail "empty explicit binary should default to supported without probing PATH"

# --- 0-arg lookup uses PATH (ignoring shell functions) and $HOME/.local/bin/agy ---
fake_home="$test_root/home"
fake_path_dir="$test_root/pathbin"
mkdir -p "$fake_home/.local/bin" "$fake_path_dir"
make_fake_agy "$fake_path_dir/agy" "1.6.0"
(
  # Shell function named agy must not shadow PATH lookup.
  agy() { echo "9.9.9"; }
  PATH="$fake_path_dir:$PATH" HOME="$fake_home"
  if agy_supports_custom_themes; then fail "0-arg PATH 1.6.0 should fail"; fi
)
make_fake_agy "$fake_home/.local/bin/agy" "1.6.0"
(
  PATH="/usr/bin:/bin" HOME="$fake_home"
  if agy_supports_custom_themes; then fail "0-arg HOME/.local/bin 1.6.0 should fail"; fi
)
make_fake_agy "$fake_home/.local/bin/agy" "1.6.4"
(
  PATH="/usr/bin:/bin" HOME="$fake_home"
  agy_supports_custom_themes || fail "0-arg HOME/.local/bin 1.6.4 should succeed"
)

echo "agy-theme: OK"
