#!/usr/bin/env bash
# Contract tests for lib/windows-theme.sh. Windows interop binaries are faked
# on PATH, so this runs on any OS and never touches the real registry,
# wallpaper or Chrome.

set -euo pipefail

test_root=$(mktemp -d "${TMPDIR:-/tmp}/windows-theme.XXXXXX")
cleanup() {
  [[ "$test_root" == */windows-theme.* ]] && rm -rf -- "$test_root"
}
trap cleanup EXIT

script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=lib/windows-theme.sh
source "$script_dir/lib/windows-theme.sh"

fail() {
  echo "FAIL: $*" >&2
  exit 1
}

# Fake interop: each binary logs its argv (one arg per line) and succeeds
# unless FAKE_FAIL names it. wslpath -w maps /mnt/c/x -> C:\x.
fake_bin="$test_root/bin"
log="$test_root/calls.log"
mkdir -p "$fake_bin"
for name in reg.exe powershell.exe; do
  cat >"$fake_bin/$name" <<EOF
#!/usr/bin/env bash
{ echo "== $name"; printf '%s\n' "\$@"; } >>"$log"
[[ "\${FAKE_FAIL:-}" != "$name" ]]
EOF
  chmod +x "$fake_bin/$name"
done
cat >"$fake_bin/wslpath" <<'EOF'
#!/usr/bin/env bash
case "$1" in
  -w) p=${2#/mnt/}; d=${p%%/*}; printf '%s:\\%s\n' "${d^^}" "${p#*/}" | tr / '\\' ;;
  *) exit 1 ;;
esac
EOF
chmod +x "$fake_bin/wslpath"
export PATH="$fake_bin:$PATH"

# --- windows_theme_home: outside WSL it must fail, so non-WSL hosts skip ---
(
  unset WSL_DISTRO_NAME
  SET_THEME_WINDOWS_HOME="$test_root" windows_theme_home >/dev/null
) && fail "windows_theme_home succeeded outside WSL"
got=$(WSL_DISTRO_NAME=Test SET_THEME_WINDOWS_HOME="$test_root" windows_theme_home)
[[ "$got" == "$test_root" ]] || fail "windows_theme_home ignored existing override: $got"
# A sandboxed HOME without the ~/win link must not resolve to anything, so
# tests and scratch runs never reach the real Windows profile.
( HOME="$test_root/empty-home" WSL_DISTRO_NAME=Test windows_theme_home >/dev/null ) \
  && fail "windows_theme_home resolved without a Windows home link"

# --- Windows -> WSL path conversion (fallback when wslpath -u can't) ---
got=$(windows_theme_to_wsl_path 'C:\Users\me\Documents\Vault\Technical Vault')
[[ "$got" == "/mnt/c/Users/me/Documents/Vault/Technical Vault" ]] \
  || fail "drive path converted to: $got"
windows_theme_to_wsl_path 'relative\path' >/dev/null \
  && fail "non-drive path was converted"

