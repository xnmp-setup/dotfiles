# Keep the Antigravity CLI (agy) in step with the desktop theme mode.
#
# agy v1.6.1+ supports custom JSON themes under ~/.gemini/antigravity-cli/themes/
# and watches that directory for live auto-reload (additions, edits, renames,
# removals). It does not live-reload settings.json. Writing a single "desktop"
# theme file and pointing settings.json's colorScheme at "desktop" lets running
# agy sessions toggle live between light and dark on every set-theme run, just
# like Claude Code (claude-theme.sh) and Pi (pi-theme.sh).
#
# The generated theme inherits agy's built-in "light" or "dark" base with
# paintScreen disabled (so Ghostty/Rex own the terminal background and
# translucency) and sets a built-in chromaStyle ("github" / "github-dark") so
# fenced Markdown code blocks switch polarity live without a restart.
#
# Where agy is older than 1.6.1, custom themes are unrecognized and would open
# the Settings Error screen; agy_supports_custom_themes detects that at runtime
# so set-theme falls back to setting colorScheme directly to "light"/"dark".
#
# agy owns ~/.gemini/antigravity-cli/settings.json (it saves /config changes
# and trusted workspaces there), so only colorScheme is changed and every
# other key is kept. Needs python3 to edit settings.json; set-theme reports
# agy as skipped without it.

agy_theme_error=""
agy_theme_reselected=0

