#!/usr/bin/env bash
# Hermetic contract & unit tests for dot_local/bin/executable_hue using a local
# mock Hue Bridge CLIP API v2 server (no LAN or real bridge required).
set -euo pipefail

repo_root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
hue_bin="$repo_root/dot_local/bin/executable_hue"

python3 - "$hue_bin" <<'PY'
import http.server
import importlib.machinery
import importlib.util
import json
import os
import subprocess
import sys
import tempfile
import threading

hue_path = sys.argv[1]
loader = importlib.machinery.SourceFileLoader("hue_mod", hue_path)
spec = importlib.util.spec_from_loader(loader.name, loader)
hue = importlib.util.module_from_spec(spec)
loader.exec_module(hue)

# --- 1. Pure color math & gamut clamping tests ---
assert hue.parse_hex_rgb("#ff8800") == (255, 136, 0)
assert hue.parse_hex_rgb("0f8") == (0, 255, 136)
x0, y0 = hue.rgb_to_xy(0, 0, 0)
assert (x0, y0) == (0.3127, 0.329)

gamut_c = {
    "red": {"x": 0.6915, "y": 0.3083},
    "green": {"x": 0.17, "y": 0.7},
    "blue": {"x": 0.1532, "y": 0.0475},
}
# Pure blue lies outside Gamut C; ensure clamping brings it inside/onto triangle
bx, by = hue.rgb_to_xy(0, 0, 255, gamut_c)
assert 0.15 <= bx <= 0.16 and 0.04 <= by <= 0.07, (bx, by)
assert hue.kelvin_to_mirek(2000) == 500
assert hue.kelvin_to_mirek(6500) == 154
assert hue.kelvin_to_mirek(10000) == 153  # clamped to min
# LED saturation lift keeps greys neutral and deepens Blood Rose pastel pink
assert hue.saturate_for_led(128, 128, 128) == (128, 128, 128)
br = hue.saturate_for_led(0xE5, 0x83, 0xB5)
br_xy = hue.rgb_to_xy(*br, gamut_c)
assert 0.44 <= br_xy[0] <= 0.46 and 0.23 <= br_xy[1] <= 0.25, (br, br_xy)

# --- 2. Mock Hue Bridge HTTP server ---
STATE = {
    "link_pressed": False,
    "app_key": "test-app-key-12345678",
    "lights": [
        {
            "id": "light-play-1",
            "metadata": {"name": "Hue play 1", "archetype": "hue_play"},
            "on": {"on": False},
            "dimming": {"brightness": 50.0},
            "color": {"xy": {"x": 0.3127, "y": 0.329}, "gamut": gamut_c},
            "color_temperature": {
                "mirek": 370,
                "mirek_schema": {"mirek_minimum": 153, "mirek_maximum": 500},
            },
            "effects": {"status": "no_effect"},
        },
        {
            "id": "light-desk-2",
            "metadata": {"name": "Desk Lamp", "archetype": "table_shade"},
            "on": {"on": True},
            "dimming": {"brightness": 80.0},
            "color": {"xy": {"x": 0.4, "y": 0.4}, "gamut": gamut_c},
            "color_temperature": {
                "mirek": 250,
                "mirek_schema": {"mirek_minimum": 153, "mirek_maximum": 500},
            },
            "effects": {"status": "no_effect"},
        },
    ],
    "rooms": [
        {
            "id": "room-office",
            "metadata": {"name": "Office"},
            "services": [{"rid": "gl-office", "rtype": "grouped_light"}],
        }
    ],
    "zones": [],
    "grouped_lights": [
        {"id": "gl-office", "on": {"on": True}, "dimming": {"brightness": 70.0}}
    ],
    "scenes": [
        {
            "id": "scene-relax",
            "metadata": {"name": "Relax"},
            "group": {"rid": "room-office", "rtype": "room"},
        }
    ],
    "puts": [],
}


