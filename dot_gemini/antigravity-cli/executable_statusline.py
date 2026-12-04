#!/usr/bin/env python3
"""Quota pace line for the Antigravity CLI (agy) status line.

agy pipes its session state as JSON to this command (settings.json
"statusLine"; https://antigravity.google/docs/cli/statusline) and shows what
it prints, stacked under its built-in status line. The output is the segment
Claude Code's status line ends with,

    80/120 today · 34/43% wtd · 40/80% ses

rendered by ~/.claude/scripts/quota_pace.py (see its docstring for what the
figures mean). This script only adapts agy's quota to that script's input.

agy's payload carries quota buckets by id, each with `remaining_fraction`
(0..1) and an ISO `reset_time`:

    "quota": {"gemini-weekly": {...}, "gemini-5h": {...},
              "3p-weekly": {...}, "3p-5h": {...}}

Gemini models draw on the gemini-* buckets, third-party models (Claude, GPT)
on the 3p-* ones; each family is paced separately. An unused bucket reports
a reset at the Unix epoch, which quota_pace treats as no open window.

Prints nothing when quota_pace.py is missing or the payload has no weekly
bucket for the current model, so the status line degrades to agy's own.
"""
from __future__ import annotations

import json
import math
import os
import subprocess
import sys
from pathlib import Path
from typing import Mapping, Optional

QUOTA_PACE = Path.home() / ".claude" / "scripts" / "quota_pace.py"
PACE_TIMEOUT_S = 3.0  # agy stops a status-line run after 5 s


def model_family(payload: Mapping) -> str:
    """Which quota family the session's model draws on: gemini or 3p."""
    model = payload.get("model")
    names = []
    if isinstance(model, Mapping):
        names = [model.get("id"), model.get("display_name")]
    text = " ".join(n for n in names if isinstance(n, str)).lower()
    # No model yet (null until one is selected): agy starts on a Gemini one.
    return "gemini" if not text or "gemini" in text else "3p"


def _window(bucket: object) -> Optional[dict]:
    if not isinstance(bucket, Mapping) or bucket.get("disabled") is True:
        return None
    fraction = bucket.get("remaining_fraction")
    reset = bucket.get("reset_time")
    if isinstance(fraction, bool) or not isinstance(fraction, (int, float)):
        return None
    if not math.isfinite(fraction) or not isinstance(reset, str):
        return None
    used = (1.0 - min(1.0, max(0.0, float(fraction)))) * 100.0
    return {"used_percentage": used, "resets_at": reset}


def to_pace_input(payload: object) -> Optional[tuple[str, dict]]:
    """(provider, quota_pace payload) for an agy payload, or None without quota."""
    if not isinstance(payload, Mapping):
        return None
    quota = payload.get("quota")
    if not isinstance(quota, Mapping):
        return None
    family = model_family(payload)
    week = _window(quota.get(f"{family}-weekly"))
    if week is None:
        return None
    limits = {"seven_day": week}
    five = _window(quota.get(f"{family}-5h"))
    if five is not None:
        limits["five_hour"] = five
    out: dict = {"rate_limits": limits}
    sid = payload.get("session_id")
    if isinstance(sid, str):
        out["session_id"] = sid
    return f"antigravity-{family}", out


def desktop_theme() -> str:
    """light or dark, from set-theme's state, as Claude's status line reads it."""
    override = os.environ.get("CLAUDE_STATUSLINE_THEME", "")
    if override in ("light", "dark"):
        return override
    root = os.environ.get("XDG_STATE_HOME", "").strip() or os.path.join(
        os.path.expanduser("~"), ".local", "state"
    )
    try:
        with open(os.path.join(root, "desktop-theme", "current.json")) as f:
            mode = json.load(f).get("mode")
    except (OSError, ValueError, AttributeError):
        return "dark"
    return mode if mode in ("light", "dark") else "dark"


def main() -> int:
    try:
        payload = json.load(sys.stdin)
    except ValueError:
        return 0
    adapted = to_pace_input(payload)
    if adapted is None or not QUOTA_PACE.is_file():
        return 0
    provider, pace_input = adapted
    try:
        result = subprocess.run(
            [sys.executable, str(QUOTA_PACE), "--provider", provider, "--theme", desktop_theme()],
            input=json.dumps(pace_input), capture_output=True, text=True,
            timeout=PACE_TIMEOUT_S,
        )
    except (OSError, subprocess.TimeoutExpired):
        return 0
    if result.returncode == 0:
        sys.stdout.write(result.stdout)
    return 0


if __name__ == "__main__":
    sys.exit(main())
