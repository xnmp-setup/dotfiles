#!/usr/bin/env bash

set -euo pipefail

repo_root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
test_root=$(mktemp -d /tmp/set-theme-wallpaper.XXXXXX)

# shellcheck source=lib/theme-wallpaper.sh
source "$repo_root/scripts/lib/theme-wallpaper.sh"
# shellcheck source=lib/theme-colors.sh
source "$repo_root/scripts/lib/theme-colors.sh"
# shellcheck source=lib/chrome-theme.sh
source "$repo_root/scripts/lib/chrome-theme.sh"

cleanup() {
  [[ "$test_root" == /tmp/set-theme-wallpaper.* ]] && rm -rf -- "$test_root"
}
trap cleanup EXIT

fail() {
  echo "FAIL: $*" >&2
  exit 1
}

command -v jq >/dev/null || fail "jq is required"

assert_contains() {
  local file="$1"
  local expected="$2"
  grep -Fq -- "$expected" "$file" || fail "$file does not contain: $expected"
}

# A wallpaper association denotes a complete desktop theme. Keep Chrome in
# lockstep with that registry so adding a wallpaper-backed theme cannot leave
# the browser on the previous theme.
for associated_slug in "${!theme_wallpapers[@]}"; do
  chrome_dir="$repo_root/dot_local/share/chrome-themes/$associated_slug"
  chrome_manifest="$chrome_dir/manifest.json"
  darkreader_preset="$chrome_dir/darkreader-$associated_slug.json"

  [[ -f "$chrome_manifest" ]] \
    || fail "wallpaper-associated theme has no Chrome manifest: $associated_slug"
  [[ -f "$darkreader_preset" ]] \
    || fail "wallpaper-associated theme has no Dark Reader preset: $associated_slug"

  jq -e '
    .manifest_version == 3 and
    (.name | type == "string" and length > 0) and
    (.version | type == "string" and length > 0) and
    ([
      "frame", "frame_inactive", "frame_incognito",
      "frame_incognito_inactive", "toolbar", "background_tab", "tab_text",
      "tab_background_text", "bookmark_text", "ntp_background", "ntp_text",
      "ntp_link", "ntp_header", "omnibox_background", "omnibox_text",
      "toolbar_button_icon", "button_background"
    ] - (.theme.colors | keys) | length == 0)
  ' "$chrome_manifest" >/dev/null \
    || fail "invalid or incomplete Chrome manifest: $associated_slug"

  while IFS= read -r chrome_asset; do
    [[ -f "$chrome_dir/$chrome_asset" ]] \
      || fail "Chrome manifest references a missing asset: $associated_slug/$chrome_asset"
  done < <(jq -r '.theme.images // {} | .[]' "$chrome_manifest")

  jq -e '
    (.theme.mode == 0 or .theme.mode == 1) and
    .theme.engine == "dynamicTheme" and
    ([
      "darkSchemeBackgroundColor", "darkSchemeTextColor",
      "lightSchemeBackgroundColor", "lightSchemeTextColor",
      "scrollbarColor", "selectionColor"
    ] - (.theme | keys) | length == 0)
  ' "$darkreader_preset" >/dev/null \
    || fail "invalid or incomplete Dark Reader preset: $associated_slug"
done

# Kanagawa keeps its broad browser surfaces in the Sumi Ink ladder. Wave Blue
# is an accent/link color, not a full Chrome frame or inactive-tab surface.
jq -e '
  .theme.colors.frame == [42, 42, 55] and
  .theme.colors.background_tab == [23, 23, 30, 0.95] and
  .theme.colors.omnibox_background == [42, 42, 55] and
  .theme.colors.ntp_header == [42, 42, 55] and
  .theme.colors.button_background == [126, 156, 216]
' "$repo_root/dot_local/share/chrome-themes/kanagawa/manifest.json" >/dev/null \
  || fail "Kanagawa Chrome surfaces/accent mapping drifted"

grep -Fq -- '--background-secondary-alt: #2a2a37;' \
  "$repo_root/Vaults/Technical Vault/dot_obsidian/themes/Kanagawa/theme.css" \
  || fail "Kanagawa Obsidian tab surface is not mapped to Sumi Ink"

# The requested Omarchy themes are complete switch targets, not palette-only
# entries that leave individual applications on the previous theme.
omarchy_themes=(
  kanagawa tokyo-night hackerman ethereal flexoki-light ayu-light osaka-jade artzen
  infernium-dark mapquest sakura sunset catppuccin-lavender rapture-light-lagoon teal-lagoon rose-pine-dawn blood-rose canopy
)
for omarchy_slug in "${omarchy_themes[@]}"; do
  omarchy_title=${theme_titles[$omarchy_slug]:-}
  [[ -n "$omarchy_title" ]] \
    || omarchy_title=$(printf '%s' "$omarchy_slug" | tr '-' ' ' | sed 's/\b\(.\)/\u\1/g')
  [[ -f "$repo_root/dot_config/ghostty/themes/$omarchy_title" ]] \
    || fail "Omarchy theme has no Ghostty palette: $omarchy_slug"
  [[ -f "$repo_root/dot_config/ghostty/themes/$omarchy_slug-tabs.css" ]] \
    || fail "Omarchy theme has no Ghostty tab style: $omarchy_slug"
  [[ -f "$repo_root/dot_config/tauri-explorer/themes/$omarchy_slug.css" ]] \
    || fail "Omarchy theme has no Tauri Explorer palette: $omarchy_slug"
  [[ -f "$repo_root/dot_config/micro/colorschemes/$omarchy_slug.micro" ]] \
    || fail "Omarchy theme has no Micro palette: $omarchy_slug"
  [[ -f "$repo_root/dot_local/share/private_vicinae/themes/$omarchy_slug.toml" ]] \
    || fail "Omarchy theme has no Vicinae palette: $omarchy_slug"
  vscode_theme="$repo_root/dot_vscode/extensions/local.omarchy-desktop-themes-0.0.1/themes/$omarchy_slug-color-theme.json"
  jq -e --arg title "$omarchy_title" '.name == $title' "$vscode_theme" >/dev/null \
    || fail "Omarchy theme has no matching VS Code palette: $omarchy_slug"
  jq -e --arg title "$omarchy_title" \
    --arg path "./themes/$omarchy_slug-color-theme.json" \
    '.contributes.themes[] | select(.label == $title and .path == $path)' \
    "$repo_root/dot_vscode/extensions/local.omarchy-desktop-themes-0.0.1/package.json" \
    >/dev/null || fail "VS Code extension does not expose: $omarchy_title"
  obsidian_dir="$repo_root/Vaults/Technical Vault/dot_obsidian/themes/$omarchy_title"
  [[ -f "$obsidian_dir/manifest.json" && -f "$obsidian_dir/theme.css" ]] \
    || fail "Omarchy theme has no Obsidian palette: $omarchy_slug"
  jq -e --arg title "$omarchy_title" '.name == $title' \
    "$obsidian_dir/manifest.json" >/dev/null \
    || fail "Obsidian manifest does not expose: $omarchy_title"
done

grep -Fq 'variant = "light"' \
  "$repo_root/dot_local/share/private_vicinae/themes/flexoki-light.toml" \
  || fail "Flexoki Light is not declared as a light desktop theme"
grep -Fq 'variant = "light"' \
  "$repo_root/dot_local/share/private_vicinae/themes/ayu-light.toml" \
  || fail "Ayu Light is not declared as a light desktop theme"
grep -Fq 'variant = "light"' \
  "$repo_root/dot_local/share/private_vicinae/themes/mapquest.toml" \
  || fail "MapQuest is not declared as a light desktop theme"

