#!/usr/bin/env python3
"""DeepSeek balance segment for status lines.

DeepSeek bills a prepaid balance rather than a subscription's rolling windows,
so there is no pace to show: what matters is what is left and what today has
cost. Prints one segment:

    $9.40 left · $0.42 today

"left" is the account's total balance (grants plus top-ups), read from
https://api.deepseek.com/user/balance.

DeepSeek publishes no usage endpoint, so "today" comes from the balance
itself. Every render records a reading, and today's cost is the sum of the
decreases between readings since local midnight. An increase is a top-up and
is skipped, so it never shows up as negative usage. The state file is shared
by every status line that calls this script (the pi footer, Claude Code's
under cc-ds), so consecutive readings are only as far apart as the gap
between renders, typically seconds. Spend between yesterday's last reading
and midnight is counted towards today: that is the one approximation here,
and it is bounded by whatever happened in that gap.

The balance is refetched at most once per --max-age seconds (default 60) so
the status line is not on the network on every render; in between, the
newest reading is rendered. A failed fetch keeps the last known balance.

The key comes from DEEPSEEK_API_KEY, else from ~/.cc-ds/.env (the file cc-ds
sources). Without a key nothing is printed, so a status line just omits the
segment.
"""
from __future__ import annotations

import contextlib
import json
import math
import os
import sys
import tempfile
import time
import urllib.error
import urllib.request
from dataclasses import dataclass, replace
from datetime import datetime, time as dtime, tzinfo
from pathlib import Path
from typing import Iterator, Optional, Sequence

try:
    import fcntl
except ImportError:  # pragma: no cover - not on a POSIX system
    fcntl = None

API_URL = "https://api.deepseek.com/user/balance"
ENV_FILE = Path.home() / ".cc-ds" / ".env"
SYMBOLS = {"USD": "$", "CNY": "\u00a5", "EUR": "\u20ac"}
TIMEOUT_S = 3.0
DEFAULT_MAX_AGE = 60.0
STATE_VERSION = 1
KEEP_DAYS = 8
DAY = 86_400
MAX_READINGS = 4096
# Colour only: spend today is at least the remaining balance, so another day
# at today's rate would not be paid for.
PALETTES = {
    "dark": {"label": "245", "ok": "252", "over": "214", "way_over": "203"},
    "light": {"label": "243", "ok": "238", "over": "166", "way_over": "160"},
}


# ---------------------------------------------------------------- domain ----

@dataclass(frozen=True)
class Reading:
    """The account's total balance in `currency`, at `at` (epoch seconds)."""
    at: float
    balance: float
    currency: str


@dataclass(frozen=True)
class State:
    at: float = 0.0                  # when the balance was last fetched
    readings: tuple = ()             # (Reading, ...) oldest first


def local_day(now: float, tz: Optional[tzinfo] = None) -> float:
    """Epoch of the start of the calendar day containing `now`."""
    date = datetime.fromtimestamp(now, tz).date()
    return datetime.combine(date, dtime(), tzinfo=tz).timestamp()


def newest(readings: Sequence) -> Optional[Reading]:
    return readings[-1] if readings else None


def record(readings: Sequence, reading: Optional[Reading]) -> tuple:
    """Append `reading`, unless it repeats the last one.

    A repeated balance is not news, and skipping it keeps the state small
    while the earliest sighting of each balance - which is what today's
    baseline needs - stays put.
    """
    if reading is None:
        return tuple(readings)
    last = newest(readings)
    if last is not None and last.balance == reading.balance and last.currency == reading.currency:
        return tuple(readings)
    return tuple(readings) + (reading,)


def prune(readings: Sequence, now: float) -> tuple:
    horizon = now - KEEP_DAYS * DAY
    return tuple(r for r in readings if r.at >= horizon)[-MAX_READINGS:]


def spend_today(readings: Sequence, now: float, currency: str, tz: Optional[tzinfo] = None) -> float:
    """Spend since local midnight, from the balance alone.

    Sums the decreases between readings from the last reading at or before
    midnight (the day's baseline). Without one the first reading of the day
    is the baseline, so early spend is unknown rather than negative.
    """
    start = local_day(now, tz)
    rows = [(r.at, r.balance) for r in readings if r.currency == currency]
    base = [row for row in rows if row[0] <= start][-1:]
    seq = base + [row for row in rows if row[0] > start]
    return sum(max(0.0, earlier - later) for (_, earlier), (_, later) in zip(seq, seq[1:]))


# ---------------------------------------------------------------- input -----

def api_key() -> Optional[str]:
    """DEEPSEEK_API_KEY, else the one cc-ds sources from its .env."""
    value = os.environ.get("DEEPSEEK_API_KEY", "").strip()
    if value:
        return value
    try:
        text = ENV_FILE.read_text()
    except OSError:
        return None
    for line in text.splitlines():
        line = line.strip()
        if line.startswith("export "):
            line = line[len("export "):].lstrip()
        name, sep, raw = line.partition("=")
        if not sep or name.strip() != "DEEPSEEK_API_KEY":
            continue
        raw = raw.strip()
        if len(raw) >= 2 and raw[0] == raw[-1] and raw[0] in "'\"":
            raw = raw[1:-1]
        return raw or None
    return None


def _money(raw: object) -> Optional[float]:
    if isinstance(raw, bool) or not isinstance(raw, (str, int, float)):
        return None
    try:
        value = float(raw)
    except ValueError:
        return None
    return value if math.isfinite(value) else None


