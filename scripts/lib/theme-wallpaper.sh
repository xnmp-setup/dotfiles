# Wallpaper associations and Hyprpaper/Hyprlock integration for set-theme.sh.

wallpaper_dir="$HOME/Pictures/Wallpaper"

# Defaults are filenames relative to $wallpaper_dir, used when Google Drive has
# no image for the theme (see drive-wallpaper.sh). The command-line option
# can override an association for one invocation.
declare -A theme_wallpapers=(
  [everforest-dark-medium]="autumn-river-everforest-gruvbox.jpg"
  [gruvbox]="gruvbox_forest-4.png"
  [cosmic-dusk]="planet_with_sunrise.png"
  [rapture]="lagoon-fantasy-flux-3-3440x1440.png"
  [rapture-light-lagoon]="rapture-light-lagoon-tropical-reef.png"
  [teal-lagoon]="teal-lagoon.png"
  [blood-rose]="blood-rose.png"
  [canopy]="canopy.png"
  [nord]="wp10368836-mac-os-yosemite-wallpapers.jpg"
  [ayu-mirage]="dark-mountain-golden-sunset-3440x1440.png"
  [horizon-dark]="starry-sky-desert-rocks.png"
  [catppuccin-mocha]="crater-lake-dusk-2560x1440.png"
  [catppuccin-lavender]="catppuccin-latte-alpine-morning-3440x1440.png"
  [catppuccin-latte]="catppuccin-latte-alpine-morning-3440x1440.png"
  [kanagawa]="omarchy-kanagawa.jpg"
  [tokyo-night]="tokyo-night-cyberpunk-megastructure-3440x1440.png"
  [hackerman]="hackerman-phosphor-rift-3440x1440.png"
  [ethereal]="omarchy-ethereal.webp"
  [flexoki-light]="marek-piwnicki-rwcONvax9qE-unsplash.jpg"
  [ayu-light]="haifoss-waterfall-iceland.png"
  [osaka-jade]="omarchy-osaka-jade.webp"
  [artzen]="omarchy-artzen.png"
  [infernium-dark]="stephen-leonardi-eSNjFDbw_i4-unsplash.jpg"
  [mapquest]="omarchy-mapquest.jpg"
  [sakura]="omarchy-sakura.jpg"
  [sunset]="omarchy-sunset.jpg"
  [mint-light]="mint-light-dewy-mint-leaves-3840x2160.png"
  [aurora]="aurora-fjord-longexposure-3440x1440.png"
  [everforest-light-medium]="golden-meadow-sunset.png"
  [selenized-light]="03099_potential_2560x1440.png"
  [rose-pine-dawn]="wp10368864-mac-os-yosemite-wallpapers.jpg"
)

# Display-name exceptions that cannot be recovered from simple title casing.
declare -A theme_titles=(
  [mapquest]="MapQuest"
)

# These themes are distributed entirely by this chezmoi source. Unlike themes
# supplied by an application's builtin catalogue, selecting one before its
# target files have been applied would leave several applications pointing at
# names they cannot resolve.
declare -A locally_managed_desktop_themes=(
  [rapture-light-lagoon]=1
  [teal-lagoon]=1
  [blood-rose]=1
  [canopy]=1
  [catppuccin-lavender]=1
  [catppuccin-latte]=1
  [kanagawa]=1
  [tokyo-night]=1
  [hackerman]=1
  [ethereal]=1
  [flexoki-light]=1
  [ayu-light]=1
  [osaka-jade]=1
  [artzen]=1
  [infernium-dark]=1
  [mapquest]=1
  [sakura]=1
  [mint-light]=1
  [aurora]=1
  [everforest-light-medium]=1
  [selenized-light]=1
  [rose-pine-dawn]=1
  [sunset]=1
)

# Metadata is authoritative: MapQuest and Catppuccin Latte are light despite
# their names. Fall back to the naming convention for older themes.
desktop_theme_is_light() {
  local slug="$1"
  local toml="$HOME/.local/share/vicinae/themes/$slug.toml"
  if [[ -f "$toml" ]]; then
    grep -qE '^\s*variant\s*=\s*"light"' "$toml"
    return
  fi
  [[ "$slug" =~ light ]]
}

