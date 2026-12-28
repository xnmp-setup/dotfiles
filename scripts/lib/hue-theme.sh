# Philips Hue Play light bar theming from a theme palette.
#
# On dark themes, the light bars power on with the theme's --accent colour
# (deepened via s' = 1 - (1 - s)^3 in `~/.local/bin/hue theme`, at 25% default
# brightness). On light themes, `hue theme --mode light` turns the bars off.
#
# Because the Hue Bridge is reached over local-network HTTPS, the same path
# works identically on Linux (NixOS, Arch), Windows (via WSL, including
# Raycast's Set Theme), and macOS. Machines without Hue credentials, networks
# where the bridge is unreachable, or bridges with no Hue Play light bars exit
# 3 so set-theme stays quiet.

hue_theme_error=""
hue_theme_targets=""

hue_colour_file() {
  printf '%s/hue-lighting/colour\n' "${XDG_STATE_HOME:-$HOME/.local/state}"
}

# Locate the hue CLI. Checked in order: explicit HUE_BIN override (tests),
# PATH, and ~/.local/bin/hue (covers non-interactive / bash -l invocations from
# Raycast/wsl.exe where ~/.local/bin may not be on PATH).
hue_theme_bin() {
  if [[ -n "${HUE_BIN:-}" ]]; then
    [[ -x "$HUE_BIN" ]] || return 1
    printf '%s\n' "$HUE_BIN"
    return 0
  fi
  if command -v hue &>/dev/null; then
    command -v hue
    return 0
  fi
  if [[ -x "$HOME/.local/bin/hue" ]]; then
    printf '%s\n' "$HOME/.local/bin/hue"
    return 0
  fi
  return 1
}

# Extract the theme accent from a tauri-explorer palette CSS and store it
# atomically as 6-digit lowercase hex (no '#').
#   hue_write_theme_colour <palette.css> <destination>
hue_write_theme_colour() {
  local palette_file="$1" destination="$2" accent hex temporary

  hue_theme_error=""
  if [[ ! -f "$palette_file" ]]; then
    hue_theme_error="palette not found: $palette_file"
    return 1
  fi
  accent=$(css_var "$palette_file" accent) || true
  if [[ -z "$accent" ]] || ! [[ "$accent" =~ ^#([[:xdigit:]]{3}|[[:xdigit:]]{6})$ ]]; then
    hue_theme_error="palette has no solid accent colour"
    return 1
  fi
  hex=$(norm_hex "$accent")
  hex=$(printf '%s' "$hex" | tr '[:upper:]' '[:lower:]')

  mkdir -p -- "${destination%/*}" || {
    hue_theme_error="cannot create ${destination%/*}"
    return 1
  }
  temporary=$(mktemp "$destination.XXXXXX") || {
    hue_theme_error="cannot create temporary colour file"
    return 1
  }
  if ! printf '%s\n' "$hex" >"$temporary" || ! mv -f -- "$temporary" "$destination"; then
    rm -f -- "$temporary"
    hue_theme_error="cannot write $destination"
    return 1
  fi
}

# Apply a theme to Hue Play light bars via `hue theme`:
#   hue_apply_theme_colour <RRGGBB|""> [dark|light]
# Light mode turns matching light bars off (colour may be empty); dark mode
# powers them on with the deepened accent colour.
# Exit status mirrors `hue theme`:
#   0 = updated one or more light bars (hue_theme_targets holds their names)
#   3 = not installed, unpaired, bridge unreachable, or no light bars exist
#   other = failure described in hue_theme_error
hue_apply_theme_colour() {
  local colour="${1:-}" mode="${2:-dark}" bin output rc=0

  hue_theme_error=""
  hue_theme_targets=""
  case "$mode" in
    dark)
      if ! [[ "$colour" =~ ^#?[[:xdigit:]]{6}$ ]]; then
        hue_theme_error="invalid colour: $colour"
        return 1
      fi
      ;;
    light) ;;
    *) hue_theme_error="invalid theme mode: $mode"; return 1 ;;
  esac
  bin=$(hue_theme_bin) || return 3

  if [[ "$mode" == light ]]; then
    output=$("$bin" theme --mode light --timeout "${HUE_THEME_TIMEOUT:-2.5}" 2>&1) || rc=$?
  else
    output=$("$bin" theme "${colour#\#}" --mode "$mode" --timeout "${HUE_THEME_TIMEOUT:-2.5}" 2>&1) || rc=$?
  fi
  output=${output//$'\r'/}
  if (( rc == 0 )); then
    hue_theme_targets=${output##*$'\n'}
    return 0
  fi
  hue_theme_error=${output##*$'\n'}
  hue_theme_error=${hue_theme_error#hue: }
  [[ -n "$hue_theme_error" ]] || hue_theme_error="hue theme failed (exit $rc)"
  return "$rc"
}

# Keep Windows's native HuePowerWatch state.json in sync with WSL's Hue config
# and active theme so sleep/wake/shutdown works without WSL running.
#   hue_sync_windows_state <windows-home-unix-path> [dark|light] [RRGGBB]
hue_sync_windows_state() {
  local win_home="$1" mode="${2:-}" hex="${3:-}" bin
  local -a extra=()
  [[ -n "$win_home" && -d "$win_home" ]] || return 0
  bin=$(hue_theme_bin) || return 0
  [[ -n "$mode" ]] && extra+=(--mode "$mode")
  [[ -n "$hex" ]] && extra+=(--hex "${hex#\#}")
  "$bin" power sync-windows "$win_home/AppData/Local/hue-lighting/state.json" "${extra[@]}" >/dev/null 2>&1 || true
}