class Handler(http.server.BaseHTTPRequestHandler):
    def log_message(self, fmt, *args):
        pass

    def _send(self, code, payload):
        raw = json.dumps(payload).encode("utf-8")
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(raw)))
        self.end_headers()
        self.wfile.write(raw)

    def do_POST(self):
        length = int(self.headers.get("Content-Length", "0"))
        _ = json.loads(self.rfile.read(length) or b"{}")
        if self.path == "/api":
            if not STATE["link_pressed"]:
                self._send(200, [{"error": {"type": 101, "description": "link button not pressed"}}])
            else:
                self._send(200, [{"success": {"username": STATE["app_key"], "clientkey": "deadbeef"}}])
            return
        self._send(404, {"errors": [{"description": "not found"}]})

    def do_GET(self):
        if self.headers.get("hue-application-key") != STATE["app_key"]:
            self._send(403, {"errors": [{"description": "unauthorized"}]})
            return
        mapping = {
            "/clip/v2/resource/light": STATE["lights"],
            "/clip/v2/resource/room": STATE["rooms"],
            "/clip/v2/resource/zone": STATE["zones"],
            "/clip/v2/resource/grouped_light": STATE["grouped_lights"],
            "/clip/v2/resource/scene": STATE["scenes"],
        }
        if self.path in mapping:
            self._send(200, {"errors": [], "data": mapping[self.path]})
            return
        self._send(404, {"errors": [{"description": "not found"}]})

    def do_PUT(self):
        if self.headers.get("hue-application-key") != STATE["app_key"]:
            self._send(403, {"errors": [{"description": "unauthorized"}]})
            return
        length = int(self.headers.get("Content-Length", "0"))
        body = json.loads(self.rfile.read(length) or b"{}")
        STATE["puts"].append((self.path, body))
        # Apply on-state mutation for toggle test
        if self.path.startswith("/clip/v2/resource/light/"):
            lid = self.path.rsplit("/", 1)[-1]
            for lt in STATE["lights"]:
                if lt["id"] == lid and "on" in body:
                    lt["on"]["on"] = body["on"]["on"]
        self._send(200, {"errors": [], "data": [{"rid": self.path.rsplit("/", 1)[-1]}]})


server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Handler)
port = server.server_address[1]
thread = threading.Thread(target=server.serve_forever, daemon=True)
thread.start()

