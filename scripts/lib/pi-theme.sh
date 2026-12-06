# Generate the Pi theme (~/.pi/agent/themes/desktop.json) so Pi looks like
# Claude Code.
#
# Claude Code's built-in "light" and "dark" palettes (Claude orange, its
# greens, reds and lavender, read out of the Claude Code binary, version
# 2.1.337) mapped onto Pi's colour roles, plus the user-message background
# Claude's generated theme uses: claude_theme_from_terminal lifts it off the
# Ghostty background (see claude-theme.sh), so prompts stand out the same way
# in both. Like Claude Code, tool output, panels and plain text draw on the
# terminal's own background ("" in a Pi theme).
#
# Roles Claude Code has no colour for (syntax tokens, thinking-level borders)
# take the nearest palette colour. Pi hot-reloads the active theme from this
# path; settings.json (dot_pi/agent/modify_settings.json) selects it as
# "desktop". Where set-theme never runs, chezmoi's create_desktop.json
# provides the plain dark theme so that selection still resolves.

# shellcheck source=claude-theme.sh
source "$(dirname -- "${BASH_SOURCE[0]}")/claude-theme.sh"

pi_theme_error=""

# pi_generate_theme <ghostty-theme-file> <light|dark> <destination>
pi_generate_theme() {
  local theme_file="$1" theme_mode="$2" destination="$3" claude user_bg

  pi_theme_error=""
  if [[ "$theme_mode" != light && "$theme_mode" != dark ]]; then
    pi_theme_error="theme mode must be light or dark, got '$theme_mode'"
    return 1
  fi
  if [[ ! -f "$theme_file" ]]; then
    pi_theme_error="terminal theme not found: $theme_file"
    return 1
  fi
  if ! claude=$(claude_theme_from_terminal "$theme_file" "$theme_mode" desktop); then
    pi_theme_error="$theme_file lacks a valid background or foreground"
    return 1
  fi
  user_bg=$(printf '%s\n' "$claude" | sed -n 's/.*"userMessageBackground": *"\(#[0-9a-f]\{6\}\)".*/\1/p')
  if [[ -z "$user_bg" ]]; then
    pi_theme_error="no user-message background derived from $theme_file"
    return 1
  fi
  pi_write_theme "$(pi_theme_json "$theme_mode" "$user_bg")" "$destination"
}

# pi_write_plain_theme <light|dark> <destination>
# Claude's palette with its own user-message background: the fallback when
# the terminal theme cannot be read, and chezmoi's create_desktop.json.
pi_write_plain_theme() {
  local theme_mode="$1" destination="$2"

  pi_theme_error=""
  case "$theme_mode" in
    dark) pi_write_theme "$(pi_theme_json dark "#373737")" "$destination" ;;
    light) pi_write_theme "$(pi_theme_json light "#f0f0f0")" "$destination" ;;
    *)
      pi_theme_error="theme mode must be light or dark, got '$theme_mode'"
      return 1
      ;;
  esac
}

pi_write_theme() {
  if ! claude_write_theme "$1" "$2"; then
    pi_theme_error="$claude_theme_error"
    return 1
  fi
}

# pi_theme_json <light|dark> <#rrggbb user-message background>
# Pure: prints the theme. Values are Claude Code's own colours.
pi_theme_json() {
  local mode="$1" user_bg="$2"
  local text muted dim subtle claude link violet teal success error warning
  local selected custom bash_mode added removed page off minimal low medium high xhigh max

  if [[ "$mode" == dark ]]; then
    text="#ffffff" muted="#999999" dim="#888888" subtle="#505050"
    claude="#d77757" link="#b1b9f9" violet="#af87ff" teal="#48968c"
    success="#4eba65" error="#ff6b80" warning="#ffc107"
    selected="#264f78" custom="#374146" bash_mode="#fd5db1"
    added="#38a660" removed="#b3596b" page="#262626"
    off="#505050" minimal="#888888" low="#b1b9f9" medium="#af87ff"
    high="#d77757" xhigh="#ff7814" max="#ff6b80"
  else
    text="#000000" muted="#666666" dim="#8a8a8a" subtle="#afafaf"
    claude="#d77757" link="#5769f7" violet="#8700ff" teal="#006666"
    success="#2c7a39" error="#ab2b3f" warning="#966c1e"
    selected="#b4d5ff" custom="#e6f5fa" bash_mode="#ff0087"
    added="#2f9d44" removed="#d1454b" page="#f5f5f5"
    off="#afafaf" minimal="#8a8a8a" low="#5769f7" medium="#8700ff"
    high="#d77757" xhigh="#ff6a00" max="#ab2b3f"
  fi

  cat <<EOF
{
  "\$schema": "https://pi.dev/schemas/theme.schema.json",
  "name": "desktop",
  "appearance": "$mode",
  "vars": {
    "text": "$text",
    "muted": "$muted",
    "dim": "$dim",
    "subtle": "$subtle",
    "claude": "$claude",
    "link": "$link",
    "violet": "$violet",
    "teal": "$teal",
    "success": "$success",
    "error": "$error",
    "warning": "$warning",
    "userBg": "$user_bg"
  },
  "colors": {
    "accent": "claude",
    "border": "dim",
    "borderAccent": "claude",
    "borderMuted": "subtle",
    "success": "success",
    "error": "error",
    "warning": "warning",
    "muted": "muted",
    "dim": "dim",
    "text": "text",
    "thinkingText": "muted",
    "selectedBg": "$selected",
    "userMessageBg": "userBg",
    "userMessageText": "text",
    "customMessageBg": "$custom",
    "customMessageText": "muted",
    "customMessageLabel": "violet",
    "toolPendingBg": "",
    "toolSuccessBg": "",
    "toolErrorBg": "",
    "toolTitle": "text",
    "toolOutput": "muted",
    "mdHeading": "text",
    "mdLink": "link",
    "mdLinkUrl": "muted",
    "mdCode": "link",
    "mdCodeBlock": "text",
    "mdCodeBlockBorder": "subtle",
    "mdQuote": "muted",
    "mdQuoteBorder": "subtle",
    "mdHr": "subtle",
    "mdListBullet": "muted",
    "toolDiffAdded": "$added",
    "toolDiffRemoved": "$removed",
    "toolDiffContext": "muted",
    "syntaxComment": "muted",
    "syntaxKeyword": "violet",
    "syntaxFunction": "link",
    "syntaxVariable": "text",
    "syntaxString": "success",
    "syntaxNumber": "warning",
    "syntaxType": "teal",
    "syntaxOperator": "muted",
    "syntaxPunctuation": "muted",
    "thinkingOff": "$off",
    "thinkingMinimal": "$minimal",
    "thinkingLow": "$low",
    "thinkingMedium": "$medium",
    "thinkingHigh": "$high",
    "thinkingXhigh": "$xhigh",
    "thinkingMax": "$max",
    "bashMode": "$bash_mode"
  },
  "export": {
    "pageBg": "$page",
    "cardBg": "userBg",
    "infoBg": "$custom"
  }
}
EOF
}
