#!/usr/bin/env python3
"""Switch to a light desktop theme at sunrise and a dark one at sunset.

Each switch returns to the theme last used in that mode, or picks a random
installed one if that is unknown or no longer complete.

Started by Hyprland on desktops and laptops; other platforms do not launch it.
Uses the night light's solar calculation and coordinates. A login catches a
missed sunrise or sunset, then manual theme choices last until the next one.
"""

from __future__ import annotations

import argparse
import fcntl
import json
import os
import random
import subprocess
import sys
import time
from pathlib import Path

from hyprshade_solar import (
    Sun,
    calc_sun,
    compositor_gone,
    compositor_socket,
    is_night,
    next_transition,
    solar_day_start,
)

# A monotonic sleep does not advance during suspend. Check at least once a
# minute so resuming after sunrise promptly catches up.
MAX_SLEEP_SECONDS = 60


def switch_theme(mode: str, theme_cli: Path, state_dir: Path) -> bool:
    """Move to a ``mode`` theme from the other one.

    Return False on failure so the next tick retries.
    """
    other = "dark" if mode == "light" else "light"
    try:
        # Share the Vicinae worker's lock, checking the current mode only after
        # acquiring it. Children must not inherit it (subprocess closes FDs).
        with (state_dir / "apply.lock").open("a") as lock:
            try:
                fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
            except BlockingIOError:
                return False

            try:
                state = json.loads((state_dir / "current.json").read_text())
            except (FileNotFoundError, ValueError):
                # An unknown theme is not evidence of the other mode.
                return True
            if not isinstance(state, dict) or state.get("mode") != other:
                return True

            listing = subprocess.run(
                ["bash", str(theme_cli), f"--list-{mode}-desktop-themes"],
                stdin=subprocess.DEVNULL,
                capture_output=True,
                text=True,
                check=True,
            )
            themes = listing.stdout.splitlines()
            if not themes:
                print(
                    f"desktop_theme_solar: no complete {mode} themes installed",
                    file=sys.stderr,
                )
                return False
            # vicinae_* stands in for state written before last_*.
            last = state.get(f"last_{mode}") or state.get(f"vicinae_{mode}")
            theme = last if last in themes else random.choice(themes)
            # Hyprland supplies a TTY even when output is hidden. Never inherit
            # it: an interactive restart prompt would hold apply.lock forever,
            # blocking Vicinae. Chrome's external theme needs a restart, which
            # only sunrise does: at sunset Chrome is likely in use.
            restart = ["--restart-chrome"] if mode == "light" else []
            subprocess.run(
                ["bash", str(theme_cli), theme, *restart],
                stdin=subprocess.DEVNULL,
                check=True,
            )
            return True
    except (OSError, subprocess.CalledProcessError) as error:
        print(f"desktop_theme_solar: {error}", file=sys.stderr)
        if isinstance(error, subprocess.CalledProcessError) and error.stderr:
            print(error.stderr.rstrip(), file=sys.stderr)
        return False


def scheduled_theme(now: float, lon: float, sun: Sun, day_start: float):
    """The (mode, solar day) of the latest sunrise or sunset.

    None under midnight sun or polar night. Whole day numbers keep the value
    equal from tick to tick, including across solar midnight.
    """
    if sun.sunrise is None or sun.sunset is None:
        return None
    # solar_day_start() is a whole number of days after -lon * 240 seconds.
    day = round((day_start + lon * 240) / 86400)
    if not is_night(now, sun):
        return "light", day
    return "dark", day if now >= sun.sunset else day - 1


def run_scheduler(lat: float, lon: float, theme_cli: Path, state_dir: Path) -> None:
    socket = compositor_socket()
    handled = None
    while not compositor_gone(socket):
        now = time.time()
        day_start = solar_day_start(now, lon)
        sun = calc_sun(day_start, lat)

        # Consume each transition once, even if suspend skips whole days.
        # Rechecking throughout one period would undo a manual theme choice.
        due = scheduled_theme(now, lon, sun, day_start)
        if due is not None and due != handled:
            if switch_theme(due[0], theme_cli, state_dir):
                handled = due

        deadline = min(next_transition(now, sun, day_start), now + MAX_SLEEP_SECONDS)
        time.sleep(max(1.0, deadline - now))


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--lat", type=float, required=True)
    parser.add_argument("--lon", type=float, required=True)
    args = parser.parse_args(argv)

    theme_cli = Path.home() / ".local/share/chezmoi/scripts/set-theme.sh"
    if not theme_cli.is_file():
        print("desktop_theme_solar: set-theme.sh not found, not scheduling", file=sys.stderr)
        return 0

    state_root = os.environ.get("XDG_STATE_HOME") or Path.home() / ".local/state"
    state_dir = Path(state_root) / "desktop-theme"
    state_dir.mkdir(parents=True, exist_ok=True)
    # Scope daemon ownership to the compositor. A fast logout/login must not
    # lose its scheduler while the old session's daemon is still waking up.
    socket = compositor_socket()
    lock_dir = Path(socket) if socket else state_dir
    with (lock_dir / "desktop-theme-solar.lock").open("a") as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            return 0
        run_scheduler(args.lat, args.lon, theme_cli, state_dir)
    return 0


if __name__ == "__main__":
    sys.exit(main())
