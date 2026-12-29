# Logitech G560 speaker lighting from a theme palette.
#
# The speaker's LEDs follow the theme's accent. set-theme stores the LED colour
# in a state file and runs g560-lighting (~/.local/bin) to push it over HID++;
# the g560-lighting user unit re-applies the stored colour at login and on
# hotplug, because the speaker forgets its lighting on power loss. The device
# side (udev rule granting the seat user the HID node) is installed by
# run_onchange_after_install-g560-lighting.sh — see scripts/system/g560.
# Under WSL the speaker is attached to Windows, so set-theme applies the colour
# with g560-lighting.ps1 instead (windows_theme_g560 in windows-theme.sh).

g560_theme_error=""

g560_colour_file() {
  printf '%s/g560-lighting/colour\n' "${XDG_STATE_HOME:-$HOME/.local/state}"
}

# Screen colour -> LED drive colour (RRGGBB, no '#').
#
# Dark-theme UI accents are pastel so they stay readable on dark surfaces;
# pushing HSV saturation via s' = 1 - (1 - s)^3 (same curve as Hue Play in
# ~/.local/bin/hue, see THEMING.md) deepens pastels into rich LED colours while
# keeping hue exact and neutral greys untouched.
#
# LED PWM is linear in light, so sRGB values sent as-is look washed out.
# Decode sRGB to linear light — the gamma correction LED controllers such as
# WLED apply — which keeps the accent's own brightness: a muted accent stays a
# deep colour rather than being driven to full. G560_LED_BRIGHTNESS (percent)
# then dims everything: the G560's LEDs at full PWM read much brighter than the
# same colour on screen. Only a near-black result is lifted (hue kept) to
# G560_LED_FLOOR on its brightest channel, so a dark accent still lights the
# speaker. Black stays black.
G560_SATURATION_EXPONENT=3
G560_LED_BRIGHTNESS=60
G560_LED_FLOOR=48
g560_led_colour() {
  local hex
  hex=$(norm_hex "$1")
  [[ "$hex" =~ ^[[:xdigit:]]{6}$ ]] || return 1
  # Hex parsing in bash: strtonum is gawk-only (mawk, BWK awk lack it).
  awk -v r=$((16#${hex:0:2})) -v g=$((16#${hex:2:2})) -v b=$((16#${hex:4:2})) \
      -v expn="$G560_SATURATION_EXPONENT" \
      -v scale="$G560_LED_BRIGHTNESS" -v floor="$G560_LED_FLOOR" '
    function lin(v) { v /= 255; return (v <= 0.04045) ? v / 12.92 : ((v + 0.055) / 1.055) ^ 2.4 }
    BEGIN {
      hi = r; if (g > hi) hi = g; if (b > hi) hi = b
      lo = r; if (g < lo) lo = g; if (b < lo) lo = b
      if (hi > lo) {
        sat = (hi - lo) / hi
        ks = (1 - (1 - sat) ^ expn) / sat
        r = hi - (hi - r) * ks; g = hi - (hi - g) * ks; b = hi - (hi - b) * ks
      }
      s = 255 * scale / 100
      r = lin(r) * s; g = lin(g) * s; b = lin(b) * s
      m = r; if (g > m) m = g; if (b > m) m = b
      if (m == 0) { print "000000"; exit }
      k = (m < floor) ? floor / m : 1
      printf "%02x%02x%02x\n", int(r * k + 0.5), int(g * k + 0.5), int(b * k + 0.5)
    }
  '
}

# Derive the LED colour from a palette and store it for g560-lighting.
#   g560_write_theme_colour <palette.css> <destination> [dark|light]
# On light themes, stores 000000 (LEDs off) to match the Hue Play light bars.
g560_write_theme_colour() {
  local palette_file="$1" destination="$2" mode="${3:-dark}" accent led temporary

  g560_theme_error=""
  if [[ "$mode" == light ]]; then
    led="000000"
  else
    if [[ ! -f "$palette_file" ]]; then
      g560_theme_error="palette not found: $palette_file"
      return 1
    fi
    accent=$(css_var "$palette_file" accent) || true
    if [[ -z "$accent" ]] || ! led=$(g560_led_colour "$accent"); then
      g560_theme_error="palette has no solid accent colour"
      return 1
    fi
  fi

  mkdir -p -- "${destination%/*}" || {
    g560_theme_error="cannot create ${destination%/*}"
    return 1
  }
  temporary=$(mktemp "$destination.XXXXXX") || {
    g560_theme_error="cannot create temporary colour file"
    return 1
  }
  if ! printf '%s\n' "$led" >"$temporary" || ! mv -f -- "$temporary" "$destination"; then
    rm -f -- "$temporary"
    g560_theme_error="cannot write $destination"
    return 1
  fi
}

# Mirror the active G560 LED colour into %LOCALAPPDATA%\g560-lighting\colour so
# the native Windows G560PowerWatch daemon can restore it on boot/wake without
# calling into WSL.
#   g560_sync_windows_colour <windows-home-unix-path> <RRGGBB>
g560_sync_windows_colour() {
  local win_home="$1" colour="$2" dir dest tmp
  [[ -n "$win_home" && -d "$win_home" ]] || return 0
  [[ "$colour" =~ ^[[:xdigit:]]{6}$ ]] || return 0
  dir="$win_home/AppData/Local/g560-lighting"
  dest="$dir/colour"
  mkdir -p -- "$dir" 2>/dev/null || return 0
  tmp=$(mktemp "$dest.XXXXXX" 2>/dev/null) || return 0
  if ! printf '%s\n' "$colour" >"$tmp" 2>/dev/null || ! mv -f -- "$tmp" "$dest" 2>/dev/null; then
    rm -f -- "$tmp" 2>/dev/null || true
  fi
}