desktop_theme_uses_local_assets() {
  [[ -n "${locally_managed_desktop_themes[$1]:-}" ]]
}

desktop_theme_missing_assets() {
  local slug="$1"
  local title="$2"
  local wallpaper_path="$3"
  local path package_path browser_profile_root
  local browser_profile_present=0

  # An image known to be in Google Drive (lib/drive-wallpaper.sh, optional
  # here) is copied when the theme is selected.
  if [[ -z "$wallpaper_path" || ! -f "$wallpaper_path" ]] \
    && ! { declare -F drive_wallpaper_available >/dev/null \
      && drive_wallpaper_available "$slug" "${theme_wallpapers[$slug]:-}"; }; then
    printf 'Wallpaper: %s\n' \
      "$HOME/Pictures/Wallpaper/${theme_wallpapers[$slug]}"
  fi

  desktop_theme_uses_local_assets "$slug" || return 0

  if [[ -f "$HOME/.config/ghostty/config" ]]; then
    for path in \
      "$HOME/.config/ghostty/themes/$title" \
      "$HOME/.config/ghostty/themes/$slug-tabs.css"; do
      [[ -f "$path" ]] || printf 'Ghostty: %s\n' "$path"
    done
  fi

  # This stylesheet is also the shared palette source for Hyprland, Obsidian,
  # Dark Reader, the greeter, and YouTube Music, so it is required even when
  # Tauri Explorer itself is not installed.
  path="$HOME/.config/tauri-explorer/themes/$slug.css"
  [[ -f "$path" ]] || printf 'Tauri Explorer/shared palette: %s\n' "$path"

  if [[ -f "$HOME/.config/micro/settings.json" ]]; then
    path="$HOME/.config/micro/colorschemes/$slug.micro"
    [[ -f "$path" ]] || printf 'Micro: %s\n' "$path"
  fi

  if [[ -f "$HOME/.config/zed/settings.json" ]]; then
    path="$HOME/.config/zed/themes/$slug.json"
    if [[ "$slug" == catppuccin-latte ]]; then
      path="$HOME/.config/zed/themes/catppuccin-mocha.json"
    elif [[ ! -f "$path" ]]; then
      path="$HOME/.config/zed/themes/omarchy-extra.json"
    fi
    if [[ ! -f "$path" ]] || ! grep -Fq "\"name\": \"$title\"" "$path"; then
      printf 'Zed: %s\n' "$path"
    fi
  fi

  if [[ -f "$HOME/.config/Code/User/settings.json" ]]; then
    path="$HOME/.vscode/extensions/local.omarchy-desktop-themes-0.0.1/themes/$slug-color-theme.json"
    [[ -f "$path" ]] || printf 'VS Code: %s\n' "$path"
    package_path="$HOME/.vscode/extensions/local.omarchy-desktop-themes-0.0.1/package.json"
    if [[ ! -f "$package_path" ]] \
      || ! grep -Fq "\"label\": \"$title\"" "$package_path" \
      || ! grep -Fq "\"path\": \"./themes/$slug-color-theme.json\"" "$package_path"; then
      printf 'VS Code: %s (missing theme contribution)\n' "$package_path"
    fi
  fi

  if [[ -f "$HOME/Vaults/Technical Vault/.obsidian/appearance.json" ]]; then
    path="$HOME/Vaults/Technical Vault/.obsidian/themes/$title/theme.css"
    [[ -f "$path" ]] || printf 'Obsidian: %s\n' "$path"
    path="$HOME/Vaults/Technical Vault/.obsidian/themes/$title/manifest.json"
    if [[ ! -f "$path" ]] || ! grep -Fq "\"name\": \"$title\"" "$path"; then
      printf 'Obsidian: %s (missing theme manifest)\n' "$path"
    fi
  fi

  if [[ -f "$HOME/.config/vicinae/settings.json" ]] \
    || command -v vicinae &>/dev/null; then
    path="$HOME/.local/share/vicinae/themes/$slug.toml"
    [[ -f "$path" ]] || printf 'Vicinae: %s\n' "$path"
  fi

  # chrome-theme.sh owns profile discovery for every supported platform. Reuse
  # it here so preflight and installation cannot drift as browsers are added.
  if declare -F chrome_theme_profile_roots >/dev/null; then
    while IFS= read -r browser_profile_root; do
      if [[ -d "$browser_profile_root" ]]; then
        browser_profile_present=1
        break
      fi
    done < <(chrome_theme_profile_roots)
  fi

  if (( browser_profile_present )) \
    || command -v google-chrome-stable &>/dev/null \
    || command -v google-chrome &>/dev/null \
    || command -v chromium &>/dev/null \
    || command -v chromium-browser &>/dev/null \
    || command -v vivaldi &>/dev/null \
    || command -v microsoft-edge &>/dev/null \
    || command -v brave &>/dev/null; then
    for path in \
      "$HOME/.local/share/chrome-themes/$slug/manifest.json" \
      "$HOME/.local/share/chrome-themes/$slug/darkreader-$slug.json"; do
      [[ -f "$path" ]] || printf 'Chrome: %s\n' "$path"
    done
  fi
}

