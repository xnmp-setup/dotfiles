#!/bin/sh
# Contract tests for dot_local/bin/executable_rex-agy-hook,
# dot_config/rex/init.lua, and dot_gemini/config/hooks.json.
set -eu

script_dir=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)
repo_root=$(CDPATH='' cd -- "$script_dir/../.." && pwd)
hook="$script_dir/executable_rex-agy-hook"
init_lua="$repo_root/dot_config/rex/init.lua"
hooks_json="$repo_root/dot_gemini/config/hooks.json"

fail() {
  printf 'FAIL: %s\n' "$*" >&2
  exit 1
}

test_root=$(mktemp -d "${TMPDIR:-/tmp}/rex-agy-hook-test.XXXXXX")
cleanup() {
  case "$test_root" in
    */rex-agy-hook-test.*) rm -rf -- "$test_root" ;;
  esac
}
trap cleanup EXIT

uuid1="2502dccb-241f-44e5-afd5-0132f4eaaa99"
uuid2="aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee"
token="test-secret-osc7577-token-0123456789abcdef"

# Create a test Antigravity conversation_summaries.db.
test_db="$test_root/conversation_summaries.db"
python3 - "$test_db" "$uuid1" "$uuid2" << 'PY'
import sqlite3, sys
con = sqlite3.connect(sys.argv[1])
con.execute("CREATE TABLE conversation_summaries (conversation_id TEXT PRIMARY KEY, title TEXT NOT NULL DEFAULT '')")
con.execute("INSERT INTO conversation_summaries VALUES (?, ?)", (sys.argv[2], "Adding Antigravity to Rex Rune"))
con.execute("INSERT INTO conversation_summaries VALUES (?, ?)", (sys.argv[3], "Renamed\x1b[31m\x07\nTab Title"))
con.commit()
PY

# Fake rex binary for deterministic SessionStart tests.
mkdir -p "$test_root/fakebin"
cat > "$test_root/fakebin/rex" << 'EOF'
#!/bin/sh
if [ "$1" = "__internal" ] && [ "$2" = "session-start" ]; then
  in=$(cat)
  if [ -n "$in" ]; then
    echo "unexpected stdin: $in" >&2
    exit 1
  fi
  cat << 'TXT'
You're running in a Rex terminal.

```text
REX_BLOCK=block:test-1234
```

The rex skill (/rex) provides instructions and examples for Rex tasks.
TXT
  exit 0
fi
exit 1
EOF
chmod +x "$test_root/fakebin/rex"

# 1. Outside Rex: both modes emit {} and do not touch TTY.
tty_out="$test_root/tty1"
: > "$tty_out"
out=$(env -u REX_BLOCK -u OSC7577_TOKEN -u ANTIGRAVITY_CONVERSATION_ID \
  REX_AGY_HOOK_TTY="$tty_out" \
  REX_AGY_SUMMARIES_DB="$test_db" \
  sh "$hook" session-start << EOF
{"conversationId":"$uuid1","cwd":"/tmp/work"}
EOF
)
[ "$out" = "{}" ] || fail "outside rex session-start expected {}, got: $out"
[ ! -s "$tty_out" ] || fail "outside rex session-start wrote to tty"

out=$(env -u REX_BLOCK -u OSC7577_TOKEN -u ANTIGRAVITY_CONVERSATION_ID \
  REX_AGY_HOOK_TTY="$tty_out" \
  REX_AGY_SUMMARIES_DB="$test_db" \
  sh "$hook" sync << EOF
{"conversationId":"$uuid1","cwd":"/tmp/work"}
EOF
)
[ "$out" = "{}" ] || fail "outside rex sync expected {}, got: $out"
[ ! -s "$tty_out" ] || fail "outside rex sync wrote to tty"

# 2. SessionStart inside Rex: injects JSON context + emits signed OSC 7577 + OSC 0 title.
tty_out="$test_root/tty2"
: > "$tty_out"
out=$(PATH="$test_root/fakebin:$PATH" \
  XDG_RUNTIME_DIR="$test_root" \
  REX_BLOCK="block:test-1234" \
  OSC7577_TOKEN="$token" \
  REX_AGY_HOOK_TTY="$tty_out" \
  REX_AGY_HOOK_OWNER_PID="4242" \
  REX_AGY_HOOK_TIME="1795543200" \
  REX_AGY_SUMMARIES_DB="$test_db" \
  sh "$hook" session-start << EOF
{"conversationId":"$uuid1","cwd":"/home/chong/my project"}
EOF
)

