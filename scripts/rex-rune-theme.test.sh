#!/usr/bin/env bash
# Contract tests for lib/rex-rune-theme.sh: set-theme points Rex Rune's chrome
# and terminal themes at the desktop's Ghostty theme, keeps every other
# workspace setting and the file's permissions, skips cleanly when workspace.json
# does not exist, and never replaces a file it cannot parse.

set -euo pipefail

test_root=$(mktemp -d "${TMPDIR:-/tmp}/rex-rune-theme.XXXXXX")
cleanup() {
  [[ "$test_root" == */rex-rune-theme.* ]] && rm -rf -- "$test_root"
}
trap cleanup EXIT

script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=lib/rex-rune-theme.sh
source "$script_dir/lib/rex-rune-theme.sh"

fail() {
  echo "FAIL: $*" >&2
  exit 1
}

json_eq() {
  python3 -I -c '
import json, sys
got, want = json.load(open(sys.argv[1], encoding="utf-8")), json.loads(sys.argv[2])
sys.exit(0 if got == want else f"{got!r} != {want!r}")
' "$1" "$2"
}

perms() { stat -c '%a' -- "$1" 2>/dev/null || stat -f '%Lp' -- "$1"; }

# --- existing workspace.json: only theme keys change ---
w="$test_root/a/workspace.json"
mkdir -p "$test_root/a"
printf '%s\n' '{
  "chrome_theme": "ghostty:Flexoki Light",
  "font_family": "JetBrainsMono Nerd Font",
  "hosts": [{"endpoint": "unix:///run/user/1000/rex/server.sock", "label": "arch"}],
  "terminal_theme": "named:Flexoki Light",
  "terminal_theme_chosen": true,
  "terminal_theme_declared": true,
  "ui_scale": 1.3
}' >"$w"
chmod 600 "$w"

rex_rune_set_theme "Cosmic Dusk" dark "$w" || fail "dark: $rex_rune_theme_error"
json_eq "$w" '{
  "chrome_theme": "ghostty:Cosmic Dusk",
  "font_family": "JetBrainsMono Nerd Font",
  "hosts": [{"endpoint": "unix:///run/user/1000/rex/server.sock", "label": "arch"}],
  "terminal_theme": "named:Cosmic Dusk",
  "terminal_theme_chosen": true,
  "terminal_theme_declared": true,
  "ui_scale": 1.3
}' || fail "dark: other keys not preserved"
[[ "$(perms "$w")" == 600 ]] || fail "permissions changed to $(perms "$w")"

rex_rune_set_theme "Flexoki Light" light "$w" || fail "light: $rex_rune_theme_error"
json_eq "$w" '{
  "chrome_theme": "ghostty:Flexoki Light",
  "font_family": "JetBrainsMono Nerd Font",
  "hosts": [{"endpoint": "unix:///run/user/1000/rex/server.sock", "label": "arch"}],
  "terminal_theme": "named:Flexoki Light",
  "terminal_theme_chosen": true,
  "terminal_theme_declared": true,
  "ui_scale": 1.3
}' || fail "light: switch back"

# --- match_system_appearance: also updates matching light/dark chrome slot ---
w="$test_root/auto/workspace.json"
mkdir -p "$test_root/auto"
printf '%s\n' '{
  "match_system_appearance": true,
  "dark_chrome_theme": "ghostty:Nord",
  "light_chrome_theme": "ghostty:Ayu Light",
  "hosts": [{"endpoint": "unix:///run/user/1000/rex/server.sock", "label": "arch"}]
}' >"$w"

rex_rune_set_theme "Flexoki Light" light "$w" || fail "auto light: $rex_rune_theme_error"
json_eq "$w" '{
  "match_system_appearance": true,
  "chrome_theme": "ghostty:Flexoki Light",
  "dark_chrome_theme": "ghostty:Nord",
  "light_chrome_theme": "ghostty:Flexoki Light",
  "terminal_theme": "named:Flexoki Light",
  "terminal_theme_chosen": true,
  "terminal_theme_declared": true,
  "hosts": [{"endpoint": "unix:///run/user/1000/rex/server.sock", "label": "arch"}]
}' || fail "auto light: light_chrome_theme not updated"

rex_rune_set_theme "Catppuccin Mocha" dark "$w" || fail "auto dark: $rex_rune_theme_error"
json_eq "$w" '{
  "match_system_appearance": true,
  "chrome_theme": "ghostty:Catppuccin Mocha",
  "dark_chrome_theme": "ghostty:Catppuccin Mocha",
  "light_chrome_theme": "ghostty:Flexoki Light",
  "terminal_theme": "named:Catppuccin Mocha",
  "terminal_theme_chosen": true,
  "terminal_theme_declared": true,
  "hosts": [{"endpoint": "unix:///run/user/1000/rex/server.sock", "label": "arch"}]
}' || fail "auto dark: dark_chrome_theme not updated"

# --- missing workspace.json: skips without creating a partial file ---
missing="$test_root/absent/workspace.json"
if rex_rune_set_theme "Nord" dark "$missing"; then
  fail "missing workspace.json should fail cleanly"
fi
[[ -n "$rex_rune_theme_error" ]] || fail "missing file: no error message"
[[ ! -e "$missing" ]] || fail "missing file: created workspace.json"

# --- refusals leave the file byte-identical ---
for bad in '{"chrome_theme": ' '["dark"]' 'null' '' 'not json'; do
  w="$test_root/bad.json"
  printf '%s' "$bad" >"$w"
  if rex_rune_set_theme "Nord" dark "$w" 2>/dev/null; then
    fail "accepted malformed workspace: $bad"
  fi
  [[ -n "$rex_rune_theme_error" ]] || fail "malformed workspace: no error message"
  [[ "$(cat "$w")" == "$bad" ]] || fail "malformed workspace rewritten: $bad"
done

w="$test_root/args.json"
echo '{}' >"$w"
if rex_rune_set_theme "" dark "$w"; then fail "empty title accepted"; fi
if rex_rune_set_theme "Nord" sepia "$w"; then fail "unknown mode accepted"; fi
[[ "$(cat "$w")" == '{}' ]] || fail "invalid args rewrote the file"

[[ -z "$(find "$test_root" -name '.workspace.*')" ]] || fail "temporary file left behind"

echo "rex-rune-theme: OK"
