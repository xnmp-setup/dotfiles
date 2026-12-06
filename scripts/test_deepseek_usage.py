"""DeepSeek balance segment for the pi footer and the Claude Code status line."""

from datetime import datetime, timezone
import importlib.util
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import threading
import time
import unittest
import urllib.error
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from zoneinfo import ZoneInfo

REPO = Path(__file__).resolve().parents[1]
SCRIPT = REPO / "dot_claude/scripts/executable_deepseek_usage.py"

spec = importlib.util.spec_from_file_location("deepseek_usage", SCRIPT)
du = importlib.util.module_from_spec(spec)
sys.modules["deepseek_usage"] = du
spec.loader.exec_module(du)

HOUR = 3_600
DAY = 86_400
UTC = timezone.utc
ANSI = re.compile(r"\x1b\[[0-9;]*m")


def balance(total, currency="USD"):
    return {"is_available": True, "balance_infos": [
        {"currency": currency, "total_balance": total, "granted_balance": "0.00", "topped_up_balance": total}
    ]}


class Api:
    """A stand-in for https://api.deepseek.com/user/balance."""

    def __init__(self):
        self.payload = balance("9.40")
        self.status = 200
        self.requests = []
        api = self

        class Handler(BaseHTTPRequestHandler):
            def do_GET(self):
                api.requests.append(self.path)
                body = json.dumps(api.payload).encode()
                self.send_response(api.status)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)

            def log_message(self, *args):
                pass

        self.server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
        self.thread = threading.Thread(target=self.server.serve_forever, daemon=True)
        self.thread.start()

    @property
    def url(self):
        return f"http://127.0.0.1:{self.server.server_address[1]}/user/balance"


class Domain(unittest.TestCase):
    def test_spend_sums_drops_today(self):
        now = time.time()
        start = du.local_day(now)
        readings = [du.Reading(start - 2 * HOUR, 10.0, "USD"),
                    du.Reading(start + 1 * HOUR, 9.75, "USD"),
                    du.Reading(now, 9.50, "USD")]
        self.assertAlmostEqual(du.spend_today(readings, now, "USD"), 0.5)

    def test_spend_ignores_top_ups(self):
        now = time.time()
        start = du.local_day(now)
        readings = [du.Reading(start + 1 * HOUR, 5.0, "USD"),
                    du.Reading(start + 2 * HOUR, 25.0, "USD"),
                    du.Reading(now, 24.75, "USD")]
        self.assertAlmostEqual(du.spend_today(readings, now, "USD"), 0.25)

    def test_spend_starts_at_the_first_reading_without_a_baseline(self):
        now = time.time()
        readings = [du.Reading(now - 60, 9.60, "USD"), du.Reading(now, 9.40, "USD")]
        self.assertAlmostEqual(du.spend_today(readings, now, "USD"), 0.2)

    def test_spend_is_scoped_to_the_readings_currency(self):
        now = time.time()
        readings = [du.Reading(now - 60, 100.0, "CNY"), du.Reading(now, 9.40, "USD")]
        self.assertAlmostEqual(du.spend_today(readings, now, "USD"), 0.0)

    def test_spend_follows_the_local_day(self):
        tz = ZoneInfo("Asia/Singapore")       # UTC+8
        noon = datetime(2033, 5, 21, 12, tzinfo=tz).timestamp()
        start = du.local_day(noon, tz)
        readings = [du.Reading(start - HOUR, 3.0, "USD"), du.Reading(noon, 2.0, "USD")]
        self.assertAlmostEqual(du.spend_today(readings, noon, "USD", tz), 1.0)
        # Same readings, UTC: the local day starts 8h earlier, so both count.
        self.assertAlmostEqual(du.spend_today(readings, noon, "USD", UTC), 1.0)

    def test_record_skips_repeats_and_prune_bounds_history(self):
        now = time.time()
        a, b = du.Reading(now - 60, 9.4, "USD"), du.Reading(now, 9.4, "USD")
        self.assertEqual(du.record((a,), b), (a,))
        old = du.Reading(now - (du.KEEP_DAYS + 1) * DAY, 20.0, "USD")
        self.assertEqual(du.prune((old, a), now), (a,))

    def test_render_names_both_figures(self):
        reading = du.Reading(0.0, 9.4, "USD")
        self.assertEqual(ANSI.sub("", du.render(reading, 0.42)), "$9.40 left · $0.42 today")

    def test_render_uses_the_currency_symbol(self):
        self.assertEqual(ANSI.sub("", du.render(du.Reading(0.0, 12.5, "CNY"), 0.0)),
                         "¥12.50 left · ¥0.00 today")
        self.assertEqual(ANSI.sub("", du.render(du.Reading(0.0, 1.0, "SGD"), 0.0)),
                         "SGD 1.00 left · SGD 0.00 today")

    def test_render_colours_low_balance_by_theme(self):
        for theme, expected in (("dark", "203"), ("light", "160")):
            with self.subTest(theme=theme):
                out = du.render(du.Reading(0.0, 1.0, "USD"), 2.0, theme)
                self.assertIn(f"38;5;{expected}m$1.00", out)
                self.assertNotIn(f"38;5;{expected}m$2.00", out)
                self.assertIn("252m$1.00" if theme == "dark" else "238m$1.00",
                              du.render(du.Reading(0.0, 1.0, "USD"), 0.5, theme))


