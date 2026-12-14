#!/usr/bin/env bash
# Wrapper around ccstatusline that recolors the context bar based on usage %.
# ccstatusline reads JSON from stdin, so we tee stdin to it.

# Force a wide effective width so ccstatusline never truncates the line.
# Truncation clips the (last) context bar mid-draw and appends "...", which
# (a) breaks the rebuild_context_bar regex below and (b) strips the "(N%)"
# the color picker greps for. The bar width is fixed (16 chars) regardless of
# this value, so a large width only prevents truncation — no visual downside.
# CCSTATUSLINE_WIDTH is checked first in ccstatusline's width probe and wins.
#
# Capture stdin once (ccstatusline consumes it, but we also need the raw JSON for
# the transcript path and the subscription rate limits).
INPUT=$(cat)

# Claude Code exposes subscription usage windows only to its status-line stdin.
# Persist that non-secret quota snapshot for the desktop bar; absent/malformed
# payloads leave the last good cache intact, and the reader expires old windows.
if [ -x "${HOME}/.local/bin/ai-usage-stream" ]; then
  printf '%s' "$INPUT" \
    | "${HOME}/.local/bin/ai-usage-stream" --capture-claude >/dev/null 2>&1 \
    || true
fi

OUTPUT=$(printf '%s' "$INPUT" | CCSTATUSLINE_WIDTH=1000 bunx -y ccstatusline@latest 2>/dev/null)