def fetch_balance(key: str, now: float) -> Optional[Reading]:
    """The account balance, or None when it cannot be read."""
    url = os.environ.get("DEEPSEEK_BALANCE_URL", "").strip() or API_URL
    request = urllib.request.Request(
        url, headers={"Authorization": f"Bearer {key}", "Accept": "application/json"}
    )
    try:
        with urllib.request.urlopen(request, timeout=TIMEOUT_S) as reply:
            payload = json.load(reply)
    except urllib.error.HTTPError as error:
        error.close()  # an unclosed error response keeps its socket
        return None
    except (OSError, ValueError):
        return None
    infos = payload.get("balance_infos") if isinstance(payload, dict) else None
    if not isinstance(infos, list):
        return None
    # One entry per currency the account holds. Spending draws on the funded
    # one, which is the balance worth showing when there is more than one.
    chosen = None
    for info in infos:
        if not isinstance(info, dict) or not isinstance(info.get("currency"), str):
            continue
        balance = _money(info.get("total_balance"))
        if balance is None:
            continue
        chosen = chosen or (balance, info["currency"])
        if balance:
            chosen = (balance, info["currency"])
            break
    if chosen is None:
        return None
    return Reading(now, chosen[0], chosen[1])


# ---------------------------------------------------------- persistence -----

def state_path() -> Path:
    root = os.environ.get("XDG_STATE_HOME", "").strip() or os.path.join(
        os.path.expanduser("~"), ".local", "state"
    )
    return Path(root) / "claude-statusline" / "deepseek-usage.json"


def _reading(raw: object) -> Optional[Reading]:
    if not isinstance(raw, list) or len(raw) < 3:
        return None
    at, balance, currency = raw[0], raw[1], raw[2]
    if isinstance(at, bool) or not isinstance(at, (int, float)) or not isinstance(currency, str):
        return None
    money = _money(balance)
    if money is None or not math.isfinite(at):
        return None
    return Reading(float(at), money, currency)


def load_state(path: Path) -> State:
    """Persisted state; anything unreadable or from another version is empty."""
    try:
        payload = json.loads(path.read_text())
    except (OSError, ValueError):
        return State()
    if not isinstance(payload, dict) or payload.get("v") != STATE_VERSION:
        return State()
    at = payload.get("at")
    at = float(at) if isinstance(at, (int, float)) and not isinstance(at, bool) else 0.0
    raw = payload.get("readings")
    readings = [_reading(item) for item in raw] if isinstance(raw, list) else []
    return State(at, tuple(r for r in readings if r is not None))


def save_state(path: Path, state: State) -> None:
    payload = {
        "v": STATE_VERSION,
        "at": state.at,
        "readings": [[r.at, r.balance, r.currency] for r in state.readings],
    }
    try:
        path.parent.mkdir(parents=True, exist_ok=True)
        fd, tmp = tempfile.mkstemp(dir=path.parent, prefix=".deepseek-usage.")
        with os.fdopen(fd, "w") as f:
            json.dump(payload, f)
        os.replace(tmp, path)
    except OSError:
        pass


@contextlib.contextmanager
def locked(path: Path) -> Iterator[None]:
    """Serialise read-modify-write across concurrent renders."""
    handle = None
    try:
        path.parent.mkdir(parents=True, exist_ok=True)
        handle = open(path.with_suffix(".lock"), "a")
        if fcntl is not None:
            fcntl.flock(handle, fcntl.LOCK_EX)
    except OSError:
        pass
    try:
        yield
    finally:
        if handle is not None:
            handle.close()  # releases the lock


# ------------------------------------------------------------- rendering ----

def render(reading: Reading, spend: float, theme: str = "dark") -> str:
    p = PALETTES.get(theme, PALETTES["dark"])
    sym = SYMBOLS.get(reading.currency, f"{reading.currency} ")

    def seg(text: str, label: str, level: str = "ok") -> str:
        return f"\x1b[38;5;{p[level]}m{text}\x1b[38;5;{p['label']}m {label}\x1b[0m"

    level = "way_over" if spend > 0 and reading.balance <= spend else "ok"
    sep = f"\x1b[38;5;{p['label']}m \u00b7 \x1b[0m"
    return sep.join([seg(f"{sym}{reading.balance:.2f}", "left", level), seg(f"{sym}{spend:.2f}", "today")])


def _option(argv: list, name: str, default: str) -> str:
    if name in argv:
        i = argv.index(name)
        if i + 1 < len(argv):
            return argv[i + 1]
    return default


def main(argv: list) -> int:
    theme = _option(argv, "--theme", "dark")
    try:
        max_age = float(_option(argv, "--max-age", str(DEFAULT_MAX_AGE)))
    except ValueError:
        max_age = DEFAULT_MAX_AGE
    now = time.time()
    key = api_key()
    if not key:
        return 0
    path = state_path()
    with locked(path):
        prev = load_state(path)
        state = prev
        if now - prev.at >= max(0.0, max_age):
            state = replace(prev, at=now, readings=prune(record(prev.readings, fetch_balance(key, now)), now))
        if state != prev:
            save_state(path, state)
    latest = newest(state.readings)
    if latest is None:
        return 0
    spend = spend_today(state.readings, now, latest.currency)
    sys.stdout.write(render(latest, spend, theme))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
