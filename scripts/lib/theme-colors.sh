# Colour helpers shared by the generators in set-theme.sh.
#
# Every app that cannot be handed a theme *file* has to be handed a palette
# instead, and the palette always comes from the same place: the tauri-explorer
# stylesheet for the theme. Optional desktop-surface and desktop-border solid
# tokens preserve authored surfaces; older themes retain their mixed defaults.
#
# Mixing rather than hardcoding is what keeps light themes working: "a shade
# lifted off the background" has to darken on a light theme and lighten on a
# dark one, and a fixed colour cannot do both.

# Extract a hex colour for a CSS custom property from a stylesheet.
#   css_var <file> <var-name-without-dashes>
css_var() {
  grep -oP -- "--$2:\s*\K#[0-9a-fA-F]{3,8}" "$1" 2>/dev/null | head -1
}

# Optional opaque desktop token, with the existing blend as a fallback.
# Reject non-solid CSS values: generated consumers require six-digit RGB.
desktop_color() {
  local value
  value=$(css_var "$1" "$2")
  if [[ "$value" =~ ^#([[:xdigit:]]{3}|[[:xdigit:]]{6})$ ]]; then
    norm_hex "$value"
  else
    mix "$3" "$4" "$5"
  fi
}

# Expand #abc to aabbcc so the mixer always has six digits to work with.
# Accepts a leading '#' or not; never prints one.
norm_hex() {
  local h="${1#\#}"
  if (( ${#h} == 3 )); then
    h="${h:0:1}${h:0:1}${h:1:1}${h:1:1}${h:2:1}${h:2:1}"
  fi
  echo "${h:0:6}"
}

# mix <hex-a> <hex-b> <percent-of-b> -> hex
mix() {
  local a b t
  a=$(norm_hex "$1"); b=$(norm_hex "$2"); t="$3"
  printf '%02x%02x%02x' \
    $(( 16#${a:0:2} + (16#${b:0:2} - 16#${a:0:2}) * t / 100 )) \
    $(( 16#${a:2:2} + (16#${b:2:2} - 16#${a:2:2}) * t / 100 )) \
    $(( 16#${a:4:2} + (16#${b:4:2} - 16#${a:4:2}) * t / 100 ))
}

# Of two candidate foregrounds, the one that reads better on a given
# background — WCAG relative luminance, so the choice is measured rather than
# assumed.
#   pick_readable <background> <candidate-a> <candidate-b>
#
# A filled accent button is the case this exists for: the label cannot simply
# be "the page colour", because on a light theme the accent is often mid-toned
# and the page is near-white, and the pair that works on a dark theme inverts
# into the pair that does not.
pick_readable() {
  local bg a b
  bg=$(norm_hex "$1"); a=$(norm_hex "$2"); b=$(norm_hex "$3")
  awk -v bg="$bg" -v a="$a" -v b="$b" '
    function chan(v) { v = v / 255; return (v <= 0.03928) ? v / 12.92 : ((v + 0.055) / 1.055) ^ 2.4 }
    function lum(h) {
      return 0.2126 * chan(strtonum("0x" substr(h, 1, 2))) \
           + 0.7152 * chan(strtonum("0x" substr(h, 3, 2))) \
           + 0.0722 * chan(strtonum("0x" substr(h, 5, 2)))
    }
    function ratio(x, y,   l1, l2, t) {
      l1 = lum(x); l2 = lum(y)
      if (l1 < l2) { t = l1; l1 = l2; l2 = t }
      return (l1 + 0.05) / (l2 + 0.05)
    }
    BEGIN { print (ratio(bg, a) >= ratio(bg, b)) ? a : b }
  '
}

# Decimal "r, g, b" for a hex colour, for consumers whose colour syntax needs
# components rather than a hex literal — CSS rgba(), mainly, which is the only
# way to get a translucent surface out of a palette of opaque hexes.
rgb_triplet() {
  local h
  h=$(norm_hex "$1")
  printf '%d, %d, %d' "$((16#${h:0:2}))" "$((16#${h:2:2}))" "$((16#${h:4:2}))"
}

# Cap a colour's HSL saturation, keeping its hue and lightness.
#   cap_saturation <hex> <max-percent> -> hex (no '#'); returns 1 on bad input
#
# HSL saturation is chroma relative to the room lightness leaves, so a barely
# tinted near-white such as #F6FFF8 already counts as 100% saturated. That is
# harmless until a consumer transplants the saturation onto a colour of
# different lightness — Dark Reader recolours neutral greys with its scheme
# colours' hue and saturation, which is how #F6FFF8 turned grey text neon.
# Channels are scaled around their midpoint, so max+min (lightness) and the
# channel ordering ratios (hue) are unchanged. Integer-only for portability.
cap_saturation() {
  local h cap r g b max min sum d den dn c out=""
  [[ "$1" =~ ^#?([[:xdigit:]]{3}|[[:xdigit:]]{6})$ && "$2" =~ ^[0-9]+$ ]] \
    || return 1
  h=$(norm_hex "$1"); cap="$2"
  r=$((16#${h:0:2})); g=$((16#${h:2:2})); b=$((16#${h:4:2}))
  max=$r; (( g > max )) && max=$g; (( b > max )) && max=$b
  min=$r; (( g < min )) && min=$g; (( b < min )) && min=$b
  sum=$(( max + min )); d=$(( max - min ))
  den=$(( sum > 255 ? 510 - sum : sum ))   # 255·(1 − |2l − 1|)
  if (( d == 0 || d * 100 <= cap * den )); then
    echo "$h"
    return 0
  fi
  dn=$(( cap * den / 100 ))
  # Same parity as sum, so the extreme channels (sum ± dn)/2 are exact and
  # rounding cannot nudge lightness or push saturation past the cap.
  (( (sum - dn) % 2 == 0 )) || dn=$(( dn - 1 ))
  for c in "$r" "$g" "$b"; do
    out+=$(printf '%02x' $(( (sum * d + (2 * c - sum) * dn + d) / (2 * d) )))
  done
  echo "$out"
}