OUT_JSON="$out" TTY_FILE="$tty_out" TOKEN="$token" UUID="$uuid1" python3 - << 'PY'
import base64, hashlib, json, os

data = json.loads(os.environ["OUT_JSON"])
steps = data.get("injectSteps")
assert isinstance(steps, list) and len(steps) == 1, f"bad injectSteps: {data}"
msg = steps[0]["systemMessage"]["systemMessage"]
assert "REX_BLOCK=block:test-1234" in msg, f"missing REX_BLOCK in {msg!r}"
assert "(/rex)" not in msg, f"stale (/rex) remained in {msg!r}"
assert "The rex skill provides" in msg, f"bad skill text in {msg!r}"

with open(os.environ["TTY_FILE"], "rb") as f:
    raw = f.read().decode("ascii")

# Must contain OSC 0 tab title (last write wins cleanly when overwriting a regular file;
# wait: write_tty uses `>`, so SessionStart emits OSC 7577 then OSC 0 — check below).
assert "\x1b]0;Adding Antigravity to Rex Rune\x07" in raw, f"missing OSC 0 title in {raw!r}"
PY

# Verify OSC 7577 alone when no title exists yet (brand-new conversation).
empty_db="$test_root/empty.db"
python3 - "$empty_db" << 'PY'
import sqlite3, sys
con = sqlite3.connect(sys.argv[1])
con.execute("CREATE TABLE conversation_summaries (conversation_id TEXT PRIMARY KEY, title TEXT NOT NULL DEFAULT '')")
con.commit()
PY

tty_out="$test_root/tty2b"
: > "$tty_out"
out=$(PATH="$test_root/fakebin:$PATH" \
  XDG_RUNTIME_DIR="$test_root" \
  REX_BLOCK="block:test-osc7577" \
  OSC7577_TOKEN="$token" \
  REX_AGY_HOOK_TTY="$tty_out" \
  REX_AGY_HOOK_OWNER_PID="4242" \
  REX_AGY_HOOK_TIME="1795543200" \
  REX_AGY_SUMMARIES_DB="$empty_db" \
  sh "$hook" session-start << EOF
{"conversationId":"$uuid1","cwd":"/home/chong/my project"}
EOF
)

TTY_FILE="$tty_out" TOKEN="$token" UUID="$uuid1" python3 - << 'PY'
import base64, hashlib, os

with open(os.environ["TTY_FILE"], "rb") as f:
    raw = f.read().decode("ascii")
assert raw.startswith("\x1b]7577;") and raw.endswith("\x1b\\"), f"bad OSC framing: {raw!r}"
inner = raw[len("\x1b]7577;"):-len("\x1b\\")]
body, mac_part = inner.rsplit(":mac=", 1)
expected_mac = hashlib.sha256(f"{body}:{os.environ['TOKEN']}".encode()).hexdigest()
assert mac_part == expected_mac, f"mac mismatch: {mac_part} != {expected_mac}"

fields = dict(item.split("=", 1) for item in body.split(":"))
assert fields["pid"] == "4242", f"bad pid: {fields}"
assert fields["time"] == "1795543200", f"bad time: {fields}"
assert base64.b64decode(fields["cwd"]).decode() == "/home/chong/my project", f"bad cwd: {fields}"
argv = [base64.b64decode(a).decode() for a in fields["argv"].split(",")]
assert argv == ["agy", "--conversation", os.environ["UUID"]], f"bad argv: {argv}"
PY

# 3. sync caching: same PPID + UUID + title hits both caches; renamed title or new UUID re-emits.
tty_out="$test_root/tty3"
: > "$tty_out"
printf '{"conversationId":"%s"}\n' "$uuid1" > "$test_root/in1.json"
printf '{"conversationId":"%s"}\n' "$uuid2" > "$test_root/in2.json"
XDG_RUNTIME_DIR="$test_root" \
  REX_BLOCK="block:cache-test-2" \
  OSC7577_TOKEN="$token" \
  REX_AGY_HOOK_TTY="$tty_out" \
  REX_AGY_HOOK_OWNER_PID="6666" \
  REX_AGY_HOOK_TIME="1795543202" \
  REX_AGY_SUMMARIES_DB="$test_db" \
  HOOK="$hook" IN1="$test_root/in1.json" IN2="$test_root/in2.json" \
  OUT="$test_root/out.json" TEST_DB="$test_db" UUID1="$uuid1" sh -eu << 'SUB'