# Expand a unique prefix only against themes with wallpaper associations. This
# keeps an unrelated app-specific theme (for example Obsidian's "cosmic") from
# winning over the desktop theme "cosmic-dusk". Exact associated slugs win over
# longer matches; names outside this map retain the existing pass-through
# behavior.
resolve_theme_slug() {
  local query="$1"
  local candidate
  local -a matches=()

  for candidate in "${!theme_wallpapers[@]}"; do
    if [[ "$candidate" == "$query" ]]; then
      printf '%s\n' "$candidate"
      return 0
    fi
    [[ "$candidate" == "$query"* ]] && matches+=("$candidate")
  done

  if (( ${#matches[@]} == 0 )); then
    printf '%s\n' "$query"
    return 0
  fi
  if (( ${#matches[@]} == 1 )); then
    printf '%s\n' "${matches[0]}"
    return 0
  fi

  mapfile -t matches < <(printf '%s\n' "${matches[@]}" | sort)
  local joined=""
  for candidate in "${matches[@]}"; do
    [[ -n "$joined" ]] && joined+=", "
    joined+="$candidate"
  done
  printf "Theme prefix '%s' is ambiguous: %s\n" "$query" "$joined" >&2
  return 1
}

list_wallpapers() {
  if [[ ! -d "$wallpaper_dir" ]]; then
    echo "Wallpaper directory not found: $wallpaper_dir" >&2
    return 1
  fi
  find "$wallpaper_dir" -maxdepth 1 -type f -printf '  %f\n' | sort
}

# Resolve an absolute path, a path relative to the current directory, or a
# filename in $wallpaper_dir. For the latter, allow the extension to be
# omitted when exactly one file has that stem.
resolve_wallpaper() {
  local choice="$1"
  local candidate=""

  if [[ -z "$choice" ]]; then
    echo "Wallpaper cannot be empty" >&2
    return 1
  fi

  case "$choice" in
    /*) candidate="$choice" ;;
    \~/*) candidate="$HOME/${choice:2}" ;;
    */*) candidate="$PWD/$choice" ;;
    *)   candidate="$wallpaper_dir/$choice" ;;
  esac

  if [[ ! -f "$candidate" && "$choice" != */* ]]; then
    local match=""
    local matches=0
    while IFS= read -r -d '' candidate; do
      if [[ "${candidate##*/}" == "$choice".* ]]; then
        match="$candidate"
        ((matches++))
      fi
    done < <(find "$wallpaper_dir" -maxdepth 1 -type f -print0 2>/dev/null)

    if (( matches > 1 )); then
      echo "Wallpaper name is ambiguous (include its extension): $choice" >&2
      return 1
    fi
    candidate="$match"
  fi

  if [[ ! -f "$candidate" ]]; then
    echo "Wallpaper not found: $choice" >&2
    return 1
  fi
  if [[ "$candidate" == *$'\n'* || "$candidate" == *,* ]]; then
    echo "Wallpaper paths cannot contain newlines or commas: $candidate" >&2
    return 1
  fi

  realpath -- "$candidate"
}

# Rewrite path only within the requested Hyprlang section. Hyprpaper's legacy
# preload/wallpaper syntax is supported for configs created by older versions.
rewrite_hypr_section_paths() {
  local file="$1"
  local section="$2"
  local replacement="$3"
  local tmp rewrite_status

  [[ -f "$file" ]] || return 2
  tmp=$(mktemp)
  rewrite_status=0
  awk -v section="$section" -v replacement="$replacement" '
    BEGIN { in_section = 0; found_path = 0 }
    {
      if ($0 ~ "^[[:space:]]*" section "[[:space:]]*\\{") {
        in_section = 1
      }

      if (in_section && match($0, /^[[:space:]]*path[[:space:]]*=[[:space:]]*/)) {
        print substr($0, 1, RLENGTH) replacement
        found_path = 1
        next
      }

      if (section == "wallpaper" &&
          match($0, /^[[:space:]]*preload[[:space:]]*=[[:space:]]*/)) {
        print substr($0, 1, RLENGTH) replacement
        next
      }

      if (section == "wallpaper" &&
          $0 ~ /^[[:space:]]*wallpaper[[:space:]]*=/ && match($0, /,/)) {
        print substr($0, 1, RSTART) replacement
        found_path = 1
        next
      }

      print
      if (in_section && $0 ~ /^[[:space:]]*}[[:space:]]*(#.*)?$/) {
        in_section = 0
      }
    }
    END { if (!found_path) exit 42 }
  ' "$file" > "$tmp" || rewrite_status=$?

  if (( rewrite_status != 0 )); then
    rm -f -- "$tmp"
    (( rewrite_status == 42 )) && return 3
    return "$rewrite_status"
  fi

  if ! cmp -s -- "$tmp" "$file"; then
    # Copy over the file to preserve its mode and follow a config-manager
    # symlink instead of replacing the link itself.
    cp -- "$tmp" "$file" || {
      rm -f -- "$tmp"
      return 1
    }
  fi
  rm -f -- "$tmp"
}

# The greetd greeter (regreet) reads its background from a path named in its own
# config. Read that path rather than assuming a location, so the script follows
# the greeter instead of dictating to it. Returns non-zero when there is no
# readable regreet config — a machine with no greeter of this kind (macOS, WSL,
# a plain TTY login) is simply skipped, not failed.
regreet_background_path() {
  local config="${1:-/etc/greetd/regreet.toml}"
  local path

  [[ -r "$config" ]] || return 1

  path=$(awk '
    /^[[:space:]]*\[/ { in_background = ($0 ~ /^[[:space:]]*\[background\][[:space:]]*$/) }
    in_background && match($0, /^[[:space:]]*path[[:space:]]*=[[:space:]]*"/) {
      value = substr($0, RLENGTH + 1)
      sub(/".*/, "", value)
      print value
      exit
    }
  ' "$config")

  [[ -n "$path" ]] || return 1
  printf '%s\n' "$path"
}

# Put the wallpaper where the greeter expects it. The greeter runs as its own
# user before anyone has logged in, so it cannot read $HOME — the image has to
# be copied to a world-readable location, not symlinked into one.
#
# Returns non-zero when the destination is not writable. That is the normal
# case on a fresh machine (the file is root-owned) and on NixOS (it is a
# read-only store path), so the caller reports it rather than escalating: this
# script must stay runnable unprivileged, from hooks and over ssh.
install_greeter_wallpaper() {
  local source="$1"
  local dest="$2"

  [[ -n "$dest" ]] || return 1
  # Writable either because the file itself is, or because it is absent from a
  # directory we can write — the greeter's config can name a path that has not
  # been populated yet.
  [[ -w "$dest" ]] || { [[ ! -e "$dest" && -w "${dest%/*}" ]]; } || return 1
  cp -- "$source" "$dest" || return 1
  # The greeter user only ever needs to read it.
  chmod a+r -- "$dest" 2>/dev/null
  return 0
}

# Ensure every wallpaper { ... } block in hyprpaper.conf uses the requested
# fit_mode, updating existing fit_mode lines or inserting one before the closing
# brace. Legacy preload/wallpaper configs without blocks are left untouched.
rewrite_hyprpaper_fit_mode() {
  local file="$1"
  local mode="$2"
  local tmp rewrite_status

  [[ -f "$file" ]] || return 2
  tmp=$(mktemp) || return 1
  rewrite_status=0
  awk -v mode="$mode" '
    BEGIN { in_section = 0; found_fit = 0; indent = "" }
    {
      if ($0 ~ /^[[:space:]]*wallpaper[[:space:]]*\{/) {
        in_section = 1
        found_fit = 0
        indent = ""
        print
        next
      }

      if (in_section && match($0, /^[[:space:]]*fit_mode[[:space:]]*=[[:space:]]*/)) {
        print substr($0, 1, RLENGTH) mode
        found_fit = 1
        next
      }

      if (in_section && $0 ~ /^[[:space:]]*}[[:space:]]*(#.*)?$/) {
        if (!found_fit) {
          print indent "fit_mode = " mode
        }
        in_section = 0
        print
        next
      }

      if (in_section && indent == "" && match($0, /^[[:space:]]+[^[:space:]#]/)) {
        indent = substr($0, 1, RLENGTH - 1)
      }

      print
    }
  ' "$file" > "$tmp" || rewrite_status=$?

  if (( rewrite_status != 0 )); then
    rm -f -- "$tmp"
    return "$rewrite_status"
  fi

  if ! cmp -s -- "$tmp" "$file"; then
    # Copy over the file to preserve its mode and follow a config-manager
    # symlink instead of replacing the link itself.
    cp -- "$tmp" "$file" 2>/dev/null || {
      rm -f -- "$tmp"
      return 1
    }
  fi
  rm -f -- "$tmp"
}

# Set the picture stretched (NSImageScaleAxesIndependently) on every macOS
# screen via AppKit's NSWorkspace. Bounded as a safeguard; spaces other than
# the current one keep theirs, as NSWorkspace targets active screens only.
apply_macos_wallpaper() {
  drive_wallpaper_bounded 60 osascript -l JavaScript - "$1" >/dev/null 2>&1 <<'JXA'
function run(argv) {
  ObjC.import("AppKit");
  $.NSApplication.sharedApplication;
  var screens = $.NSScreen.screens;
  if (!screens || screens.count === 0) {
    throw new Error("no active screens");
  }
  var url = $.NSURL.fileURLWithPath($(argv[0]));
  var options = $.NSMutableDictionary.alloc.init;
  options.setObjectForKey(
    $.NSNumber.numberWithInteger($.NSImageScaleAxesIndependently || 1),
    $.NSWorkspaceDesktopImageScalingKey
  );
  options.setObjectForKey(
    $.NSNumber.numberWithBool(false),
    $.NSWorkspaceDesktopImageAllowClippingKey
  );
  var workspace = $.NSWorkspace.sharedWorkspace;
  for (var i = 0; i < screens.count; i++) {
    if (!workspace.setDesktopImageURLForScreenOptionsError(url, screens.objectAtIndex(i), options, null)) {
      throw new Error("setDesktopImageURL failed");
    }
  }
}
JXA
}

# The monitor value of every wallpaper block in hyprpaper.conf, one per line.
# "*" is the wildcard; Hyprpaper 0.8's empty or omitted monitor is normalized
# to "*" so callers treat every wildcard form identically.
hyprpaper_configured_monitors() {
  local config="$1"

  [[ -f "$config" ]] || return 0
  awk '
    /^[[:space:]]*wallpaper[[:space:]]*\{/ { in_section = 1; seen_monitor = 0; next }
    in_section && /^[[:space:]]*}/ {
      if (!seen_monitor) print "*"
      in_section = 0
      next
    }
    in_section && match($0, /^[[:space:]]*monitor[[:space:]]*=[[:space:]]*/) {
      seen_monitor = 1
      value = substr($0, RLENGTH + 1)
      sub(/[[:space:]]*#.*/, "", value)
      sub(/[[:space:]]+$/, "", value)
      print (value == "" ? "*" : value)
    }
  ' "$config"
}

# hyprpaper only reads its config at startup; restart it so the rewritten
# config reaches assignments its IPC cannot. Needs a Wayland session to start
# into, so over ssh this reports failure instead of leaving no wallpaper.
restart_hyprpaper() {
  local uid

  # A user unit (Arch ships hyprpaper.service) would respawn a killed
  # hyprpaper alongside ours, so let systemd own the restart when it is active.
  if command -v systemctl &>/dev/null \
    && systemctl --user is-active --quiet hyprpaper.service 2>/dev/null; then
    systemctl --user restart hyprpaper.service
    return
  fi

  [[ -n "${WAYLAND_DISPLAY:-}" ]] || return 1
  command -v hyprpaper &>/dev/null || return 1
  uid=$(id -u)

  pkill -TERM -U "$uid" -x hyprpaper
  for _ in $(seq 20); do
    pgrep -U "$uid" -x hyprpaper &>/dev/null || break
    sleep 0.1
  done
  # Past this point the old instance is going regardless, so make sure it is
  # gone rather than leave the desktop without one when it finally exits.
  if pgrep -U "$uid" -x hyprpaper &>/dev/null; then
    pkill -KILL -U "$uid" -x hyprpaper
    sleep 0.2
  fi

  # Detached with its output redirected: callers capture this script's output
  # and would otherwise wait on hyprpaper for the rest of the session.
  if command -v setsid &>/dev/null; then
    setsid -f hyprpaper &>/dev/null </dev/null
  else
    nohup hyprpaper &>/dev/null </dev/null &
  fi

  # Report a hyprpaper that exits at startup (a stale WAYLAND_DISPLAY, a bad
  # config) instead of claiming the wallpaper was applied.
  sleep 0.5
  pgrep -U "$uid" -x hyprpaper &>/dev/null
}

# Whether hyprpaper.conf alone gives every connected monitor a wallpaper. A
# restart drops the IPC wildcard, so it is only safe when this holds; a config
# naming another machine's monitors (one dotfile shared by a laptop and a
# desktop) would otherwise leave this machine's screens blank.
hyprpaper_config_covers_connected() {
  local -a configured=("$@")
  local monitor
  local -a connected=()

  [[ " ${configured[*]} " == *" * "* ]] && return 0
  if command -v jq &>/dev/null; then
    mapfile -t connected < <(hyprctl monitors -j 2>/dev/null | jq -r '.[].name' 2>/dev/null)
  else
    mapfile -t connected < <(hyprctl monitors 2>/dev/null | awk '/^Monitor / { print $2 }')
  fi
  for monitor in "${connected[@]}"; do
    # Hyprland's stand-in output while every monitor is asleep, not a screen
    # the config could cover.
    [[ "$monitor" == FALLBACK ]] && continue
    [[ " ${configured[*]} " == *" $monitor "* ]] || return 1
  done
}

# Show the wallpaper in the running hyprpaper (0.8). Its IPC cannot reach every
# assignment: a per-monitor assignment outranks the wildcard, the IPC rejects a
# monitor that is not connected (a sleeping DisplayPort monitor drops off the
# bus), the config's "*" wildcard outranks the IPC's own, and hyprctl/hyprpaper
# 0.8 IPC silently falls back to "cover" for "fill" (hyprctl maps unknown
# 4-char modes like "fill" to cover, and hyprpaper turns IPC stretch into
# "fit", which its renderer does not match). Nothing removes an assignment once
# made, so an unreachable one would bring the previous wallpaper back when its
# monitor wakes. Those cases restart hyprpaper on the already-rewritten config,
# provided that config covers every connected monitor; a named monitor that is
# merely absent from this machine is left to the IPC wildcard. The script never
# assigns a monitor the config does not name, so it creates no assignments it
# could later fail to update.
apply_hyprpaper_live() {
  local path="$1"
  local fit_mode="$2"
  local config="$3"
  local monitor needs_restart=0
  local -a monitors=()

  [[ -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" ]] || return 2
  command -v hyprctl &>/dev/null || return 2

  # The IPC wildcard covers outputs the config does not name. It also fails
  # when hyprpaper is not running, which must not start it.
  hyprctl hyprpaper wallpaper ", $path, $fit_mode" &>/dev/null || return 1

  mapfile -t monitors < <(hyprpaper_configured_monitors "$config")
  if [[ "$fit_mode" == "fill" ]] && (( ${#monitors[@]} > 0 )) \
    && hyprpaper_config_covers_connected "${monitors[@]}"; then
    restart_hyprpaper
    return
  fi
  for monitor in "${monitors[@]}"; do
    if [[ "$monitor" == "*" ]] \
      || ! hyprctl hyprpaper wallpaper "$monitor, $path, $fit_mode" &>/dev/null; then
      needs_restart=1
    fi
  done
  if (( needs_restart )) && hyprpaper_config_covers_connected "${monitors[@]}"; then
    restart_hyprpaper
    return
  fi
}