# agy_supports_custom_themes [agy-binary]
# Returns 0 when agy is >= 1.6.1 (or not installed yet, since fresh installs
# get current agy and chezmoi installs create_desktop.json). Returns 1 only
# when an installed agy reports a version older than 1.6.1.
# When an explicit argument is passed (even empty), only that path is probed
# so a Windows check never falls back to a WSL Linux binary.
agy_supports_custom_themes() {
  local bin="" candidate raw major minor patch

  if (( $# > 0 )); then
    bin="$1"
    [[ -n "$bin" && -x "$bin" ]] || return 0
  else
    # type -P skips shell functions (e.g. zsh/bash wrappers named agy).
    if bin=$(type -P agy 2>/dev/null); then
      :
    else
      for candidate in \
        "$HOME/.local/bin/agy" \
        "$HOME/.gemini/antigravity-cli/bin/agy" \
        /opt/homebrew/bin/agy \
        /usr/local/bin/agy; do
        if [[ -x "$candidate" ]]; then
          bin="$candidate"
          break
        fi
      done
      [[ -n "$bin" ]] || return 0
    fi
  fi

  raw=$("$bin" --version 2>/dev/null) || return 0
  if [[ "$raw" =~ ([0-9]+)\.([0-9]+)\.([0-9]+) ]]; then
    major=$((10#${BASH_REMATCH[1]}))
    minor=$((10#${BASH_REMATCH[2]}))
    patch=$((10#${BASH_REMATCH[3]}))
    if (( major > 1 )) || (( major == 1 && minor > 6 )) || (( major == 1 && minor == 6 && patch >= 1 )); then
      return 0
    fi
    return 1
  fi
  return 0
}

# agy_desktop_theme_json <light|dark>
# Pure: prints the native JSON theme for agy's themes/desktop.json.
agy_desktop_theme_json() {
  local mode="$1" light_bool chroma_style

  case "$mode" in
    light)
      light_bool="true"
      chroma_style="github"
      ;;
    dark)
      light_bool="false"
      chroma_style="github-dark"
      ;;
    *)
      return 1
      ;;
  esac

  cat <<EOF
{
  "name": "desktop",
  "base": "$mode",
  "light": $light_bool,
  "paintScreen": false,
  "chromaStyle": "$chroma_style"
}
EOF
}

# agy_write_desktop_theme <light|dark> <theme-file>
# Atomic replace (dotfile temp + mv -f) so agy's themes/ watcher never reads
# a partial file and ignores the temporary file before the rename.
agy_write_desktop_theme() {
  local mode="$1" destination="$2" content destination_dir temporary

  agy_theme_error=""
  if ! content=$(agy_desktop_theme_json "$mode"); then
    agy_theme_error="theme mode must be light or dark, got '$mode'"
    return 1
  fi

  destination_dir=$(dirname -- "$destination")
  mkdir -p -- "$destination_dir" || {
    agy_theme_error="cannot create $destination_dir"
    return 1
  }
  temporary=$(mktemp "$destination_dir/.desktop.XXXXXX") || {
    agy_theme_error="cannot write in $destination_dir"
    return 1
  }
  printf '%s\n' "$content" >"$temporary" || {
    rm -f -- "$temporary"
    agy_theme_error="cannot write $destination"
    return 1
  }
  # Foreign mounts (e.g. WSL DrvFs /mnt/c) may ignore or reject chmod.
  chmod 644 -- "$temporary" 2>/dev/null || true
  mv -f -- "$temporary" "$destination" || {
    rm -f -- "$temporary"
    agy_theme_error="cannot write $destination"
    return 1
  }
}

# agy_set_color_scheme <desktop|light|dark> <settings-file>
# Sets colorScheme in settings.json, preserving all other keys and file mode.
# Sets agy_theme_reselected=1 if colorScheme changed, 0 if it already matched
# (in which case settings.json is not rewritten).
agy_set_color_scheme() {
  local scheme="$1" settings="$2" settings_dir temporary

  agy_theme_error=""
  agy_theme_reselected=0
  if [[ "$scheme" != desktop && "$scheme" != light && "$scheme" != dark ]]; then
    agy_theme_error="color scheme must be desktop, light, or dark, got '$scheme'"
    return 1
  fi
  if ! command -v python3 >/dev/null 2>&1; then
    agy_theme_error="python3 not found"
    return 1
  fi

  settings_dir=$(dirname -- "$settings")
  mkdir -p -- "$settings_dir" || {
    agy_theme_error="cannot create $settings_dir"
    return 1
  }
  temporary=$(mktemp "$settings_dir/.settings.XXXXXX") || {
    agy_theme_error="cannot write in $settings_dir"
    return 1
  }

  # Refuses (exit 2) a file that is not a JSON object rather than replacing
  # it: agy would report the broken file, and a rewrite would lose the rest.
  # Exits 3 when colorScheme already matches so the file is left untouched.
  # Exits 4 on I/O errors so permission/lock failures are not misreported as
  # malformed JSON. Keeps the existing file's permissions (0600 when created).
  local rc=0
  python3 -I - "$scheme" "$settings" "$temporary" <<'EOF' || rc=$?
import json, os, sys

scheme, path, out = sys.argv[1:4]
try:
    with open(path, encoding="utf-8-sig") as f:
        text = f.read()
except FileNotFoundError:
    text = ""
except UnicodeDecodeError:
    sys.exit(2)
except OSError:
    sys.exit(4)
try:
    settings = json.loads(text) if text.strip() else {}
except ValueError:
    sys.exit(2)
if not isinstance(settings, dict):
    sys.exit(2)
if settings.get("colorScheme") == scheme:
    sys.exit(3)
settings["colorScheme"] = scheme
try:
    with open(out, "w", encoding="utf-8") as f:
        json.dump(settings, f, indent=2, ensure_ascii=False)
        f.write("\n")
except OSError:
    sys.exit(4)
try:
    mode = os.stat(path).st_mode & 0o7777
except FileNotFoundError:
    mode = 0o600
try:
    os.chmod(out, mode)
except OSError:
    pass
EOF
  if (( rc == 3 )); then
    rm -f -- "$temporary"
    return 0
  fi
  if (( rc == 2 )); then
    rm -f -- "$temporary"
    agy_theme_error="$settings is not a JSON object; left unchanged"
    return 1
  fi
  if (( rc != 0 )); then
    rm -f -- "$temporary"
    agy_theme_error="cannot read or update $settings"
    return 1
  fi
  mv -f -- "$temporary" "$settings" || {
    rm -f -- "$temporary"
    agy_theme_error="cannot write $settings"
    return 1
  }
  agy_theme_reselected=1
}
