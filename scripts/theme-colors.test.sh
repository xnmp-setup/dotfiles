#!/usr/bin/env bash
# Behaviour of the colour helpers in lib/theme-colors.sh, plus the THEMING.md
# rule that shipped Dark Reader presets and light Chrome toolbars keep HSL
# saturation <= 30%.

set -euo pipefail

script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
repo_root=$(dirname "$script_dir")
# shellcheck source=lib/theme-colors.sh
source "$script_dir/lib/theme-colors.sh"

fail() {
  echo "FAIL: $*" >&2
  exit 1
}

# HSL saturation (percent, integer) and lightness (0..510 scale, max+min) of a
# hex colour, computed independently of the implementation under test.
hsl_of() {
  local h r g b max min sum d den
  h=$(norm_hex "$1")
  r=$((16#${h:0:2})); g=$((16#${h:2:2})); b=$((16#${h:4:2}))
  max=$(printf '%s\n' "$r" "$g" "$b" | sort -n | tail -1)
  min=$(printf '%s\n' "$r" "$g" "$b" | sort -n | head -1)
  sum=$((max + min)); d=$((max - min))
  den=$(( sum > 255 ? 510 - sum : sum ))
  echo "$(( den == 0 ? 0 : 100 * d / den )) $sum"
}

# Dominant channel (the hue family). Scaling chroma must keep it; ties among
# the lesser channels may merge under integer rounding, which is harmless.
dominant_channel() {
  local h
  h=$(norm_hex "$1")
  printf 'r %d\ng %d\nb %d\n' "$((16#${h:0:2}))" "$((16#${h:2:2}))" "$((16#${h:4:2}))" \
    | sort -k2,2n | tail -1 | cut -d' ' -f1
}

lower() { tr '[:upper:]' '[:lower:]' <<<"$1"; }

# Saturated near-white: capped, lightness and hue preserved.
for colour in F6FFF8 fffcf0 FDF6E3 f0f9fd ecd3a1 011627 ffcead ff0000; do
  out=$(cap_saturation "$colour" 30) || fail "$colour rejected"
  read -r s_out l_out <<<"$(hsl_of "$out")"
  read -r _ l_in <<<"$(hsl_of "$colour")"
  (( s_out <= 30 )) || fail "$colour -> $out still ${s_out}% saturated"
  (( l_out >= l_in - 1 && l_out <= l_in + 1 )) \
    || fail "$colour -> $out changed lightness ($l_in -> $l_out)"
  [[ "$(dominant_channel "$out")" == "$(dominant_channel "$colour")" ]] \
    || fail "$colour -> $out changed hue"
done

# Already within the cap, neutral, or extreme: unchanged.
for colour in 3B413C F3F8F4 808080 ffffff 000000 eff1f5; do
  out=$(cap_saturation "$colour" 30)
  [[ "$(lower "$out")" == "$(lower "$colour")" ]] || fail "$colour changed to $out"
done

# Short form and leading '#' accepted; output never has '#'.
[[ "$(cap_saturation '#abc' 100)" == "aabbcc" ]] || fail "short/# form not normalised"

# Malformed input is rejected rather than producing garbage.
for bad in "" zzz "#12345" "#1234567" "red"; do
  if cap_saturation "$bad" 30 >/dev/null 2>&1; then fail "accepted '$bad'"; fi
done
if cap_saturation F6FFF8 -5 >/dev/null 2>&1; then fail "accepted negative cap"; fi
if cap_saturation F6FFF8 "" >/dev/null 2>&1; then fail "accepted empty cap"; fi

# Shipped presets comply, so set-theme's runtime caps are no-ops for them.
command -v jq >/dev/null || fail "jq is required"
for preset in "$repo_root"/dot_local/share/chrome-themes/*/darkreader-*.json; do
  scheme=dark
  [[ "$(jq -r '.theme.mode' "$preset")" == 0 ]] && scheme=light
  for key in "${scheme}SchemeBackgroundColor" "${scheme}SchemeTextColor"; do
    colour=$(jq -r ".theme.$key" "$preset")
    read -r s _ <<<"$(hsl_of "$colour")"
    (( s <= 30 )) || fail "${preset#"$repo_root"/} $key $colour is ${s}% saturated (max 30; see THEMING.md)"
  done
  # Light Chrome themes: the New Tab Page derives tiles from these by HSL
  # lightness, keeping saturation.
  [[ "$scheme" == light ]] || continue
  manifest="$(dirname "$preset")/manifest.json"
  [[ -f "$manifest" ]] || continue
  for key in toolbar ntp_background; do
    rgb=$(jq -r --arg k "$key" '.theme.colors[$k] // empty | .[0:3] | map(tostring) | join(" ")' "$manifest")
    [[ -n "$rgb" ]] || continue
    # shellcheck disable=SC2086 # three decimal components
    colour=$(printf '%02x%02x%02x' $rgb)
    read -r s _ <<<"$(hsl_of "$colour")"
    (( s <= 30 )) || fail "${manifest#"$repo_root"/} $key #$colour is ${s}% saturated (max 30; see THEMING.md)"
  done
done

echo "theme-colors tests passed"
