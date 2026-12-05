"""Antigravity CLI status line: agy's quota payload becomes the quota pace line."""

from datetime import datetime, timedelta, timezone
import importlib.util
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import unittest

REPO = Path(__file__).resolve().parents[1]
SCRIPT = REPO / "dot_gemini/antigravity-cli/executable_statusline.py"
QUOTA_PACE = REPO / "dot_claude/scripts/executable_quota_pace.py"
ANSI = re.compile(r"\x1b\[[0-9;]*m")

spec = importlib.util.spec_from_file_location("agy_statusline", SCRIPT)
sl = importlib.util.module_from_spec(spec)
spec.loader.exec_module(sl)

EPOCH = {"remaining_fraction": 1, "reset_time": "1970-01-01T00:00:00Z", "reset_in_seconds": 0}


def iso(delta: timedelta) -> str:
    return (datetime.now(timezone.utc) + delta).strftime("%Y-%m-%dT%H:%M:%SZ")


def bucket(remaining: float, delta: timedelta) -> dict:
    return {"remaining_fraction": remaining, "reset_time": iso(delta),
            "reset_in_seconds": int(delta.total_seconds())}


def payload(model="Gemini 4 Neon (High)", **quota) -> dict:
    return {"session_id": "s1", "model": {"id": model, "display_name": model},
            "quota": {"3p-5h": EPOCH, "3p-weekly": EPOCH, **quota}}


class Adapter(unittest.TestCase):
    def test_gemini_model_reads_gemini_buckets(self):
        p = payload(**{"gemini-weekly": bucket(0.75, timedelta(days=6)),
                       "gemini-5h": bucket(0.9, timedelta(hours=4))})
        provider, out = sl.to_pace_input(p)
        self.assertEqual(provider, "antigravity-gemini")
        limits = out["rate_limits"]
        self.assertAlmostEqual(limits["seven_day"]["used_percentage"], 25.0)
        self.assertAlmostEqual(limits["five_hour"]["used_percentage"], 10.0)
        self.assertEqual(limits["seven_day"]["resets_at"], p["quota"]["gemini-weekly"]["reset_time"])
        self.assertEqual(out["session_id"], "s1")

    def test_third_party_model_reads_3p_buckets(self):
        p = payload(model="Claude Sonnet 5.5 (Thinking)",
                    **{"3p-weekly": bucket(0.5, timedelta(days=3)),
                       "gemini-weekly": bucket(0.9, timedelta(days=3))})
        provider, out = sl.to_pace_input(p)
        self.assertEqual(provider, "antigravity-3p")
        self.assertAlmostEqual(out["rate_limits"]["seven_day"]["used_percentage"], 50.0)
        # The unused 3p 5-hour bucket still passes through; quota_pace drops
        # its epoch reset as an expired window.
        self.assertEqual(out["rate_limits"]["five_hour"]["resets_at"], "1970-01-01T00:00:00Z")

    def test_no_model_yet_defaults_to_gemini(self):
        p = {"model": None, "quota": {"gemini-weekly": bucket(1, timedelta(days=1))}}
        provider, out = sl.to_pace_input(p)
        self.assertEqual(provider, "antigravity-gemini")
        self.assertNotIn("session_id", out)
        self.assertNotIn("five_hour", out["rate_limits"])

    def test_fraction_is_clamped(self):
        for remaining, used in [(-0.5, 100.0), (1.7, 0.0)]:
            with self.subTest(remaining=remaining):
                _, out = sl.to_pace_input(payload(**{"gemini-weekly": bucket(remaining, timedelta(days=1))}))
                self.assertEqual(out["rate_limits"]["seven_day"]["used_percentage"], used)

    def test_missing_or_malformed_quota_gives_nothing(self):
        good = bucket(0.5, timedelta(days=1))
        cases = [
            None, [], "x", {}, {"quota": None}, {"quota": []},
            payload(),  # no gemini-weekly bucket
            payload(**{"gemini-weekly": {**good, "remaining_fraction": True}}),
            payload(**{"gemini-weekly": {**good, "remaining_fraction": float("nan")}}),
            payload(**{"gemini-weekly": {**good, "remaining_fraction": "0.5"}}),
            payload(**{"gemini-weekly": {**good, "reset_time": 123}}),
            payload(**{"gemini-weekly": {**good, "disabled": True}}),
            payload(**{"gemini-weekly": {"remaining_amount": 40, "reset_time": good["reset_time"]}}),
        ]
        for case in cases:
            with self.subTest(case=case):
                self.assertIsNone(sl.to_pace_input(case))


class Cli(unittest.TestCase):
    """The installed layout: the script finds quota_pace.py under ~/.claude."""

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        home = Path(self.tmp.name)
        scripts = home / ".claude" / "scripts"
        scripts.mkdir(parents=True)
        (scripts / "quota_pace.py").write_text(QUOTA_PACE.read_text())
        self.home = home
        self.env = {**os.environ, "HOME": str(home), "XDG_STATE_HOME": str(home / "state"),
                    "XDG_CACHE_HOME": str(home / "cache"), "TZ": "UTC",
                    "CLAUDE_STATUSLINE_THEME": "light"}

    def tearDown(self):
        self.tmp.cleanup()

    def run_script(self, stdin: str) -> str:
        out = subprocess.run([sys.executable, str(SCRIPT)], input=stdin, capture_output=True,
                             text=True, env=self.env, timeout=10)
        self.assertEqual(out.returncode, 0, out.stderr)
        self.assertEqual(out.stderr, "")
        return ANSI.sub("", out.stdout)

    def test_renders_the_pace_line_into_its_own_state(self):
        p = payload(**{"gemini-weekly": bucket(0.75, timedelta(days=6)),
                       "gemini-5h": bucket(0.9, timedelta(hours=4))})
        self.assertRegex(self.run_script(json.dumps(p)),
                         r"^\d+/\d+ today · 25/\d+% wtd · 10/\d+% ses$")
        state = self.home / "state" / "claude-statusline"
        self.assertEqual(sorted(f.name for f in state.glob("*.json")),
                         ["quota-pace-antigravity-gemini.json"])

    def test_silent_on_garbage_or_without_quota_pace(self):
        for stdin in ["", "not json", "[]", json.dumps(payload())]:
            with self.subTest(stdin=stdin):
                self.assertEqual(self.run_script(stdin), "")
        (self.home / ".claude" / "scripts" / "quota_pace.py").unlink()
        p = payload(**{"gemini-weekly": bucket(0.75, timedelta(days=6))})
        self.assertEqual(self.run_script(json.dumps(p)), "")


if __name__ == "__main__":
    unittest.main()
