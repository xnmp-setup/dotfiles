#!/usr/bin/env bash
# Contract tests for lib/drive-wallpaper.sh against a fake Drive folder, and a
# fake powershell.exe for the WSL route.

set -uo pipefail

test_root=$(mktemp -d "${TMPDIR:-/tmp}/drive-wallpaper.XXXXXX")
cleanup() { [[ "$test_root" == */drive-wallpaper.* ]] && rm -rf -- "$test_root"; }
trap cleanup EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }

script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
export HOME="$test_root/home"
unset SET_THEME_DRIVE_WALLPAPER_DIR SET_THEME_WINDOWS_HOME WSL_DISTRO_NAME
mkdir -p "$HOME"
# shellcheck source=lib/windows-theme.sh
source "$script_dir/lib/windows-theme.sh"
# shellcheck source=lib/drive-wallpaper.sh
source "$script_dir/lib/drive-wallpaper.sh"

resolved() { # <slug> <association> <expected content>
  drive_wallpaper_resolve "$1" "$2" || fail "$1 not resolved: $drive_wallpaper_error"
  [[ "$(<"$drive_wallpaper_path")" == "$3" ]] \
    || fail "$1 gave '$(<"$drive_wallpaper_path")', want '$3'"
}

# --- No Drive at all ---
drive_wallpaper_refresh && fail "refresh succeeded without Drive"
drive_wallpaper_resolve nord wp.jpg && fail "resolved without Drive"
drive_wallpaper_available nord wp.jpg && fail "available without Drive"

# --- Each place Drive can be mounted ---
for root in "GDrive" "Library/CloudStorage/GoogleDrive-me@example.com/My Drive" "Google Drive/My Drive"; do
  mkdir -p "$HOME/$root/Pictures/Wallpaper/Theme"
  echo "$root" >"$HOME/$root/Pictures/Wallpaper/Theme/nord.png"
  drive_wallpaper_refresh || fail "Drive not found at $root"
  resolved nord wp.jpg "$root"
  rm -r "${HOME:?}/${root%%/*}" "$HOME/.local"
done

drive="$HOME/GDrive/Pictures/Wallpaper/Theme"
mkdir -p "$drive"

# --- Lookup order: slug, alias, associated filename ---
echo mocha >"$drive/catppuccin-mocha.png"
echo latte >"$drive/catppuccin-latte.jpg"
echo assoc >"$drive/My wall (1).webp"
echo 'by slug' >"$drive/nord.png"
echo 'by association' >"$drive/wp.jpg"
echo x >"$drive/kanagawa.txt"
echo x >"$drive/sakura,1.png"
: >"$drive/sunset.png"
drive_wallpaper_refresh || fail "refresh failed"
resolved catppuccin-mocha crater.png mocha
resolved catppuccin-lavender alpine.png latte
resolved gruvbox 'My wall (1).webp' assoc
resolved nord wp.jpg 'by slug'
for absent in kanagawa sunset aurora 'sakura,1'; do
  drive_wallpaper_available "$absent" none.png && fail "$absent reported available"
done

# --- A replaced image is picked up, at a new path, and the old copy goes ---
before=$drive_wallpaper_path
echo 'by SLUG' >"$drive/nord.png"   # same size
touch -t 203001010000 "$drive/nord.png"
drive_wallpaper_refresh
resolved nord wp.jpg 'by SLUG'
[[ "$drive_wallpaper_path" != "$before" ]] || fail "changed image kept its path"
[[ ! -e "$before" ]] || fail "superseded copy left behind"

# --- Another format for the same theme: newest wins ---
echo jpeg >"$drive/nord.jpg"
touch -t 203101010000 "$drive/nord.jpg"
drive_wallpaper_refresh
resolved nord wp.jpg jpeg

# --- An unchanged image is not copied again ---
stamp=$drive_wallpaper_path
( drive_wallpaper_copy() { fail "copied an unchanged image"; }; resolved nord wp.jpg jpeg ) || exit 1

# --- A failed or partial copy falls back to the last good one ---
echo newer >"$drive/nord.jpg"
touch -t 203201010000 "$drive/nord.jpg"
drive_wallpaper_refresh
(
  drive_wallpaper_copy() { printf n >"$2"; }
  resolved nord wp.jpg jpeg
  [[ -n "$drive_wallpaper_error" ]] || fail "partial copy not reported"
) || exit 1
[[ -f "$stamp" ]] || fail "failed copy removed the last good one"
[[ -z "$(find "$(drive_wallpaper_cache_dir)" -name '.fetch*')" ]] || fail "partial copy left behind"