class Input(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.env_file = Path(self.tmp.name) / ".cc-ds" / ".env"
        self.env_file.parent.mkdir(parents=True)
        self.saved = du.ENV_FILE
        du.ENV_FILE = self.env_file
        self.saved_key = os.environ.pop("DEEPSEEK_API_KEY", None)

    def tearDown(self):
        du.ENV_FILE = self.saved
        os.environ.pop("DEEPSEEK_API_KEY", None)
        if self.saved_key is not None:
            os.environ["DEEPSEEK_API_KEY"] = self.saved_key
        self.tmp.cleanup()

    def test_env_wins_over_the_file(self):
        self.env_file.write_text("DEEPSEEK_API_KEY=sk-file\n")
        os.environ["DEEPSEEK_API_KEY"] = "sk-env"
        self.assertEqual(du.api_key(), "sk-env")

    def test_reads_the_file_cc_ds_sources(self):
        for text in ["DEEPSEEK_API_KEY=sk-file\n", "export DEEPSEEK_API_KEY='sk-file'\n",
                     'DEEPSEEK_API_KEY="sk-file"\n', "# x\nOTHER=1\nDEEPSEEK_API_KEY=sk-file\n"]:
            with self.subTest(text=text):
                self.env_file.write_text(text)
                self.assertEqual(du.api_key(), "sk-file")

    def test_unset_or_empty_reads_as_no_key(self):
        self.env_file.write_text("DEEPSEEK_API_KEY=\n")
        self.assertIsNone(du.api_key())
        self.env_file.unlink()
        self.assertIsNone(du.api_key())

    def api(self):
        api = Api()
        self.addCleanup(api.server.server_close)
        self.addCleanup(api.server.shutdown)
        os.environ["DEEPSEEK_BALANCE_URL"] = api.url
        self.addCleanup(os.environ.pop, "DEEPSEEK_BALANCE_URL", None)
        return api

    def test_balance_parsing(self):
        api = self.api()
        self.assertEqual(du.fetch_balance("k", 5.0), du.Reading(5.0, 9.4, "USD"))
        for payload in [{"balance_infos": "x"}, {}, {"balance_infos": [{"currency": "USD"}]},
                        {"balance_infos": [{"currency": "USD", "total_balance": "n/a"}]},
                        {"balance_infos": [{"total_balance": "1.00"}]}]:
            with self.subTest(payload=payload):
                api.payload = payload
                self.assertIsNone(du.fetch_balance("k", 5.0))
        api.status = 500
        api.payload = balance("9.40")
        self.assertIsNone(du.fetch_balance("k", 5.0))

    def test_prefers_the_funded_currency(self):
        api = self.api()
        api.payload = {"is_available": True, "balance_infos": [
            {"currency": "CNY", "total_balance": "0.00"},
            {"currency": "USD", "total_balance": "3.20"},
        ]}
        self.assertEqual(du.fetch_balance("k", 5.0), du.Reading(5.0, 3.2, "USD"))


class Cli(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.home = Path(self.tmp.name)
        self.api = Api()
        # HOME keeps the run off the real ~/.cc-ds/.env; TZ pins the day.
        self.env = {**os.environ, "HOME": self.tmp.name, "XDG_STATE_HOME": self.tmp.name,
                    "DEEPSEEK_BALANCE_URL": self.api.url, "DEEPSEEK_API_KEY": "sk-test", "TZ": "UTC"}

    def tearDown(self):
        self.api.server.shutdown()
        self.api.server.server_close()
        self.tmp.cleanup()

    def state_file(self):
        return self.home / "claude-statusline" / "deepseek-usage.json"

    def write_state(self, readings, at=0.0):
        path = self.state_file()
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(json.dumps({"v": du.STATE_VERSION, "at": at,
                                    "readings": [[t, b, c] for t, b, c in readings]}))

    def cli(self, *args, env=None):
        out = subprocess.run(
            [sys.executable, str(SCRIPT), "--theme", "light", *args],
            capture_output=True, text=True, encoding="utf-8", env={**self.env, **(env or {})}, timeout=15,
        )
        self.assertEqual(out.returncode, 0, out.stderr)
        return ANSI.sub("", out.stdout)

    def test_first_render_shows_the_balance_and_no_spend(self):
        self.assertEqual(self.cli(), "$9.40 left · $0.00 today")
        self.assertEqual(len(self.api.requests), 1)

    def test_spend_is_the_drop_since_the_last_reading(self):
        now = time.time()
        self.write_state([(now - HOUR, 9.50, "USD")])
        self.assertEqual(self.cli(), "$9.40 left · $0.10 today")

    def test_top_ups_do_not_count_as_spend(self):
        now = time.time()
        # 9.50 -> topped up to 29.50 -> 29.40 spent 0.10 -> 29.30 now.
        self.write_state([(now - 2 * HOUR, 9.50, "USD"), (now - HOUR, 29.40, "USD")])
        self.api.payload = balance("29.30")
        self.assertEqual(self.cli(), "$29.30 left · $0.10 today")

    def test_readings_carry_across_runs(self):
        now = time.time()
        self.write_state([(now - HOUR, 9.50, "USD")])
        self.assertEqual(self.cli(), "$9.40 left · $0.10 today")
        self.api.payload = balance("9.35")
        self.assertEqual(self.cli("--max-age", "0"), "$9.35 left · $0.15 today")

    def test_fetch_is_throttled_between_renders(self):
        self.assertEqual(self.cli("--max-age", "3600"), "$9.40 left · $0.00 today")
        self.assertEqual(self.cli("--max-age", "3600"), "$9.40 left · $0.00 today")
        self.assertEqual(len(self.api.requests), 1)

    def test_failed_fetch_keeps_the_last_balance(self):
        self.assertEqual(self.cli(), "$9.40 left · $0.00 today")
        self.assertEqual(self.cli("--max-age", "0", env={"DEEPSEEK_BALANCE_URL": "http://127.0.0.1:1/x"}),
                         "$9.40 left · $0.00 today")

    def test_silent_without_a_key_or_state(self):
        self.assertEqual(self.cli(env={"DEEPSEEK_API_KEY": ""}), "")
        self.assertFalse(self.state_file().exists())
        self.assertEqual(len(self.api.requests), 0)

    def test_corrupt_state_is_ignored(self):
        for text in ["", "[]", '{"v": 999, "readings": []}', '{"v": 1, "readings": [[1, "x"]]}']:
            with self.subTest(text=text):
                self.state_file().parent.mkdir(parents=True, exist_ok=True)
                self.state_file().write_text(text)
                self.assertEqual(self.cli("--max-age", "0"), "$9.40 left · $0.00 today")


if __name__ == "__main__":
    unittest.main()
