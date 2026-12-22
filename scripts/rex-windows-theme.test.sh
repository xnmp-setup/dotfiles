#!/usr/bin/env bash
# Contract tests for lib/rex-windows-theme.sh (and rex_windows_theme.py):
# set-theme writes a Rex palette per theme from its Ghostty file, selects the
# current one in config.ini without disturbing anything else there, and leaves
# files untouched when it cannot do the job or nothing changed.

set -euo pipefail

test_root=$(mktemp -d "${TMPDIR:-/tmp}/rex-windows-theme.XXXXXX")
cleanup() {
  [[ "$test_root" == */rex-windows-theme.* ]] && rm -rf -- "$test_root"
}
trap cleanup EXIT

script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=lib/rex-windows-theme.sh
source "$script_dir/lib/rex-windows-theme.sh"

fail() {
  echo "FAIL: $*" >&2
  exit 1
}

# ini_get <file> <key> -> value of "key = value" (first match)
ini_get() {
  awk -v k="$2" '{ split($0, kv, "="); gsub(/^[ \t]+|[ \t]+$/, "", kv[1]) }
    kv[1] == k { sub(/^[^=]*=[ \t]*/, ""); print; exit }' "$1"
}

ghostty="$test_root/ghostty"
css="$test_root/css"
mkdir -p "$ghostty" "$css"

printf '%s\n' \
  'background = #1A1B26' 'foreground = #a9b1d6' 'cursor-color = #c0caf5' \
  'cursor-text = #1a1b26' 'selection-background = #292e42' \
  'selection-foreground = #c0caf5' 'palette = 0=#1a1b26' 'palette = 1=#f7768e' \
  'palette = 4=#7aa2f7' 'palette = 15=#c0caf5' 'gtk-custom-css = x.css' \
  >"$ghostty/Tokyo Night"
printf '%s\n' '[data-theme="tokyo-night"] {' '  --accent: #7AA2F7;' \
  '  --system-critical: #f7768e;' '  --divider: rgba(65, 72, 104, 0.35);' '}' \
  >"$css/tokyo-night.css"

printf '%s\n' 'background = #fffcf0' 'foreground = #100f0f' \
  'palette = 1=#af3029' 'palette = 4=#205ea6' >"$ghostty/Flexoki Light"
# no stylesheet for flexoki-light: accent falls back to ANSI blue

printf '%s\n' 'foreground = #d8dee9' >"$ghostty/Broken"   # no background

rows=$'tokyo-night\tTokyo Night\tdark\nflexoki-light\tFlexoki Light\tlight\nbroken\tBroken\tdark\nnord\tNord\tdark\n'

config_text='# Rex config
version = 2
theme                    = auto    # auto | dark | light
#   theme = auto | dark | light
dark_theme_color_palette = juniper_smoke
# light_theme_color_palette = default_light
use_transparent_background = true

[win32]
# use_cleartype_in_terminal_text = true
window_backdrop = acrylic

[palettes.mine]
dark_theme_color_palette = keep_me
use_cleartype_in_terminal_text = keep_me
[modes]
light_theme_color_palette = keep_me_too
'

new_rex() {
  rex="$test_root/$1"
  mkdir -p "$rex"
  printf '%s' "$config_text" >"$rex/config.ini"
}

# --- dark theme: palettes for every usable theme, dark slot selected ---
new_rex dark
rex_windows_set_theme "$rex" "$ghostty" "$css" tokyo-night <<<"$rows" \
  || fail "dark: $rex_windows_theme_error"
p="$rex/palettes/tokyo_night.ini"
[[ -f "$p" ]] || fail "no palette for tokyo-night"
[[ -f "$rex/palettes/flexoki_light.ini" ]] || fail "no palette for flexoki-light"
[[ ! -e "$rex/palettes/broken.ini" && ! -e "$rex/palettes/nord.ini" ]] \
  || fail "palette written for a theme without a usable Ghostty file"
[[ "$rex_windows_theme_summary" == *"broken"*"nord"* ]] \
  || fail "skipped themes not reported: $rex_windows_theme_summary"

