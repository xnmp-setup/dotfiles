# Point the Antigravity CLI (agy) at the light or dark built-in colour scheme.
#
# agy has no custom colour schemes, only built-ins ("light", "dark", "tokyo
# night", ...), so the theme mode picks the built-in, the same base Claude
# Code's generated theme sits on (see claude-theme.sh). Its default,
# "terminal", follows the terminal palette instead; any other choice would
# otherwise stay put across set-theme runs, e.g. dark "tokyo night" text on a
# light terminal.
#
# agy owns ~/.gemini/antigravity-cli/settings.json (it saves /config changes
# and trusted workspaces there), so only colorScheme is changed and every
# other key is kept. Running sessions pick the change up when restarted.
#
# Needs python3 to edit the JSON; set-theme reports agy as skipped without it.

agy_theme_error=""

# agy_set_color_scheme <light|dark> <settings-file>
agy_set_color_scheme() {
  local mode="$1" settings="$2" settings_dir temporary

  agy_theme_error=""
  if [[ "$mode" != light && "$mode" != dark ]]; then
    agy_theme_error="theme mode must be light or dark, got '$mode'"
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
  # Keeps the existing file's permissions (agy creates it 0600).
  local rc=0
  python3 -I - "$mode" "$settings" "$temporary" <<'EOF' || rc=$?
import json, os, sys

mode, path, out = sys.argv[1:4]
try:
    with open(path) as f:
        text = f.read()
except FileNotFoundError:
    text = ""
try:
    settings = json.loads(text) if text.strip() else {}
except ValueError:
    sys.exit(2)
if not isinstance(settings, dict):
    sys.exit(2)
settings["colorScheme"] = mode
with open(out, "w") as f:
    json.dump(settings, f, indent=2, ensure_ascii=False)
    f.write("\n")
try:
    os.chmod(out, os.stat(path).st_mode & 0o7777)
except FileNotFoundError:
    os.chmod(out, 0o600)
EOF
  if (( rc != 0 )); then
    rm -f -- "$temporary"
    agy_theme_error="$settings is not a JSON object; left unchanged"
    return 1
  fi
  mv -f -- "$temporary" "$settings" || {
    rm -f -- "$temporary"
    agy_theme_error="cannot write $settings"
    return 1
  }
}
