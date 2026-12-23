#!/usr/bin/env bash
# Contract tests for run_after_sync-windows-rex.sh: tracked settings reach
# Rex's config.ini, everything else in it survives, and it is left alone when
# there is nothing to do or the merge is not safe.

set -euo pipefail

repo=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
test_root=$(mktemp -d "${TMPDIR:-/tmp}/rex-windows-config.XXXXXX")
trap 'rm -rf -- "$test_root"' EXIT

fail() { echo "FAIL: $*" >&2; exit 1; }

source_dir="$test_root/source"
home="$test_root/home"
rex="$home/win/AppData/Local/Superlogical/Rex"
config="$rex/config.ini"
mkdir -p "$source_dir/scripts/rex-windows" "$rex"
cp -r "$repo/scripts/lib" "$source_dir/scripts/lib"

sync_rex() {
  HOME="$home" WSL_DISTRO_NAME="${1-Ubuntu}" CHEZMOI_SOURCE_DIR="$source_dir" \
    sh "$repo/run_after_sync-windows-rex.sh"
}

cat >"$source_dir/scripts/rex-windows/config.ini" <<'INI'
version = 2
font_size = 11
menu = false
brand_new = 1
[keybinds]
pane_send_key:ctrl+/ = super+/
clear =
[shells.zsh]
name = WSL (zsh)
INI

original='version = 2
font_size = 14 # points
# menu       = true
dark_theme_color_palette = hackerman

[keybinds]
# menu = ctrl+m
clear = ctrl+l
other = f1'
printf '%s\n' "$original" >"$config"

sync_rex >/dev/null
expected='brand_new = 1
version = 2
font_size = 11
menu = false
dark_theme_color_palette = hackerman

[keybinds]
pane_send_key:ctrl+/ = super+/
# menu = ctrl+m
clear =
other = f1

[shells.zsh]
name = WSL (zsh)'
[[ "$(cat "$config")" == "$expected" ]] || fail "merge result: $(cat "$config")"

inode=$(ls -i "$config")
[[ -z "$(sync_rex)" && "$(ls -i "$config")" == "$inode" ]] || fail "second run rewrote the file"

printf 'version = 2\r\nfont_size = 14\r\n' >"$config"
sync_rex >/dev/null
[[ "$(grep -c $'\r$' "$config")" == "$(wc -l <"$config" | tr -d ' ')" ]] || fail "CRLF not kept"

printf 'version = 3\nfont_size = 14\n' >"$config"
sync_rex 2>/dev/null || fail "a version mismatch failed the apply"
[[ "$(cat "$config")" == $'version = 3\nfont_size = 14' ]] || fail "merged into another version"

printf 'version = 2\nfont_size = 14\n' >"$config"
sync_rex ""
[[ "$(cat "$config")" == $'version = 2\nfont_size = 14' ]] || fail "ran outside WSL"

rm "$config"
sync_rex
[[ ! -e "$config" ]] || fail "created a config without Rex"

echo "windows Rex config tests: passed"