# Cache re-warm data from the transcript: the last assistant reply's cached
# context size and age. Rates are per 1M tokens; Anthropic cache writes use
# TTL premiums.
COSTS=$(printf '%s' "$INPUT" | python3 -c '
import sys, json, os

PRICES = {
    "Opus":   {"in": 5.0,  "out": 25.0, "cw5": 6.25, "cw1h": 10.0, "cr": 0.5},
    "Sonnet": {"in": 3.0,  "out": 15.0, "cw5": 3.75, "cw1h": 6.0,  "cr": 0.3},
    "Haiku":  {"in": 1.0,  "out": 5.0,  "cw5": 1.25, "cw1h": 2.0,  "cr": 0.1},
    "Fable":  {"in": 10.0, "out": 50.0, "cw5": 12.5, "cw1h": 20.0, "cr": 1.0},
    "DS Flash": {"in": 0.14,  "out": 0.28, "cw5": 0.14,  "cw1h": 0.14,  "cr": 0.0028},
    "DS Pro":   {"in": 0.435, "out": 0.87, "cw5": 0.435, "cw1h": 0.435, "cr": 0.003625},
}

def family(model):
    lo = (model or "").lower()
    if "deepseek-v4-pro" in lo:
        return "DS Pro"
    if "deepseek" in lo:
        return "DS Flash"
    for name in ("Opus", "Sonnet", "Haiku", "Fable"):
        if name.lower() in lo:
            return name
    return "Opus"

try:
    data = json.load(sys.stdin)
except Exception:
    print("\t\t\t"); sys.exit()

tpath = data.get("transcript_path", "")

entries = []
if tpath and os.path.exists(tpath):
    try:
        for ln in open(tpath).read().splitlines():
            if ln.strip():
                try:
                    entries.append(json.loads(ln))
                except Exception:
                    pass
    except Exception:
        pass

# --- countdown + cost to re-warm the cache on the NEXT message ---
# Claude Code writes a 1h prompt cache, refreshed on each use, so it survives as
# a block until ~1h after the last reply, then dies all at once. The re-warm
# cost is therefore FIXED (full cached context x 1h write rate) and only the
# *timing* is uncertain:
#   rewarm      = that fixed cost, charged on the next message once the cache dies
#   mins_left   = minutes until it dies (0 = already expired)
#   frac_cached = fraction of the 1h window still remaining (drives the color)
rewarm, mins_left, frac_cached, age_min = "", "", "", ""
try:
    import time as _time
    from datetime import datetime
    TTL = 3600.0
    last_asst = None
    for e in entries:
        if e.get("type") == "assistant" and e.get("message", {}).get("usage"):
            last_asst = e
    if last_asst is not None and last_asst.get("timestamp"):
        u = last_asst["message"]["usage"]
        cc = u.get("cache_creation") or {}
        cw_tok = (cc.get("ephemeral_5m_input_tokens", 0) or 0) + (cc.get("ephemeral_1h_input_tokens", 0) or 0)
        if cw_tok == 0:
            cw_tok = u.get("cache_creation_input_tokens", 0) or 0
        ctx = (u.get("cache_read_input_tokens", 0) or 0) + cw_tok
        fam = family(last_asst["message"].get("model"))
        rate = PRICES[fam]["cw1h"]
        # DeepSeek persists its automatic disk cache for hours to days and has
        # no cache-write fee, so the Anthropic one-hour re-warm display does not
        # apply to it.
        if not fam.startswith("DS "):
            ts = datetime.fromisoformat(last_asst["timestamp"].replace("Z", "+00:00"))
            idle = _time.time() - ts.timestamp()
            rewarm = ctx * rate / 1e6
            mins_left = max(0.0, (TTL - idle) / 60.0)
            frac_cached = min(1.0, max(0.0, (TTL - idle) / TTL))
            age_min = idle / 60.0  # unclamped: real age of the last reply, drives the expiry banner
except Exception:
    pass

print(f"{rewarm}\t{mins_left}\t{frac_cached}\t{age_min}")
')
IFS=$'\t' read -r REWARM MINS_LEFT FRAC_CACHED AGE_MIN <<< "$COSTS"

# Explicit override wins; machines without valid desktop theme state stay dark.
case "${CLAUDE_STATUSLINE_THEME:-}" in
  light|dark) STATUSLINE_THEME="$CLAUDE_STATUSLINE_THEME" ;;
  *)
    STATUSLINE_THEME=$(python3 -c '
import json, sys
try:
    with open(sys.argv[1]) as state_file:
        state = json.load(state_file)
    mode = state.get("mode") if isinstance(state, dict) else None
    print(mode if mode in ("light", "dark") else "dark")
except (OSError, ValueError):
    print("dark")
' "${XDG_STATE_HOME:-$HOME/.local/state}/desktop-theme/current.json")
    ;;
esac

# Quota pace (last-hour used/sustainable 5h rate, today used/allowance, week
# used/on-track %). Empty when the payload carries no rate limits (API key /
# third-party model), or when the helper is missing, so the bar degrades to
# omitting the segment.
QUOTA_SEG=""
if [ -f "${HOME}/.claude/scripts/quota_pace.py" ]; then
  QUOTA_SEG=$(printf '%s' "$INPUT" \
    | python3 "${HOME}/.claude/scripts/quota_pace.py" --theme "$STATUSLINE_THEME" 2>/dev/null) \
    || QUOTA_SEG=""
fi

# Extra segments: each executable in ~/.claude/statusline-segments/ gets the
# statusline JSON on stdin and prints a short segment, or nothing when it does
# not apply (a segment decides for itself, e.g. by project dir). The directory
# is the user's own, never a repo's, so opening a repo runs none of its code.
# No directory (the usual case on other machines) means no segments.
EXTRA_SEG=""
SEG_DIR="${HOME}/.claude/statusline-segments"
if [ -d "$SEG_DIR" ]; then
  for seg in "$SEG_DIR"/*; do
    [ -f "$seg" ] && [ -x "$seg" ] || continue
    # GNU timeout is absent on stock macOS: run unbounded there.
    if command -v timeout >/dev/null 2>&1; then
      out=$(printf '%s' "$INPUT" | timeout 2 "$seg" 2>/dev/null) || out=""
    else
      out=$(printf '%s' "$INPUT" | "$seg" 2>/dev/null) || out=""
    fi
    [ -n "$out" ] && EXTRA_SEG="${EXTRA_SEG:+$EXTRA_SEG  }$out"
  done
fi

# DeepSeek's API has no subscription windows to pace: the session bills a
# prepaid balance, so show what is left and what today has cost instead.
case "${ANTHROPIC_BASE_URL:-}" in
  *deepseek*)
    if [ -f "${HOME}/.claude/scripts/deepseek_usage.py" ]; then
      QUOTA_SEG=$(python3 "${HOME}/.claude/scripts/deepseek_usage.py" --theme "$STATUSLINE_THEME" 2>/dev/null) \
        || QUOTA_SEG=""
    fi
    ;;
esac

# The context-bar color is computed continuously (green->yellow->red) inside
# rebuild_context_bar from the fill proportion, so no threshold bucketing here.
echo "$OUTPUT" \
  | sed \
      -e 's|\.\.\./||g' \
  | STATUSLINE_THEME="$STATUSLINE_THEME" QUOTA_SEG="$QUOTA_SEG" EXTRA_SEG="$EXTRA_SEG" \
    REWARM="$REWARM" MINS_LEFT="$MINS_LEFT" FRAC_CACHED="$FRAC_CACHED" AGE_MIN="$AGE_MIN" python3 -c '
import sys, re, os

FAMILIES = ("Opus", "Sonnet", "Haiku", "Fable")

def shorten_model(text):
    lo = text.lower()
    if "deepseek-v4-pro" in lo:
        return "DS Pro"
    if "deepseek" in lo:
        return "DS Flash"
    for name in FAMILIES:
        if name.lower() in lo:
            return name
    return text

THEME = os.environ.get("STATUSLINE_THEME", "dark")
PALETTES = {
    "dark": {
        "cwd": ("5;236", "110"), "branch": "155",
        "bg_empty": "5;238", "fg_on_fill": "0", "empty_text_scale": 1.0,
        "models": {"Opus": "208", "Sonnet": "216", "Haiku": "223", "Fable": "204",
                   "DS Flash": "81", "DS Pro": "75"},
        "rewarm": ("203", "179", "108"),
        "cache_cold": "131",
    },
    "light": {
        "cwd": ("2;228;228;228", "24"), "branch": "28",
        "bg_empty": "2;228;228;228", "fg_on_fill": "0", "empty_text_scale": 0.6,
        "models": {"Opus": "166", "Sonnet": "172", "Haiku": "130", "Fable": "161",
                   "DS Flash": "31", "DS Pro": "25"},
        "rewarm": ("160", "136", "65"),
        "cache_cold": "124",
    },
}
# Backgrounds ("cwd"[0], "bg_empty") are SGR colour specs after "48;": "5;N" for
# ansi256, "2;R;G;B" for truecolor. Light uses truecolor #e4e4e4 (= xterm 254)
# so the bar never depends on high palette entries that terminal integrations
# repurpose (ghostty-agent-integration.zsh rewrites 255 as a state channel).
PALETTE = PALETTES.get(THEME, PALETTES["dark"])
BG_EMPTY = PALETTE["bg_empty"]
FG_ON_FILL = PALETTE["fg_on_fill"]
MODEL_COLORS = PALETTE["models"]
REWARM_COLORS = PALETTE["rewarm"]
CACHE_COLD_COLOR = PALETTE["cache_cold"]

# Continuous context-bar color. The fill proportion maps to a smooth
# green -> yellow -> red gradient (truecolor RGB) instead of 3 discrete buckets.
# Fully red is reached exactly at the auto-compaction cutoff, so t = proportion /
# cutoff clamped to [0,1] and the fill colour aligns with the red cutoff line.
# Stops match the old ansi256 palette:
#   green  #87d787 (was 114) -> yellow #ffd75f (was 221) -> red #ff5f5f (203).
_GRADIENT = ((0.0, (135, 215, 135)), (0.5, (255, 215, 95)), (1.0, (255, 95, 95)))

def bar_color(proportion, cutoff=0.8):
    t = max(0.0, min(1.0, proportion / cutoff if cutoff else proportion))
    for i in range(len(_GRADIENT) - 1):
        t0, c0 = _GRADIENT[i]
        t1, c1 = _GRADIENT[i + 1]
        if t <= t1:
            s = 0.0 if t1 == t0 else (t - t0) / (t1 - t0)
            return tuple(round(a + (b - a) * s) for a, b in zip(c0, c1))
    return _GRADIENT[-1][1]

# Auto-compaction cutoff. Claude Code compacts when the used context reaches
# (window - 13000) tokens -- a FIXED ~13k output-token headroom, not a fixed
# percentage. So the cutoff as a fraction of the window varies with window size:
# 200k -> 93.5%, 1M -> 98.7%. (Verified in the CLI binary: c9l() triggers
# "compact" at used >= Wln() == window - 13000.) CLAUDE_AUTOCOMPACT_PCT_OVERRIDE
# can only LOWER it. The 0.2 "precomputeBufferFraction" is a prep threshold, not
# the trigger, so it is intentionally ignored here.
COMPACT_RESERVE_TOKENS = 13000

# Usable budget before auto-compaction, when CLAUDE_AUTOCOMPACT_PCT_OVERRIDE
# pulls the trigger below the native ceiling. The context window itself does not
# shrink -- the model still accepts the full 1M -- so the bar keeps measuring
# real tokens, but the number that matters day to day is how far you are from
# compaction, not from a ceiling you will never reach. Mirrors the CLI formula
# (verified in the binary): threshold = min(window * pct/100, window - 13000).
#
# Returns None when no override is set, leaving the bar exactly as it was, so
# this stays correct on a machine that does not set the variable.
#
# NOTE: no apostrophes anywhere in this block — it is a single-quoted shell
# string, so one would end it early.
def compact_budget_tokens(window_tokens):
    ov = os.environ.get("CLAUDE_AUTOCOMPACT_PCT_OVERRIDE", "").strip()
    if not window_tokens or not ov or window_tokens <= COMPACT_RESERVE_TOKENS:
        return None
    try:
        pct = float(ov)
    except ValueError:
        return None
    if not 0 < pct <= 100:
        return None
    budget = min(window_tokens * pct / 100.0, window_tokens - COMPACT_RESERVE_TOKENS)
    return budget if budget > 0 else None

def compact_cutoff_fraction(window_tokens):
    """Fraction of the full window at which auto-compaction fires, or None if the
    window is unknown / too small to reason about."""
    if not window_tokens or window_tokens <= COMPACT_RESERVE_TOKENS:
        return None
    thresh = window_tokens - COMPACT_RESERVE_TOKENS
    ov = os.environ.get("CLAUDE_AUTOCOMPACT_PCT_OVERRIDE", "").strip()
    if ov:
        try:
            pct = float(ov)
            if 0 < pct <= 100:
                thresh = min(thresh, window_tokens * pct / 100.0)
        except ValueError:
            pass
    return thresh / window_tokens

def parse_tokens(s):
    m = re.match(r"([0-9.]+)([kKmM]?)", s)
    if not m:
        return None
    val = float(m.group(1))
    suf = m.group(2).lower()
    if suf == "k":
        val *= 1e3
    elif suf == "m":
        val *= 1e6
    return val

def format_tokens(val):
    """Inverse of parse_tokens, matching the ccstatusline style: 400000 -> 400k,
    1000000 -> 1.0M."""
    if val >= 1e6:
        return f"{val / 1e6:.1f}M"
    return f"{round(val / 1e3)}k"

def format_cost(usd):
    if usd >= 1:
        return f"${usd:.2f}"
    cents = usd * 100
    if cents >= 10:
        return f"{round(cents)}c"
    if cents >= 1:
        return f"{cents:.1f}c"
    return "<1c"

def rebuild_context_bar(m):
    """Replace [████░░░░] Xk/Yk (N%) with a text-inside-bar using bg colors."""
    fg_code = m.group(1)  # the ansi256 fg color code number
    bar = m.group(2)      # e.g. ████████░░░░░░░░
    label = m.group(3)    # e.g. 203k/1.0M (20%)

    filled = bar.count("█")
    bar_width = filled + bar.count("░")
    if bar_width == 0:
        return m.group(0)

    proportion = filled / bar_width

    # Reformat label "203k/1.0M (20%)" -> "20% of 1.0M". Capture the window size
    # (the "/1.0M" total) in tokens so the cutoff marker can be placed correctly.
    window = None
    cutoff = None
    mm = re.search(r"([0-9.]+[kKmM]?)\s*/\s*([0-9.]+[kKmM]?)\s*\((\d+)%\)", label)
    if mm:
        used_txt, total, pct = mm.group(1), mm.group(2), mm.group(3)
        window = parse_tokens(total)
        # ccstatusline measures both the percentage and the ░/█ fill against the
        # native window. With an autocompact override that ceiling is no longer
        # the number that matters, so re-base both on the compaction budget:
        # 100% then means "compacting now" rather than "window full", and the
        # gradient below reaches full red at exactly that point.
        budget = compact_budget_tokens(window)
        used = parse_tokens(used_txt)
        if budget and used is not None:
            proportion = min(1.0, used / budget)
            pct = str(round(proportion * 100))
            total = format_tokens(budget)
            cutoff = 1.0  # proportion is already relative to compaction
        label = f"{pct}% of {total}"
    else:
        # Fallback: just shorten 1000k -> 1m if the format is unexpected.
        label = re.sub(r"(\d+)000k", r"\g<1>m", label)

    # Constant-width bar (16 chars), independent of label length. The Pi footer
    # (dot_pi/agent/extensions/claude-statusline.ts) draws the same width.
    full_width = 16

    # Pad label to full width, centered
    text = label.center(full_width)

    # Split at the proportional fill point
    split = round(proportion * full_width)
    text_filled = text[:split]
    text_empty = text[split:]

    # Fill colour ramps to full red at the auto-compaction cutoff (fall back to
    # 0.8 of the window when the window size is unknown).
    r, g, b = bar_color(proportion, cutoff or compact_cutoff_fraction(window) or 0.8)

    # Filled: bg is the (continuous) bar color, text is black
    # Empty: grey bg, with darker gradient text on light themes
    result = ""
    if text_filled:
        result += f"\x1b[48;2;{r};{g};{b};38;5;{FG_ON_FILL}m{text_filled}"
    if text_empty:
        r, g, b = (round(c * PALETTE["empty_text_scale"]) for c in (r, g, b))
        result += f"\x1b[48;{BG_EMPTY};38;2;{r};{g};{b}m{text_empty}"
    result += "\x1b[0m"
    return result

SEP = " | "  # separator used by ccstatusline (can be NBSP or regular space)
NBSP_SEP = "\xa0|\xa0"
# A ccstatusline separator, optionally wrapped in its own fg color + reset
# (newer ccstatusline versions colour separators; older ones emit them bare).
SEP_RE = r"(?:\x1b\[38;5;\d+m)?\xa0\|\xa0(?:\x1b\[39m)?"

for line in sys.stdin:
    if THEME == "light":
        cwd_bg, cwd_fg = PALETTE["cwd"]
        branch_fg = PALETTE["branch"]
        line = re.sub(
            r"\x1b\[48;5;236m\x1b\[38;5;110m",
            f"\x1b[48;{cwd_bg}m\x1b[38;5;{cwd_fg}m", line
        )
        line = re.sub(r"\x1b\[38;5;155m", f"\x1b[38;5;{branch_fg}m", line)
    # strip the "no git" branch widget together with the separator before it
    line = re.sub(SEP_RE + r"\x1b\[38;5;\d+m⎇\xa0no\xa0git\x1b\[39m", "", line)
    # shorten model name to just the family and recolor orange
    # model uses color 30 (dark teal) from ccstatusline
    def recolor_model(m2):
        name = shorten_model(m2.group(1))
        color = MODEL_COLORS.get(name, MODEL_COLORS["Opus"])
        return f"\x1b[38;5;{color}m{name}"
    line = re.sub(r"\x1b\[38;5;30m([^\x1b]+)", recolor_model, line)
    # remove separator: cwd | branch (after \e[49m, before \e[38;5;155m⎇)
    line = re.sub(r"(\x1b\[49m)" + SEP_RE + r"(\x1b\[38;5;\d+m⎇)", r"\1 \2", line)
    # remove separator: model | bar (before \e[38;5;Nm[ where [ starts the bar)
    line = re.sub(SEP_RE + r"(\x1b\[38;5;\d+m\[)", r" \1", line)
    # render the remaining separators as a bold dot, keeping their colour
    line = re.sub(r"\xa0\|\xa0", "\xa0•\xa0", line)
    # 1000k -> 1m (for parts outside the context bar)
    line = re.sub(r"(\d+)000k", r"\g<1>m", line)
    # rebuild context bar: match \e[38;5;Nm[████░░░░] Xk/Yk (N%)\e[39m
    line = re.sub(
        r"\x1b\[38;5;(\d+)m\[([█░]+)\]\s+([^\x1b]+)\x1b\[39m",
        rebuild_context_bar,
        line
    )
    # cache re-warm countdown (⟳ COST in Nm): fixed cost to rebuild the prompt
    # cache once it expires, and how long until that happens. Color = proportion
    # of the 1h window still warm: muted green >=80%, amber >=50%, red <50%.
    rewarm = os.environ.get("REWARM", "").strip()
    mins_left = os.environ.get("MINS_LEFT", "").strip()
    fc = os.environ.get("FRAC_CACHED", "").strip()
    if rewarm and mins_left and fc:
        try:
            rv, ml, fcv = float(rewarm), float(mins_left), float(fc)
        except ValueError:
            rv = None
        # Only surface the countdown once the cache is within 45m of expiring —
        # earlier than that it is just noise (plenty of runway, always green).
        # Below 1m the cache is (about to be) dead and the cold notice further
        # down says so — showing both would just repeat the same fact twice.
        if rv is not None and 1 <= ml < 45:
            col = REWARM_COLORS[0 if fcv < 0.5 else 1 if fcv < 0.8 else 2]
            when = f"in {int(round(ml))}m"
            seg = f"  \x1b[38;5;{col}m⟳{format_cost(rv)} {when}\x1b[0m"
            line = line.rstrip("\n") + seg + "\n"
    # extra segments (~/.claude/statusline-segments), before the quota pace
    extra_seg = os.environ.get("EXTRA_SEG", "")
    if extra_seg:
        line = line.rstrip("\n") + "  " + extra_seg + "\n"
    # weekly-limit pace on the far right (pre-rendered by quota_pace.py)
    quota_seg = os.environ.get("QUOTA_SEG", "")
    if quota_seg:
        line = line.rstrip("\n") + "  " + quota_seg + "\n"
    # Expiry notice: if the last reply is over an hour old the 1h prompt cache is
    # dead, so the next message pays full re-warm. AGE_MIN is recomputed live at
    # every render (needs refreshInterval in settings, else the statusline freezes
    # while idle and this never fires). Printed as its own leading line so it is
    # not missed, but in a muted red — no blinking, no filled background.
    age_min = os.environ.get("AGE_MIN", "").strip()
    if age_min:
        try:
            am = float(age_min)
        except ValueError:
            am = None
        if am is not None and am > 60:
            rw = os.environ.get("REWARM", "").strip()
            try:
                cost_txt = f", next msg re-warms {format_cost(float(rw))}" if rw else ""
            except ValueError:
                cost_txt = ""
            notice = (
                f"\x1b[38;5;{CACHE_COLD_COLOR}m⚠ cache cold — last reply {int(round(am))}m ago"
                f"{cost_txt}\x1b[0m\n"
            )
            line = notice + line
    sys.stdout.write(line)
'