"$HOOK" sync < "$IN1" > "$OUT"
[ "$(cat "$OUT")" = "{}" ]
grep -q 'Adding Antigravity to Rex Rune' "$REX_AGY_HOOK_TTY"

# Second call with same parent PID + same UUID + unchanged title must hit cache and write nothing.
: > "$REX_AGY_HOOK_TTY"
"$HOOK" sync < "$IN1" > "$OUT"
[ "$(cat "$OUT")" = "{}" ]
[ "$(wc -c < "$REX_AGY_HOOK_TTY")" -eq 0 ]

# Simulating /rename in conversation_summaries.db must emit the new title.
python3 - "$TEST_DB" "$UUID1" << 'PY'
import sqlite3, sys
con = sqlite3.connect(sys.argv[1])
con.execute("UPDATE conversation_summaries SET title = 'My Renamed Tab' WHERE conversation_id = ?", (sys.argv[2],))
con.commit()
PY
"$HOOK" sync < "$IN1" > "$OUT"
grep -q 'My Renamed Tab' "$REX_AGY_HOOK_TTY"

# Switching to uuid2 must emit a sanitized OSC 0 title (no raw ESC/BEL/LF inside title).
: > "$REX_AGY_HOOK_TTY"
"$HOOK" sync < "$IN2" > "$OUT"
python3 - "$REX_AGY_HOOK_TTY" << 'PY'
import sys
raw = open(sys.argv[1], "rb").read()
assert raw.startswith(b"\x1b]0;") and raw.endswith(b"\x07"), f"bad OSC 0 framing: {raw!r}"
inner = raw[4:-1]
assert not any(b < 0x20 or b == 0x7f for b in inner), f"control byte leaked in title: {inner!r}"
assert b"Renamed" in inner and b"Tab Title" in inner, f"unexpected title: {inner!r}"
PY
SUB

# 4. Payload where lastUserInput mentions "conversationId" before the real key.
tty_out="$test_root/tty4"
: > "$tty_out"
out=$(XDG_RUNTIME_DIR="$test_root" \
  REX_BLOCK="block:tricky-json" \
  OSC7577_TOKEN="$token" \
  REX_AGY_HOOK_TTY="$tty_out" \
  REX_AGY_HOOK_OWNER_PID="7777" \
  REX_AGY_HOOK_TIME="1795543203" \
  REX_AGY_SUMMARIES_DB="$empty_db" \
  sh "$hook" sync << EOF
{"lastUserInput":"why is \"conversationId\": \"not-a-uuid\"?","conversationId":"$uuid2","cwd":"/tmp"}
EOF
)
[ "$out" = "{}" ] || fail "tricky json expected {}, got: $out"
grep -q "$(printf '%s' "$uuid2" | base64 | tr -d '\r\n')" "$tty_out" \
  || fail "tricky json did not extract real conversationId"

# 5. hooks.json is valid JSON containing SessionStart, PreInvocation, and Stop.
python3 - "$hooks_json" << 'PY'
import json, sys
with open(sys.argv[1]) as f:
    doc = json.load(f)
assert "terminal-agent-status" in doc
assert "rex-integration" in doc
for ev in ("SessionStart", "PreInvocation", "Stop"):
    assert ev in doc["rex-integration"], f"missing {ev}"
PY

# 6. init.lua passes `rex config check` with zero warnings and registers `agy`.
if command -v rex >/dev/null 2>&1; then
  check_out=$(REX_CONFIG="$init_lua" rex config check 2>&1)
  printf '%s\n' "$check_out" | grep -q 'agy (' || fail "init.lua did not register agy rule: $check_out"
  if printf '%s\n' "$check_out" | grep -qi 'warning\|not in force'; then
    fail "init.lua produced warnings: $check_out"
  fi
fi

echo "rex-agy-hook: OK"
