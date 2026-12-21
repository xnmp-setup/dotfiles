# Rex (the Windows app) follows set-theme: writes a palette per desktop theme
# into Rex's palettes folder and selects the current one in config.ini, which
# Rex applies live. The work is in rex_windows_theme.py; see its docstring.
#
# Windows-only in effect: set-theme calls this only under WSL when
# %LOCALAPPDATA%\Superlogical\Rex exists. Needs python3; set-theme reports
# Rex as skipped without it.

rex_windows_theme_error=""
rex_windows_theme_summary=""
rex_windows_theme_py="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/rex_windows_theme.py"

# rex_windows_set_theme <rex-dir> <ghostty-themes-dir> <css-themes-dir> <current-slug>
#   stdin: "slug<TAB>title<TAB>light|dark" per theme, the current one included.
# Call it directly, not in $(...), so the error and summary reach the caller.
rex_windows_set_theme() {
  local output rc=0

  rex_windows_theme_error=""
  rex_windows_theme_summary=""
  if ! command -v python3 >/dev/null 2>&1; then
    rex_windows_theme_error="python3 not found"
    return 1
  fi
  output=$(python3 -I "$rex_windows_theme_py" apply "$1" "$2" "$3" "$4" 2>&1) || rc=$?
  if (( rc != 0 )); then
    rex_windows_theme_error=$(tail -n 1 <<<"$output")
    [[ -n "$rex_windows_theme_error" ]] || rex_windows_theme_error="failed (exit $rc)"
    return 1
  fi
  rex_windows_theme_summary=$(tail -n 1 <<<"$output")
}
