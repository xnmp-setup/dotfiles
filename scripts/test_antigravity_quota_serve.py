"""Antigravity quota → T3 Code http usage-limit source adapter."""

import importlib.machinery
import importlib.util
import json
import os
import sys
import tempfile
import threading
import time
import unittest
import urllib.error
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

REPO = Path(__file__).resolve().parents[1]
SCRIPT = REPO / "dot_local/bin/executable_antigravity-quota-serve"

loader = importlib.machinery.SourceFileLoader("antigravity_quota_serve", str(SCRIPT))
spec = importlib.util.spec_from_loader("antigravity_quota_serve", loader)
aq = importlib.util.module_from_spec(spec)
sys.modules["antigravity_quota_serve"] = aq
loader.exec_module(aq)

# Shape captured from a real RetrieveUserQuotaSummary reply.
SUMMARY = {
    "response": {
        "groups": [
            {
                "displayName": "Gemini Models",
                "buckets": [
                    {"bucketId": "gemini-weekly", "window": "weekly",
                     "remainingFraction": 0.9466567, "resetTime": "2026-12-11T07:39:59Z"},
                    {"bucketId": "gemini-5h", "window": "5h",
                     "remainingFraction": 0.796627, "resetTime": "2026-12-04T12:39:59Z"},
                ],
            },
            {
                "displayName": "Claude and GPT models",
                "buckets": [
                    {"bucketId": "3p-weekly", "window": "weekly", "remainingFraction": 1},
                    {"bucketId": "3p-5h", "window": "5h", "remainingFraction": 1},
                ],
            },
        ]
    }
}


class ToT3Quota(unittest.TestCase):
    def test_maps_each_group_to_an_account_with_used_percent(self):
        out = aq.to_t3_quota(SUMMARY)
        self.assertEqual(out["version"], 1)
        gemini, third_party = out["accounts"]
        self.assertEqual(gemini["label"], "Antigravity · Gemini Models")
        self.assertEqual(gemini["providerInstanceId"], "antigravity")
        weekly, five_hour = gemini["windows"]
        self.assertEqual((weekly["kind"], weekly["label"]), ("weekly", "Weekly"))
        self.assertAlmostEqual(weekly["usedPercent"], 5.33, places=2)
        self.assertEqual(weekly["resetsAt"], "2026-12-11T07:39:59Z")
        self.assertEqual((five_hour["kind"], five_hour["label"]), ("session", "5-hour"))
        self.assertAlmostEqual(five_hour["usedPercent"], 20.34, places=2)
        self.assertEqual([w["usedPercent"] for w in third_party["windows"]], [0.0, 0.0])
        self.assertNotIn("resetsAt", third_party["windows"][0])

    def test_account_ids_are_unique_and_stable(self):
        ids = [a["id"] for a in aq.to_t3_quota(SUMMARY)["accounts"]]
        self.assertEqual(ids, ["antigravity-gemini-models", "antigravity-claude-and-gpt-models"])
        dup = {"response": {"groups": [SUMMARY["response"]["groups"][0]] * 2}}
        dup_ids = [a["id"] for a in aq.to_t3_quota(dup)["accounts"]]
        self.assertEqual(len(set(dup_ids)), 2)

    def test_instance_id_can_be_omitted(self):
        account = aq.to_t3_quota(SUMMARY, instance_id=None)["accounts"][0]
        self.assertNotIn("providerInstanceId", account)

    def test_used_percent_is_clamped_to_t3_range(self):
        summary = {"response": {"groups": [{"displayName": "G", "buckets": [
            {"bucketId": "over", "window": "weekly", "remainingFraction": -0.5},
            {"bucketId": "under", "window": "5h", "remainingFraction": 1.7},
        ]}]}}
        used = [w["usedPercent"] for w in aq.to_t3_quota(summary)["accounts"][0]["windows"]]
        self.assertEqual(used, [100.0, 0.0])

    def test_unknown_window_kind_becomes_other_with_its_display_name(self):
        summary = {"response": {"groups": [{"displayName": "G", "buckets": [
            {"bucketId": "m", "window": "monthly-ish", "displayName": "Monthly Thing",
             "remainingFraction": 0.5},
        ]}]}}
        window = aq.to_t3_quota(summary)["accounts"][0]["windows"][0]
        self.assertEqual((window["kind"], window["label"]), ("other", "Monthly Thing"))

    def test_malformed_buckets_are_dropped_not_fatal(self):
        summary = {"response": {"groups": [
            {"displayName": "G", "buckets": [
                None, "x", {"bucketId": "nofrac", "window": "weekly"},
                {"bucketId": "bool", "window": "weekly", "remainingFraction": True},
                {"bucketId": "str", "window": "weekly", "remainingFraction": "0.5"},
                {"bucketId": "nan", "window": "weekly", "remainingFraction": float("nan")},
                {"bucketId": "ok", "window": "weekly", "remainingFraction": 0.25,
                 "resetTime": "not a date"},
            ]},
            {"displayName": "Empty", "buckets": []},
            {"displayName": "NoBuckets"},
            "garbage",
        ]}}
        accounts = aq.to_t3_quota(summary)["accounts"]
        self.assertEqual(len(accounts), 1)
        (window,) = accounts[0]["windows"]
        self.assertEqual(window["id"], "ok")
        self.assertEqual(window["usedPercent"], 75.0)
        self.assertNotIn("resetsAt", window)  # invalid timestamp would fail T3's decode

    def test_naive_timestamp_is_dropped(self):
        summary = {"response": {"groups": [{"displayName": "G", "buckets": [
            {"bucketId": "w", "window": "weekly", "remainingFraction": 0.5,
             "resetTime": "2026-12-11T07:39:59"},
        ]}]}}
        self.assertNotIn("resetsAt", aq.to_t3_quota(summary)["accounts"][0]["windows"][0])

    def test_missing_or_malformed_reply_yields_no_accounts(self):
        for bad in (None, {}, [], "x", {"response": None}, {"response": {"groups": "x"}}):
            self.assertEqual(aq.to_t3_quota(bad), {"version": 1, "accounts": []}, bad)

    def test_output_is_json_serialisable(self):
        json.dumps(aq.to_t3_quota(SUMMARY))