for desktop_wallpaper in \
  omarchy-kanagawa.jpg \
  omarchy-tokyo-night.webp \
  omarchy-hackerman.jpg \
  omarchy-ethereal.webp \
  marek-piwnicki-rwcONvax9qE-unsplash.jpg \
  omarchy-ayu-light.jpg \
  stephen-leonardi-eSNjFDbw_i4-unsplash.jpg \
  omarchy-osaka-jade.webp \
  omarchy-artzen.png \
  omarchy-mapquest.jpg \
  omarchy-sakura.jpg \
  omarchy-sunset.jpg; do
  grep -Fq "Pictures/Wallpaper/$desktop_wallpaper" \
    "$repo_root/.chezmoiexternal.toml" \
    || fail "desktop wallpaper is not managed by chezmoi: $desktop_wallpaper"
done

jq -e '
  [.themes[] | {name, appearance}] == [
    {name: "Kanagawa", appearance: "dark"},
    {name: "Hackerman", appearance: "dark"},
    {name: "Ethereal", appearance: "dark"},
    {name: "Ayu Light", appearance: "light"},
    {name: "Flexoki Light", appearance: "light"},
    {name: "Mint Light", appearance: "light"},
    {name: "Osaka Jade", appearance: "dark"},
    {name: "Artzen", appearance: "dark"},
    {name: "Infernium Dark", appearance: "dark"},
    {name: "MapQuest", appearance: "light"},
    {name: "Sakura", appearance: "dark"},
    {name: "Sunset", appearance: "dark"},
    {name: "Everforest Light Medium", appearance: "light"},
    {name: "Aurora", appearance: "dark"},
    {name: "Selenized Light", appearance: "light"},
    {name: "Rose Pine Dawn", appearance: "light"}
  ]
' "$repo_root/dot_config/zed/themes/omarchy-extra.json" >/dev/null \
  || fail "Omarchy Zed theme family is incomplete or has an invalid mode"

mkdir -p "$test_root/.config/hypr" \
  "$test_root/.config/ghostty/themes" \
  "$test_root/.config/tauri-explorer/themes" \
  "$test_root/.config/Code/User" \
  "$test_root/.config/google-chrome/Default" \
  "$test_root/.local/share/chrome-themes" \
  "$test_root/.local/share/vicinae/themes" \
  "$test_root/.vscode/extensions" \
  "$test_root/Vaults/Technical Vault/.obsidian/themes" \
  "$test_root/Pictures/Wallpaper" \
  "$test_root/google-chrome/extensions" \
  "$test_root/bin"
touch "$test_root/Pictures/Wallpaper/planet_with_sunrise.png"
touch "$test_root/Pictures/Wallpaper/rapture-light-lagoon-tropical-reef.png"
touch "$test_root/Pictures/Wallpaper/teal-lagoon.png"
touch "$test_root/Pictures/Wallpaper/blood-rose.png"
touch "$test_root/Pictures/Wallpaper/canopy.png"
touch "$test_root/Pictures/Wallpaper/custom.photo.jpg"
touch "$test_root/Pictures/Wallpaper/omarchy-kanagawa.jpg"
touch "$test_root/Pictures/Wallpaper/tokyo-night-cyberpunk-megastructure-3440x1440.png"
touch "$test_root/Pictures/Wallpaper/catppuccin-latte-alpine-morning-3440x1440.png"
touch "$test_root/Pictures/Wallpaper/hackerman-phosphor-rift-3440x1440.png"
touch "$test_root/Pictures/Wallpaper/omarchy-ethereal.webp"
touch "$test_root/Pictures/Wallpaper/marek-piwnicki-rwcONvax9qE-unsplash.jpg"
touch "$test_root/Pictures/Wallpaper/haifoss-waterfall-iceland.png"
touch "$test_root/Pictures/Wallpaper/omarchy-osaka-jade.webp"
touch "$test_root/Pictures/Wallpaper/omarchy-artzen.png"
touch "$test_root/Pictures/Wallpaper/stephen-leonardi-eSNjFDbw_i4-unsplash.jpg"
touch "$test_root/Pictures/Wallpaper/omarchy-mapquest.jpg"
touch "$test_root/Pictures/Wallpaper/omarchy-sakura.jpg"
touch "$test_root/Pictures/Wallpaper/omarchy-sunset.jpg"
printf 'theme = Old Theme\n' >"$test_root/.config/ghostty/config"
touch "$test_root/greeter.css"
printf '{"workbench.colorTheme": "Old Theme"}\n' \
  >"$test_root/.config/Code/User/settings.json"
printf '{"theme": "obsidian", "cssTheme": "Old Theme", "accentColor": "#000000"}\n' \
  >"$test_root/Vaults/Technical Vault/.obsidian/appearance.json"
cp -r "$repo_root/dot_local/share/chrome-themes/cosmic-dusk" \
  "$test_root/.local/share/chrome-themes/cosmic-dusk"
cp "$repo_root/dot_config/tauri-explorer/themes/cosmic-dusk.css" \
  "$test_root/.config/tauri-explorer/themes/cosmic-dusk.css"
cp -r "$repo_root/dot_vscode/extensions/local.omarchy-desktop-themes-0.0.1" \
  "$test_root/.vscode/extensions/"
for omarchy_slug in "${omarchy_themes[@]}"; do
  omarchy_title=${theme_titles[$omarchy_slug]:-}
  [[ -n "$omarchy_title" ]] \
    || omarchy_title=$(printf '%s' "$omarchy_slug" | tr '-' ' ' | sed 's/\b\(.\)/\u\1/g')
  cp -r "$repo_root/dot_local/share/chrome-themes/$omarchy_slug" \
    "$test_root/.local/share/chrome-themes/$omarchy_slug"
  cp "$repo_root/dot_config/ghostty/themes/$omarchy_title" \
    "$test_root/.config/ghostty/themes/$omarchy_title"
  cp "$repo_root/dot_config/ghostty/themes/$omarchy_slug-tabs.css" \
    "$test_root/.config/ghostty/themes/$omarchy_slug-tabs.css"
  cp "$repo_root/dot_config/tauri-explorer/themes/$omarchy_slug.css" \
    "$test_root/.config/tauri-explorer/themes/$omarchy_slug.css"
  cp "$repo_root/dot_local/share/private_vicinae/themes/$omarchy_slug.toml" \
    "$test_root/.local/share/vicinae/themes/$omarchy_slug.toml"
  cp -r "$repo_root/Vaults/Technical Vault/dot_obsidian/themes/$omarchy_title" \
    "$test_root/Vaults/Technical Vault/.obsidian/themes/$omarchy_title"
done

cat > "$test_root/.config/hypr/hyprpaper.conf" <<'EOF'
preload = /old/wallpaper.png

wallpaper {
    monitor = DP-1
    path = /old/wallpaper.png
    fit_mode = cover
}

wallpaper {
    monitor = DP-2
    path = /old/wallpaper.png
}
EOF

cat > "$test_root/.config/hypr/hyprlock.conf" <<'EOF'
background {
    path = /old/lock.png
    blur_passes = 2
}

image {
    path = /must/not/change.png
}
EOF

