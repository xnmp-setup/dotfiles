#!/usr/bin/env bash
# Contract tests for lib/pi-theme.sh: every generated theme is one Pi accepts
# (checked with Pi's own validator when Pi is installed), it carries the same
# user-message background as Claude Code's generated theme, and bad input
# fails without touching an existing theme.

set -euo pipefail

test_root=$(mktemp -d "${TMPDIR:-/tmp}/pi-theme.XXXXXX")
cleanup() {
  [[ "$test_root" == */pi-theme.* ]] && rm -rf -- "$test_root"
}
trap cleanup EXIT

script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
repo_root=$(dirname -- "$script_dir")
# shellcheck source=lib/pi-theme.sh
source "$script_dir/lib/pi-theme.sh"

fail() {
  echo "FAIL: $*" >&2
  exit 1
}

# Pi's validator, when a Pi install can be found; otherwise only JSON shape.
pi_root=""
if command -v pi >/dev/null 2>&1 && command -v node >/dev/null 2>&1; then
  # The CLI sits somewhere under dist/; walk up to the package root.
  pi_root=$(readlink -f -- "$(command -v pi)")
  while [[ "$pi_root" != / && ! -f "$pi_root/dist/modes/interactive/theme/theme-schema.js" ]]; do
    pi_root=$(dirname -- "$pi_root")
  done
  [[ "$pi_root" != / ]] || pi_root=""
fi

validate() { # <theme.json>...
  if [[ -n "$pi_root" ]]; then
    PI_ROOT="$pi_root" node --input-type=module - "$@" <<'EOF'
import { readFileSync } from "node:fs";
const base = `${process.env.PI_ROOT}/dist/modes/interactive/theme/`;
const { validateThemeJson } = await import(base + "theme-schema.js");
const { setThemeJsonValidator, loadThemeFromPath } = await import(base + "theme.js");
setThemeJsonValidator(validateThemeJson);
for (const path of process.argv.slice(2)) {
  try {
    validateThemeJson(path, JSON.parse(readFileSync(path, "utf8")));
    loadThemeFromPath(path); // resolves every variable reference
  } catch (error) {
    console.error(`${path}: ${error?.message ?? error}`);
    process.exit(1);
  }
}
EOF
  else
    python3 -I -c '
import json, sys
for p in sys.argv[1:]:
    t = json.load(open(p))
    assert t["name"] == "desktop" and t["appearance"] in ("light", "dark"), p
    assert len(t["colors"]) >= 50, p
' "$@"
  fi
}

claude_bg() { # <ghostty theme> <mode>
  claude_theme_from_terminal "$1" "$2" x |
    sed -n 's/.*"userMessageBackground": *"\(#[0-9a-f]\{6\}\)".*/\1/p'
}

pi_bg() { # <pi theme.json>
  sed -n 's/.*"userBg": *"\(#[0-9a-f]\{6\}\)".*/\1/p' "$1"
}

# --- every shipped Ghostty theme, in both modes ---
count=0
outputs=()
for theme in "$repo_root"/dot_config/ghostty/themes/*; do
  [[ -f "$theme" && "$theme" != *.css ]] || continue
  grep -q '^background *=' "$theme" || continue
  for mode in light dark; do
    out="$test_root/$count-$mode.json"
    pi_generate_theme "$theme" "$mode" "$out" || fail "${theme##*/} $mode: $pi_theme_error"
    [[ "$(pi_bg "$out")" == "$(claude_bg "$theme" "$mode")" ]] ||
      fail "${theme##*/} $mode: user background differs from Claude's"
    grep -q "\"appearance\": \"$mode\"" "$out" || fail "${theme##*/}: appearance is not $mode"
    outputs+=("$out")
  done
  count=$((count + 1))
done
((count > 0)) || fail "no Ghostty themes found"

# --- plain fallbacks: Claude's own user-message backgrounds ---
pi_write_plain_theme dark "$test_root/plain-dark.json" || fail "plain dark: $pi_theme_error"
pi_write_plain_theme light "$test_root/plain-light.json" || fail "plain light: $pi_theme_error"
[[ "$(pi_bg "$test_root/plain-dark.json")" == "#373737" ]] || fail "plain dark background"
[[ "$(pi_bg "$test_root/plain-light.json")" == "#f0f0f0" ]] || fail "plain light background"
outputs+=("$test_root/plain-dark.json" "$test_root/plain-light.json")

# chezmoi's fallback for machines where set-theme never runs is the plain dark one.
cmp -s "$test_root/plain-dark.json" "$repo_root/dot_pi/agent/themes/create_desktop.json" ||
  fail "dot_pi/agent/themes/create_desktop.json is not pi_write_plain_theme dark"

validate "${outputs[@]}" || fail "Pi rejected a generated theme"

# --- bad input fails and leaves an existing theme alone ---
existing="$test_root/existing.json"
cp "$test_root/plain-dark.json" "$existing"
if pi_generate_theme "$test_root/missing" dark "$existing"; then fail "missing theme file accepted"; fi
[[ -n "$pi_theme_error" ]] || fail "missing theme file: no error message"
if pi_generate_theme "$repo_root/dot_config/ghostty/themes/Kanagawa" sepia "$existing"; then
  fail "unknown mode accepted"
fi
if pi_write_plain_theme sepia "$existing"; then fail "plain: unknown mode accepted"; fi
printf 'palette = 0=#000000\n' >"$test_root/no-bg"
if pi_generate_theme "$test_root/no-bg" dark "$existing"; then fail "theme without background accepted"; fi
cmp -s "$existing" "$test_root/plain-dark.json" || fail "a failed generation changed the existing theme"

echo "pi-theme: $count Ghostty themes x 2 modes ok${pi_root:+ (validated by Pi)}"