try:
    with tempfile.TemporaryDirectory() as tmp:
        cfg_path = os.path.join(tmp, "hue", "config.json")
        base_env = {
            **os.environ,
            "HUE_CONFIG": cfg_path,
            "HUE_BASE_URL": f"http://127.0.0.1:{port}",
        }
        base_env.pop("HUE_BRIDGE_IP", None)
        base_env.pop("HUE_APP_KEY", None)

        def run_cli(*argv, check=True):
            return subprocess.run(
                [sys.executable, hue_path, *argv],
                env=base_env,
                text=True,
                capture_output=True,
                check=check,
            )

        # Unpaired status fails with exit 2; unpaired theme exits 3 (quiet skip)
        res = run_cli("status", check=False)
        assert res.returncode == 2, res
        res = run_cli("theme", "a7c080", check=False)
        assert res.returncode == 3, res

        # Pair before link button fails with --no-wait
        res = run_cli("pair", "--no-wait", check=False)
        assert res.returncode == 1, res

        # Press link button and pair
        STATE["link_pressed"] = True
        res = run_cli("pair", "--no-wait", "--json")
        paired = json.loads(res.stdout)
        assert paired["paired"] is True
        assert (os.stat(cfg_path).st_mode & 0o777) == 0o600

        # Status JSON
        res = run_cli("status", "--json")
        st = json.loads(res.stdout)
        assert len(st["lights"]) == 2
        assert st["rooms"][0]["name"] == "Office"

        # Set default target to light bar, then turn on with hex color & brightness
        run_cli("config", "default", "play")
        res = run_cli("set", "--hex", "#FF5500", "--brightness", "60", "--transition", "400", "--json")
        upd = json.loads(res.stdout)["updated"][0]
        assert upd["id"] == "light-play-1"
        assert upd["applied"]["on"] == {"on": True}
        assert upd["applied"]["dimming"] == {"brightness": 60.0}
        assert upd["applied"]["dynamics"] == {"duration": 400}
        assert "xy" in upd["applied"]["color"]

        # Toggle default target (now ON -> should turn OFF)
        res = run_cli("toggle", "--json")
        tog = json.loads(res.stdout)["toggled"][0]
        assert tog["on"] is False

        # Named white preset (warm -> 2700K -> 370 mirek)
        res = run_cli("set", "Desk", "--color", "warm", "--json")
        upd = json.loads(res.stdout)["updated"][0]
        assert upd["id"] == "light-desk-2"
        assert upd["applied"]["color_temperature"]["mirek"] == 370

        # Room targeting
        res = run_cli("off", "Office", "--room", "--json")
        upd = json.loads(res.stdout)["updated"][0]
        assert upd["type"] == "grouped_light"
        assert upd["id"] == "gl-office"

        # Scene activation
        res = run_cli("scene", "Relax", "--room", "Office", "--json")
        rec = json.loads(res.stdout)["recalled"]
        assert rec["id"] == "scene-relax"

        # Colored flash (signaling)
        res = run_cli("flash", "play", "--color", "green", "--duration", "2000", "--json")
        fl = json.loads(res.stdout)["flashed"][0]
        assert fl["mode"] == "on_off_color"

        # --- 2b. `hue theme` light bar theming contract ---
        # Play bar is currently OFF (toggled off above); Desk Lamp is ON (not a light bar).
        # Dark mode turns Play bar ON with deepened Blood Rose colour at 25% brightness,
        # and does not touch Desk Lamp.
        STATE["puts"].clear()
        res = run_cli("theme", "#e583b5", "--mode", "dark", "--json")
        th = json.loads(res.stdout)
        assert [u["id"] for u in th["updated"]] == ["light-play-1"], th
        assert th["brightness"] == 25.0, th
        assert th["on"] is True
        assert len(STATE["puts"]) == 1
        put_path, put_body = STATE["puts"][0]
        assert put_path == "/clip/v2/resource/light/light-play-1"
        assert put_body["on"] == {"on": True}
        assert "color" in put_body
        assert put_body["dimming"] == {"brightness": 25.0}

        # --keep-brightness omits dimming
        STATE["puts"].clear()
        res = run_cli("theme", "#8839ef", "--keep-brightness", "--json")
        assert "dimming" not in STATE["puts"][0][1]

        # Human output prints updated light bar names cleanly
        res = run_cli("theme", "cba6f7")
        assert res.stdout.strip() == "Hue play 1", res.stdout

        # Light mode turns powered-on Play bar OFF (without needing hex_color),
        # and does not touch Desk Lamp.
        STATE["lights"][0]["on"]["on"] = True
        STATE["puts"].clear()
        res = run_cli("theme", "--mode", "light", "--json")
        th = json.loads(res.stdout)
        assert th["on"] is False
        assert len(STATE["puts"]) == 1
        assert STATE["puts"][0][0] == "/clip/v2/resource/light/light-play-1"
        assert STATE["puts"][0][1]["on"] == {"on": False}

        # Light mode when Play bar is already OFF is a clean exit 0 with no PUT.
        STATE["puts"].clear()
        res = run_cli("theme", "--mode", "light")
        assert res.stdout.strip() == "Hue play 1", res.stdout
        assert STATE["puts"] == [], STATE["puts"]

        # When bridge has NO light bars at all, `hue theme` exits 3 (quiet skip)
        saved_lights = list(STATE["lights"])
        STATE["lights"] = [saved_lights[1]]  # only Desk Lamp (table_shade)
        res = run_cli("theme", "a7c080", check=False)
        assert res.returncode == 3, (res.returncode, res.stdout, res.stderr)
        res = run_cli("theme", "--mode", "light", check=False)
        assert res.returncode == 3, (res.returncode, res.stdout, res.stderr)
        STATE["lights"] = saved_lights

        # Bad credentials (HTTP 403) exits 5 (NOT silenced as exit 3)
        res = run_cli("theme", "a7c080", "--key", "wrong-key", check=False)
        assert res.returncode == 5, (res.returncode, res.stdout, res.stderr)

        # --- 2c. `hue power` lifecycle + busctl monitor parser + Windows sync ---
        sample_busctl = [
            '‣ Type=signal  Endian=l  Flags=1  Version=1 Cookie=42',
            '  Sender=:1.5  Path=/org/freedesktop/login1  Interface=org.freedesktop.login1.Manager  Member=PrepareForSleep',
            '  MESSAGE "b" {',
            '          BOOLEAN true;',
            '  };',
            '‣ Type=signal  Endian=l  Flags=1  Version=1 Cookie=43',
            '  Sender=:1.5  Path=/org/freedesktop/login1  Interface=org.freedesktop.login1.Manager  Member=PrepareForSleep',
            '  MESSAGE "b" {',
            '          BOOLEAN false;',
            '  };',
            '{"type":"signal","member":"PrepareForShutdown","payload":{"type":"b","data":[true]}}',
        ]
        events = list(hue.parse_login1_monitor_lines(sample_busctl))
        assert events == [
            ("PrepareForSleep", True),
            ("PrepareForSleep", False),
            ("PrepareForShutdown", True),
        ], events

        state_dir = os.path.join(tmp, "state")
        os.makedirs(os.path.join(state_dir, "desktop-theme"), exist_ok=True)
        os.makedirs(os.path.join(state_dir, "hue-lighting"), exist_ok=True)
        base_env["XDG_STATE_HOME"] = state_dir

        # Dark desktop theme -> `hue power on` turns Play bar ON with deepened accent at 25%
        with open(os.path.join(state_dir, "desktop-theme", "current.json"), "w") as f:
            json.dump({"slug": "blood-rose", "mode": "dark"}, f)
        with open(os.path.join(state_dir, "hue-lighting", "colour"), "w") as f:
            f.write("e583b5\n")
        STATE["lights"][0]["on"]["on"] = False
        STATE["puts"].clear()
        res = run_cli("power", "on", "--json")
        pw_on = json.loads(res.stdout)
        assert pw_on["on"] is True and pw_on["brightness"] == 25.0
        assert STATE["puts"][0][1]["on"] == {"on": True}

        # `hue power off` turns Play bar OFF
        STATE["lights"][0]["on"]["on"] = True
        STATE["puts"].clear()
        res = run_cli("power", "off", "--json")
        assert json.loads(res.stdout)["on"] is False
        assert STATE["puts"][0][1]["on"] == {"on": False}

        # Light desktop theme -> `hue power on` keeps Play bar OFF
        with open(os.path.join(state_dir, "desktop-theme", "current.json"), "w") as f:
            json.dump({"slug": "catppuccin-latte", "mode": "light"}, f)
        STATE["lights"][0]["on"]["on"] = True
        STATE["puts"].clear()
        res = run_cli("power", "on", "--json")
        assert json.loads(res.stdout)["on"] is False
        assert STATE["puts"][0][1]["on"] == {"on": False}

        # `hue power sync-windows` writes self-contained state.json with precomputed xy & light IDs
        win_state = os.path.join(tmp, "win", "state.json")
        res = run_cli("power", "sync-windows", win_state, "--mode", "dark", "--hex", "e583b5", "--json")
        synced = json.loads(open(win_state).read())
        assert synced["mode"] == "dark"
        assert synced["brightness"] == 25.0
        assert len(synced["lights"]) == 1 and synced["lights"][0]["id"] == "light-play-1"
        assert 0.44 <= synced["lights"][0]["xy"]["x"] <= 0.46

        # --- 3. MCP stdio server contract test ---
        mcp_requests = [
            {"jsonrpc": "2.0", "id": 1, "method": "initialize", "params": {"protocolVersion": "2024-11-05"}},
            {"jsonrpc": "2.0", "method": "notifications/initialized"},
            {"jsonrpc": "2.0", "id": 2, "method": "tools/list", "params": {}},
            {"jsonrpc": "2.0", "id": 3, "method": "tools/call", "params": {"name": "hue_status", "arguments": {}}},
            {"jsonrpc": "2.0", "id": 4, "method": "tools/call", "params": {"name": "hue_set", "arguments": {"target": "play", "color": "cyan", "brightness": 45}}},
        ]
        proc = subprocess.run(
            [sys.executable, hue_path, "mcp"],
            input="\n".join(json.dumps(r) for r in mcp_requests) + "\n",
            env=base_env,
            text=True,
            capture_output=True,
            check=True,
        )
        responses = [json.loads(line) for line in proc.stdout.strip().splitlines()]
        assert len(responses) == 4, responses  # notification produces no response
        assert responses[0]["result"]["serverInfo"]["name"] == "hue"
        tool_names = [t["name"] for t in responses[1]["result"]["tools"]]
        assert {"hue_status", "hue_set", "hue_toggle", "hue_scene", "hue_flash"} <= set(tool_names)
        assert responses[2]["result"]["isError"] is False
        st_mcp = json.loads(responses[2]["result"]["content"][0]["text"])
        assert len(st_mcp["lights"]) == 2
        assert responses[3]["result"]["isError"] is False
        set_mcp = json.loads(responses[3]["result"]["content"][0]["text"])
        assert set_mcp["updated"][0]["applied"]["dimming"]["brightness"] == 45.0

finally:
    server.shutdown()

print("PASS: all hue CLI + MCP tests succeeded")
PY