# Prevent the integration-style test from talking to a running Vicinae. The
# Hyprctl stub both supplies two current monitors and records the wallpaper IPC
# requests so the user-visible live update can be asserted.
cat > "$test_root/bin/vicinae" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
cat > "$test_root/bin/google-chrome-stable" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
for argument in "$@"; do
  case "$argument" in
    --pack-extension=*)
      staging=${argument#*=}
      printf 'fake crx\n' >"$staging.crx"
      exit 0
      ;;
  esac
done
exit 0
EOF
cat > "$test_root/bin/pgrep" <<'EOF'
#!/usr/bin/env bash
if [[ "$*" == *'-x hyprpaper'* ]]; then
  [[ ! -e "$TEST_HYPRPAPER_STOPPED" ]] || exit 1
  printf '456\n'
  exit 0
fi
[[ ! -e "$TEST_CHROME_STOPPED" ]] || exit 1
printf '123\n'
EOF
cat > "$test_root/bin/pkill" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$TEST_CHROME_RESTART_LOG"
[[ "$*" == *'-TERM -x chrome'* ]] && : >"$TEST_CHROME_STOPPED"
[[ "$*" == *'-x hyprpaper'* ]] && : >"$TEST_HYPRPAPER_STOPPED"
exit 0
EOF
cat > "$test_root/bin/hyprpaper" <<'EOF'
#!/usr/bin/env bash
EOF
cat > "$test_root/bin/setsid" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$TEST_CHROME_RESTART_LOG"
# A hyprpaper that starts is running again; one that crashes at startup is not.
[[ "$*" == "-f hyprpaper" && -z "${TEST_HYPRPAPER_CRASHES:-}" ]] \
  && rm -f "$TEST_HYPRPAPER_STOPPED"
exit 0
EOF
# set-theme renders Ghostty's config from this repo's template; point chezmoi
# at the repo and keep its config and state inside the test root.
real_chezmoi=$(command -v chezmoi || true)
cat > "$test_root/bin/chezmoi" <<EOF
#!/usr/bin/env bash
[[ -n "$real_chezmoi" ]] || exit 127
exec "$real_chezmoi" --source "$repo_root" --config "$test_root/chezmoi.toml" \\
  --persistent-state "$test_root/chezmoistate.boltdb" "\$@"
EOF
cat > "$test_root/bin/systemctl" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$TEST_SYSTEMCTL_LOG"
[[ "$*" == "reload --user app-com.mitchellh.ghostty.service" ]]
EOF
# gsettings reaches the real session's settings over D-Bus whatever HOME is, so
# without this stub a test run changes the desktop's light/dark mode.
cat > "$test_root/bin/gsettings" <<'EOF'
#!/usr/bin/env bash
exit 1
EOF
chmod +x "$test_root/bin/gsettings"
cat > "$test_root/bin/hyprctl" <<'EOF'
#!/usr/bin/env bash
if [[ "$*" == "monitors -j" ]]; then
  for monitor in ${TEST_HYPR_CONNECTED-DP-1 DP-2}; do
    printf '{"name":"%s"}\n' "$monitor"
  done | jq -s -c .
  exit 0
fi
if [[ "$*" == "clients -j" ]]; then
  printf '%s\n' "${TEST_HYPR_CLIENTS:-[]}"
  exit 0
fi
if [[ "$*" == "activewindow -j" ]]; then
  printf '{}\n'
  exit 0
fi
printf '%s\n' "$*" >> "$TEST_HYPRCTL_LOG"
# Like hyprpaper's IPC: hyprpaper must be running and a named monitor connected.
if [[ "$1 $2" == "hyprpaper wallpaper" ]]; then
  [[ -z "${TEST_HYPRPAPER_DOWN:-}" ]] || exit 1
  monitor="${3%%,*}"
  [[ -z "$monitor" || " ${TEST_HYPR_CONNECTED-DP-1 DP-2} " == *" $monitor "* ]] || exit 1
fi
exit 0
EOF
chmod +x "$test_root/bin/chezmoi" "$test_root/bin/vicinae" "$test_root/bin/google-chrome-stable" \
  "$test_root/bin/pgrep" "$test_root/bin/pkill" "$test_root/bin/setsid" \
  "$test_root/bin/systemctl" "$test_root/bin/hyprctl" "$test_root/bin/hyprpaper"

chrome_state="$test_root/.local/state/chrome-theme"
mkdir -p "$chrome_state"
openssl genrsa -out "$chrome_state/key.pem" 2048 >/dev/null 2>&1
blocked_chrome_id=$(chrome_theme_extension_id "$chrome_state/key.pem")
jq -n --arg id "$blocked_chrome_id" \
  '{extensions: {external_uninstalls: [$id]}}' \
  >"$test_root/.config/google-chrome/Default/Preferences"

run_theme_command() {
  TEST_HYPRCTL_LOG="$test_root/hyprctl.log" \
    TEST_CHROME_RESTART_LOG="$test_root/chrome-restart.log" \
    TEST_CHROME_STOPPED="$test_root/chrome-stopped" \
    TEST_HYPRPAPER_STOPPED="$test_root/hyprpaper-stopped" \
    WAYLAND_DISPLAY="${WAYLAND_DISPLAY-wayland-test}" \
    TEST_SYSTEMCTL_LOG="$test_root/systemctl.log" \
    HOME="$test_root" \
    XDG_CONFIG_HOME="$test_root/.config" \
    PATH="$test_root/bin:$PATH" \
    HYPRLAND_INSTANCE_SIGNATURE=test \
    SET_THEME_GOOGLE_CHROME_EXTENSION_DIR="$test_root/google-chrome/extensions" \
    SET_THEME_GREETER_CSS="$test_root/greeter.css" \
    DARKREADER_FORK_RELEASE_URL="file://$test_root/missing-darkreader-release.zip" \
    DARKREADER_FORK_RELEASE_SHA256="0000000000000000000000000000000000000000000000000000000000000000" \
    "$@"
}

run_set_theme() {
  run_theme_command bash "$repo_root/scripts/set-theme.sh" "$@"
}

ethereal_wallpaper="$test_root/Pictures/Wallpaper/omarchy-ethereal.webp"

# Compound app themes are discoverable only when both their palette and package
# metadata exist. Exercise each metadata seam independently so preflight cannot
# regress to checking the color file alone.
mv "$test_root/.vscode/extensions/local.omarchy-desktop-themes-0.0.1/package.json" \
  "$test_root/vscode-package.missing"
missing_assets=$(HOME="$test_root" desktop_theme_missing_assets \
  ethereal Ethereal "$ethereal_wallpaper")
grep -Fq 'VS Code:' <<<"$missing_assets" \
  || fail "preflight accepted a VS Code theme without package metadata"
mv "$test_root/vscode-package.missing" \
  "$test_root/.vscode/extensions/local.omarchy-desktop-themes-0.0.1/package.json"

mv "$test_root/Vaults/Technical Vault/.obsidian/themes/Ethereal/manifest.json" \
  "$test_root/obsidian-manifest.missing"
missing_assets=$(HOME="$test_root" desktop_theme_missing_assets \
  ethereal Ethereal "$ethereal_wallpaper")
grep -Fq 'Obsidian:' <<<"$missing_assets" \
  || fail "preflight accepted an Obsidian theme without its manifest"
mv "$test_root/obsidian-manifest.missing" \
  "$test_root/Vaults/Technical Vault/.obsidian/themes/Ethereal/manifest.json"

# Deprecated apps are not themed, so their configs must not hide a theme.
mkdir -p "$test_root/.config/wezterm" "$test_root/.config/lite-xl" "$test_root/.config/p10k-themes"
printf 'return {}\n' >"$test_root/.config/wezterm/wezterm.lua"
printf 'return {}\n' >"$test_root/.config/lite-xl/init.lua"
missing_assets=$(HOME="$test_root" desktop_theme_missing_assets \
  ethereal Ethereal "$ethereal_wallpaper")
grep -Eq 'WezTerm|Lite XL|Powerlevel10k' <<<"$missing_assets" \
  && fail "preflight still requires a deprecated app: $missing_assets"

# Browser detection must cover every binary supported by set-theme.sh, not just
# Google Chrome. Isolate PATH to a Vivaldi-only probe and remove its theme dir.
mkdir -p "$test_root/browser-bin"
cp "$test_root/bin/vicinae" "$test_root/browser-bin/vivaldi"
ln -s "$(command -v grep)" "$test_root/browser-bin/grep"
mv "$test_root/.config/google-chrome" "$test_root/google-chrome.hidden"
mv "$test_root/.local/share/chrome-themes/hackerman" \
  "$test_root/hackerman-chrome.missing"
missing_assets=$(HOME="$test_root" PATH="$test_root/browser-bin" \
  desktop_theme_missing_assets hackerman Hackerman \
  "$test_root/Pictures/Wallpaper/hackerman-phosphor-rift-3440x1440.png")
grep -Fq 'Chrome:' <<<"$missing_assets" \
  || fail "preflight ignored a Vivaldi installation without theme assets"
mv "$test_root/hackerman-chrome.missing" \
  "$test_root/.local/share/chrome-themes/hackerman"
mv "$test_root/google-chrome.hidden" "$test_root/.config/google-chrome"

# Profile-only browser installs are supported on macOS even when their binary
# is not on PATH. Profile discovery comes from chrome-theme.sh on both paths.
mkdir -p "$test_root/profile-bin" \
  "$test_root/Library/Application Support/Vivaldi"
ln -s "$(command -v grep)" "$test_root/profile-bin/grep"
mv "$test_root/.config/google-chrome" "$test_root/google-chrome.hidden"
mv "$test_root/.local/share/chrome-themes/kanagawa" \
  "$test_root/kanagawa-chrome.missing"
missing_assets=$(HOME="$test_root" PATH="$test_root/profile-bin" \
  desktop_theme_missing_assets kanagawa Kanagawa \
  "$test_root/Pictures/Wallpaper/omarchy-kanagawa.jpg")
grep -Fq 'Chrome:' <<<"$missing_assets" \
  || fail "preflight ignored a macOS Vivaldi profile without theme assets"
mv "$test_root/kanagawa-chrome.missing" \
  "$test_root/.local/share/chrome-themes/kanagawa"
mv "$test_root/google-chrome.hidden" "$test_root/.config/google-chrome"

# A locally managed theme must fail before changing any settings when one of
# its assets has not been applied. This is the contract that prevents an app
# from being pointed at a nonexistent theme name.
mv "$test_root/.config/tauri-explorer/themes/ethereal.css" \
  "$test_root/ethereal.css.missing"
cp "$test_root/.config/ghostty/config" "$test_root/ghostty-before-preflight"
cp "$test_root/.config/Code/User/settings.json" "$test_root/code-before-preflight"
cp "$test_root/Vaults/Technical Vault/.obsidian/appearance.json" \
  "$test_root/obsidian-before-preflight"
if run_set_theme ethereal >"$test_root/preflight.out" 2>&1; then
  fail "an incomplete locally managed theme was accepted"
fi
cmp -s "$test_root/ghostty-before-preflight" \
  "$test_root/.config/ghostty/config" \
  || fail "failed theme preflight partially changed Ghostty"
cmp -s "$test_root/code-before-preflight" \
  "$test_root/.config/Code/User/settings.json" \
  || fail "failed theme preflight partially changed VS Code"
cmp -s "$test_root/obsidian-before-preflight" \
  "$test_root/Vaults/Technical Vault/.obsidian/appearance.json" \
  || fail "failed theme preflight partially changed Obsidian"
[[ ! -e "$test_root/.local/state/desktop-theme/current.json" ]] \
  || fail "failed theme preflight persisted partial state"
assert_contains "$test_root/preflight.out" \
  "Theme 'Ethereal' is not installed completely; no settings were changed."
assert_contains "$test_root/preflight.out" \
  "Tauri Explorer/shared palette: $test_root/.config/tauri-explorer/themes/ethereal.css"
mv "$test_root/ethereal.css.missing" \
  "$test_root/.config/tauri-explorer/themes/ethereal.css"

desktop_themes=$(HOME="$test_root" bash "$repo_root/scripts/set-theme.sh" --list-desktop-themes)
light_themes=$(HOME="$test_root" bash "$repo_root/scripts/set-theme.sh" --list-light-desktop-themes)
[[ "$light_themes" == $'ayu-light\ncatppuccin-lavender\nflexoki-light\nmapquest\nrapture-light-lagoon\nteal-lagoon' ]] \
  || fail "light theme listing must include complete light themes using metadata, not names"
mv "$test_root/.config/tauri-explorer/themes/mapquest.css" "$test_root/mapquest.css.missing"
incomplete_light_themes=$(HOME="$test_root" bash "$repo_root/scripts/set-theme.sh" --list-light-desktop-themes)
if grep -Fxq 'mapquest' <<<"$incomplete_light_themes"; then
  fail "light theme listing included a theme with missing assets"
fi
mv "$test_root/mapquest.css.missing" "$test_root/.config/tauri-explorer/themes/mapquest.css"
grep -Fxq 'Cosmic Dusk' <<<"$desktop_themes" \
  || fail "desktop theme listing omitted its display name"
if grep -q $'\t' <<<"$desktop_themes"; then
  fail "desktop theme listing repeated names as slug metadata"
fi

mv "$test_root/Pictures/Wallpaper/omarchy-sunset.jpg" \
  "$test_root/omarchy-sunset.jpg.missing"
incomplete_desktop_themes=$(
  HOME="$test_root" bash "$repo_root/scripts/set-theme.sh" --list-desktop-themes
)
if grep -Fxq 'Sunset' <<<"$incomplete_desktop_themes"; then
  fail "desktop theme listing exposed a theme with missing required assets"
fi
mv "$test_root/omarchy-sunset.jpg.missing" \
  "$test_root/Pictures/Wallpaper/omarchy-sunset.jpg"

: >"$test_root/chrome-restart.log"
run_set_theme cosmic-dusk --restart-chrome > "$test_root/default.out"
default_path="$test_root/Pictures/Wallpaper/planet_with_sunrise.png"
theme_state="$test_root/.local/state/desktop-theme/current.json"
[[ -f "$theme_state" ]] || fail "set-theme did not create local theme state"
assert_contains "$theme_state" '"slug": "cosmic-dusk"'
assert_contains "$theme_state" '"title": "Cosmic Dusk"'
assert_contains "$theme_state" '"mode": "dark"'
assert_contains "$test_root/.config/ghostty/config" 'theme = Cosmic Dusk'
assert_contains "$test_root/systemctl.log" \
  'reload --user app-com.mitchellh.ghostty.service'
assert_contains "$test_root/default.out" 'Ghostty: reloaded automatically'
current_chrome_id=$(chrome_theme_extension_id "$chrome_state/key.pem")
[[ "$current_chrome_id" != "$blocked_chrome_id" ]] \
  || fail "Chrome kept using an externally blocklisted theme identity"
[[ -f "$test_root/google-chrome/extensions/$current_chrome_id.json" ]] \
  || fail "Chrome descriptor was not written for the replacement identity"
[[ ! -e "$test_root/google-chrome/extensions/$blocked_chrome_id.json" ]] \
  || fail "the obsolete Chrome descriptor was not removed"
assert_contains "$test_root/default.out" \
  "Chrome had blocked the previous external theme; reset its install identity"
state_output_line=$(grep -nF '✓ Local theme state' "$test_root/default.out" | cut -d: -f1)
chrome_output_line=$(grep -nF '✓ Chrome' "$test_root/default.out" | cut -d: -f1)
[[ -n "$state_output_line" && -n "$chrome_output_line" \
  && "$state_output_line" -lt "$chrome_output_line" ]] \
  || fail "Chrome did not run after the persisted desktop theme update"
assert_contains "$test_root/chrome-restart.log" '-TERM -x chrome'
# The fake compositor lists no Chrome windows: Chrome was only alive in
# background mode, so it restarts for the theme without opening a window.
assert_contains "$test_root/chrome-restart.log" \
  "-f $test_root/bin/google-chrome-stable --no-startup-window"
assert_contains "$test_root/default.out" "restarted in the background"

# A Chrome with an open window comes back with its windows.
rm -f "$test_root/chrome-stopped"
: >"$test_root/chrome-restart.log"
TEST_HYPR_CLIENTS='[{"address":"0xc","pid":123,"mapped":true,"class":"google-chrome","title":"Tab","workspace":{"id":1,"name":"1"},"grouped":[]}]' \
  run_set_theme cosmic-dusk --restart-chrome >"$test_root/windowed.out"
grep -Fxq -- "-f $test_root/bin/google-chrome-stable" "$test_root/chrome-restart.log" \
  || fail "Chrome with an open window was not relaunched with its windows"
! grep -Fq -- '--no-startup-window' "$test_root/chrome-restart.log" \
  || fail "Chrome with an open window was relaunched without one"
rm -f "$test_root/chrome-stopped"

[[ $(grep -Fh "path = $default_path" \
  "$test_root/.config/hypr/hyprpaper.conf" \
  "$test_root/.config/hypr/hyprlock.conf" | wc -l) -eq 3 ]] \
  || fail "default wallpaper did not update every wallpaper/background block"
[[ $(grep -Fc "fit_mode = fill" "$test_root/.config/hypr/hyprpaper.conf") -eq 2 ]] \
  || fail "set-theme did not ensure fit_mode = fill on every wallpaper block"
assert_contains "$test_root/.config/hypr/hyprpaper.conf" "preload = $default_path"
assert_contains "$test_root/.config/hypr/hyprlock.conf" "path = /must/not/change.png"
# hyprctl/hyprpaper 0.8 IPC drops "fill" back to "cover", so set-theme restarts
# hyprpaper onto the rewritten config when it covers every connected monitor.
assert_contains "$test_root/hyprctl.log" "hyprpaper wallpaper , $default_path, fill"
assert_contains "$test_root/chrome-restart.log" "-TERM -U $(id -u) -x hyprpaper"
assert_contains "$test_root/chrome-restart.log" "-f hyprpaper"
assert_contains "$test_root/default.out" "Hyprpaper applied immediately"

# Non-fill fit modes still update connected monitors over IPC without restart.
: >"$test_root/chrome-restart.log" >"$test_root/hyprctl.log"
rm -f "$test_root/hyprpaper-stopped"
run_theme_command bash -c '
  source "$1/scripts/lib/theme-wallpaper.sh"
  apply_hyprpaper_live "$2" cover "$3"
' _ "$repo_root" "$default_path" "$test_root/.config/hypr/hyprpaper.conf"
assert_contains "$test_root/hyprctl.log" "hyprpaper wallpaper , $default_path, cover"
assert_contains "$test_root/hyprctl.log" "hyprpaper wallpaper DP-1, $default_path, cover"
assert_contains "$test_root/hyprctl.log" "hyprpaper wallpaper DP-2, $default_path, cover"
! grep -q 'hyprpaper' "$test_root/chrome-restart.log" \
  || fail "hyprpaper restarted although cover IPC reached every configured monitor"

# A sleeping DisplayPort monitor is disconnected, so the IPC cannot update its
# named assignment, which would bring the old wallpaper back when it wakes.
# hyprpaper must restart onto the rewritten config instead.
: >"$test_root/chrome-restart.log"
rm -f "$test_root/hyprpaper-stopped"
TEST_HYPR_CONNECTED="DP-1" run_set_theme cosmic-dusk >"$test_root/asleep.out"
assert_contains "$test_root/chrome-restart.log" "-TERM -U $(id -u) -x hyprpaper"
assert_contains "$test_root/chrome-restart.log" "-f hyprpaper"
assert_contains "$test_root/asleep.out" "Hyprpaper applied immediately"

# With every monitor asleep, Hyprland lists only its FALLBACK stand-in. That is
# not another machine's monitor: hyprpaper must still restart, or the sleeping
# monitors wake to the old wallpaper (the sunrise theme switch hits this).
: >"$test_root/chrome-restart.log"
rm -f "$test_root/hyprpaper-stopped"
TEST_HYPR_CONNECTED="FALLBACK" run_set_theme cosmic-dusk >"$test_root/all-asleep.out"
assert_contains "$test_root/chrome-restart.log" "-TERM -U $(id -u) -x hyprpaper"
assert_contains "$test_root/chrome-restart.log" "-f hyprpaper"

# hyprpaper that crashes on restart is reported, not claimed as applied.
: >"$test_root/chrome-restart.log"
rm -f "$test_root/hyprpaper-stopped"
TEST_HYPR_CONNECTED="DP-1" TEST_HYPRPAPER_CRASHES=1 \
  run_set_theme cosmic-dusk >"$test_root/crashed.out"
assert_contains "$test_root/chrome-restart.log" "-f hyprpaper"
! grep -q "Hyprpaper applied immediately" "$test_root/crashed.out" \
  || fail "a hyprpaper that failed to start was reported as applied"

# On a machine without the configured monitors (a laptop's eDP-1 under a
# config written for a desktop), only the IPC wildcard covers the screen, and a
# restart would drop it. The wildcard alone must be applied.
: >"$test_root/chrome-restart.log" >"$test_root/hyprctl.log"
rm -f "$test_root/hyprpaper-stopped"
TEST_HYPR_CONNECTED="eDP-1" run_set_theme cosmic-dusk >"$test_root/laptop.out"
! grep -q 'hyprpaper' "$test_root/chrome-restart.log" \
  || fail "hyprpaper restarted although its config does not cover eDP-1"
assert_contains "$test_root/hyprctl.log" "hyprpaper wallpaper , $default_path, fill"
assert_contains "$test_root/laptop.out" "Hyprpaper applied immediately"

# Even with fit_mode = fill, a machine whose screens are only partly covered by
# the config must keep the IPC path rather than restart into blank screens, and
# must still reach later configured monitors even when earlier ones are absent.
: >"$test_root/chrome-restart.log" >"$test_root/hyprctl.log"
rm -f "$test_root/hyprpaper-stopped"
TEST_HYPR_CONNECTED="DP-2 eDP-1" run_set_theme cosmic-dusk >"$test_root/fill-mixed.out"
! grep -q 'hyprpaper' "$test_root/chrome-restart.log" \
  || fail "hyprpaper restarted for fill although its config does not cover eDP-1"
assert_contains "$test_root/hyprctl.log" "hyprpaper wallpaper , $default_path, fill"
assert_contains "$test_root/hyprctl.log" "hyprpaper wallpaper DP-2, $default_path, fill"

# rewrite_hyprpaper_fit_mode preserves legacy preload/wallpaper configs without
# blocks, inserts fit_mode at column 0 in unindented blocks, and reports
# unwritable targets cleanly (e.g. a read-only Nix store symlink).
cat >"$test_root/legacy-hyprpaper.conf" <<'EOF'
preload = /old/wallpaper.png
wallpaper = DP-1,/old/wallpaper.png
EOF
cp "$test_root/legacy-hyprpaper.conf" "$test_root/legacy-hyprpaper.before"
rewrite_hyprpaper_fit_mode "$test_root/legacy-hyprpaper.conf" fill \
  || fail "rewrite_hyprpaper_fit_mode failed on legacy config"
cmp -s "$test_root/legacy-hyprpaper.before" "$test_root/legacy-hyprpaper.conf" \
  || fail "rewrite_hyprpaper_fit_mode modified a legacy blockless config"

cat >"$test_root/unindented-hyprpaper.conf" <<'EOF'
wallpaper {
monitor = DP-2
path = /old/wallpaper.png
}
EOF
rewrite_hyprpaper_fit_mode "$test_root/unindented-hyprpaper.conf" fill \
  || fail "rewrite_hyprpaper_fit_mode failed on unindented block"
grep -Fxq 'fit_mode = fill' "$test_root/unindented-hyprpaper.conf" \
  || fail "unindented wallpaper block did not get unindented fit_mode = fill"

cat >"$test_root/readonly-hyprpaper.conf" <<'EOF'
wallpaper {
monitor = DP-2
path = /old/wallpaper.png
fit_mode = cover
}
EOF
chmod 444 "$test_root/readonly-hyprpaper.conf"
if rewrite_hyprpaper_fit_mode "$test_root/readonly-hyprpaper.conf" fill 2>"$test_root/ro.err"; then
  fail "rewrite_hyprpaper_fit_mode succeeded on a read-only file"
fi
[[ ! -s "$test_root/ro.err" ]] || fail "read-only fit_mode failure leaked stderr: $(<"$test_root/ro.err")"
chmod 644 "$test_root/readonly-hyprpaper.conf"

# Hyprpaper 0.8's empty-monitor wildcard ("monitor =") also covers all
# connected outputs and must restart hyprpaper for fit_mode = fill.
cp "$test_root/.config/hypr/hyprpaper.conf" "$test_root/before-empty-mon.conf"
cat >"$test_root/.config/hypr/hyprpaper.conf" <<'EOF'
wallpaper {
    monitor =
    path = /old/wallpaper.png
}
EOF
: >"$test_root/chrome-restart.log"
rm -f "$test_root/hyprpaper-stopped"
run_set_theme cosmic-dusk >"$test_root/empty-mon.out"
assert_contains "$test_root/.config/hypr/hyprpaper.conf" "    fit_mode = fill"
assert_contains "$test_root/chrome-restart.log" "-f hyprpaper"
mv "$test_root/before-empty-mon.conf" "$test_root/.config/hypr/hyprpaper.conf"

# A desktop not running hyprpaper must not have one started for it.
: >"$test_root/chrome-restart.log"
TEST_HYPR_CONNECTED="DP-1" TEST_HYPRPAPER_DOWN=1 \
  run_set_theme cosmic-dusk >"$test_root/down.out"
! grep -q 'hyprpaper' "$test_root/chrome-restart.log" \
  || fail "hyprpaper was started although it was not running"

# The config's "*" wildcard outranks the IPC's, so it also needs a restart.
cp "$test_root/.config/hypr/hyprpaper.conf" "$test_root/named-monitors.conf"
cat > "$test_root/.config/hypr/hyprpaper.conf" <<'EOF'
wallpaper {
    monitor = *
    path = /old/wallpaper.png
    fit_mode = fill
}
EOF
: >"$test_root/chrome-restart.log"
rm -f "$test_root/hyprpaper-stopped"
run_set_theme cosmic-dusk >"$test_root/wildcard.out"
assert_contains "$test_root/.config/hypr/hyprpaper.conf" "path = $default_path"
assert_contains "$test_root/chrome-restart.log" "-f hyprpaper"

# Without a Wayland session (ssh) hyprpaper is not restarted into nothing.
: >"$test_root/chrome-restart.log"
rm -f "$test_root/hyprpaper-stopped"
WAYLAND_DISPLAY="" run_set_theme cosmic-dusk >"$test_root/headless.out"
! grep -q 'hyprpaper' "$test_root/chrome-restart.log" \
  || fail "hyprpaper was restarted without a Wayland session"
assert_contains "$test_root/headless.out" "Hyprpaper: restart if running outside this session"
mv "$test_root/named-monitors.conf" "$test_root/.config/hypr/hyprpaper.conf"

# Exercise the actual sunrise entry point through set-theme. A successful
# desktop-state write alone is insufficient: Chrome must restart and Dark
# Reader must receive the matching light palette.
rm -f "$test_root/chrome-stopped"
: >"$test_root/chrome-restart.log"
run_theme_command python3 - "$repo_root" "$test_root" >"$test_root/sunrise.out" <<'PY'
from pathlib import Path
import sys
sys.path.insert(0, sys.argv[1])
from scripts.test_desktop_theme_solar import scheduler
home = Path(sys.argv[2])
assert scheduler.switch_theme(
    "light",
    Path(sys.argv[1]) / "scripts/set-theme.sh",
    home / ".local/state/desktop-theme",
)
PY
assert_contains "$test_root/chrome-restart.log" '-TERM -x chrome'
assert_contains "$test_root/chrome-restart.log" \
  "-f $test_root/bin/google-chrome-stable"
jq -e '.mode == "light"' "$theme_state" >/dev/null \
  || fail "sunrise did not select a light desktop theme"
jq -e '.enabled == true and .theme.mode == 0 and
  all(.customThemes[]; .theme.mode == 0)' \
  "$test_root/.local/state/darkreader-theme-bridge/current.json" >/dev/null \
  || fail "sunrise did not send a light palette to Dark Reader"

# Each requested theme switches the observable desktop state, uses its own
# wallpaper and palette, and classifies every light theme correctly.
omarchy_cases=(
  'rapture-light-lagoon|Rapture Light Lagoon|light|rapture-light-lagoon-tropical-reef.png|#14758f|#f0f9fd|#223d50|#c7e9f4'
  'teal-lagoon|Teal Lagoon|light|teal-lagoon.png|#0e7a73|#edf7f4|#1d3a37|#bde6dc'
  'blood-rose|Blood Rose|dark|blood-rose.png|#e583b5|#1d1528|#e6d9ea|#43305a'
  'canopy|Canopy|dark|canopy.png|#bcc455|#12160f|#e4e2cc|#343d20'
  'kanagawa|Kanagawa|dark|omarchy-kanagawa.jpg|#7e9cd8|#1f1f28|#dcd7ba|#363646'
  'tokyo-night|Tokyo Night|dark|tokyo-night-cyberpunk-megastructure-3440x1440.png|#7aa2f7|#1a1b26|#a9b1d6|#292e42'
  'hackerman|Hackerman|dark|hackerman-phosphor-rift-3440x1440.png|#82fb9c|#0b0c16|#ddf7ff|#1f253a'
  'ethereal|Ethereal|dark|omarchy-ethereal.webp|#7d82d9|#060b1e|#ffcead|#252e56'
  'flexoki-light|Flexoki Light|light|marek-piwnicki-rwcONvax9qE-unsplash.jpg|#205ea6|#fffcf0|#100f0f|#cecdc3'
  'catppuccin-lavender|Catppuccin Lavender|light|catppuccin-latte-alpine-morning-3440x1440.png|#756681|#f8f8fb|#484453|#e9e7f0'
  'ayu-light|Ayu Light|light|haifoss-waterfall-iceland.png|#1b82cc|#f8f9fa|#474c52|#c4d7f2'
  'osaka-jade|Osaka Jade|dark|omarchy-osaka-jade.webp|#509475|#111c18|#c1c497|#32473b'
  'artzen|Artzen|dark|omarchy-artzen.png|#da7a6f|#181c1f|#fdf9f8|#3b2b2c'
  'infernium-dark|Infernium Dark|dark|stephen-leonardi-eSNjFDbw_i4-unsplash.jpg|#e3884a|#1c1c1c|#e0e0e0|#d66938'
  'mapquest|MapQuest|light|omarchy-mapquest.jpg|#465353|#ecd3a1|#3c4747|#b79f70'
  'sakura|Sakura|dark|omarchy-sakura.jpg|#d9a56c|#0d0509|#f0eaed|#230e18'
  'sunset|Sunset|dark|omarchy-sunset.jpg|#dda660|#070605|#ffffff|#302519'
)
for omarchy_case in "${omarchy_cases[@]}"; do
  IFS='|' read -r omarchy_slug omarchy_title omarchy_mode \
    omarchy_wallpaper omarchy_accent omarchy_background omarchy_foreground \
    omarchy_selection <<<"$omarchy_case"
  run_set_theme "$omarchy_slug" >"$test_root/$omarchy_slug.out" 2>&1
  assert_contains "$test_root/$omarchy_slug.out" \
    "Switching all apps to: $omarchy_title ($omarchy_slug)"
  assert_contains "$test_root/$omarchy_slug.out" "Chrome → $omarchy_title"
  assert_contains "$test_root/$omarchy_slug.out" "Dark Reader → $omarchy_slug"
  assert_contains "$theme_state" "\"slug\": \"$omarchy_slug\""
  assert_contains "$theme_state" "\"mode\": \"$omarchy_mode\""
  assert_contains "$test_root/.config/ghostty/config" "theme = $omarchy_title"
  assert_contains "$test_root/.config/Code/User/settings.json" \
    "\"workbench.colorTheme\": \"$omarchy_title\""
  assert_contains "$test_root/Vaults/Technical Vault/.obsidian/appearance.json" \
    "\"cssTheme\": \"$omarchy_title\""
  assert_contains "$test_root/Vaults/Technical Vault/.obsidian/appearance.json" \
    "\"accentColor\": \"$omarchy_accent\""
  obsidian_mode=obsidian
  [[ "$omarchy_mode" == light ]] && obsidian_mode=moonstone
  assert_contains "$test_root/Vaults/Technical Vault/.obsidian/appearance.json" \
    "\"theme\": \"$obsidian_mode\""
  assert_contains "$test_root/.config/hypr/hyprpaper.conf" \
    "path = $test_root/Pictures/Wallpaper/$omarchy_wallpaper"
  assert_contains "$test_root/.config/hypr/theme-colors.lua" \
    "accent       = \"${omarchy_accent#\#}\""
  assert_contains "$test_root/.config/hypr/theme-colors.lua" \
    "mode         = \"$omarchy_mode\""
  expected_shadow=0.45
  [[ "$omarchy_mode" == light ]] && expected_shadow=0.12
  # Opacity comes from config.tmpl, rendered for the new theme's mode.
  if [[ -n "$real_chezmoi" ]]; then
    expected_ghostty_opacity=0.95
    [[ "$omarchy_mode" == light ]] && expected_ghostty_opacity=0.85
    assert_contains "$test_root/.config/ghostty/config" "background-opacity = $expected_ghostty_opacity"
  fi
  assert_contains "$test_root/greeter.css" "box-shadow: 0 8px 32px rgba(0, 0, 0, $expected_shadow)"
  if [[ "$omarchy_slug" == flexoki-light ]]; then
    assert_contains "$test_root/.config/hypr/theme-colors.lua" 'surface      = "f2efe4"'
    assert_contains "$test_root/.config/hypr/theme-colors.lua" 'border       = "d4d1c8"'
    assert_contains "$test_root/greeter.css" 'background-color: #f2efe4;'
    assert_contains "$test_root/greeter.css" 'background-color: rgba(255, 252, 240, 0.97);'
  fi
  # Reload the real theme module against each generated file: light -> dark
  # transitions must restore the configured application opacity.
  lua - "$repo_root" "$test_root" "$omarchy_mode" "$omarchy_slug" <<'LUA'
local repo, root, mode, slug = arg[1], arg[2], arg[3], arg[4]
package.path = root .. '/.config/hypr/?.lua;' .. repo .. '/dot_config/hypr/?.lua;' .. package.path
-- Simulate the previous session's cached modules, then execute the actual
-- config reload prelude before requiring the newly generated palette.
package.loaded.theme = { window_opacity = function() return 'stale' end }
package.loaded['theme-colors'] = { mode = mode == 'light' and 'dark' or 'light' }
local config = assert(io.open(repo .. '/dot_config/hypr/hyprland.lua.tmpl'))
local prelude = config:read('*a'):match('^(.-)local nary =')
config:close()
assert(load(prelude))()
local theme = require 'theme'
-- Rules pass their dark-mode opacity; light themes sit 0.06 more translucent.
local expected_opacity = mode == 'light' and '0.87 0.87' or '0.93 0.93'
assert(theme.window_opacity(0.93) == expected_opacity, 'window opacity must follow the new mode')
local focused = {
  ['rapture-light-lagoon'] = { '007fc4', '005ca8' },
  ['teal-lagoon'] = { '00968c', '0b6f8a' },
  ['blood-rose'] = { 'f07abb', '8a7cf0' },
  ['canopy'] = { 'd6db5a', 'e0a24e' },
  ['catppuccin-lavender'] = { '8554ce', 'b452a3' },
}
local gradient = theme.active_gradient()
if focused[slug] then
  assert(theme.colors.focus_border_size == 3, 'focused window outline must be 3px')
  assert(gradient.colors[1] == theme.rgba(focused[slug][1]))
  assert(gradient.colors[2] == theme.rgba(focused[slug][2]))
  local tab = theme.tab_fill({
    bottom = theme.tab_tint(),
    edge = theme.colors.focus,
    edge_px = theme.colors.focus_border_size,
  }, nil, 36, 8)
  assert(tab.colors[#tab.colors] == gradient.colors[1], 'focused tab must carry the same focus color')
else
  assert(theme.colors.focus == nil, 'legacy theme must retain its existing focus rendering')
  assert(gradient.colors[1] == theme.rgba(theme.colors.accent))
  assert(gradient.colors[2] == theme.rgba(theme.colors.accent_light))
end
LUA

  zed_theme="$repo_root/dot_config/zed/themes/omarchy-extra.json"
  [[ -f "$repo_root/dot_config/zed/themes/$omarchy_slug.json" ]] \
    && zed_theme="$repo_root/dot_config/zed/themes/$omarchy_slug.json"
  jq -e --arg title "$omarchy_title" \
    --arg background "${omarchy_background}ff" \
    --arg foreground "${omarchy_foreground}ff" \
    --arg selection "${omarchy_selection}ff" '
      .themes[] | select(.name == $title) |
      .style.background == $background and
      .style.text == $foreground and
      .style["element.selected"] == $selection
    ' "$zed_theme" >/dev/null \
    || fail "Zed palette drifted from Omarchy: $omarchy_slug"


  obsidian_theme="$repo_root/Vaults/Technical Vault/dot_obsidian/themes/$omarchy_title/theme.css"
  assert_contains "$obsidian_theme" "--background-primary: $omarchy_background"
  assert_contains "$obsidian_theme" "--text-normal: $omarchy_foreground"

  darkreader_state="$test_root/.local/state/darkreader-theme-bridge/current.json"
  # Dark Reader's scheme colours deliberately depart from the palette: it gives
  # neutral greys their HSL saturation, so they are capped at 30% (THEMING.md).
  # Assert the mode and the cap rather than exact equality.
  if [[ "$omarchy_mode" == light ]]; then
    darkreader_mode=0 darkreader_scheme=light
  else
    darkreader_mode=1 darkreader_scheme=dark
  fi
  jq -e --argjson mode "$darkreader_mode" '.theme.mode == $mode' "$darkreader_state" >/dev/null \
    || fail "Dark Reader mode drifted from Omarchy: $omarchy_slug"
  for darkreader_key in "${darkreader_scheme}SchemeBackgroundColor" "${darkreader_scheme}SchemeTextColor"; do
    darkreader_colour=$(jq -r --arg k "$darkreader_key" '.theme[$k]' "$darkreader_state")
    [[ "$(cap_saturation "$darkreader_colour" 30 | tr A-F a-f)" \
        == "$(norm_hex "$darkreader_colour" | tr A-F a-f)" ]] \
      || fail "Dark Reader $darkreader_key over 30% HSL saturation: $omarchy_slug"
  done

  # Dark themes: selected text sits on a muted tint, not the raw accent, and
  # the per-site themes agree. White is what Dark Reader draws on a dark tint.
  if [[ "$omarchy_mode" == dark ]]; then
    darkreader_state="$test_root/.local/state/darkreader-theme-bridge/current.json"
    selected=$(jq -r '.theme.selectionColor' "$darkreader_state")
    jq -e --arg selected "$selected" \
      'all(.customThemes[]; .theme.selectionColor == $selected)' \
      "$darkreader_state" >/dev/null \
      || fail "Dark Reader site themes disagree on selection: $omarchy_slug"
    node -e '
      const lum = (hex) => [1, 3, 5]
        .map((i) => parseInt(hex.slice(i, i + 2), 16) / 255)
        .map((v) => v <= 0.03928 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4)
        .reduce((sum, v, i) => sum + v * [0.2126, 0.7152, 0.0722][i], 0);
      const ratio = (a, b) => (Math.max(lum(a), lum(b)) + 0.05)
        / (Math.min(lum(a), lum(b)) + 0.05);
      const [selection, background] = process.argv.slice(1);
      const edge = ratio(selection, background);
      if (edge < 1.15 || edge > 3 || ratio("#ffffff", selection) < 4.5) {
        console.error({ selection, background, edge });
        process.exit(1);
      }
    ' "$selected" "$omarchy_background" \
      || fail "Dark Reader selection is glaring, invisible or unreadable: $omarchy_slug"
  fi
done

# Unique prefixes resolve only against wallpaper-associated desktop themes.
# In particular, an app-specific theme named "cosmic" must not prevent the
# intended desktop theme from resolving to cosmic-dusk.
run_set_theme cosmic > "$test_root/prefix.out"
assert_contains "$test_root/prefix.out" "Switching all apps to: Cosmic Dusk (cosmic-dusk)"
assert_contains "$test_root/prefix.out" "matched theme prefix: cosmic → cosmic-dusk"
assert_contains "$test_root/.config/hypr/hyprpaper.conf" "path = $default_path"

# Exact associated slugs remain unchanged, a prefix shared by the Everforest
# variants is refused rather than guessed, a variant prefix resolves, and
# unrelated names retain pass-through behavior.
[[ "$(resolve_theme_slug gruvbox)" == "gruvbox" ]] \
  || fail "an exact associated theme did not remain unchanged"
if resolve_theme_slug everforest >/dev/null 2>&1; then
  fail "the Everforest prefix shared by dark and light variants was accepted"
fi
[[ "$(resolve_theme_slug everforest-l)" == "everforest-light-medium" ]] \
  || fail "the Everforest Light prefix did not resolve to the canonical theme"
[[ "$(resolve_theme_slug unknown-theme)" == "unknown-theme" ]] \
  || fail "a non-associated theme did not pass through unchanged"

cp "$test_root/.config/hypr/hyprpaper.conf" "$test_root/before-ambiguous.conf"
if run_set_theme c > "$test_root/ambiguous.out" 2>&1; then
  fail "an ambiguous theme prefix was accepted"
fi
cmp -s "$test_root/before-ambiguous.conf" "$test_root/.config/hypr/hyprpaper.conf" \
  || fail "an ambiguous theme prefix partially changed the Hyprpaper config"
assert_contains "$test_root/ambiguous.out" \
  "Theme prefix 'c' is ambiguous: canopy, catppuccin-latte, catppuccin-lavender, catppuccin-mocha, cosmic-dusk"

run_set_theme cosmic-dusk --wallpaper custom.photo > "$test_root/override.out"
override_path="$test_root/Pictures/Wallpaper/custom.photo.jpg"
assert_contains "$test_root/.config/hypr/hyprpaper.conf" "path = $override_path"
assert_contains "$test_root/.config/hypr/hyprlock.conf" "path = $override_path"

cp "$test_root/.config/hypr/hyprpaper.conf" "$test_root/before-invalid.conf"
if run_set_theme cosmic-dusk --wallpaper= > "$test_root/invalid.out" 2>&1; then
  fail "an empty explicit wallpaper was accepted"
fi
cmp -s "$test_root/before-invalid.conf" "$test_root/.config/hypr/hyprpaper.conf" \
  || fail "invalid input partially changed the Hyprpaper config"
assert_contains "$test_root/invalid.out" "Wallpaper cannot be empty"

# A dark theme remembers the light theme it replaced, for the sunrise switch.
run_set_theme ayu-light >"$test_root/remember-light.out" 2>&1
run_set_theme cosmic-dusk >"$test_root/remember-dark.out" 2>&1
assert_contains "$theme_state" '"last_light": "ayu-light"'
run_set_theme ayu-light >"$test_root/remember-again.out" 2>&1
assert_contains "$theme_state" '"last_dark": "cosmic-dusk"'
run_set_theme --list-dark-desktop-themes >"$test_root/dark-list.out"
grep -qx cosmic-dusk "$test_root/dark-list.out" \
  || fail "a complete dark theme is missing from the dark list"
! grep -qx ayu-light "$test_root/dark-list.out" \
  || fail "a light theme is listed as dark"

# Google Drive's image, named after the theme, wins over the local association
# and is used from its cached copy (lib/drive-wallpaper.sh). Run from an empty
# directory: a light theme once wrote Chrome's signing key into the cwd.
mkdir -p "$test_root/GDrive/Pictures/Wallpaper/Theme" "$test_root/cwd"
echo drive >"$test_root/GDrive/Pictures/Wallpaper/Theme/ayu-light.png"
(cd "$test_root/cwd" && run_set_theme ayu-light >"$test_root/drive.out") \
  || fail "set-theme failed with a Drive wallpaper"
drive_copy=$(sed -n 's/^[[:space:]]*path = //p' "$test_root/.config/hypr/hyprpaper.conf" | head -1)
[[ "$drive_copy" == "$test_root/.local/share/set-theme/wallpapers/ayu-light."*.png \
  && "$(<"$drive_copy")" == drive ]] \
  || fail "set-theme did not use the Drive wallpaper: $drive_copy"
[[ -z "$(ls -A "$test_root/cwd")" ]] \
  || fail "set-theme left files in the working directory: $(ls -A "$test_root/cwd")"

echo "set-theme wallpaper tests passed"
