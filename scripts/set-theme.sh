#!/usr/bin/env bash
# Switch all desktop apps to a named theme.
# Usage: set-theme <theme-slug> [--wallpaper <name-or-path>]
#   e.g. set-theme everforest-dark-medium
#        set-theme everforest-dark-medium --wallpaper river_4k
#
# The theme slug is the lowercase-hyphenated form (matching filenames).
# Title Case names are derived automatically for apps that need them.
# The selected identifiers are also written to XDG_STATE_HOME so chezmoi's
# managed config templates preserve this machine-local choice.

set -uo pipefail

set_theme_script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=lib/theme-wallpaper.sh
source "$set_theme_script_dir/lib/theme-wallpaper.sh"
# shellcheck source=lib/chrome-layout.sh
source "$set_theme_script_dir/lib/chrome-layout.sh"
# shellcheck source=lib/chrome-theme.sh
source "$set_theme_script_dir/lib/chrome-theme.sh"
# shellcheck source=lib/agy-theme.sh
source "$set_theme_script_dir/lib/agy-theme.sh"
# shellcheck source=lib/claude-theme.sh
source "$set_theme_script_dir/lib/claude-theme.sh"
# shellcheck source=lib/darkreader-theme.sh
source "$set_theme_script_dir/lib/darkreader-theme.sh"
# shellcheck source=lib/pi-theme.sh
source "$set_theme_script_dir/lib/pi-theme.sh"
# shellcheck source=lib/rex-rune-theme.sh
source "$set_theme_script_dir/lib/rex-rune-theme.sh"
# shellcheck source=lib/rex-windows-theme.sh
source "$set_theme_script_dir/lib/rex-windows-theme.sh"
# shellcheck source=lib/desktop-color-scheme.sh
source "$set_theme_script_dir/lib/desktop-color-scheme.sh"
# shellcheck source=lib/g560-theme.sh
source "$set_theme_script_dir/lib/g560-theme.sh"
# shellcheck source=lib/mako-theme.sh
source "$set_theme_script_dir/lib/mako-theme.sh"
# shellcheck source=lib/starship-theme.sh
source "$set_theme_script_dir/lib/starship-theme.sh"
# shellcheck source=lib/theme-colors.sh
source "$set_theme_script_dir/lib/theme-colors.sh"
# shellcheck source=lib/theme-state.sh
source "$set_theme_script_dir/lib/theme-state.sh"
# shellcheck source=lib/typora-theme.sh
source "$set_theme_script_dir/lib/typora-theme.sh"
# shellcheck source=lib/scrivo-theme.sh
source "$set_theme_script_dir/lib/scrivo-theme.sh"
# shellcheck source=lib/youtube-music-theme.sh
source "$set_theme_script_dir/lib/youtube-music-theme.sh"
# shellcheck source=lib/windows-theme.sh
source "$set_theme_script_dir/lib/windows-theme.sh"
# shellcheck source=lib/drive-wallpaper.sh
source "$set_theme_script_dir/lib/drive-wallpaper.sh"

# Under WSL, the Windows user profile; empty elsewhere. Gates every
# Windows-side section below.
windows_home=$(windows_theme_home 2>/dev/null) || windows_home=""

usage() {
  cat <<'EOF'
Usage: set-theme <theme-slug> [options]

Wallpaper-associated themes accept a unique slug prefix, such as "cosmic"
for "cosmic-dusk".

Options:
  -w, --wallpaper <name-or-path>  Override the theme's associated wallpaper.
                                  An extension is optional for files in
                                  ~/Pictures/Wallpaper.
      --list-wallpapers           List available wallpaper filenames.
      --list-desktop-themes       List complete desktop theme names.
      --list-light-desktop-themes List complete light desktop theme slugs.
      --list-dark-desktop-themes List complete dark desktop theme slugs.
      --restart-chrome            Restart a running Chrome after installing its theme.
  -h, --help                      Show this help.

Examples:
  set-theme everforest-dark-medium
  set-theme gruvbox --wallpaper river_4k
  set-theme nord -w ~/Pictures/Wallpaper/forest.png
EOF
}

title_case() {
  if [[ -n "${theme_titles[$1]:-}" ]]; then
    printf '%s\n' "${theme_titles[$1]}"
    return
  fi
  echo "$1" | tr '-' ' ' | sed 's/\b\(.\)/\u\1/g'
}

list_desktop_themes() {
  local mode="${1:-}" format="${2:-title}"
  local theme title wallpaper_path missing_assets

  # A machine that has never listed Drive does so once here; afterwards the
  # saved listing is used, refreshed by each theme switch.
  drive_wallpaper_load || drive_wallpaper_refresh || true
  while IFS= read -r theme; do
    if [[ "$mode" == light ]]; then
      desktop_theme_is_light "$theme" || continue
    elif [[ "$mode" == dark ]]; then
      ! desktop_theme_is_light "$theme" || continue
    fi
    title=$(title_case "$theme")
    wallpaper_path=""
    wallpaper_path=$(resolve_wallpaper "${theme_wallpapers[$theme]}" 2>/dev/null) || true
    missing_assets=$(desktop_theme_missing_assets \
      "$theme" "$title" "$wallpaper_path")
    if [[ -z "$missing_assets" ]]; then
      if [[ "$format" == slug ]]; then
        printf '%s\n' "$theme"
      else
        printf '%s\n' "$title"
      fi
    fi
  done < <(printf '%s\n' "${!theme_wallpapers[@]}" | sort)
}