class ParseListenPort(unittest.TestCase):
    def test_takes_last_http_port_not_grpc(self):
        log = (
            "I1204 server.go] Language server listening on random port at 111 for HTTPS (gRPC)\n"
            "I1204 server.go] Language server listening on random port at 222 for HTTP\n"
            "... restart ...\n"
            "I1204 server.go] Language server listening on random port at 333 for HTTPS (gRPC)\n"
            "I1204 server.go] Language server listening on random port at 444 for HTTP\n"
        )
        self.assertEqual(aq.parse_listen_port(log), 444)

    def test_none_when_absent_or_out_of_range(self):
        self.assertIsNone(aq.parse_listen_port(""))
        self.assertIsNone(aq.parse_listen_port("listening on random port at 5 for HTTPS (gRPC)"))
        self.assertIsNone(aq.parse_listen_port(
            "Language server listening on random port at 99999 for HTTP\n"))


class CandidatePorts(unittest.TestCase):
    def test_newest_log_first_across_t3_and_cli_and_deduplicated(self):
        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp)
            t3 = home / ".t3/userdata/providers/antigravity/abc/antigravity-acp/log"
            cli = home / ".gemini/antigravity-cli/log"
            t3.mkdir(parents=True)
            cli.mkdir(parents=True)
            line = "Language server listening on random port at {} for HTTP\n"
            files = [
                (t3 / "acp-server-1.log", 1000, 100),
                (cli / "cli-1.log", 3000, 300),
                (t3 / "acp-server-2.log", 2000, 200),
                (cli / "cli-2.log", 4000, 300),  # duplicate port
                (t3 / "unrelated.log", 5000, 999),  # wrong name: ignored
            ]
            for path, mtime, port in files:
                path.write_text(line.format(port))
                os.utime(path, (mtime, mtime))
            self.assertEqual(aq.candidate_ports(home), [300, 200, 100])

    def test_no_logs_means_no_ports(self):
        with tempfile.TemporaryDirectory() as tmp:
            self.assertEqual(aq.candidate_ports(Path(tmp)), [])


def _serve(handler_cls):
    server = ThreadingHTTPServer(("127.0.0.1", 0), handler_cls)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    return server


class FakeLanguageServer(BaseHTTPRequestHandler):
    def do_POST(self):  # noqa: N802
        self.rfile.read(int(self.headers.get("Content-Length", 0)))
        ok = self.path == aq.RPC_PATH
        body = json.dumps(SUMMARY if ok else {"code": "unimplemented"}).encode()
        self.send_response(200 if ok else 404)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *a):
        pass


class NotQuota(FakeLanguageServer):
    def do_POST(self):  # noqa: N802 — some other local service on a stale port
        self.rfile.read(int(self.headers.get("Content-Length", 0)))
        body = b'{"hello": "world"}'
        self.send_response(200)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)


class EndToEnd(unittest.TestCase):
    """The adapter's /quota endpoint, against fake language servers found via logs."""

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.home = Path(self.tmp.name)
        self.logdir = self.home / ".gemini/antigravity-cli/log"
        self.logdir.mkdir(parents=True)
        self.servers = []

    def tearDown(self):
        for s in self.servers:
            s.shutdown()
            s.server_close()
        self.tmp.cleanup()

    def _log_port(self, name, port, mtime):
        path = self.logdir / f"cli-{name}.log"
        path.write_text(f"Language server listening on random port at {port} for HTTP\n")
        os.utime(path, (mtime, mtime))

    def _adapter(self):
        handler = type("H", (aq.QuotaHandler,), {"home": self.home, "last_port": None})
        server = _serve(handler)
        self.servers.append(server)
        return f"http://127.0.0.1:{server.server_address[1]}"

    def _get(self, url):
        try:
            with urllib.request.urlopen(url, timeout=10) as r:
                return r.status, json.loads(r.read())
        except urllib.error.HTTPError as e:
            with e:
                return e.code, json.loads(e.read())

    def test_serves_t3_shape_skipping_dead_and_foreign_ports(self):
        live = _serve(FakeLanguageServer)
        foreign = _serve(NotQuota)
        self.servers += [live, foreign]
        dead = _serve(FakeLanguageServer)
        dead_port = dead.server_address[1]
        dead.shutdown()
        dead.server_close()
        now = time.time()
        self._log_port("dead", dead_port, now)  # newest, but nothing listens
        self._log_port("foreign", foreign.server_address[1], now - 10)
        self._log_port("live", live.server_address[1], now - 20)

        status, body = self._get(self._adapter() + "/quota")
        self.assertEqual(status, 200)
        self.assertEqual(body, aq.to_t3_quota(SUMMARY))

    def test_503_when_no_language_server_answers(self):
        status, body = self._get(self._adapter() + "/quota")
        self.assertEqual(status, 503)
        self.assertIn("error", body)

    def test_404_for_other_paths(self):
        status, _ = self._get(self._adapter() + "/nope")
        self.assertEqual(status, 404)


if __name__ == "__main__":
    unittest.main()
