# Point Rex Rune's chrome and terminal theme at the desktop's Ghostty theme.
#
# Rex Rune discovers Ghostty theme files from the standard Ghostty theme
# directories (~/.config/ghostty/themes, /usr/share/ghostty/themes, ...), so
# selecting "ghostty:<title>" for chrome_theme and "named:<title>" for
# terminal_theme reuses the exact theme Ghostty already uses without
# generating a duplicate palette file.
#
# Rex Rune owns ~/.config/rex-rune/workspace.json (hosts, sessions, UI
# preferences, recorded shortcuts), so only the theme keys are updated and
# every other key is preserved. When workspace.json does not exist (Rex Rune
# has never been configured on this machine), we do not create a partial file
# because Rex Rune expects a populated workspace (at least one host).
#
# Acquires an advisory flock on workspace.json.lock alongside workspace.json
# when fcntl is available, so edits do not race with Rex Rune saving state.
# Needs python3 to edit the JSON; set-theme reports Rex Rune as skipped
# without it.

rex_rune_theme_error=""

# rex_rune_set_theme <theme-title> <light|dark> <workspace-json>
rex_rune_set_theme() {
  local title="$1" mode="$2" workspace="$3" workspace_dir temporary lock_file

  rex_rune_theme_error=""
  if [[ -z "$title" ]]; then
    rex_rune_theme_error="theme title is empty"
    return 1
  fi
  if [[ "$mode" != light && "$mode" != dark ]]; then
    rex_rune_theme_error="theme mode must be light or dark, got '$mode'"
    return 1
  fi
  if [[ ! -f "$workspace" ]]; then
    rex_rune_theme_error="no config at $workspace"
    return 1
  fi
  if ! command -v python3 >/dev/null 2>&1; then
    rex_rune_theme_error="python3 not found"
    return 1
  fi

  workspace_dir=$(dirname -- "$workspace")
  lock_file="${workspace}.lock"
  temporary=$(mktemp "$workspace_dir/.workspace.XXXXXX") || {
    rex_rune_theme_error="cannot write in $workspace_dir"
    return 1
  }

  # Refuses (exit 2) a file that is not a JSON object rather than replacing
  # it: losing hosts/sessions/preferences would be worse than skipping a theme
  # update. Keeps the existing file's permissions and replaces atomically under
  # workspace.json.lock.
  local rc=0
  python3 -I - "$title" "$mode" "$workspace" "$temporary" "$lock_file" <<'EOF' || rc=$?
import json, os, sys

try:
    import fcntl
except ImportError:
    fcntl = None

title, mode, path, out, lock_path = sys.argv[1:6]

lock_fd = None
try:
    if fcntl is not None:
        lock_fd = open(lock_path, "a+")
        fcntl.flock(lock_fd.fileno(), fcntl.LOCK_EX)

    with open(path, encoding="utf-8") as f:
        text = f.read()
    try:
        data = json.loads(text)
    except ValueError:
        sys.exit(2)
    if not isinstance(data, dict):
        sys.exit(2)

    chrome_theme = f"ghostty:{title}"
    data["chrome_theme"] = chrome_theme
    data["terminal_theme"] = f"named:{title}"
    data["terminal_theme_chosen"] = True
    data["terminal_theme_declared"] = True
    if data.get("match_system_appearance") is True:
        slot = "light_chrome_theme" if mode == "light" else "dark_chrome_theme"
        data[slot] = chrome_theme

    with open(out, "w", encoding="utf-8") as f:
        json.dump(data, f, indent=2, ensure_ascii=False)
        f.write("\n")

    os.chmod(out, os.stat(path).st_mode & 0o7777)
    os.replace(out, path)
finally:
    if lock_fd is not None:
        try:
            fcntl.flock(lock_fd.fileno(), fcntl.LOCK_UN)
        finally:
            lock_fd.close()
EOF
  if (( rc != 0 )); then
    rm -f -- "$temporary"
    if (( rc == 2 )); then
      rex_rune_theme_error="$workspace is not a JSON object; left unchanged"
    else
      rex_rune_theme_error="cannot update $workspace"
    fi
    return 1
  fi
}