[[ "$(ini_get "$p" name)" == '"Tokyo Night"' ]] || fail "name: $(ini_get "$p" name)"
[[ "$(ini_get "$p" appearance)" == dark ]] || fail "appearance"
[[ "$(ini_get "$p" background)" == '#1a1b26' ]] || fail "background not normalised"
[[ "$(ini_get "$p" cursor)" == '#c0caf5' ]] || fail "cursor"
[[ "$(ini_get "$p" terminal_selection_background)" == '#292e42' ]] || fail "selection"
[[ "$(ini_get "$p" 'colors[1]')" == '#f7768e' ]] || fail "ANSI 1"
[[ "$(ini_get "$p" 'colors[15]')" == '#c0caf5' ]] || fail "ANSI 15"
[[ -z "$(ini_get "$p" 'colors[2]')" ]] || fail "invented an ANSI colour Ghostty did not set"
[[ "$(ini_get "$p" accent_color)" == '#7aa2f7' ]] || fail "accent from stylesheet"
[[ "$(ini_get "$p" danger_color)" == '#f7768e' ]] || fail "danger from stylesheet"
[[ "$(ini_get "$rex/palettes/flexoki_light.ini" accent_color)" == '#205ea6' ]] \
  || fail "accent fallback to ANSI blue"
[[ "$(ini_get "$rex/palettes/flexoki_light.ini" appearance)" == light ]] || fail "light appearance"

[[ "$(ini_get "$rex/config.ini" dark_theme_color_palette)" == tokyo_night ]] \
  || fail "dark slot not selected"