# --- Obsidian vault registry ---
mkdir -p "$test_root/vault-a"
registry="$test_root/obsidian.json"
cat >"$registry" <<EOF
{"vaults":{"1":{"path":"$test_root/vault-a"},"2":{"path":"Z:\\\\does\\\\not\\\\exist"},"3":{}}}
EOF
windows_theme_to_wsl_path() { [[ "$1" == /* ]] && printf '%s\n' "$1" || return 1; }
got=$(windows_theme_obsidian_vaults "$registry")
[[ "$got" == "$test_root/vault-a" ]] || fail "vault listing kept missing/odd entries: $got"
echo 'not json' >"$test_root/bad.json"
got=$(windows_theme_obsidian_vaults "$test_root/bad.json") || fail "malformed registry returned non-zero"
[[ -z "$got" ]] || fail "malformed registry produced vaults: $got"
got=$(windows_theme_obsidian_vaults "$test_root/missing.json") || fail "missing registry returned non-zero"
[[ -z "$got" ]] || fail "missing registry produced vaults"
unset -f windows_theme_to_wsl_path
source "$script_dir/lib/windows-theme.sh"

# --- Chrome frame colour ---
manifest() { printf '{"theme":{"colors":{"frame":%s}}}' "$1" >"$test_root/manifest.json"; }
manifest '[43, 9, 255]'
got=$(windows_theme_chrome_frame_hex "$test_root/manifest.json")
[[ "$got" == "#2b09ff" ]] || fail "frame [43,9,255] gave $got"
manifest '[43.7, 9, 0, 0.5]'
got=$(windows_theme_chrome_frame_hex "$test_root/manifest.json")
[[ "$got" == "#2b0900" ]] || fail "fractional/RGBA frame gave $got"
for bad in '[256, 0, 0]' '[-1, 0, 0]' '[1, 2]' '"#ffffff"' '["a", 0, 0]' 'null'; do
  manifest "$bad"
  windows_theme_chrome_frame_hex "$test_root/manifest.json" >/dev/null \
    && fail "invalid frame accepted: $bad"
done
echo '{' >"$test_root/manifest.json"
windows_theme_chrome_frame_hex "$test_root/manifest.json" >/dev/null && fail "malformed manifest accepted"
windows_theme_chrome_frame_hex "$test_root/none.json" >/dev/null && fail "missing manifest accepted"

# --- Chrome policy ---
: >"$log"
windows_theme_chrome_policy '#2b2728' || fail "policy write failed: $windows_theme_error"
grep -qx 'HKCU\\Software\\Policies\\Google\\Chrome' "$log" || fail "policy written to wrong key: $(cat "$log")"
grep -qx 'BrowserThemeColor' "$log" || fail "policy value name missing"
grep -qx '#2b2728' "$log" || fail "policy colour missing"
for bad in '2b2728' '#2b272' '#zzzzzz' '' '#2b2728; rm -rf /'; do
  : >"$log"
  windows_theme_chrome_policy "$bad" && fail "invalid colour accepted: $bad"
  [[ ! -s "$log" ]] || fail "reg.exe called for invalid colour: $bad"
done
# Non-elevated users cannot write under HKCU\Software\Policies: that is a
# distinct result (2) so set-theme can print the one-time setup.
cat >"$fake_bin/reg.exe.denied" <<'EOF2'
#!/usr/bin/env bash
echo 'ERROR: Access is denied.' >&2
exit 1
EOF2
chmod +x "$fake_bin/reg.exe.denied"
windows_theme_reg() { "$fake_bin/reg.exe.denied" "$@"; }
rc=0; windows_theme_chrome_policy '#000000' || rc=$?
[[ $rc -eq 2 ]] || fail "access denied returned $rc, want 2"
unset -f windows_theme_reg
windows_theme_reg() { reg.exe "$@"; }
FAKE_FAIL=reg.exe windows_theme_chrome_policy '#000000' && fail "reg.exe failure not reported"
[[ -n "$windows_theme_error" ]] || fail "reg.exe failure left no error"

# --- Wallpaper staging ---
dest="$test_root/stage"
printf 'png-bytes' >"$test_root/one.PNG"
printf 'jpg-bytes' >"$test_root/two.jpg"
windows_theme_stage_wallpaper "$test_root/one.PNG" "$dest" || fail "png staging failed"
[[ "$windows_theme_staged" == "$dest/one.PNG" && "$(cat "$windows_theme_staged")" == png-bytes ]] \
  || fail "png not staged as-is: $windows_theme_staged"
windows_theme_stage_wallpaper "$test_root/two.jpg" "$dest" || fail "jpg staging failed"
[[ "$windows_theme_staged" == "$dest/two.jpg" ]] || fail "jpg not staged: $windows_theme_staged"
# The previous image survives staging, so a failed apply never leaves Windows
# pointing at a deleted file; pruning happens only once the new one is applied.
[[ -f "$dest/one.PNG" ]] || fail "staging removed the previous wallpaper before it was replaced"
windows_theme_prune_wallpapers "$dest" "$windows_theme_staged"
[[ "$(find "$dest" -type f | wc -l)" -eq 1 && -f "$dest/two.jpg" ]] || fail "prune kept the wrong files"
windows_theme_stage_wallpaper "$test_root/absent.jpg" "$dest" && fail "missing wallpaper staged"
[[ "$windows_theme_error" == *absent.jpg* ]] || fail "missing wallpaper error not reported: $windows_theme_error"
[[ -z "$windows_theme_staged" ]] || fail "failed staging left a staged path"
[[ -f "$dest/two.jpg" ]] || fail "failed staging removed the current wallpaper"
if command -v magick &>/dev/null || command -v convert &>/dev/null; then
  img=$(command -v magick || command -v convert)
  "$img" -size 4x4 xc:red "$test_root/three.webp" 2>/dev/null || true
  if [[ -s "$test_root/three.webp" ]]; then
    windows_theme_stage_wallpaper "$test_root/three.webp" "$dest" || fail "webp staging failed"
    [[ "$windows_theme_staged" == "$dest/three.png" ]] || fail "webp not converted to png: $windows_theme_staged"
    head -c 8 "$windows_theme_staged" | od -An -tx1 | tr -d ' \n' | grep -q '^89504e47' \
      || fail "converted file is not a PNG"
  fi
fi
printf 'garbage' >"$test_root/broken.webp"
windows_theme_stage_wallpaper "$test_root/broken.webp" "$dest" && fail "unconvertible wallpaper reported success"
[[ "$windows_theme_error" == *broken.webp* ]] || fail "conversion error not reported: $windows_theme_error"
[[ -z "$(find "$dest" -name '.staging.*')" ]] || fail "staging file left behind"

# --- Wallpaper apply: stretched, path reaches PowerShell quoted, failures reported ---
: >"$log"
windows_theme_set_wallpaper "/mnt/c/Users/o'brien/wall.png" || fail "set wallpaper failed: $windows_theme_error"
grep -qF "New-ItemProperty -Path 'HKCU:\Control Panel\Desktop' -Name WallpaperStyle -Value '2' -PropertyType String -Force" "$log" \
  || fail "wallpaper style not forced to REG_SZ stretch: $(cat "$log")"
grep -qF "New-ItemProperty -Path 'HKCU:\Control Panel\Desktop' -Name TileWallpaper -Value '0' -PropertyType String -Force" "$log" \
  || fail "wallpaper tiling not forced to REG_SZ 0: $(cat "$log")"
style_line=$(grep -nF "WallpaperStyle -Value '2'" "$log" | head -1 | cut -d: -f1)
tile_line=$(grep -nF "TileWallpaper -Value '0'" "$log" | head -1 | cut -d: -f1)
spi_line=$(grep -nF "SystemParametersInfo(20, 0," "$log" | head -1 | cut -d: -f1)
(( style_line < spi_line && tile_line < spi_line )) \
  || fail "registry style updates must precede SystemParametersInfo"
grep -qF "'C:\\Users\\o''brien\\wall.png'" "$log" || fail "wallpaper path not escaped: $(cat "$log")"
FAKE_FAIL=powershell.exe windows_theme_set_wallpaper /mnt/c/x.png && fail "powershell failure not reported"

# --- Lock screen: same contract as the wallpaper ---
: >"$log"
windows_theme_set_lock_screen "/mnt/c/Users/o'brien/wall.png" || fail "set lock screen failed: $windows_theme_error"
grep -qF "'C:\\Users\\o''brien\\wall.png'" "$log" || fail "lock screen path not escaped: $(cat "$log")"
FAKE_FAIL=powershell.exe windows_theme_set_lock_screen /mnt/c/x.png && fail "lock screen failure not reported"
[[ -n "$windows_theme_error" ]] || fail "lock screen failure left no error"

# --- Colour mode ---
for mode in light dark; do
  : >"$log"
  windows_theme_set_colour_mode "$mode" || fail "$mode mode failed: $windows_theme_error"
  want=1; [[ "$mode" == dark ]] && want=0
  for value in AppsUseLightTheme SystemUsesLightTheme; do
    grep -A4 -x "$value" "$log" | grep -qx "$want" || fail "$mode did not set $value=$want"
  done
  grep -q ImmersiveColorSet "$log" || fail "$mode change was not broadcast"
done
: >"$log"
windows_theme_set_colour_mode sepia && fail "invalid mode accepted"
[[ ! -s "$log" ]] || fail "invalid mode reached reg.exe"
FAKE_FAIL=reg.exe windows_theme_set_colour_mode dark && fail "reg.exe failure not reported"
: >"$log"
FAKE_FAIL=powershell.exe windows_theme_set_colour_mode dark \
  || fail "broadcast failure should not fail the registry change"

# --- Tauri Explorer ---
te_src="$test_root/te-src"; te_dir="$test_root/te-win"
mkdir -p "$te_src" "$te_dir"
printf '[data-theme="ayu-light"]{}' >"$te_src/ayu-light.css"
printf '[data-theme="nord"]{}' >"$te_src/nord.css"
windows_theme_tauri_explorer "$te_src" "$te_dir" ayu-light \
  && fail "missing settings.json was created or accepted"
[[ ! -e "$te_dir/settings.json" ]] || fail "settings.json created from nothing"
printf '{"theme":"light","zoomLevel":110,"nested":{"a":1}}' >"$te_dir/settings.json"
windows_theme_tauri_explorer "$te_src" "$te_dir" ayu-light || fail "tauri explorer failed: $windows_theme_error"
[[ "$(jq -r .theme "$te_dir/settings.json")" == ayu-light ]] || fail "theme not set"
[[ "$(jq -c '[.zoomLevel, .nested]' "$te_dir/settings.json")" == '[110,{"a":1}]' ]] || fail "other settings lost"
cmp -s "$te_src/nord.css" "$te_dir/themes/nord.css" || fail "theme stylesheets not mirrored"
windows_theme_tauri_explorer "$te_src" "$te_dir" no-such-theme && fail "unknown theme accepted"
[[ "$(jq -r .theme "$te_dir/settings.json")" == ayu-light ]] || fail "unknown theme changed settings"
printf '{broken' >"$te_dir/settings.json"
windows_theme_tauri_explorer "$te_src" "$te_dir" ayu-light && fail "malformed settings accepted"
[[ "$(cat "$te_dir/settings.json")" == '{broken' ]] || fail "malformed settings were overwritten"
[[ -z "$(find "$te_dir" -name '.settings.json.*')" ]] || fail "temp file left behind"

# --- Dark Reader bridge (Windows Chrome) ---
if command -v python3 &>/dev/null; then
  bridge="$test_root/bridge"; dr_win="$test_root/drwin"; user_data="$test_root/User Data"
  mkdir -p "$bridge/extension" "$user_data/Default"
  echo '{"name":"Dark Reader"}' >"$bridge/extension/manifest.json"
  : >"$bridge/host.py"
  ( unset WSL_DISTRO_NAME; windows_theme_darkreader "$bridge" "$dr_win" "$user_data" ) \
    && fail "darkreader bridge registered outside WSL"
  windows_theme_darkreader "$test_root/no-bridge" "$dr_win" "$user_data" && fail "missing bridge accepted"
  : >"$log"
  # Fixed Windows path for the mirrored dir, so assertions are exact.
  dr_win_mnt="$test_root/mnt/c/drtest"
  windows_theme_to_windows_path() { printf 'C:\\drtest\n'; }
  : >"$log"
  WSL_DISTRO_NAME=Distro-1 windows_theme_darkreader "$bridge" "$dr_win_mnt" "$user_data" \
    || fail "darkreader bridge failed: $windows_theme_error"
  [[ "$windows_theme_darkreader_extension" == 'C:\drtest\extension' ]] \
    || fail "extension path: $windows_theme_darkreader_extension"
  (( windows_theme_darkreader_loaded == 0 )) || fail "reported loaded with no profile entry"
  cmp -s "$bridge/extension/manifest.json" "$dr_win_mnt/extension/manifest.json" || fail "extension not mirrored"
  want_bat=$(printf '@echo off\r\nwsl.exe -d Distro-1 --exec "%s" "%s/host.py" %%*\r\n' "$(command -v python3)" "$bridge"; echo x)
  [[ "$(cat "$dr_win_mnt/host.bat"; echo x)" == "$want_bat" ]] \
    || fail "host.bat wrong: $(cat -A "$dr_win_mnt/host.bat")"
  [[ "$(jq -r '.path, .type, .allowed_origins[0]' "$dr_win_mnt/host.json" | tr '\n' ' ')" \
      == 'C:\drtest\host.bat stdio chrome-extension://eimadpbcbfnmbkopoojfekhnkhdbieeh/ ' ]] \
    || fail "host.json wrong: $(cat "$dr_win_mnt/host.json")"
  grep -qx 'HKCU\\Software\\Google\\Chrome\\NativeMessagingHosts\\com.chong.darkreader_theme' "$log" \
    || fail "native host not registered: $(cat "$log")"
  grep -qx 'C:\\drtest\\host.json' "$log" || fail "registry points elsewhere"
  # Loaded detection: unpacked from that path, case-insensitive, with permission.
  prefs="$user_data/Default/Secure Preferences"
  printf '{"extensions":{"settings":{"eimadpbcbfnmbkopoojfekhnkhdbieeh":{"path":"eimadpbcbfnmbkopoojfekhnkhdbieeh\\\\4.9.135_0","active_permissions":{"api":["storage"]}}}}}' >"$prefs"
  windows_theme_darkreader_is_loaded "$user_data" eimadpbcbfnmbkopoojfekhnkhdbieeh 'C:\drtest\extension' \
    && fail "Web Store Dark Reader counted as the fork"
  printf '{"extensions":{"settings":{"eimadpbcbfnmbkopoojfekhnkhdbieeh":{"path":"c:\\\\DRTEST\\\\extension","active_permissions":{"api":["storage"]}}}}}' >"$prefs"
  windows_theme_darkreader_is_loaded "$user_data" eimadpbcbfnmbkopoojfekhnkhdbieeh 'C:\drtest\extension' \
    && fail "fork without nativeMessaging counted as loaded"
  printf '{"extensions":{"settings":{"eimadpbcbfnmbkopoojfekhnkhdbieeh":{"path":"c:\\\\DRTEST\\\\extension","active_permissions":{"api":["storage","nativeMessaging"]}}}}}' >"$prefs"
  windows_theme_darkreader_is_loaded "$user_data" eimadpbcbfnmbkopoojfekhnkhdbieeh 'C:\drtest\extension' \
    || fail "loaded fork not detected"
  echo '{broken' >"$prefs"
  windows_theme_darkreader_is_loaded "$user_data" eimadpbcbfnmbkopoojfekhnkhdbieeh 'C:\drtest\extension' \
    && fail "malformed preferences counted as loaded"
  unset -f windows_theme_to_windows_path
  source "$script_dir/lib/windows-theme.sh"
fi

# --- G560 speaker lighting ---
(
  windows_theme_to_windows_path() { printf '%s\n' "C:\\it's\\g560-lighting.ps1"; }
  windows_theme_powershell() { printf '%s' "$1" >"$test_root/g560.ps"; }
  windows_theme_g560 1f226a || fail "g560 colour rejected: $windows_theme_error"
  [[ "$(<"$test_root/g560.ps")" == "& 'C:\\it''s\\g560-lighting.ps1' '1f226a'; exit \$LASTEXITCODE" ]] \
    || fail "g560 command: $(<"$test_root/g560.ps")"
  rm "$test_root/g560.ps"
  for bad in '' '#1f226a' 1f226 "1f226a'; calc"; do
    windows_theme_g560 "$bad" && fail "g560 accepted '$bad'"
    [[ ! -e "$test_root/g560.ps" ]] || fail "g560 ran PowerShell for '$bad'"
  done
  # Exit status passes through (3 = not connected); the last line is the reason.
  windows_theme_powershell() { printf 'zone 0: fixed\r\nG560 not connected\r\n'; return 3; }
  rc=0; windows_theme_g560 1f226a || rc=$?
  [[ $rc -eq 3 && "$windows_theme_error" == "G560 not connected" ]] \
    || fail "g560 failure gave $rc '$windows_theme_error'"
  windows_theme_powershell() { return 1; }
  windows_theme_g560 1f226a && fail "g560 swallowed a failure"
  [[ -n "$windows_theme_error" ]] || fail "g560 failure without a reason"
) || exit 1

# --- Raycast theme catalogue ---
rc_file="$test_root/raycast/raycast-themes.json"
( unset WSL_DISTRO_NAME; printf 'nord\tNord\tdark\n' | windows_theme_raycast_catalog "$rc_file" /x/set-theme.sh nord ) \
  && fail "raycast catalogue written outside WSL"
printf '' | WSL_DISTRO_NAME=D windows_theme_raycast_catalog "$rc_file" /x/set-theme.sh nord \
  && fail "empty theme list accepted"
printf 'Bad Slug\tX\tdark\n' | WSL_DISTRO_NAME=D windows_theme_raycast_catalog "$rc_file" /x/set-theme.sh nord \
  && fail "list of only invalid themes accepted"
[[ ! -e "$rc_file" ]] || fail "raycast catalogue written for an unusable list"
printf 'flexoki-light\tFlexoki Light\tlight\nBad Slug\tX\tdark\n$(evil)\tY\tdark\nnord\tNord "Q"\tdark\nsepia\tSepia\tsepia\nshort\tShort\n' \
  | WSL_DISTRO_NAME=Distro-1 windows_theme_raycast_catalog "$rc_file" '/home/u/set-theme.sh' nord \
  || fail "raycast catalogue failed: $windows_theme_error"
[[ "$(jq -c . "$rc_file")" == '{"distro":"Distro-1","setTheme":"/home/u/set-theme.sh","current":"nord","themes":[{"slug":"flexoki-light","title":"Flexoki Light","mode":"light"},{"slug":"nord","title":"Nord \"Q\"","mode":"dark"}]}' ]] \
  || fail "catalogue wrong: $(cat "$rc_file")"
[[ -z "$(find "$(dirname "$rc_file")" -name '*.tmp')" ]] || fail "temp file left behind"

echo "windows-theme: all tests passed"
