#!/usr/bin/env bash
# Windows-side theming for set-theme when it runs inside WSL. Every function is
# a no-op outside WSL (no interop binaries), so set-theme on Linux and macOS is
# unaffected. Depends on WSL interop (reg.exe, powershell.exe, wslpath) and on
# the Windows apps themselves; each consumer degrades to a skip when they are
# absent. No work at source time.
#
# The interop calls go through windows_theme_reg / windows_theme_powershell so
# tests can replace them with fakes.

windows_theme_reg() { reg.exe "$@"; }
windows_theme_powershell() {
  powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -Command "$1"
}

# windows_theme_powershell_escape <text>: text for use inside a single-quoted
# PowerShell string. PowerShell treats ' and the Unicode single quotes alike;
# double each.
windows_theme_powershell_escape() {
  local text="$1" q
  for q in "'" $'\u2018' $'\u2019' $'\u201a' $'\u201b'; do
    text=${text//"$q"/"$q$q"}
  done
  printf '%s\n' "$text"
}

# windows_theme_home -> the Windows user profile as a WSL path: the ~/win
# symlink this repo's machine setup creates (also used by
# run_after_sync-windows-wezterm.sh). Deliberately no fallback that asks
# Windows: a sandboxed HOME (tests, scratch runs) must never reach the real
# Windows profile. Fails outside WSL or without the link.
windows_theme_home() {
  [[ -n "${WSL_DISTRO_NAME:-}" ]] || return 1
  local home="${SET_THEME_WINDOWS_HOME:-$HOME/win}"
  [[ -d "$home" ]] || return 1
  printf '%s\n' "$home"
}

# windows_theme_obsidian_vaults <obsidian.json> -> one WSL path per vault
# Obsidian on Windows knows about. Unconvertible or missing paths are dropped.
windows_theme_obsidian_vaults() {
  local registry="$1" vault
  [[ -f "$registry" ]] && command -v jq &>/dev/null || return 0
  while IFS= read -r vault; do
    vault=${vault%$'\r'}
    [[ -n "$vault" ]] || continue
    vault=$(windows_theme_to_wsl_path "$vault") || continue
    [[ -d "$vault" ]] && printf '%s\n' "$vault"
  done < <(jq -r '.vaults // {} | .[] | .path // empty' "$registry" 2>/dev/null)
  return 0
}

# C:\Users\x -> /mnt/c/Users/x. wslpath does this when present; the fallback
# covers drive-letter paths so tests and odd setups still work.
windows_theme_to_wsl_path() {
  local win_path="$1" drive rest
  if command -v wslpath &>/dev/null && wslpath -u "$win_path" 2>/dev/null; then
    return 0
  fi
  [[ "$win_path" =~ ^([A-Za-z]):[\\/](.*)$ ]] || return 1
  drive=$(tr '[:upper:]' '[:lower:]' <<<"${BASH_REMATCH[1]}")
  rest=${BASH_REMATCH[2]//\\//}
  printf '/mnt/%s/%s\n' "$drive" "$rest"
}

windows_theme_to_windows_path() {
  command -v wslpath &>/dev/null || return 1
  wslpath -w "$1" 2>/dev/null
}

# windows_theme_chrome_frame_hex <manifest.json> -> #rrggbb of theme.colors.frame
windows_theme_chrome_frame_hex() {
  local manifest="$1" rgb
  [[ -f "$manifest" ]] && command -v jq &>/dev/null || return 1
  rgb=$(jq -er '
    .theme.colors.frame
    | select(type == "array" and length >= 3)
    | .[0:3]
    | select(all(.[]; type == "number" and . >= 0 and . <= 255))
    | map(floor | tostring) | join(" ")
  ' "$manifest" 2>/dev/null) || return 1
  # shellcheck disable=SC2086 # three validated integers
  printf '#%02x%02x%02x\n' $rgb
}

# windows_theme_chrome_policy <#rrggbb>: Chrome's BrowserThemeColor policy
# makes Chrome generate its theme from one colour. Windows Chrome refuses
# silent installs of local .crx themes (only Web Store extensions), so this is
# the scriptable route. Side effect: Chrome shows "Managed by your
# organization". Applies when Chrome next starts.
#
# Windows grants ordinary users only read access under HKCU\Software\Policies,
# so the key needs a one-time elevated setup (WINDOWS_THEME_CHROME_POLICY_SETUP,
# run in an admin PowerShell) that creates it and gives the user write access;
# every later switch then needs no elevation. Returns 2 when that is missing.
WINDOWS_THEME_CHROME_POLICY_KEY='HKCU\Software\Policies\Google\Chrome'
# shellcheck disable=SC2016 # PowerShell, expanded by PowerShell
WINDOWS_THEME_CHROME_POLICY_SETUP='$ErrorActionPreference = "Stop"; if (-not ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole("Administrators")) { throw "Run this in an elevated PowerShell (Run as administrator)" }; $k = "HKCU:\Software\Policies\Google\Chrome"; New-Item $k -Force | Out-Null; $a = Get-Acl $k; $a.SetAccessRule((New-Object System.Security.AccessControl.RegistryAccessRule($env:USERNAME, "FullControl", "ContainerInherit", "None", "Allow"))); Set-Acl $k $a; "Chrome policy key ready"'
windows_theme_chrome_policy() {
  local colour="$1"
  windows_theme_error=""
  [[ "$colour" =~ ^#[0-9a-fA-F]{6}$ ]] || { windows_theme_error="invalid colour: $colour"; return 1; }
  command -v reg.exe &>/dev/null || { windows_theme_error="reg.exe not available"; return 1; }
  local out
  out=$(windows_theme_reg add "$WINDOWS_THEME_CHROME_POLICY_KEY" \
    /v BrowserThemeColor /t REG_SZ /d "$colour" /f 2>&1) && return 0
  if [[ "$out" == *"ccess is denied"* ]]; then
    windows_theme_error="policy key not writable; one-time setup needed"
    return 2
  fi
  windows_theme_error="reg.exe could not write BrowserThemeColor"
  return 1
}

# windows_theme_wallpaper_needs_convert <file>: Windows' wallpaper API reliably
# takes only JPEG/PNG/BMP; anything else is converted first.
windows_theme_wallpaper_needs_convert() {
  local ext="${1##*.}"
  ext=$(tr '[:upper:]' '[:lower:]' <<<"$ext")
  case "$ext" in jpg|jpeg|png|bmp) return 1 ;; *) return 0 ;; esac
}

# windows_theme_stage_wallpaper <source> <dest-dir>: copies (or converts to
# PNG) the image onto the Windows filesystem, since Windows cannot read
# wallpaper from the WSL filesystem reliably. Sets windows_theme_staged to the
# staged path; call it directly, not in $(...), so windows_theme_error reaches
# the caller. Older images stay until windows_theme_prune_wallpapers runs after
# the new one is applied, so a failure never leaves Windows pointing at nothing.
windows_theme_stage_wallpaper() {
  local source="$1" dest_dir="$2" name dest tmp
  windows_theme_error=""
  windows_theme_staged=""
  [[ -f "$source" ]] || { windows_theme_error="no wallpaper at $source"; return 1; }
  mkdir -p "$dest_dir" || { windows_theme_error="cannot create $dest_dir"; return 1; }
  name=$(basename -- "$source")
  if windows_theme_wallpaper_needs_convert "$source"; then
    dest="$dest_dir/${name%.*}.png"
    tmp="$dest_dir/.staging.$$.png"
    if command -v magick &>/dev/null; then
      magick "$source[0]" "$tmp" &>/dev/null
    elif command -v convert &>/dev/null; then
      convert "$source[0]" "$tmp" &>/dev/null
    elif command -v ffmpeg &>/dev/null; then
      ffmpeg -loglevel error -y -i "$source" -frames:v 1 "$tmp" &>/dev/null
    fi
    if [[ ! -s "$tmp" ]]; then
      rm -f -- "$tmp"
      windows_theme_error="cannot convert $name to PNG (needs ImageMagick or ffmpeg)"
      return 1
    fi
  else
    dest="$dest_dir/$name"
    tmp="$dest_dir/.staging.$$.${name##*.}"
    cp -- "$source" "$tmp" || { rm -f -- "$tmp"; windows_theme_error="cannot copy $name"; return 1; }
  fi
  mv -f -- "$tmp" "$dest" || { rm -f -- "$tmp"; windows_theme_error="cannot write $dest"; return 1; }
  windows_theme_staged="$dest"
}

# windows_theme_prune_wallpapers <dir> <keep>: remove every other staged image.
windows_theme_prune_wallpapers() {
  local dir="$1" keep file
  keep=$(basename -- "$2")
  for file in "$dir"/*; do
    [[ -f "$file" && "$(basename -- "$file")" != "$keep" ]] && rm -f -- "$file"
  done
  return 0
}

# windows_theme_set_wallpaper <staged-file>: forces REG_SZ WallpaperStyle=2 and
# TileWallpaper=0 (Stretch), then applies the image via SystemParametersInfo
# (SPI_SETDESKWALLPAPER, persist + broadcast).
windows_theme_set_wallpaper() {
  local win_path
  windows_theme_error=""
  command -v powershell.exe &>/dev/null || { windows_theme_error="powershell.exe not available"; return 1; }
  win_path=$(windows_theme_to_windows_path "$1") || { windows_theme_error="cannot map $1 to a Windows path"; return 1; }
  win_path=$(windows_theme_powershell_escape "$win_path")
  windows_theme_powershell "
\$ErrorActionPreference = 'Stop'
New-ItemProperty -Path 'HKCU:\Control Panel\Desktop' -Name WallpaperStyle -Value '2' -PropertyType String -Force | Out-Null
New-ItemProperty -Path 'HKCU:\Control Panel\Desktop' -Name TileWallpaper -Value '0' -PropertyType String -Force | Out-Null
Add-Type -TypeDefinition 'using System.Runtime.InteropServices; public static class SetThemeWallpaper { [DllImport(\"user32.dll\", SetLastError = true, CharSet = CharSet.Unicode)] public static extern bool SystemParametersInfo(int a, int b, string c, int d); }'
if (-not [SetThemeWallpaper]::SystemParametersInfo(20, 0, '$win_path', 3)) { exit 1 }
" >/dev/null 2>&1 || { windows_theme_error="could not apply Windows wallpaper"; return 1; }
}

# windows_theme_set_lock_screen <staged-file>: the current user's lock screen
# picture, through the WinRT LockScreen API (no elevation; it also switches
# Windows Spotlight off). Windows PowerShell 5.1 cannot await WinRT calls
# directly, hence the AsTask reflection.
windows_theme_set_lock_screen() {
  local win_path
  windows_theme_error=""
  command -v powershell.exe &>/dev/null || { windows_theme_error="powershell.exe not available"; return 1; }
  win_path=$(windows_theme_to_windows_path "$1") || { windows_theme_error="cannot map $1 to a Windows path"; return 1; }
  win_path=$(windows_theme_powershell_escape "$win_path")
  windows_theme_powershell "
\$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Runtime.WindowsRuntime
[void][Windows.System.UserProfile.LockScreen, Windows.System.UserProfile, ContentType = WindowsRuntime]
[void][Windows.Storage.StorageFile, Windows.Storage, ContentType = WindowsRuntime]
function Get-AsTask(\$parameterType) {
  [System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object {
    \$_.Name -eq 'AsTask' -and \$_.GetParameters().Count -eq 1 -and \$_.GetParameters()[0].ParameterType.Name -eq \$parameterType
  } | Select-Object -First 1
}
\$open = (Get-AsTask 'IAsyncOperation\`1').MakeGenericMethod([Windows.Storage.StorageFile])
\$file = \$open.Invoke(\$null, @([Windows.Storage.StorageFile]::GetFileFromPathAsync('$win_path'))).GetAwaiter().GetResult()
\$set = (Get-AsTask 'IAsyncAction').Invoke(\$null, @([Windows.System.UserProfile.LockScreen]::SetImageFileAsync(\$file)))
[void]\$set.GetAwaiter().GetResult()
" >/dev/null 2>&1 || { windows_theme_error="Windows refused the lock screen image"; return 1; }
}

# windows_theme_set_colour_mode <light|dark>: the Settings app's "app mode" and
# "Windows mode". The registry alone only reaches apps at their next start;
# the WM_SETTINGCHANGE "ImmersiveColorSet" broadcast (what Settings sends) makes
# Explorer, the taskbar and running apps such as Chrome switch live.
windows_theme_set_colour_mode() {
  local key='HKCU\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' light
  windows_theme_error=""
  case "$1" in
    light) light=1 ;;
    dark) light=0 ;;
    *) windows_theme_error="invalid colour mode: $1"; return 1 ;;
  esac
  command -v reg.exe &>/dev/null || { windows_theme_error="reg.exe not available"; return 1; }
  windows_theme_reg add "$key" /v AppsUseLightTheme /t REG_DWORD /d "$light" /f >/dev/null 2>&1 \
    && windows_theme_reg add "$key" /v SystemUsesLightTheme /t REG_DWORD /d "$light" /f >/dev/null 2>&1 \
    || { windows_theme_error="reg.exe could not write $key"; return 1; }
  command -v powershell.exe &>/dev/null || return 0
  windows_theme_powershell "
Add-Type -TypeDefinition 'using System; using System.Runtime.InteropServices; public static class SetThemeBroadcast { [DllImport(\"user32.dll\", CharSet = CharSet.Unicode)] public static extern IntPtr SendMessageTimeout(IntPtr h, uint m, UIntPtr w, string l, uint f, uint t, out UIntPtr r); }'
\$r = [UIntPtr]::Zero
[void][SetThemeBroadcast]::SendMessageTimeout([IntPtr]0xffff, 0x1A, [UIntPtr]::Zero, 'ImmersiveColorSet', 2, 1000, [ref]\$r)
" >/dev/null 2>&1 || true
}

# windows_theme_g560 <RRGGBB>: sets a Logitech G560 attached to Windows to one
# LED colour (g560-lighting.ps1; WSL has no access to the HID device). Returns
# g560-lighting's exit status: 0 applied, 3 no G560 connected, else a failure
# described in windows_theme_error.
windows_theme_g560_script="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/g560-lighting.ps1"
windows_theme_g560() {
  local colour="$1" script output rc=0
  windows_theme_error=""
  [[ "$colour" =~ ^[0-9a-fA-F]{6}$ ]] || { windows_theme_error="invalid colour: $colour"; return 1; }
  command -v powershell.exe &>/dev/null || { windows_theme_error="powershell.exe not available"; return 1; }
  script=$(windows_theme_to_windows_path "$windows_theme_g560_script") \
    || { windows_theme_error="cannot map $windows_theme_g560_script to a Windows path"; return 1; }
  script=$(windows_theme_powershell_escape "$script")
  output=$(windows_theme_powershell "& '$script' '$colour'; exit \$LASTEXITCODE" 2>&1) || rc=$?
  (( rc == 0 )) && return 0
  output=${output//$'\r'/}
  windows_theme_error=${output##*$'\n'}
  [[ -n "$windows_theme_error" ]] || windows_theme_error="g560-lighting.ps1 failed (exit $rc)"
  return "$rc"
}

# windows_theme_tauri_explorer <themes-src-dir> <config-dir> <slug>: Windows
# Tauri Explorer reads %APPDATA%\tauri-explorer (dirs::config_dir), not the WSL
# copy, and watches it live. Mirrors the chezmoi-managed theme stylesheets
# there and sets "theme" in its settings.json, keeping every other key. A
# missing settings.json is not created: the app would then prefer it over the
# settings cached in its WebView, discarding them.
windows_theme_tauri_explorer() {
  local src="$1" dir="$2" slug="$3" settings tmp css
  settings="$dir/settings.json"
  windows_theme_error=""
  [[ -f "$src/$slug.css" ]] || { windows_theme_error="no $slug.css in $src"; return 1; }
  [[ -f "$settings" ]] || { windows_theme_error="no $settings; change any setting in the app once"; return 1; }
  command -v jq &>/dev/null || { windows_theme_error="jq not installed"; return 1; }
  mkdir -p "$dir/themes" || { windows_theme_error="cannot create $dir/themes"; return 1; }
  for css in "$src"/*.css; do
    cmp -s "$css" "$dir/themes/${css##*/}" 2>/dev/null && continue
    cp -- "$css" "$dir/themes/${css##*/}" || { windows_theme_error="cannot copy ${css##*/}"; return 1; }
  done
  tmp="$dir/.settings.json.set-theme.$$"
  if ! jq --arg t "$slug" '.theme = $t' "$settings" >"$tmp" 2>/dev/null || [[ ! -s "$tmp" ]]; then
    rm -f -- "$tmp"
    windows_theme_error="could not update $settings (malformed JSON?)"
    return 1
  fi
  mv -f -- "$tmp" "$settings" || { rm -f -- "$tmp"; windows_theme_error="cannot write $settings"; return 1; }
}

# windows_theme_darkreader <bridge-dir> <win-dir> <chrome-user-data>: lets
# Windows Chrome's Dark Reader follow set-theme through the same patched fork
# and native host the Linux side uses (lib/darkreader-theme.sh). Mirrors the
# fork's unpacked extension onto the Windows filesystem (Chrome loads unpacked
# extensions from there), writes a host.bat that runs the WSL host.py through
# wsl.exe (the host keeps reading the WSL state file set-theme writes), and
# registers it under HKCU NativeMessagingHosts, which needs no elevation.
# While Chrome runs, the host keeps this WSL distro running.
# Sets windows_theme_darkreader_extension (Windows path for Load unpacked) and
# windows_theme_darkreader_loaded (1 once Chrome has the fork loaded).
windows_theme_darkreader() {
  local bridge="$1" dir="$2" user_data="$3" host_name="${DARKREADER_NATIVE_HOST:-com.chong.darkreader_theme}"
  local ext_id="${DARKREADER_EXTENSION_ID:-eimadpbcbfnmbkopoojfekhnkhdbieeh}"
  local python win_dir win_ext tmp
  windows_theme_error=""
  windows_theme_darkreader_extension=""
  windows_theme_darkreader_loaded=0
  [[ -f "$bridge/extension/manifest.json" && -f "$bridge/host.py" ]] \
    || { windows_theme_error="Dark Reader bridge not prepared in $bridge"; return 1; }
  python=$(command -v python3) || { windows_theme_error="python3 not installed in WSL"; return 1; }
  command -v reg.exe &>/dev/null && command -v jq &>/dev/null \
    || { windows_theme_error="reg.exe and jq are required"; return 1; }
  [[ -n "${WSL_DISTRO_NAME:-}" ]] || { windows_theme_error="not running under WSL"; return 1; }

  mkdir -p "$dir" || { windows_theme_error="cannot create $dir"; return 1; }
  # Replace the copy only when the fork changed, so a loaded extension is not
  # rewritten underneath Chrome on every switch.
  if ! diff -rq "$bridge/extension" "$dir/extension" &>/dev/null; then
    rm -rf -- "$dir/extension.new"
    cp -r -- "$bridge/extension" "$dir/extension.new" \
      && rm -rf -- "$dir/extension" && mv -- "$dir/extension.new" "$dir/extension" \
      || { rm -rf -- "$dir/extension.new"; windows_theme_error="cannot copy the extension to $dir"; return 1; }
  fi
  win_dir=$(windows_theme_to_windows_path "$dir") || { windows_theme_error="cannot map $dir to a Windows path"; return 1; }
  win_ext="$win_dir\\extension"
  windows_theme_darkreader_extension="$win_ext"

  # wsl.exe does not strip quotes from -d (distro names have no spaces);
  # quoted --exec arguments are fine.
  printf '@echo off\r\nwsl.exe -d %s --exec "%s" "%s" %%*\r\n' \
    "$WSL_DISTRO_NAME" "$python" "$bridge/host.py" >"$dir/host.bat" \
    || { windows_theme_error="cannot write $dir/host.bat"; return 1; }
  tmp="$dir/.host.json.$$"
  jq -n --arg name "$host_name" --arg path "$win_dir\\host.bat" \
    --arg origin "chrome-extension://$ext_id/" \
    '{name: $name, description: "Apply desktop palettes to Dark Reader",
      path: $path, type: "stdio", allowed_origins: [$origin]}' >"$tmp" \
    && mv -f -- "$tmp" "$dir/host.json" \
    || { rm -f -- "$tmp"; windows_theme_error="cannot write $dir/host.json"; return 1; }
  windows_theme_reg add "HKCU\\Software\\Google\\Chrome\\NativeMessagingHosts\\$host_name" \
    /ve /t REG_SZ /d "$win_dir\\host.json" /f >/dev/null 2>&1 \
    || { windows_theme_error="reg.exe could not register the native host"; return 1; }

  windows_theme_darkreader_is_loaded "$user_data" "$ext_id" "$win_ext" \
    && windows_theme_darkreader_loaded=1
  return 0
}

# windows_theme_darkreader_is_loaded <chrome-user-data> <id> <windows-ext-path>:
# some profile has the extension loaded unpacked from that path with the
# nativeMessaging permission granted. Chrome keeps this in Secure Preferences
# (or Preferences) as an absolute Windows path; compared case-insensitively.
windows_theme_darkreader_is_loaded() {
  local user_data="$1" id="$2" want="$3" prefs
  [[ -d "$user_data" ]] || return 1
  while IFS= read -r -d '' prefs; do
    jq -e --arg id "$id" --arg want "$want" '
      .extensions.settings[$id] // empty
      | ((.path // "") | ascii_downcase | rtrimstr("\\")) == ($want | ascii_downcase | rtrimstr("\\"))
        and ((.active_permissions.api // []) | index("nativeMessaging") != null)
    ' "$prefs" >/dev/null 2>&1 && return 0
  done < <(find "$user_data" -maxdepth 2 -type f \( -name Preferences -o -name 'Secure Preferences' \) -print0 2>/dev/null)
  return 1
}

# windows_theme_raycast_catalog <file> <set-theme-path> <current-slug>
# (stdin: "slug<TAB>title<TAB>light|dark" lines): the theme catalogue the
# Raycast "Set Theme" extension (scripts/raycast-set-theme) lists, plus how to
# run set-theme in this WSL distro. Rewritten on every set-theme run so the
# list and the current-theme mark stay true. Malformed lines are dropped.
windows_theme_raycast_catalog() {
  local file="$1" set_theme="$2" current="$3" tmp
  windows_theme_error=""
  [[ -n "${WSL_DISTRO_NAME:-}" ]] || { windows_theme_error="not running under WSL"; return 1; }
  command -v jq &>/dev/null || { windows_theme_error="jq not installed"; return 1; }
  mkdir -p "$(dirname -- "$file")" || { windows_theme_error="cannot create $(dirname -- "$file")"; return 1; }
  tmp="$file.$$.tmp"
  if ! jq -Rn --arg distro "$WSL_DISTRO_NAME" --arg setTheme "$set_theme" --arg current "$current" '
      [inputs | split("\t")
        | select(length == 3 and (.[0] | test("^[a-z0-9][a-z0-9-]*$"))
                 and (.[1] | length > 0) and (.[2] == "light" or .[2] == "dark"))
        | {slug: .[0], title: .[1], mode: .[2]}] as $themes
      | if ($themes | length) == 0 then error("no themes") else
          {distro: $distro, setTheme: $setTheme, current: $current, themes: $themes} end
    ' >"$tmp" 2>/dev/null; then
    rm -f -- "$tmp"
    windows_theme_error="no themes to list"
    return 1
  fi
  mv -f -- "$tmp" "$file" || { rm -f -- "$tmp"; windows_theme_error="cannot write $file"; return 1; }
}