slug=""
wallpaper_override=""
wallpaper_override_set=0
restart_chrome=0
while (( $# > 0 )); do
  case "$1" in
    -w|--wallpaper)
      if (( $# < 2 )); then
        echo "Missing value for $1" >&2
        usage >&2
        exit 2
      fi
      wallpaper_override="$2"
      wallpaper_override_set=1
      shift 2
      ;;
    --wallpaper=*)
      wallpaper_override="${1#*=}"
      wallpaper_override_set=1
      shift
      ;;
    --list-wallpapers)
      list_wallpapers
      exit
      ;;
    --list-desktop-themes)
      list_desktop_themes
      exit
      ;;
    --list-light-desktop-themes)
      list_desktop_themes light slug
      exit
      ;;
    --list-dark-desktop-themes)
      list_desktop_themes dark slug
      exit
      ;;
    --restart-chrome)
      restart_chrome=1
      shift
      ;;
    -h|--help)
      usage
      exit
      ;;
    --)
      shift
      if (( $# > 0 )) && [[ -z "$slug" ]]; then
        slug="$1"
        shift
      fi
      if (( $# > 0 )); then
        echo "Unexpected argument: $1" >&2
        exit 2
      fi
      ;;
    -*)
      echo "Unknown option: $1" >&2
      usage >&2
      exit 2
      ;;
    *)
      if [[ -n "$slug" ]]; then
        echo "Unexpected argument: $1" >&2
        usage >&2
        exit 2
      fi
      slug="$1"
      shift
      ;;
  esac
done

list_themes() {
  local found=0
  # Gather slugs from all known theme dirs
  local -A slugs
  for f in ~/.config/ghostty/themes/* \
           ~/.config/tauri-explorer/themes/*.css \
           ~/.config/lite-xl/colors/*.lua \
           ~/.config/micro/colorschemes/*.micro \
           ~/.config/p10k-themes/*.zsh \
           ~/.local/share/chrome-themes/*/manifest.json \
           ~/chrome-themes-*/manifest.json; do
    [[ -f "$f" ]] || continue
    local name
    # For Chrome themes, use parent dir name instead of manifest.json
    if [[ "$(basename "$f")" == "manifest.json" ]]; then
      name=$(basename "$(dirname "$f")")
      name="${name#chrome-themes-}"  # strip prefix if present
    else
      name=$(basename "$f")
      name="${name%.*}"  # strip extension
    fi
    # Normalise to slug
    local s
    s=$(echo "$name" | tr '[:upper:]' '[:lower:]' | tr ' ' '-')
    slugs[$s]=1
  done

  if (( ${#slugs[@]} == 0 )); then
    echo "  (none found)"
    return
  fi

  for s in $(echo "${!slugs[@]}" | tr ' ' '\n' | sort); do
    echo "  $s"
  done
}

if [[ -z "$slug" ]]; then
  usage
  echo ""
  echo "Available themes:"
  list_themes
  exit 0
fi

requested_slug="$slug"
if ! slug=$(resolve_theme_slug "$requested_slug"); then
  exit 2
fi

wallpaper_request="${theme_wallpapers[$slug]:-}"
(( wallpaper_override_set )) && wallpaper_request="$wallpaper_override"
wallpaper_path=""
wallpaper_resolution_error=""
# Google Drive's image for the theme comes first (lib/drive-wallpaper.sh); the
# local association covers machines and themes without one.
if (( ! wallpaper_override_set )) && [[ -n "$wallpaper_request" ]]; then
  drive_wallpaper_refresh || true
  if drive_wallpaper_resolve "$slug" "$wallpaper_request"; then
    wallpaper_path=$drive_wallpaper_path
    [[ -z "$drive_wallpaper_error" ]] \
      || echo "Wallpaper: $drive_wallpaper_error; using the last copy" >&2
  fi
fi
if (( wallpaper_override_set )) || [[ -n "$wallpaper_request" && -z "$wallpaper_path" ]]; then
  if ! wallpaper_path=$(resolve_wallpaper "$wallpaper_request"); then
    if (( wallpaper_override_set )); then
      # An explicit choice is part of the requested operation. Validate it
      # before editing any application config, so failure cannot leave a
      # partially applied theme.
      exit 2
    fi
    wallpaper_resolution_error="associated file not found: $wallpaper_request"
  fi
fi

title=$(title_case "$slug")
missing_theme_assets=$(desktop_theme_missing_assets \
  "$slug" "$title" "$wallpaper_path")
if [[ -n "$missing_theme_assets" ]]; then
  echo "Theme '$title' is not installed completely; no settings were changed." >&2
  echo "Apply the missing chezmoi targets, then retry:" >&2
  while IFS= read -r missing_theme_asset; do
    printf '  - %s\n' "$missing_theme_asset" >&2
  done <<<"$missing_theme_assets"
  exit 2
fi

# css_var, norm_hex, mix, rgb_triplet and pick_readable come from
# lib/theme-colors.sh.

theme_mode="dark"
desktop_theme_is_light "$slug" && theme_mode="light"

theme_state_file=$(desktop_theme_state_file)
vicinae_config="$HOME/.config/vicinae/settings.json"
vicinae_light=$(desktop_theme_read_vicinae_name "$vicinae_config" light || true)
vicinae_dark=$(desktop_theme_read_vicinae_name "$vicinae_config" dark || true)
[[ -n "$vicinae_light" ]] \
  || vicinae_light=$(desktop_theme_read_state_value "$theme_state_file" vicinae_light || true)
[[ -n "$vicinae_dark" ]] \
  || vicinae_dark=$(desktop_theme_read_state_value "$theme_state_file" vicinae_dark || true)
vicinae_light=${vicinae_light:-yosemite-glow}
vicinae_dark=${vicinae_dark:-nord}
# The themes to return to at sunrise and sunset. Kept apart from vicinae_*,
# which follow whatever is picked inside Vicinae.
last_light=$(desktop_theme_read_state_value "$theme_state_file" last_light || true)
last_light=${last_light:-$vicinae_light}
last_dark=$(desktop_theme_read_state_value "$theme_state_file" last_dark || true)
last_dark=${last_dark:-$vicinae_dark}
if [[ "$theme_mode" == "light" ]]; then
  last_light="$slug"
  vicinae_light="$slug"
else
  last_dark="$slug"
  vicinae_dark="$slug"
fi

changed=0
skipped=()
# Reload hints, appended only by sections that actually changed something, so
# the summary reflects what happened rather than listing every known app.
reload=()

echo "Switching all apps to: $title ($slug)"
if [[ "$requested_slug" != "$slug" ]]; then
  echo "  matched theme prefix: $requested_slug → $slug"
fi

# --- WezTerm ---
# Schemes come from two places: inline entries in config.color_schemes —
# historically in wezterm.lua, now in wezterm_appearance.lua — and WezTerm's
# builtin scheme collection. Check the inline table first, then ask wezterm
# itself for a builtin matching "$title" (builtin names vary per wezterm
# version, so probe rather than hardcode). The comparison ignores case and
# punctuation, and tolerates a source-collection suffix, so "Everforest Dark
# Medium" finds "Everforest Dark Medium (Gogh)". The match is smuggled out
# through the Lua error message because show-keys has no other output channel.
# Prints the builtin's real name on success. The sed keeps the line's
# indentation: inside the appearance module the assignment is indented.
wez_builtin_scheme() {
  local want
  want=$(echo "$1" | tr '[:upper:]' '[:lower:]' | tr -cs '[:alnum:]' ' ' | sed 's/^ *//; s/ *$//')
  # The sentinel is assembled at runtime ('WEZ'..'MATCH<') so it never appears
  # literally in argv: wezterm echoes its argv in launch errors, and a literal
  # sentinel there would be "matched" without the Lua ever running.
  local probe_lua="status_update_interval=(function()
    local schemes = wezterm.color.get_builtin_schemes()
    local function norm(s) return (s:lower():gsub('%W+',' '):gsub('^ +',''):gsub(' +$','')) end
    for _, suffix in ipairs({'', ' gogh', ' base16', ' terminal sexy'}) do
      for k in pairs(schemes) do
        if norm(k) == '$want'..suffix then error('WEZ'..'MATCH<'..k..'>') end
      end
    end
    error('WEZNOMATCH')
  end)()"
  # Try every available build: under WSL the Linux wezterm may be the mux-only
  # install (no wezterm-gui, so show-keys cannot run) while wezterm.exe works.
  # -n skips the Windows build's config the way /dev/null does for the Linux
  # build (it cannot open WSL's /dev/null).
  local -a probes=()
  command -v wezterm &>/dev/null && probes+=("wezterm --config-file /dev/null")
  command -v wezterm.exe &>/dev/null && probes+=("wezterm.exe -n")
  local probe match
  for probe in "${probes[@]}"; do
    # wezterm exits non-zero because the probe's error() "fails" the config
    # override — that is expected, so mask it under pipefail.
    match=$({ $probe --config "$probe_lua" show-keys 2>&1 || true; } \
      | grep -m1 -oP 'WEZMATCH<\K[^>]+') && { echo "$match"; return 0; }
  done
  return 1
}
wez_done=0
wez_state="$title"
for config in "$HOME/.config/wezterm/wezterm_appearance.lua" \
              "$HOME/.config/wezterm/wezterm.lua"; do
  [[ -f "$config" ]] || continue
  grep -q "config\.color_scheme = " "$config" || continue
  wez_scheme=""
  if grep -qF "['$title']" "$config"; then
    wez_scheme="$title"
  else
    wez_scheme=$(wez_builtin_scheme "$title") || wez_scheme=""
  fi
  if [[ -n "$wez_scheme" ]]; then
    sed -i "s|^\(\s*\)config\.color_scheme = .*|\1config.color_scheme = '$wez_scheme'|" "$config"
    echo "  ✓ WezTerm → $wez_scheme ($(basename "$config"))"
    reload+=("WezTerm: Ctrl+Shift+, (reloads config)")
    ((changed++))
    wez_done=1
    wez_state="$wez_scheme"
  fi
  break
done
if (( ! wez_done )); then
  skipped+=("WezTerm (no '$title' scheme inline in wezterm config or in wezterm's builtins)")
fi

# --- Lite XL ---
config="$HOME/.config/lite-xl/init.lua"
if [[ -f "$config" ]]; then
  if grep -q 'core.reload_module("colors\.' "$config"; then
    sed -i "s|core.reload_module(\"colors\.[^\"]*\")|core.reload_module(\"colors.$slug\")|" "$config"
    echo "  ✓ Lite XL → colors.$slug"
    reload+=("Lite XL: relaunch")
    ((changed++))
  elif grep -q 'load_first_theme {' "$config"; then
    # init.lua now loads themes through a fallback list; the requested theme
    # goes first and the existing fallbacks keep a missing file from aborting.
    sed -i "s|load_first_theme { \"[^\"]*\"|load_first_theme { \"$slug\"|" "$config"
    echo "  ✓ Lite XL → $slug (load_first_theme)"
    reload+=("Lite XL: relaunch")
    ((changed++))
  else
    skipped+=("Lite XL (no colors.* line in init.lua)")
  fi
else
  skipped+=("Lite XL (no config at $config)")
fi

# --- Micro ---
config="$HOME/.config/micro/settings.json"
if [[ -f "$config" ]]; then
  if grep -q '"colorscheme"' "$config"; then
    sed -i "s|\"colorscheme\": \"[^\"]*\"|\"colorscheme\": \"$slug\"|" "$config"
    echo "  ✓ Micro → $slug"
    reload+=("Micro: relaunch")
    ((changed++))
  else
    skipped+=("Micro (no colorscheme key in settings.json)")
  fi
else
  skipped+=("Micro (no config at $config)")
fi

# --- VS Code ---
config="$HOME/.config/Code/User/settings.json"
if [[ -f "$config" ]]; then
  if grep -q '"workbench.colorTheme"' "$config"; then
    sed -i "s|\"workbench.colorTheme\": \"[^\"]*\"|\"workbench.colorTheme\": \"$title\"|" "$config"
    echo "  ✓ VS Code → $title"
    reload+=("VS Code: restart (new extensions need full restart)")
    ((changed++))
  else
    skipped+=("VS Code (no workbench.colorTheme in settings.json)")
  fi
else
  skipped+=("VS Code (no config at $config)")
fi

# --- Obsidian ---
# The WSL/Linux vault, plus every vault Windows Obsidian knows about (its
# obsidian.json registry).
obsidian_vaults=("$HOME/Vaults/Technical Vault")
if [[ -n "$windows_home" ]]; then
  while IFS= read -r obs_vault; do
    obsidian_vaults+=("$obs_vault")
  done < <(windows_theme_obsidian_vaults "$windows_home/AppData/Roaming/obsidian/obsidian.json")
fi
# Light themes get moonstone, dark ones obsidian
obs_mode="obsidian"
desktop_theme_is_light "$slug" && obs_mode="moonstone"
obs_accent=$(css_var "$HOME/.config/tauri-explorer/themes/$slug.css" accent)
obs_done=()
for obs_vault in "${obsidian_vaults[@]}"; do
  config="$obs_vault/.obsidian/appearance.json"
  obs_name=$(basename -- "$obs_vault")
  if [[ ! -f "$config" ]]; then
    skipped+=("Obsidian (no config at $config)")
  elif ! grep -q '"cssTheme"' "$config"; then
    skipped+=("Obsidian $obs_name (no cssTheme key in appearance.json)")
  else
    # The mode and accent always follow; the community theme only when the
    # vault has it, since Obsidian loads those from <vault>/.obsidian/themes.
    if [[ -d "$obs_vault/.obsidian/themes/$title" ]]; then
      sed -i "s|\"cssTheme\": \"[^\"]*\"|\"cssTheme\": \"$title\"|" "$config"
    else
      skipped+=("Obsidian $obs_name theme ('$title' not installed in the vault; mode and accent set)")
    fi
    sed -i "s|\"theme\": \"[^\"]*\"|\"theme\": \"$obs_mode\"|" "$config"
    if [[ -n "$obs_accent" ]] && grep -q '"accentColor"' "$config"; then
      sed -i "s|\"accentColor\": \"[^\"]*\"|\"accentColor\": \"$obs_accent\"|" "$config"
    fi
    obs_done+=("$obs_name")
  fi
done
if (( ${#obs_done[@]} > 0 )); then
  echo "  ✓ Obsidian → $title ($obs_mode; $(IFS=','; echo "${obs_done[*]}" | sed 's/,/, /g'))"
  reload+=("Obsidian: restart or toggle in Appearance")
  ((changed++))
fi

# --- Tauri Explorer ---
config="$HOME/.config/tauri-explorer/settings.json"
if [[ -f "$config" ]] && command -v jq &>/dev/null; then
  tmp=$(mktemp)
  if jq --arg t "$slug" '.theme = $t' "$config" > "$tmp" 2>/dev/null; then
    mv "$tmp" "$config"
    echo "  ✓ Tauri Explorer → $slug"
    reload+=("Tauri Explorer: relaunch")
    ((changed++))
  else
    rm -f "$tmp"
    skipped+=("Tauri Explorer (jq failed to update settings.json)")
  fi
elif [[ -f "$config" ]]; then
  skipped+=("Tauri Explorer (jq not installed)")
else
  skipped+=("Tauri Explorer (no config at $config)")
fi

# --- YouTube Music Desktop App ---
# The app's supported customization seam is a custom CSS path. Generate that
# file from the same palette as the rest of the desktop; no Electron patch or
# vendored web-app stylesheet is required.
ytmusic_config_dir="$HOME/.config/YouTube Music Desktop App"
ytmusic_palette="$HOME/.config/tauri-explorer/themes/$slug.css"
ytmusic_css="$ytmusic_config_dir/theme.css"
if [[ -d "$ytmusic_config_dir" ]] || command -v youtube-music-desktop-app &>/dev/null; then
  if youtube_music_generate_theme \
    "$ytmusic_palette" "$slug" "$theme_mode" "$ytmusic_css"; then
    echo "  ✓ YouTube Music → $slug"
    reload+=("YouTube Music: relaunch")
    ((changed++))
  else
    skipped+=("YouTube Music ($youtube_music_theme_error)")
  fi
else
  skipped+=("YouTube Music (not installed)")
fi

# --- Scrivo (TyporaClone) ---
scrivo_config="${XDG_CONFIG_HOME:-$HOME/.config}/dev.scrivo.editor"
if [[ -d "$HOME/Repos/TyporaClone" || -d "$scrivo_config" ]] \
  || command -v scrivo &>/dev/null; then
  if scrivo_apply_theme "$HOME/.config/tauri-explorer/themes" "$scrivo_config" "$slug" "$theme_mode"; then
    echo "  ✓ Scrivo (TyporaClone) → $title"
    reload+=("Scrivo (TyporaClone): relaunch")
    ((changed++))
  else
    skipped+=("Scrivo (TyporaClone) (${scrivo_theme_error:-cannot write theme catalog})")
  fi
else
  skipped+=("Scrivo (TyporaClone) (not installed)")
fi

# --- Typora ---
# Typora cannot reload a theme or be told to switch one, and it rewrites its
# own profile on exit (see lib/typora-theme.sh). So the current theme is
# written twice: as "<slug>.css" for the Themes menu, and as the fixed
# "desktop.css" that the profile is pointed at. Once "Desktop" is selected,
# every later switch is a stylesheet rewrite that takes effect on relaunch.
typora_palette="$HOME/.config/tauri-explorer/themes/$slug.css"
typora_ansi=$(typora_ghostty_theme_for "$slug") || typora_ansi=""
typora_obsidian=$(typora_obsidian_theme_for "$slug") || typora_obsidian=""
typora_roots=()
while IFS= read -r typora_root; do
  typora_roots+=("$typora_root")
done < <(typora_config_roots)
[[ -n "$windows_home" && -d "$windows_home/AppData/Roaming/Typora" ]] \
  && typora_roots+=("$windows_home/AppData/Roaming/Typora")
if (( ${#typora_roots[@]} == 0 )); then
  skipped+=("Typora (not installed, or never launched)")
else
  typora_ok=1
  typora_note=""
  for typora_root in "${typora_roots[@]}"; do
    typora_themes="$typora_root/themes"
    if ! typora_generate_theme "$typora_palette" "$typora_ansi" "$typora_obsidian" "$slug" \
        "$typora_themes/$slug.css" \
      || ! typora_publish_desktop "$typora_themes" "$slug"; then
      typora_ok=0
      skipped+=("Typora (${typora_theme_error:-cannot write $typora_themes})")
      continue
    fi

    typora_profile="$typora_root/profile.data"
    if [[ ! -f "$typora_profile" ]]; then
      # macOS keeps preferences in its defaults database, not profile.data.
      typora_note="choose Themes → Desktop once"
      continue
    fi
    typora_select_theme "$typora_profile" "$TYPORA_DESKTOP_THEME" \
      "$(css_var "$typora_palette" background-solid)"
    case $? in
      0) ;;
      2)
        if [[ "$(typora_selected_theme "$typora_profile")" == "$TYPORA_DESKTOP_THEME.css" ]]; then
          typora_note="restart to see it"
        else
          typora_note="choose Themes → Desktop once, then it follows set-theme"
        fi
        ;;
      *)
        typora_ok=0
        skipped+=("Typora ($typora_theme_error; stylesheet written, choose Themes → Desktop)")
        ;;
    esac
  done
  if (( typora_ok )); then
    echo "  ✓ Typora → $slug (Desktop theme)"
    reload+=("Typora: ${typora_note:-applies at next launch}")
    ((changed++))
  fi
fi

# --- Chrome (deferred until the final application phase) ---
# Chrome keeps exactly one theme installed at a time and offers no way to
# reload an unpacked theme from disk, so "switching" the theme really means
# installing a different extension. The only silent, scriptable install path
# is the *external extension* mechanism: pack the theme directory into a
# .crx signed with a per-machine key, then drop a descriptor where the
# browser scans for external extensions (per-user "External Extensions" on
# macOS and Chromium-branded builds; /usr/share/google-chrome/extensions for
# branded Chrome on Linux). The browser reads that at startup and installs
# (or updates) the extension without any UI.
#
# The signing key is generated once per machine and reused, which keeps the
# extension ID stable — that is what makes every later switch an *update* of
# the same extension rather than a fresh install.
#
# Two constraints follow from the mechanism and cannot be worked around:
#   1. a theme change only lands when the browser next launches (hence the
#      optional restart prompt at the end of this section);
#   2. the very first install on a machine is a genuinely new extension, so
#      Chrome may show a one-time consent/"added to Chrome" bubble. Every
#      switch after that is silent, because it is an update.
chrome_theme_dir="$HOME/chrome-themes-$slug"
# Also check alternate location
[[ ! -d "$chrome_theme_dir" ]] && chrome_theme_dir="$HOME/.local/share/chrome-themes/$slug"

apply_chrome_theme() {
# First Chromium-family binary on PATH. It is both the packer (--pack-extension
# is a short-lived mode that works alongside a running browser) and, if the
# restart prompt is accepted, the browser we relaunch.
chrome_bin=""
for c in google-chrome-stable google-chrome chromium chromium-browser \
         vivaldi microsoft-edge brave; do
  chrome_bin=$(command -v "$c" 2>/dev/null) && break
  chrome_bin=""
done

if [[ ! -d "$chrome_theme_dir" ]]; then
  skipped+=("Chrome (no theme dir found for $slug)")
elif [[ -z "$chrome_bin" ]]; then
  skipped+=("Chrome (no Chromium-family browser on PATH to pack the theme)")
elif ! command -v openssl &>/dev/null; then
  skipped+=("Chrome (openssl not installed; needed to sign the .crx)")
else
  chrome_state="${XDG_STATE_HOME:-$HOME/.local/state}/chrome-theme"
  chrome_staging="$chrome_state/staging"
  chrome_key="$chrome_state/key.pem"
  chrome_crx="$chrome_state/current.crx"
  mkdir -p "$chrome_state"

  # Fresh staging copy every run. "Cached Theme.pak" is a Chrome-side artefact
  # that ends up in the source dir once a theme has been installed; a stale one
  # inside the .crx would win over the manifest's colours.
  rm -rf "$chrome_staging" "$chrome_staging.crx"
  cp -r "$chrome_theme_dir" "$chrome_staging"
  rm -f "$chrome_staging/Cached Theme.pak"

  # Chrome only installs an external extension whose version is newer than the
  # installed one, so the version has to climb on every switch. Each dotted
  # component must be an integer 0-65535: the date parts are reduced to plain
  # integers (0805 -> 805, so no leading zeros) and the counter wraps far below
  # the limit while still breaking ties within the same minute.
  chrome_seq=$(( ( $(cat "$chrome_state/seq" 2>/dev/null || echo 0) + 1 ) % 65536 ))
  printf '%s\n' "$chrome_seq" > "$chrome_state/seq"
  chrome_version="$(date +%Y).$((10#$(date +%m%d))).$((10#$(date +%H%M))).$chrome_seq"

  chrome_manifest="$chrome_staging/manifest.json"
  if command -v jq &>/dev/null; then
    tmp=$(mktemp)
    jq --arg v "$chrome_version" '.version = $v' "$chrome_manifest" > "$tmp" \
      && mv "$tmp" "$chrome_manifest" || rm -f "$tmp"
  else
    sed -i "s|\"version\"\s*:\s*\"[^\"]*\"|\"version\": \"$chrome_version\"|" "$chrome_manifest"
  fi
  # Chrome's New Tab Page derives its shortcut tiles and other elements from
  # the toolbar/NTP background by scaling HSL lightness while keeping HSL
  # saturation (GetContrastingColor). On a light theme a near-white tint with
  # high HSL saturation (#F6FFF8 is 100%) became vivid tiles; dark themes
  # barely move, so only light ones are capped (THEMING.md). Safety net only:
  # shipped manifests already comply. Arrays keep any alpha component.
  if command -v jq &>/dev/null && desktop_theme_is_light "$slug"; then
    for chrome_colour_key in toolbar ntp_background; do
      chrome_hex=$(jq -r --arg k "$chrome_colour_key" '.theme.colors[$k] // empty
        | select(type == "array" and length >= 3) | .[0:3]
        | map(floor | tostring) | join(" ")' "$chrome_manifest" 2>/dev/null) || continue
      [[ -n "$chrome_hex" ]] || continue
      chrome_hex=$(printf '%02x%02x%02x' $chrome_hex)
      chrome_hex=$(cap_saturation "$chrome_hex" 30) || continue
      tmp=$(mktemp)
      jq --arg k "$chrome_colour_key" \
        --argjson r "$((16#${chrome_hex:0:2}))" \
        --argjson g "$((16#${chrome_hex:2:2}))" \
        --argjson b "$((16#${chrome_hex:4:2}))" \
        '.theme.colors[$k] = [$r, $g, $b] + .theme.colors[$k][3:]' \
        "$chrome_manifest" >"$tmp" && mv "$tmp" "$chrome_manifest" || rm -f "$tmp"
    done
  fi

  # Read the version back out: the descriptor's external_version must match the
  # packed manifest exactly or Chrome silently ignores the descriptor.
  chrome_version=$(grep -oP '"version"\s*:\s*"\K[^"]+' "$chrome_manifest" | head -1)

  # Keep one RSA key per machine so ordinary switches remain updates. Rotate it
  # only when Chrome has explicitly blocklisted that external extension ID.
  if [[ ! -f "$chrome_key" ]]; then
    chrome_theme_generate_key "$chrome_key"
  fi

  # Extension ID: SHA-256 of the DER-encoded public key, first 16 bytes, hex
  # digits remapped 0-f -> a-p (Chrome's mpdecimal-ish alphabet).
  chrome_id=$(chrome_theme_extension_id "$chrome_key")
  chrome_blocked_ids=()
  chrome_identity_attempts=0
  while chrome_theme_profile_blocklists_id "$chrome_id"; do
    chrome_blocked_ids+=("$chrome_id")
    ((chrome_identity_attempts += 1))
    if ((chrome_identity_attempts >= 10)) \
      || ! chrome_theme_generate_key "$chrome_key" \
      || ! chrome_id=$(chrome_theme_extension_id "$chrome_key"); then
      chrome_id=""
      break
    fi
  done

  # --pack-extension runs headless and exits; it does not contend with a
  # running browser's profile singleton.
  chrome_pack_out=$("$chrome_bin" --pack-extension="$chrome_staging" \
    --pack-extension-key="$chrome_key" --no-message-box 2>&1)

  if [[ ! -s "$chrome_staging.crx" || ${#chrome_id} -ne 32 ]]; then
    skipped+=("Chrome (packing failed: ${chrome_pack_out:-no .crx produced})")
  else
    mv -f "$chrome_staging.crx" "$chrome_crx"

    chrome_descriptor() {
      cat > "$1" <<EOF
{
  "external_crx": "$chrome_crx",
  "external_version": "$chrome_version"
}
EOF
    }

    chrome_installed=()
    chrome_descriptor_dirs=()

    # Google Chrome on Linux is the odd one out: chromium's chrome_paths.cc
    # gates the per-user "External Extensions" dir to macOS and
    # Chromium-branded builds, so branded Chrome only scans two root-owned
    # dirs; /usr/share/google-chrome/extensions is the documented one. Chrome
    # does not verify the owner (that check is compiled in on macOS only), so
    # a one-time
    #   sudo mkdir -p /usr/share/google-chrome/extensions
    #   sudo chown $USER /usr/share/google-chrome/extensions
    # makes every later switch here work without privileges.
    chrome_sudo_hint=""
    if [[ -d "$HOME/.config/google-chrome" ]]; then
      gc_sys="${SET_THEME_GOOGLE_CHROME_EXTENSION_DIR:-/usr/share/google-chrome/extensions}"
      if [[ -w "$gc_sys" ]] || { [[ -e "$gc_sys/$chrome_id.json" && -w "$gc_sys/$chrome_id.json" ]]; }; then
        chrome_descriptor "$gc_sys/$chrome_id.json"
        chrome_descriptor_dirs+=("$gc_sys")
        chrome_installed+=("google-chrome")
      else
        chrome_sudo_hint="$gc_sys"
      fi
    fi

    # Per-user profile roots that DO scan "External Extensions": every browser
    # on macOS, and Chromium-branded builds on Linux. Only existing dirs are
    # touched, which is also how we avoid branching on the OS.
    while IFS= read -r browser_dir; do
      [[ -d "$browser_dir" ]] || continue
      mkdir -p "$browser_dir/External Extensions"
      chrome_descriptor "$browser_dir/External Extensions/$chrome_id.json"
      chrome_descriptor_dirs+=("$browser_dir/External Extensions")
      chrome_installed+=("$(basename "$browser_dir")")
    done < <(chrome_theme_user_external_roots)

    # Removing an externally installed theme adds its ID to this profile pref.
    # Chrome will then ignore that ID forever, even when its descriptor points
    # to a newer CRX. A fresh signing key gives the replacement a fresh ID and
    # restores unattended installs without modifying Chrome's live profile.
    if (( ${#chrome_blocked_ids[@]} > 0 )); then
      echo "    Chrome had blocked the previous external theme; reset its install identity"
      for blocked_id in "${chrome_blocked_ids[@]}"; do
        for descriptor_dir in "${chrome_descriptor_dirs[@]}"; do
          [[ -e "$descriptor_dir/$blocked_id.json" ]] || continue
          [[ -w "$descriptor_dir" ]] && rm -f -- "$descriptor_dir/$blocked_id.json"
        done
      done
    fi

    echo "  ✓ Chrome → $title (applies at next browser launch)"
    reload+=("Chrome: applies at next launch (or via the restart prompt)")
    if [[ -n "$chrome_sudo_hint" ]]; then
      echo "    Google Chrome needs a ONE-TIME setup before it sees theme switches:"
      echo "      sudo mkdir -p $chrome_sudo_hint && sudo chown $USER $chrome_sudo_hint"
      echo "    then re-run set-theme $slug."
    fi
    if (( ${#chrome_installed[@]} == 0 )) && [[ -z "$chrome_sudo_hint" ]]; then
      echo "    (no Chromium-family browser profile found; .crx written anyway)"
    fi
    ((changed++))

    # CLI callers get a prompt when interactive. UI callers can explicitly
    # request the same controlled restart because Chrome only scans external
    # theme descriptors while starting. Session restore brings the tabs back.
    case "$(basename "$chrome_bin")" in
      google-chrome*|chrome) chrome_proc="chrome" ;;
      chromium*)             chrome_proc="chromium" ;;
      vivaldi*)              chrome_proc="vivaldi-bin" ;;
      microsoft-edge*)       chrome_proc="msedge" ;;
      brave*)                chrome_proc="brave" ;;
      *)                     chrome_proc="$(basename "$chrome_bin")" ;;
    esac
    if pgrep -x "$chrome_proc" &>/dev/null; then
      chrome_should_restart=$restart_chrome
      if (( ! chrome_should_restart )) && [[ -t 0 ]]; then
        read -r -p "    Restart Chrome now to apply? [y/N] " chrome_answer
        [[ "$chrome_answer" =~ ^[Yy]$ ]] && chrome_should_restart=1
      fi
      if (( chrome_should_restart )); then
        # A windowless Chrome is only alive in background mode (an extension
        # with the "background" permission outlives the last window). It
        # still needs the restart to pick up the theme, but must come back
        # without a window. Unknown window counts keep the windowed relaunch.
        chrome_launch=("$chrome_bin")
        if chrome_window_count=$(chrome_layout_window_count "$chrome_proc") \
          && (( chrome_window_count == 0 )); then
          chrome_launch+=(--no-startup-window)
        fi
        chrome_layout=""
        if chrome_layout=$(chrome_layout_snapshot "$chrome_proc"); then
          echo "    saved Chrome workspaces, groups, and focus"
        fi

        pkill -TERM -x "$chrome_proc"
        for _ in $(seq 20); do
          pgrep -x "$chrome_proc" &>/dev/null || break
          sleep 0.5
        done
        # Through the compositor where there is one (see chrome_layout_launch):
        # launched from here it would inherit this shell's environment.
        if chrome_layout_launch "${chrome_launch[@]}"; then
          :
        elif command -v setsid &>/dev/null; then
          setsid -f "${chrome_launch[@]}" &>/dev/null
        else
          nohup "${chrome_launch[@]}" &>/dev/null &
        fi
        if (( ${#chrome_launch[@]} > 1 )); then
          echo "    restarted in the background (no Chrome windows were open)"
        elif [[ -n "$chrome_layout" ]]; then
          if chrome_layout_restore "$chrome_layout"; then
            echo "    restarted; restored Chrome workspaces, groups, and focus"
          else
            echo "    restarted; warning: Chrome layout could not be fully restored"
          fi
        else
          echo "    restarted"
        fi
      fi
    fi
  fi
fi
}

# --- Desktop colour scheme ---
# Chrome and prefers-color-scheme sites follow the portal/gsettings scheme.
# Dark Reader skips already-dark pages, so without this light themes leave
# Google and other sites dark.
if desktop_color_scheme_apply "$theme_mode"; then
  echo "  ✓ Desktop colour scheme → $theme_mode ($(IFS=', '; echo "${desktop_color_scheme_applied[*]}"))"
  reload+=("Desktop colour scheme: apps that follow prefers-color-scheme (Chrome etc.) pick it up live; restart others")
  ((changed++))
else
  skipped+=("Desktop colour scheme ($desktop_color_scheme_error)")
fi
if [[ -n "$windows_home" ]]; then
  if windows_theme_set_colour_mode "$theme_mode"; then
    echo "  ✓ Windows colour mode → $theme_mode (apps and taskbar)"
    ((changed++))
  else
    skipped+=("Windows colour mode ($windows_theme_error)")
  fi
fi

# --- Dark Reader (browser extension) ---
# Dark Reader has no external settings API, and directly editing its live
# LevelDB would corrupt the browser profile. A patched fork adds a
# native-messaging listener that calls the same Extension.changeSettings() path
# as Dark Reader's own UI. It retains the official manifest key/ID, while a
# clean replacement avoids Chrome retaining the Web Store manifest cache.
dr_css="$HOME/.config/tauri-explorer/themes/$slug.css"
if [[ -f "$dr_css" ]] && command -v jq &>/dev/null; then
  bg=$(css_var "$dr_css" background-solid)
  fg=$(css_var "$dr_css" text-primary)
  accent=$(css_var "$dr_css" accent)
  if [[ -n "$bg" && -n "$fg" ]]; then
    # Light themes drive the light scheme; everything else is a dark scheme.
    dr_mode=1
    desktop_theme_is_light "$slug" && dr_mode=0

    dr_dir="$HOME/.local/share/darkreader-themes"
    mkdir -p "$dr_dir"
    dr_file="$dr_dir/$slug.json"
    dr_preset="$chrome_theme_dir/darkreader-$slug.json"

    if [[ -f "$dr_preset" ]]; then
      # Prefer the hand-tuned preset shipped beside the Chrome theme. Add the
      # global enabled flag expected by the old import flow and native bridge.
      tmp=$(mktemp)
      jq '. + {enabled: true}' "$dr_preset" >"$tmp" && mv "$tmp" "$dr_file"
    else
      # Full default theme object with our colour overrides. fontFamily must be
      # non-empty even with useFont off; Dark Reader's validator rejects "".
      jq -n \
        --argjson mode "$dr_mode" \
        --arg bg "$bg" --arg fg "$fg" \
        --arg sel "${accent:-auto}" \
        '{
          enabled: true,
          theme: {
            mode: $mode,
            brightness: 100, contrast: 100, grayscale: 0, sepia: 0,
            useFont: false, fontFamily: "Open Sans", textStroke: 0,
            engine: "dynamicTheme", stylesheet: "",
            darkSchemeBackgroundColor: (if $mode == 1 then $bg else "#181a1b" end),
            darkSchemeTextColor:       (if $mode == 1 then $fg else "#e8e6e3" end),
            lightSchemeBackgroundColor:(if $mode == 0 then $bg else "#dcdad7" end),
            lightSchemeTextColor:      (if $mode == 0 then $fg else "#181a1b" end),
            scrollbarColor: "auto",
            selectionColor: $sel,
            styleSystemControls: true
          }
        }' > "$dr_file"
    fi

    # Dark Reader repaints neutral greys with the hue and HSL saturation of the
    # scheme colours (light scheme: light greys take the background's, dark
    # greys the text's; dark scheme: neutral backgrounds take the background's,
    # neutral text the text's). A near-white tint like #F6FFF8 is ~100%
    # saturated, so grey UI text turned neon. Cap the active pair at 30% — a
    # safety net for generated palettes; shipped presets already comply (see
    # THEMING.md). Runs before the selection mix and customThemes below so
    # both inherit the capped colours.
    if (( dr_mode == 0 )); then
      dr_bg_key=lightSchemeBackgroundColor; dr_fg_key=lightSchemeTextColor
    else
      dr_bg_key=darkSchemeBackgroundColor; dr_fg_key=darkSchemeTextColor
    fi
    dr_cap_bg=$(cap_saturation "$(jq -r --arg k "$dr_bg_key" '.theme[$k]' "$dr_file")" 30) \
      && dr_cap_fg=$(cap_saturation "$(jq -r --arg k "$dr_fg_key" '.theme[$k]' "$dr_file")" 30) \
      && tmp=$(mktemp) \
      && jq --arg bk "$dr_bg_key" --arg fk "$dr_fg_key" \
        --arg bg "#$dr_cap_bg" --arg fg "#$dr_cap_fg" \
        '.theme[$bk] = $bg | .theme[$fk] = $fg' \
        "$dr_file" >"$tmp" && mv "$tmp" "$dr_file"

    # A full-strength accent behind selected text is glaring on a dark page, so
    # dark schemes tint the background with it instead. Applied after either
    # source above, so hand-tuned presets get it too; light schemes keep theirs.
    dr_sel=$(jq -r '.theme | select(.mode == 1) | .selectionColor
      | select(test("^#([0-9a-fA-F]{3}){1,2}$"))' "$dr_file")
    if [[ -n "$dr_sel" ]]; then
      dr_sel_bg=$(jq -r '.theme.darkSchemeBackgroundColor' "$dr_file")
      tmp=$(mktemp)
      jq --arg sel "#$(mix "$dr_sel_bg" "$dr_sel" 30)" '.theme.selectionColor = $sel' \
        "$dr_file" >"$tmp" && mv "$tmp" "$dr_file"
    fi

    # Dark Reader's default settings pin per-site themes for filter-only sites
    # (Google Docs, Office Online, SharePoint, OneDrive): copies of its default
    # theme with mode 1. A per-site theme wins over .theme, so light palettes
    # still inverted those sites to dark. Re-derive them from the palette
    # theme on every switch, keeping the cssFilter engine those sites need.
    # This replaces customThemes wholesale: the bridge cannot read the live
    # settings, so site themes added in Dark Reader's own UI are not kept.
    tmp=$(mktemp)
    jq '.theme as $theme | .customThemes = ([
          "*.officeapps.live.com", "*.sharepoint.com",
          "docs.google.com", "onedrive.live.com"
        ] | map({url: [.], theme: ($theme + {engine: "cssFilter"}), builtIn: true}))' \
      "$dr_file" >"$tmp" && mv "$tmp" "$dr_file"

    if (( dr_mode == 1 )); then
      dr_applied_bg=$(jq -r '.theme.darkSchemeBackgroundColor' "$dr_file")
      dr_applied_fg=$(jq -r '.theme.darkSchemeTextColor' "$dr_file")
    else
      dr_applied_bg=$(jq -r '.theme.lightSchemeBackgroundColor' "$dr_file")
      dr_applied_fg=$(jq -r '.theme.lightSchemeTextColor' "$dr_file")
    fi

    dr_bridge_state="${XDG_STATE_HOME:-$HOME/.local/state}/darkreader-theme-bridge"
    mkdir -p "$dr_bridge_state"
    tmp=$(mktemp "$dr_bridge_state/current.XXXXXX")
    cp "$dr_file" "$tmp" && mv -f "$tmp" "$dr_bridge_state/current.json"

    dr_bridge_dir="$HOME/.local/share/darkreader-theme-bridge"
    dr_extension="$dr_bridge_dir/extension"
    dr_host="$dr_bridge_dir/host.py"
    dr_bridge_prepared=0
    darkreader_bridge_error=""
    if darkreader_bridge_install_from_fork "$dr_extension" \
      && darkreader_bridge_register "$dr_extension" "$dr_host"; then
      dr_bridge_prepared=1
    fi

    echo "  ✓ Dark Reader → $slug (bg $dr_applied_bg, fg $dr_applied_fg)"
    [[ -z "${darkreader_bridge_warning:-}" ]] \
      || echo "    warning: $darkreader_bridge_warning"
    if (( dr_bridge_prepared && darkreader_bridge_loaded )); then
      echo "    applied automatically through the native theme bridge"
    elif (( dr_bridge_prepared )); then
      echo "    INSTALL PATCHED EXTENSION ONCE:"
      echo "      1. Export settings from the existing Dark Reader, if needed"
      echo "      2. Open chrome://extensions and remove the existing Dark Reader"
      echo "      3. Enable Developer mode, then click 'Load unpacked' and select:"
      echo "      $darkreader_bridge_extension_dir"
      echo "         (select 'extension', not its parent; it contains manifest.json)"
      echo "      4. Import the settings you exported"
      echo "    A clean removal prevents Chrome from retaining the Web Store manifest."
      echo "    Fork release: $DARKREADER_FORK_RELEASE_URL"
      reload+=("Dark Reader: complete the one-time Load unpacked setup")
    else
      [[ -z "${darkreader_bridge_error:-}" ]] \
        || echo "    automatic bridge unavailable: $darkreader_bridge_error"
      echo "    Fallback import: Dark Reader → Settings → Manage settings"
      echo "    → Import Settings → $dr_file"
      reload+=("Dark Reader: import the generated JSON (fallback)")
    fi
    ((changed++))
  else
    skipped+=("Dark Reader (could not read colours from $dr_css)")
  fi
elif [[ -f "$dr_css" ]]; then
  skipped+=("Dark Reader (jq not installed)")
else
  skipped+=("Dark Reader (no tauri theme CSS at $dr_css to derive colours)")
fi

# --- Hyprpaper + Hyprlock + greeter wallpaper ---
if [[ -n "$wallpaper_path" ]]; then
  hyprpaper_config="$HOME/.config/hypr/hyprpaper.conf"
  hyprlock_config="$HOME/.config/hypr/hyprlock.conf"
  hyprpaper_fit_mode="cover"
  wallpaper_configs=()

  if rewrite_hypr_section_paths "$hyprpaper_config" wallpaper "$wallpaper_path"; then
    wallpaper_configs+=("Hyprpaper")
    hyprpaper_fit_mode=$(read_hyprpaper_fit_mode "$hyprpaper_config")
  elif [[ ! -f "$hyprpaper_config" ]]; then
    skipped+=("Hyprpaper wallpaper (no config at $hyprpaper_config)")
  else
    skipped+=("Hyprpaper wallpaper (no wallpaper path in $hyprpaper_config)")
  fi

  if rewrite_hypr_section_paths "$hyprlock_config" background "$wallpaper_path"; then
    wallpaper_configs+=("Hyprlock")
  elif [[ ! -f "$hyprlock_config" ]]; then
    skipped+=("Hyprlock wallpaper (no config at $hyprlock_config)")
  else
    skipped+=("Hyprlock wallpaper (no background path in $hyprlock_config)")
  fi

  # The greeter is the one wallpaper consumer that is not a config file to
  # rewrite: it reads a fixed path, so switching themes means replacing the
  # image at that path. Its config names the path, and this only ever writes to
  # the file already named there — a machine with no regreet config has no
  # greeter of this kind and is skipped.
  #
  # The file is root-owned out of the box, and a theme switch must not need
  # privileges (set-theme also runs from hooks and over ssh). So an unwritable
  # destination becomes a one-time chown hint, the same arrangement the Chrome
  # section above uses for /usr/share/google-chrome/extensions.
  if greeter_background=$(regreet_background_path); then
    if install_greeter_wallpaper "$wallpaper_path" "$greeter_background"; then
      wallpaper_configs+=("greeter")
      reload+=("Greeter: applies at next logout")
    else
      skipped+=("Greeter wallpaper ($greeter_background is not writable; one-time setup: sudo chown $USER $greeter_background)")
    fi
  else
    skipped+=("Greeter wallpaper (no [background] path in /etc/greetd/regreet.toml)")
  fi

  if (( ${#wallpaper_configs[@]} > 0 )); then
    echo "  ✓ Wallpaper → $(basename "$wallpaper_path") (${wallpaper_configs[*]})"
    if apply_hyprpaper_live "$wallpaper_path" "$hyprpaper_fit_mode" "$hyprpaper_config"; then
      echo "    Hyprpaper applied immediately"
      reload+=("Hyprpaper: applied automatically; Hyprlock: next lock")
    else
      reload+=("Hyprpaper: restart if running outside this session; Hyprlock: next lock")
    fi
    ((changed++))
  fi

  # macOS (osascript exists nowhere else). The first run asks for permission
  # to control System Events.
  if command -v osascript &>/dev/null; then
    if apply_macos_wallpaper "$wallpaper_path"; then
      echo "  ✓ macOS wallpaper → $(basename "$wallpaper_path")"
      ((changed++))
    else
      skipped+=("macOS wallpaper (System Events refused; allow it under Privacy & Security > Automation)")
    fi
  fi
elif [[ -n "$wallpaper_resolution_error" ]]; then
  skipped+=("Wallpaper ($wallpaper_resolution_error)")
else
  skipped+=("Wallpaper (no association for $slug; use --wallpaper to choose one)")
fi

# --- Hyprland colours ---
# Hyprland's Lua config reads its palette from theme-colors.lua (see
# ~/.config/hypr/theme.lua). Derive it from the same tauri stylesheet Dark
# Reader is fed, so borders, the tab strip and the backdrop behind a resize
# follow the theme instead of staying on whatever they were built with.
#
# Optional solid desktop tokens preserve authored surfaces and borders.
# Themes without them retain the existing blends.
hypr_css="$HOME/.config/tauri-explorer/themes/$slug.css"
hypr_dir="$HOME/.config/hypr"
if [[ -f "$hypr_css" && -d "$hypr_dir" ]]; then
  h_bg=$(css_var "$hypr_css" background-solid)
  h_accent=$(css_var "$hypr_css" accent)
  h_accent_light=$(css_var "$hypr_css" accent-light)
  h_text=$(css_var "$hypr_css" text-primary)
  h_text_dim=$(css_var "$hypr_css" text-secondary)

  if [[ -n "$h_bg" && -n "$h_accent" && -n "$h_text" ]]; then
    # Fall back within the theme before falling back to the config's defaults.
    [[ -z "$h_accent_light" ]] && h_accent_light="$h_accent"
    [[ -z "$h_text_dim" ]] && h_text_dim="$h_text"

    h_surface=$(desktop_color "$hypr_css" desktop-surface "$h_bg" "$h_text" 18)
    h_border=$(desktop_color "$hypr_css" desktop-border "$h_bg" "$h_text_dim" 30)

    # An optional compositor-specific focus palette leaves app accents alone.
    # Omit these fields for older themes so their borders and tabs retain
    # their existing rendering. Only solid RGB and bounded widths reach Lua.
    h_focus=$(css_var "$hypr_css" desktop-focus)
    h_focus_config=""
    if [[ "$h_focus" =~ ^#([[:xdigit:]]{3}|[[:xdigit:]]{6})$ ]]; then
      h_focus_secondary=$(desktop_color "$hypr_css" desktop-focus-secondary "$h_focus" "$h_focus" 0)
      h_focus_width=$(grep -oP -- '--desktop-focus-width:\s*\K[1-8](?=\s*;)' "$hypr_css" | head -1)
      h_focus_width=${h_focus_width:-3}
      h_focus_config=$(printf '    focus        = "%s",\n    focus_secondary = "%s",\n    focus_border_size = %s,' \
        "$(norm_hex "$h_focus")" "$h_focus_secondary" "$h_focus_width")
    fi

    cat > "$hypr_dir/theme-colors.lua" <<EOF
-- Generated by set-theme.sh from $slug — do not edit.
-- Regenerate with: set-theme $slug
return {
    mode         = "$theme_mode",
    accent       = "$(norm_hex "$h_accent")",
    accent_light = "$(norm_hex "$h_accent_light")",
    background   = "$(norm_hex "$h_bg")",
    surface      = "$h_surface",
    border       = "$h_border",
    text         = "$(norm_hex "$h_text")",
    text_dim     = "$(norm_hex "$h_text_dim")",
$h_focus_config
}
EOF
    echo "  ✓ Hyprland → $slug (bg $h_bg, accent $h_accent)"
    # Only reload a compositor that is actually up; set-theme also runs over ssh.
    if [[ -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" ]] && command -v hyprctl &>/dev/null; then
      hyprctl reload &>/dev/null && echo "    reloaded"
      # Reload resets decoration:screen_shader to unset, wiping the runtime
      # night-light shader; tell the solar daemon (laptops) to re-assert it.
      # No-op where the daemon isn't running (desktops use wlsunset).
      pkill -USR1 -f hyprshade_solar.py 2>/dev/null || true
      reload+=("Hyprland: reloaded automatically")
    else
      reload+=("Hyprland: hyprctl reload (next session picks it up otherwise)")
    fi
    ((changed++))
  else
    skipped+=("Hyprland (could not read colours from $hypr_css)")
  fi
elif [[ -d "$hypr_dir" ]]; then
  skipped+=("Hyprland (no tauri theme CSS at $hypr_css to derive colours)")
else
  skipped+=("Hyprland (no config dir at $hypr_dir)")
fi

# --- Mako (notifications) ---
# mako's config includes ~/.config/mako/theme for its colours (see
# lib/mako-theme.sh), generated here from the same tauri stylesheet as the
# rest of the desktop. makoctl talks to the running daemon; with no daemon up
# (set-theme over ssh, or a machine without mako) the file is still written
# and the next mako start reads it.
mako_palette="$HOME/.config/tauri-explorer/themes/$slug.css"
mako_theme="$HOME/.config/mako/theme"
# Gated on the daemon, not the config dir: chezmoi installs ~/.config/mako on
# every OS, including those that never run mako.
if command -v mako &>/dev/null || command -v makoctl &>/dev/null; then
  if mako_generate_theme "$mako_palette" "$slug" "$theme_mode" "$mako_theme"; then
    echo "  ✓ Mako → $slug"
    if command -v makoctl &>/dev/null && makoctl reload &>/dev/null; then
      echo "    reloaded"
      reload+=("Mako: reloaded automatically")
    else
      reload+=("Mako: makoctl reload (next start picks it up otherwise)")
    fi
    ((changed++))
  else
    skipped+=("Mako ($mako_theme_error)")
  fi
else
  skipped+=("Mako (not installed)")
fi

# --- Logitech G560 speaker lighting ---
# The LEDs take the theme accent (lib/g560-theme.sh). The colour is stored even
# when the speaker is unplugged: on Linux the g560-lighting user unit re-applies
# it at login and on hotplug. Under WSL the speaker belongs to Windows, which is
# driven through PowerShell (windows_theme_g560) and has no such re-apply. Other
# systems without Linux HID support (macOS) skip it; a machine without the
# speaker (exit 3) stays quiet.
if [[ -n "$windows_home" || -d /sys/class/hidraw ]]; then
  if ! g560_write_theme_colour "$HOME/.config/tauri-explorer/themes/$slug.css" "$(g560_colour_file)"; then
    skipped+=("G560 lighting ($g560_theme_error)")
  elif [[ -n "$windows_home" ]] || command -v g560-lighting &>/dev/null; then
    g560_status=0
    if [[ -n "$windows_home" ]]; then
      windows_theme_g560 "$(<"$(g560_colour_file)")" || g560_status=$?
      g560_output=$windows_theme_error
    else
      g560_output=$(g560-lighting 2>&1) || g560_status=$?
    fi
    case "$g560_status" in
      0)
        echo "  ✓ G560 lighting → #$(<"$(g560_colour_file)")"
        reload+=("G560 lighting: applied automatically")
        ((changed++))
        ;;
      3) ;;
      *) skipped+=("G560 lighting (${g560_output##*$'\n'})") ;;
    esac
  fi
fi

# --- Greeter appearance (regreet) ---
# The greeter's wallpaper is handled with the other wallpapers above; this is
# the login box drawn on top of it. regreet is a GTK4 app and takes a custom
# global stylesheet — /etc/greetd/regreet.css by default — so the theme reaches
# it the same way it reaches Hyprland: a generated file derived from the tauri
# stylesheet, rather than a per-app theme someone has to install.
#
# The rules target regreet's own widget tree (see its templates.rs): the login
# box, the clock and the notification bar are all a GtkFrame carrying the
# "background" class, Login is .suggested-action and the power buttons are
# .destructive-action. Styling those nodes directly, rather than redefining
# Adwaita's named colours, keeps this working whichever GTK theme regreet.toml
# happens to name — and means a light theme needs no special case.
greeter_css_source="$HOME/.config/tauri-explorer/themes/$slug.css"
# regreet takes the stylesheet path as a CLI flag (--style), so it is not
# discoverable from its config the way the background path is. This follows the
# upstream default and lets a machine that passes --style, or a dry run against
# a scratch file, point the generator at the same place.
greeter_css="${SET_THEME_GREETER_CSS:-/etc/greetd/regreet.css}"
if [[ ! -f "$greeter_css_source" ]]; then
  skipped+=("Greeter appearance (no tauri theme CSS at $greeter_css_source to derive colours)")
elif [[ ! -d "${greeter_css%/*}" ]]; then
  skipped+=("Greeter appearance (no greetd config dir at ${greeter_css%/*})")
else
  g_bg=$(css_var "$greeter_css_source" background-solid)
  g_accent=$(css_var "$greeter_css_source" accent)
  g_accent_light=$(css_var "$greeter_css_source" accent-light)
  g_text=$(css_var "$greeter_css_source" text-primary)
  g_text_dim=$(css_var "$greeter_css_source" text-secondary)

  if [[ -z "$g_bg" || -z "$g_accent" || -z "$g_text" ]]; then
    skipped+=("Greeter appearance (could not read colours from $greeter_css_source)")
  elif [[ ! -w "$greeter_css" ]]; then
    # Same arrangement as the greeter wallpaper and the Chrome extensions dir:
    # a theme switch must never need privileges, so an unwritable target is
    # reported as one-time setup rather than escalated to.
    skipped+=("Greeter appearance ($greeter_css is not writable; one-time setup: sudo touch $greeter_css && sudo chown $USER $greeter_css)")
  else
    [[ -z "$g_accent_light" ]] && g_accent_light="$g_accent"
    [[ -z "$g_text_dim" ]] && g_text_dim="$g_text"

    # Share Hyprland's authored desktop surfaces, with legacy mix fallbacks.
    g_surface=$(desktop_color "$greeter_css_source" desktop-surface "$g_bg" "$g_text" 18)
    g_border=$(desktop_color "$greeter_css_source" desktop-border "$g_bg" "$g_text_dim" 30)
    g_opacity=0.82
    g_shadow=0.45
    if [[ "$theme_mode" == light ]]; then
      g_opacity=0.97
      g_shadow=0.12
    fi
    g_bg_rgb=$(rgb_triplet "$g_bg")
    g_accent_rgb=$(rgb_triplet "$g_accent")
    # Label for anything filled with the accent — measured, not assumed, since
    # the winner flips between light and dark themes.
    g_on_accent=$(pick_readable "$g_accent" "$g_bg" "$g_text")

    cat > "$greeter_css" <<EOF
/* Generated by set-theme.sh from $slug — do not edit.
   Regenerate with: set-theme $slug */

/* Let the wallpaper through everywhere the login box is not. */
window,
window > overlay,
picture {
    background-color: transparent;
}

/* Light surfaces admit a faint wallpaper tint; dark surfaces admit more. */
frame.background {
    background-color: rgba($g_bg_rgb, $g_opacity);
    border: 1px solid #$g_border;
    border-radius: 14px;
    box-shadow: 0 8px 32px rgba(0, 0, 0, $g_shadow);
}

label {
    color: #$(norm_hex "$g_text");
}

/* Text inputs sit on the raised surface, and take the accent when focused so
   there is never any doubt about where typing goes. */
entry,
passwordentry,
combobox button.combo {
    background-color: #$g_surface;
    background-image: none;
    color: #$(norm_hex "$g_text");
    border: 1px solid #$g_border;
    border-radius: 8px;
    min-height: 34px;
    caret-color: #$(norm_hex "$g_accent");
}

/* GTK draws the focus ring as an outline, not as the border, so recolouring
   the border alone leaves the stock Adwaita blue sitting on the theme. */
entry:focus-within,
passwordentry:focus-within,
combobox button.combo:focus {
    border-color: #$(norm_hex "$g_accent");
    outline-color: rgba($g_accent_rgb, 0.6);
    box-shadow: 0 0 0 2px rgba($g_accent_rgb, 0.35);
}

button:focus-visible {
    outline-color: rgba($g_accent_rgb, 0.6);
}

button {
    background-color: #$g_surface;
    background-image: none;
    color: #$(norm_hex "$g_text");
    border: 1px solid #$g_border;
    border-radius: 8px;
}

button:hover {
    background-color: #$g_border;
}

/* Login. The background sits on the accent, so its label has to return to the
   page colour to stay readable — text-primary on accent is not a safe pair. */
button.suggested-action {
    background-color: #$(norm_hex "$g_accent");
    background-image: none;
    color: #$g_on_accent;
    border-color: #$(norm_hex "$g_accent");
    font-weight: bold;
}

button.suggested-action:hover {
    background-color: #$(norm_hex "$g_accent_light");
    border-color: #$(norm_hex "$g_accent_light");
}

/* Reboot and power off. Deliberately quiet until pointed at: they are the two
   controls on this screen that are destructive to press by accident. */
button.destructive-action {
    background-color: transparent;
    background-image: none;
    color: #$(norm_hex "$g_text_dim");
    border-color: #$g_border;
}

button.destructive-action:hover {
    background-color: #$(norm_hex "$g_accent");
    color: #$g_on_accent;
    border-color: #$(norm_hex "$g_accent");
}

infobar,
infobar > revealer > box {
    background-color: #$g_surface;
    background-image: none;
    color: #$(norm_hex "$g_text");
}
EOF
    echo "  ✓ Greeter → $slug (bg $g_bg, accent $g_accent)"
    # The wallpaper section may already have said this; the greeter is one
    # screen and wants one line about it however many pieces were written.
    [[ " ${reload[*]} " == *" Greeter: applies at next logout "* ]] \
      || reload+=("Greeter: applies at next logout")
    ((changed++))
  fi
fi

# --- Zed ---
config="$HOME/.config/zed/settings.json"
if [[ -f "$config" ]]; then
  zed_mode="$theme_mode"

  if grep -q '"theme"' "$config"; then
    sed -i '/\"theme\": {/,/}/ s|"mode": "[^"]*"|"mode": "'"$zed_mode"'"|' "$config"
    sed -i '/\"theme\": {/,/}/ s|"light": "[^"]*"|"light": "'"$title"'"|' "$config"
    sed -i '/\"theme\": {/,/}/ s|"dark": "[^"]*"|"dark": "'"$title"'"|' "$config"
    echo "  ✓ Zed → $title ($zed_mode)"
    reload+=("Zed: applied immediately (if running)")
    ((changed++))
  else
    skipped+=("Zed (no theme key in settings.json)")
  fi
else
  skipped+=("Zed (no config at $config)")
fi

# --- Vicinae ---
if command -v vicinae &>/dev/null && vicinae theme set "$slug" &>/dev/null; then
  echo "  ✓ Vicinae → $slug"
  reload+=("Vicinae: applied immediately")
  ((changed++))
else
  skipped+=("Vicinae (not installed or theme update failed)")
fi

if desktop_theme_write_state \
  "$slug" \
  "$title" \
  "$theme_mode" \
  "$wez_state" \
  "$vicinae_light" \
  "$vicinae_dark" \
  "$last_light" \
  "$last_dark"; then
  echo "  ✓ Local theme state → $(desktop_theme_state_file)"
else
  skipped+=("Local theme state (could not write $(desktop_theme_state_file))")
fi

# --- Ghostty ---
reload_ghostty_config() {
  local service="app-com.mitchellh.ghostty.service"

  # Ghostty's systemd unit tracks the main process and maps reload to SIGUSR2.
  if command -v systemctl &>/dev/null \
    && systemctl reload --user "$service" &>/dev/null; then
    return 0
  fi

  # A directly launched GTK build is not tracked by the unit. SIGUSR2 is
  # Ghostty's native config-reload signal on Linux and FreeBSD.
  if ! command -v pgrep &>/dev/null || ! pgrep -x ghostty &>/dev/null; then
    return 2
  fi
  case "$(uname -s)" in
    Linux|FreeBSD)
      command -v pkill &>/dev/null && pkill -USR2 -x ghostty &>/dev/null
      return
      ;;
  esac

  return 1
}

config="$HOME/.config/ghostty/config"
if [[ -f "$config" ]]; then
  # dot_config/ghostty/config.tmpl is the only source of Ghostty's
  # theme-dependent lines (theme, background-opacity). It reads the state file
  # written above, so re-rendering it picks up the new theme; nothing here
  # repeats its values. Without chezmoi, fall back to patching the theme line
  # alone and leave the rest as last applied.
  ghostty_rendered=$(mktemp)
  if command -v chezmoi &>/dev/null \
    && chezmoi cat "$config" >"$ghostty_rendered" 2>/dev/null \
    && [[ -s "$ghostty_rendered" ]]; then
    cat "$ghostty_rendered" >"$config"
    echo "  ✓ Ghostty → $title (rendered from chezmoi)"
  elif grep -q "^theme = " "$config"; then
    sed -i "s/^theme = .*/theme = $title/" "$config"
    echo "  ✓ Ghostty → $title"
    skipped+=("Ghostty opacity (chezmoi could not render config.tmpl)")
  else
    echo "theme = $title" >> "$config"
    echo "  ✓ Ghostty → $title (appended)"
    skipped+=("Ghostty opacity (chezmoi could not render config.tmpl)")
  fi
  rm -f -- "$ghostty_rendered"

  if reload_ghostty_config; then
    echo "    reloaded running Ghostty"
    reload+=("Ghostty: reloaded automatically")
  else
    ghostty_reload_status=$?
    if (( ghostty_reload_status == 2 )); then
      reload+=("Ghostty: applies at next launch")
    else
      reload+=("Ghostty: automatic reload failed; use the reload_config keybind")
    fi
  fi
  ((changed++))
else
  skipped+=("Ghostty (no config at $config)")
fi

# --- Rex Rune ---
# Reuses Ghostty's theme files directly ("ghostty:<title>" for chrome and
# "named:<title>" for the terminal; see lib/rex-rune-theme.sh). Only updates
# an existing workspace.json so machines without Rex Rune stay untouched.
rex_rune_workspace="${XDG_CONFIG_HOME:-$HOME/.config}/rex-rune/workspace.json"
if rex_rune_set_theme "$title" "$theme_mode" "$rex_rune_workspace"; then
  echo "  ✓ Rex Rune → $title"
  reload+=("Rex Rune: restart to apply (theme \"$title\")")
  ((changed++))
else
  skipped+=("Rex Rune ($rex_rune_theme_error)")
fi

# --- Starship (zsh prompt) ---
# Palette generated from the Ghostty theme file, since the prompt's blocks sit
# on the terminal's own colours (see lib/starship-theme.sh). Open shells pick
# it up at their next prompt (~/.config/zsh/starship-theme.zsh); there is
# nothing to reload. Not gated on the starship binary: set-theme may run from
# a launcher whose PATH lacks ~/.local/bin, and the file is harmless unused.
starship_terminal_theme="$HOME/.config/ghostty/themes/$title"
starship_palette="${XDG_CONFIG_HOME:-$HOME/.config}/starship/palette.toml"
if starship_generate_palette "$starship_terminal_theme" "$theme_mode" "$starship_palette"; then
  echo "  ✓ Starship → $slug ($theme_mode)"
  reload+=("Starship: recolours at the next prompt")
  ((changed++))
else
  # A stale palette would paint the previous theme's colours; without one the
  # prompt falls back to ANSI colour names, which at least follow the terminal.
  rm -f -- "$starship_palette"
  skipped+=("Starship ($starship_theme_error; using ANSI colours)")
fi

# --- Claude Code ---
# Theme generated from the Ghostty theme file, since Claude draws on the
# terminal's own background (see lib/claude-theme.sh). settings.json selects
# it as "custom:desktop"; running sessions reload it live. Not gated on the
# claude binary, like Starship above: the file is harmless unused.
claude_terminal_theme="$HOME/.config/ghostty/themes/$title"
claude_theme="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/themes/desktop.json"
# The generated file only shows while settings.json selects it; /theme in
# Claude rewrites that key (e.g. to "light"), silently detaching set-theme.
# Re-select it, touching no other key.
claude_settings="$(dirname -- "$(dirname -- "$claude_theme")")/settings.json"
claude_reselected=0
claude_select_desktop_theme "$claude_settings" && claude_reselected=1
if claude_generate_theme "$claude_terminal_theme" "$theme_mode" "Desktop ($title)" "$claude_theme"; then
  echo "  ✓ Claude Code → $slug ($theme_mode)"
  (( claude_reselected )) && echo "    re-selected theme \"custom:desktop\" in $claude_settings"
  reload+=("Claude Code: recolours live (theme \"custom:desktop\")")
  ((changed++))
else
  # Keep light/dark in step with the desktop even without the palette; a
  # stale file would paint the previous theme's colours.
  claude_error="$claude_theme_error"
  if claude_write_plain_theme "$theme_mode" "Desktop ($title)" "$claude_theme"; then
    skipped+=("Claude Code ($claude_error; using the plain $theme_mode theme)")
  else
    skipped+=("Claude Code ($claude_error; $claude_theme_error)")
  fi
fi

# --- Pi ---
# Claude Code's palette with the same user-message background (see
# lib/pi-theme.sh). chezmoi's pi settings select it as "desktop"; running
# sessions reload it live. Not gated on the pi binary, like Claude above.
pi_theme="${PI_CODING_AGENT_DIR:-$HOME/.pi/agent}/themes/desktop.json"
if pi_generate_theme "$claude_terminal_theme" "$theme_mode" "$pi_theme"; then
  echo "  ✓ Pi → $slug ($theme_mode)"
  reload+=("Pi: recolours live (theme \"desktop\")")
  ((changed++))
else
  pi_error="$pi_theme_error"
  if pi_write_plain_theme "$theme_mode" "$pi_theme"; then
    skipped+=("Pi ($pi_error; using the plain $theme_mode theme)")
  else
    skipped+=("Pi ($pi_error; $pi_theme_error)")
  fi
fi

# --- Antigravity CLI (agy) ---
# Built-in light/dark scheme from the theme mode (see lib/agy-theme.sh). Not
# gated on the agy binary, like Starship above: chezmoi already manages this
# settings file everywhere for the status line, and it is harmless unused.
agy_settings="$HOME/.gemini/antigravity-cli/settings.json"
if agy_set_color_scheme "$theme_mode" "$agy_settings"; then
  echo "  ✓ Antigravity CLI → $theme_mode"
  reload+=("Antigravity CLI: restart agy sessions (colorScheme \"$theme_mode\")")
  ((changed++))
else
  skipped+=("Antigravity CLI ($agy_theme_error)")
fi

# --- Powerlevel10k (zsh prompt) ---
theme_dir="$HOME/.config/p10k-themes"
theme_file="$theme_dir/$slug.zsh"
if [[ -f "$theme_file" ]]; then
  ln -sf "$theme_file" "$theme_dir/current.zsh"
  echo "  ✓ Powerlevel10k → $slug (restart shell or: source ~/.zshrc)"
  reload+=("Powerlevel10k: applied (if called via set-theme shell function)")
  ((changed++))
elif [[ -d "$theme_dir" ]]; then
  skipped+=("Powerlevel10k (no theme file at $theme_file)")
else
  skipped+=("Powerlevel10k (no theme dir at $theme_dir)")
fi

# --- Windows (WSL only) ---
# Windows apps read their own profile, not the WSL home: WezTerm reads
# %USERPROFILE%\.config\wezterm, the desktop wallpaper must sit on the Windows
# filesystem, and Chrome takes its colour from a policy (lib/windows-theme.sh).
if [[ -n "$windows_home" ]]; then
  # The WezTerm section above edited the WSL copy; the chezmoi run_after hook
  # that mirrors it to Windows only runs on apply, so run it now.
  wez_sync="$set_theme_script_dir/../run_after_sync-windows-wezterm.sh"
  if (( wez_done )) && [[ -f "$wez_sync" ]]; then
    if [[ -e "$windows_home/.wezterm.lua" ]]; then
      # WezTerm prefers %USERPROFILE%\.wezterm.lua, so a stray one shadows the
      # synced config (and its stale sibling modules) and themes never land.
      skipped+=("WezTerm (Windows) ($windows_home/.wezterm.lua shadows the synced config; move it aside)")
    elif sh "$wez_sync" >/dev/null 2>&1; then
      echo "  ✓ WezTerm (Windows) → $wez_state (synced to $windows_home/.config/wezterm)"
    else
      skipped+=("WezTerm (Windows) (sync to $windows_home/.config/wezterm failed)")
    fi
  fi

  if [[ -n "$wallpaper_path" ]]; then
    win_wallpaper_dir="$windows_home/AppData/Local/set-theme/wallpaper"
    if windows_theme_stage_wallpaper "$wallpaper_path" "$win_wallpaper_dir" \
      && windows_theme_set_wallpaper "$windows_theme_staged"; then
      windows_theme_prune_wallpapers "$win_wallpaper_dir" "$windows_theme_staged"
      echo "  ✓ Windows wallpaper → $(basename "$windows_theme_staged")"
      ((changed++))
    else
      skipped+=("Windows wallpaper ($windows_theme_error)")
    fi
  fi

  if [[ -d "$windows_home/AppData/Roaming/tauri-explorer" ]]; then
    if windows_theme_tauri_explorer "$HOME/.config/tauri-explorer/themes" \
        "$windows_home/AppData/Roaming/tauri-explorer" "$slug"; then
      echo "  ✓ Tauri Explorer (Windows) → $slug (reloads live)"
      ((changed++))
    else
      skipped+=("Tauri Explorer (Windows) ($windows_theme_error)")
    fi
  fi

  # Every complete desktop theme as "slug<TAB>title<TAB>light|dark", for the
  # Windows apps below that offer the whole list. Built only when one is
  # installed: list_desktop_themes checks every theme's assets.
  win_rex_dir="$windows_home/AppData/Local/Superlogical/Rex"
  windows_theme_rows=""
  if [[ -d "$windows_home/AppData/Local/Raycast" || -d "$win_rex_dir" ]]; then
    while IFS= read -r row_slug; do
      row_mode=dark
      desktop_theme_is_light "$row_slug" && row_mode=light
      windows_theme_rows+="$row_slug"$'\t'"$(title_case "$row_slug")"$'\t'"$row_mode"$'\n'
    done < <(list_desktop_themes all slug)
  fi

  # Raycast "Set Theme" extension (scripts/raycast-set-theme) reads this
  # catalogue; it is harmless when the extension is not installed.
  if [[ -d "$windows_home/AppData/Local/Raycast" ]]; then
    if windows_theme_raycast_catalog "$windows_home/AppData/Local/set-theme/raycast-themes.json" \
        "$set_theme_script_dir/set-theme.sh" "$slug" <<<"$windows_theme_rows"; then
      echo "  ✓ Raycast theme list → $windows_home/AppData/Local/set-theme/raycast-themes.json"
    else
      skipped+=("Raycast theme list ($windows_theme_error)")
    fi
  fi

  # Rex (Superlogical's Windows terminal app): a palette per desktop theme,
  # generated from its Ghostty file, then the current one selected in
  # config.ini; Rex reloads both live (see lib/rex_windows_theme.py). The
  # current theme is always included, even when it is not a complete desktop
  # theme.
  if [[ -d "$win_rex_dir" ]]; then
    if rex_windows_set_theme "$win_rex_dir" "$HOME/.config/ghostty/themes" \
        "$HOME/.config/tauri-explorer/themes" "$slug" \
        <<<"$windows_theme_rows$slug"$'\t'"$title"$'\t'"$theme_mode"; then
      echo "  ✓ Rex (Windows) → $title ($rex_windows_theme_summary; reloads live)"
      ((changed++))
    else
      skipped+=("Rex (Windows) ($rex_windows_theme_error)")
    fi
  fi

  # Dark Reader in Windows Chrome: needs the bridge the Dark Reader section
  # above prepared (dr_bridge_prepared) and its state file.
  win_chrome_data="$windows_home/AppData/Local/Google/Chrome/User Data"
  if [[ -d "$win_chrome_data" ]] && (( ${dr_bridge_prepared:-0} )); then
    if windows_theme_darkreader "$HOME/.local/share/darkreader-theme-bridge" \
        "$windows_home/AppData/Local/set-theme/darkreader" "$win_chrome_data"; then
      if (( windows_theme_darkreader_loaded )); then
        echo "  ✓ Dark Reader (Windows Chrome) → $slug (live, through the native bridge)"
      else
        echo "  ✓ Dark Reader (Windows Chrome) bridge registered. LOAD THE PATCHED EXTENSION ONCE:"
        echo "      1. Export settings from the existing Dark Reader, if needed"
        echo "      2. chrome://extensions: remove the existing Dark Reader"
        echo "      3. Enable Developer mode, click 'Load unpacked' and select:"
        echo "         $windows_theme_darkreader_extension"
        echo "      4. Import the settings you exported"
        reload+=("Dark Reader (Windows Chrome): complete the one-time Load unpacked setup")
      fi
      ((changed++))
    else
      skipped+=("Dark Reader (Windows Chrome) ($windows_theme_error)")
    fi
  fi

  if [[ -d "$windows_home/AppData/Local/Google/Chrome" ]]; then
    if win_chrome_colour=$(windows_theme_chrome_frame_hex "$chrome_theme_dir/manifest.json"); then
      windows_theme_chrome_policy "$win_chrome_colour"
      case $? in
        0)
          echo "  ✓ Chrome (Windows) → $win_chrome_colour (BrowserThemeColor policy)"
          reload+=("Chrome (Windows): restart Chrome (chrome://restart)")
          ((changed++))
          ;;
        2)
          echo "    Chrome (Windows) needs a ONE-TIME setup before it follows theme switches."
          echo "    Run this in an administrator PowerShell, then re-run set-theme $slug:"
          echo "      $WINDOWS_THEME_CHROME_POLICY_SETUP"
          skipped+=("Chrome (Windows) ($windows_theme_error)")
          ;;
        *) skipped+=("Chrome (Windows) ($windows_theme_error)") ;;
      esac
    else
      skipped+=("Chrome (Windows) (no frame colour in $chrome_theme_dir/manifest.json)")
    fi
  fi
fi

# Chrome is intentionally last: its controlled restart can wait for the browser
# to exit and restore its windows, so every other application and the persisted
# desktop state must be complete before that long-running boundary begins.
apply_chrome_theme

# --- Summary ---
echo ""
if (( changed > 0 )); then
  echo "Updated $changed app(s). Reload to see changes:"
  for r in "${reload[@]}"; do
    echo "  $r"
  done
else
  echo "No apps were updated."
fi

if (( ${#skipped[@]} > 0 )); then
  echo ""
  echo "Skipped:"
  for s in "${skipped[@]}"; do
    echo "  - $s"
  done
fi