expected=${config_text/dark_theme_color_palette = juniper_smoke/dark_theme_color_palette = tokyo_night}
expected=${expected/\# use_cleartype_in_terminal_text = true/use_cleartype_in_terminal_text = true}
[[ "$(cat "$rex/config.ini")" == "${expected%$'\n'}" ]] \
  || fail "config: lines other than the dark slot and ClearType changed:"$'\n'"$(diff <(printf '%s' "$expected") "$rex/config.ini")"

# --- unchanged run rewrites nothing ---
touch -t 200001010000 "$rex/config.ini" "$p"
touch -t 200101010000 "$test_root/marker"
rex_windows_set_theme "$rex" "$ghostty" "$css" tokyo-night <<<"$rows" || fail "rerun"
[[ "$rex_windows_theme_summary" == "0 palette(s) updated"* ]] || fail "rerun rewrote palettes"
[[ ! "$rex/config.ini" -nt "$test_root/marker" && ! "$p" -nt "$test_root/marker" ]] \
  || fail "rerun rewrote unchanged files"

# --- light theme: enables the commented example, disables ClearType, keeps "auto", sections untouched ---
rex_windows_set_theme "$rex" "$ghostty" "$css" flexoki-light <<<"$rows" || fail "light: $rex_windows_theme_error"
expected=${expected/\# light_theme_color_palette = default_light/light_theme_color_palette = flexoki_light}
expected=${expected/use_cleartype_in_terminal_text = true/use_cleartype_in_terminal_text = false}
[[ "$(cat "$rex/config.ini")" == "${expected%$'\n'}" ]] \
  || fail "light: unexpected config:"$'\n'"$(diff <(printf '%s' "$expected") "$rex/config.ini")"

# --- switching back to dark re-enables ClearType ---
rex_windows_set_theme "$rex" "$ghostty" "$css" tokyo-night <<<"$rows" || fail "dark again: $rex_windows_theme_error"
expected=${expected/use_cleartype_in_terminal_text = false/use_cleartype_in_terminal_text = true}
[[ "$(cat "$rex/config.ini")" == "${expected%$'\n'}" ]] \
  || fail "dark again: unexpected config:"$'\n'"$(diff <(printf '%s' "$expected") "$rex/config.ini")"

# --- pinned theme follows the mode; missing slot inserted before first section; missing [win32] appended ---
new_rex pinned
printf 'theme = dark # pinned\nfont_size = 11\n[shells.wsl]\nname = WSL\n' >"$rex/config.ini"
rex_windows_set_theme "$rex" "$ghostty" "$css" flexoki-light <<<"$rows" || fail "pinned: $rex_windows_theme_error"
[[ "$(cat "$rex/config.ini")" == $'theme = light\nfont_size = 11\nlight_theme_color_palette = flexoki_light\n[shells.wsl]\nname = WSL\n[win32]\nuse_cleartype_in_terminal_text = false' ]] \
  || fail "pinned: $(cat "$rex/config.ini")"

# --- [win32] present without ClearType key inserts it inside [win32] ---
new_rex win32-no-key
printf 'version = 2\nlight_theme_color_palette = x\n[win32]\napp_icon = vibe\n' >"$rex/config.ini"
rex_windows_set_theme "$rex" "$ghostty" "$css" flexoki-light <<<"$rows" || fail "win32-no-key"
[[ "$(cat "$rex/config.ini")" == $'version = 2\nlight_theme_color_palette = flexoki_light\n[win32]\nuse_cleartype_in_terminal_text = false\napp_icon = vibe' ]] \
  || fail "win32-no-key: $(cat "$rex/config.ini")"

# --- dotted win32.use_cleartype_in_terminal_text in global section updated in place ---
new_rex dotted
printf 'version = 2\nwin32.use_cleartype_in_terminal_text = true\nlight_theme_color_palette = x\n' >"$rex/config.ini"
rex_windows_set_theme "$rex" "$ghostty" "$css" flexoki-light <<<"$rows" || fail "dotted"
[[ "$(cat "$rex/config.ini")" == $'version = 2\nwin32.use_cleartype_in_terminal_text = false\nlight_theme_color_palette = flexoki_light' ]] \
  || fail "dotted: $(cat "$rex/config.ini")"

# --- CRLF config keeps CRLF; file without trailing newline ---
new_rex crlf
printf 'version = 2\r\ndark_theme_color_palette = x\r\n' >"$rex/config.ini"
rex_windows_set_theme "$rex" "$ghostty" "$css" tokyo-night <<<"$rows" || fail "crlf"
[[ "$(cat "$rex/config.ini")" == $'version = 2\r\ndark_theme_color_palette = tokyo_night\r\n[win32]\r\nuse_cleartype_in_terminal_text = true\r' ]] \
  || fail "crlf: $(od -c "$rex/config.ini" | head)"
new_rex nonl
printf 'version = 2' >"$rex/config.ini"
rex_windows_set_theme "$rex" "$ghostty" "$css" tokyo-night <<<"$rows" || fail "no newline"
[[ "$(cat "$rex/config.ini")" == $'version = 2\ndark_theme_color_palette = tokyo_night\n[win32]\nuse_cleartype_in_terminal_text = true' ]] \
  || fail "no newline: $(cat "$rex/config.ini")"

# --- refusals leave config.ini byte-identical ---
for current in broken nord; do
  new_rex "refuse-$current"
  if rex_windows_set_theme "$rex" "$ghostty" "$css" "$current" <<<"$rows"; then
    fail "accepted current theme without a usable Ghostty file: $current"
  fi
  [[ "$rex_windows_theme_error" == *"no usable Ghostty theme"* ]] || fail "error: $rex_windows_theme_error"
  [[ "$(cat "$rex/config.ini")" == "${config_text%$'\n'}" ]] || fail "refusal rewrote config ($current)"
done

new_rex unlisted
if rex_windows_set_theme "$rex" "$ghostty" "$css" gruvbox <<<"$rows"; then fail "unlisted current accepted"; fi
[[ -n "$rex_windows_theme_error" ]] || fail "unlisted: no error"

for bad in $'tokyo-night\tTokyo Night' $'Bad Slug\tX\tdark' $'x\tX\tsepia' $'x\t\tdark'; do
  new_rex bad-rows
  if rex_windows_set_theme "$rex" "$ghostty" "$css" x <<<"$bad"; then fail "bad row accepted: $bad"; fi
  [[ "$rex_windows_theme_error" == *"bad theme row"* ]] || fail "bad row error: $rex_windows_theme_error"
  [[ ! -e "$rex/palettes" ]] || fail "bad rows still wrote palettes"
done

absent="$test_root/absent"
mkdir -p "$absent"
if rex_windows_set_theme "$absent" "$ghostty" "$css" tokyo-night <<<"$rows"; then
  fail "missing config.ini accepted"
fi
[[ "$rex_windows_theme_error" == *"no readable config"* ]] || fail "missing config error: $rex_windows_theme_error"
[[ ! -e "$absent/palettes" && ! -e "$absent/config.ini" ]] || fail "missing config: created files"

[[ -z "$(find "$test_root" -name '.set-theme.*')" ]] || fail "temporary file left behind"

echo "rex-windows-theme: OK"