# --- Drive goes away: copies still resolve, unfetched images do not ---
echo never >"$drive/hackerman.png"
drive_wallpaper_refresh
mv "$HOME/GDrive" "$HOME/unmounted"
drive_wallpaper_refresh && fail "refresh succeeded with Drive gone"
resolved nord wp.jpg jpeg
resolved catppuccin-lavender alpine.png latte
drive_wallpaper_available hackerman none.png || fail "saved listing lost with Drive gone"
drive_wallpaper_resolve hackerman none.png && fail "resolved an image that was never copied"
mv "$HOME/unmounted" "$HOME/GDrive"

# --- Deleted from Drive: the copy stays usable ---
rm "$drive/catppuccin-mocha.png"
drive_wallpaper_refresh
resolved catppuccin-mocha crater.png mocha

# --- A stem never matches a longer theme name's copies ---
echo long >"$drive/rapture-light-lagoon.png"
drive_wallpaper_refresh
resolved rapture-light-lagoon none.png long
drive_wallpaper_available rapture none.png && fail "rapture matched rapture-light-lagoon"

# --- WSL: through PowerShell, only with a Windows home ---
rm -r "$HOME/GDrive" "$HOME/.local"
mkdir -p "$test_root/bin" "$test_root/win"
cat >"$test_root/bin/powershell.exe" <<'PS'
#!/usr/bin/env bash
case "${*: -1}" in
  *GetDrives*) printf "windows\tG:\\\\My Drive\\\\Pictures\r\n5\t1700000000\tnord.png\r\n" ;;
  *"Copy('G:\\My Drive\\Pictures\\nord.png'"*) printf 'win!\n' >"$FAKE_COPY_TARGET" ;;
  *) exit 1 ;;
esac
PS
chmod +x "$test_root/bin/powershell.exe"
PATH="$test_root/bin:$PATH"
drive_wallpaper_refresh && fail "used PowerShell without a Windows home"
export WSL_DISTRO_NAME=Test SET_THEME_WINDOWS_HOME="$test_root/win"
FAKE_COPY_TARGET="$(drive_wallpaper_cache_dir)/.fetch.$$"
export FAKE_COPY_TARGET
windows_theme_to_windows_path() { printf 'W:%s\n' "$1"; }
drive_wallpaper_refresh || fail "WSL listing failed"
resolved nord wp.jpg 'win!'

# --- macOS desktop wallpaper: stretched, path as argument, never script text ---
# shellcheck source=lib/theme-wallpaper.sh
source "$script_dir/lib/theme-wallpaper.sh"
cat >"$test_root/bin/osascript" <<'OSA'
#!/usr/bin/env bash
printf '%s\n' "$@" >"$OSA_LOG"
cat >"$OSA_SCRIPT_LOG"
grep -q 'NSApplication\.sharedApplication' "$OSA_SCRIPT_LOG" \
  && grep -q 'screens\.count === 0' "$OSA_SCRIPT_LOG" \
  && grep -q 'NSImageScaleAxesIndependently' "$OSA_SCRIPT_LOG" \
  && grep -q 'NSWorkspaceDesktopImageScalingKey' "$OSA_SCRIPT_LOG" \
  && grep -q 'setDesktopImageURLForScreenOptionsError' "$OSA_SCRIPT_LOG" \
  && grep -q 'argv\[0\]' "$OSA_SCRIPT_LOG" \
  && [[ -z "${OSA_FAIL:-}" ]]
OSA
chmod +x "$test_root/bin/osascript"
export OSA_LOG="$test_root/osa.log" OSA_SCRIPT_LOG="$test_root/osa.script"
apply_macos_wallpaper '/a "b"/nord.png' || fail "macOS wallpaper failed"
[[ "$(<"$OSA_LOG")" == $'-l\nJavaScript\n-\n/a "b"/nord.png' ]] || fail "osascript argv: $(<"$OSA_LOG")"
! grep -Fq '/a "b"/nord.png' "$OSA_SCRIPT_LOG" || fail "wallpaper path leaked into script text"
OSA_FAIL=1 apply_macos_wallpaper /x.png && fail "macOS wallpaper swallowed a failure"

echo "PASS drive-wallpaper"
