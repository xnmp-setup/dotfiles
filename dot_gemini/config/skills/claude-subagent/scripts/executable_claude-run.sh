#!/usr/bin/env bash
# Run a Claude Code CLI agent headlessly and print its final message.
#
# External dependency: the `claude` CLI (Claude Code), installed and
# authenticated separately (`claude auth login`). Not installed by this skill.
# If absent, exits 127 with a clear message. Live messaging (-S) and clean
# result extraction in one-shot mode use Python 3 (falls back to jq or raw
# transcript if python3 is unavailable in one-shot mode).
set -euo pipefail

usage() {
  cat <<'EOF'
Usage: claude-run.sh [options] <prompt>
       <prompt on stdin> | claude-run.sh [options]

Options:
  -m MODEL      model alias or full name, e.g. opus, sonnet, haiku, fable
                (default: claude's configured default)
  -e EFFORT     effort level: low | medium | high | xhigh | max
                (default: claude's configured default)
  -s MODE       permission/safety mode:
                  read-only    (default) plan mode, no file writes; Read/Glob/Grep
                               and read-only git inspection allowed
                  accept-edits acceptEdits mode (edits files without prompting)
                  auto         Claude Code auto-mode safety classifier
                  bypass       bypassPermissions (isolated environments only)
  -C DIR        working directory for the agent (default: $PWD)
  -r ID         resume an existing Claude session ID for a follow-up turn
  -N            do not persist the session to disk (--no-session-persistence)
  -w            allow live web tools (WebSearch, WebFetch); off by default
  -t SECONDS    hard wall-clock ceiling (default: 7200)
  -i SECONDS    idle timeout: kill when the transcript stops growing for this
                long (default: 1200)
  -f            full output: print the whole stream-json transcript instead of
                only the final message
  -l FILE       transcript log path (default: $TMPDIR/claude-run-<pid>.log).
                Written live so a backgrounded run can be tailed for progress.
  -S DIR        enable live mid-turn messages via bidirectional stream-json;
                creates a private 0700 control directory (must not exist).
                Requires Python 3. Send with: claude-send.py DIR "message"

Examples:
  claude-run.sh -e high "Review the current git diff for bugs."
  claude-run.sh -m opus -S /tmp/claude-rev-1 -C /repo "Audit src/auth/."
  claude-run.sh -r <session-id> "Now check the error paths too."
EOF
}

# An interactive shell may define `claude` as a function; we want the binary.
unset -f claude 2>/dev/null || true
# Avoid nested-session guards if invoked from a shell inheriting CLAUDECODE.
unset CLAUDECODE 2>/dev/null || true

resolve_claude() {
  local c
  c=$(command -v claude 2>/dev/null || true)
  [ -n "$c" ] && [ -x "$c" ] && { printf '%s\n' "$c"; return 0; }
  local cand
  for cand in \
    "$HOME"/.local/bin/claude \
    "$HOME"/.claude/local/claude \
    "$HOME"/.nvm/versions/node/*/bin/claude \
    "$HOME"/.npm-global/bin/claude \
    "$HOME"/.bun/bin/claude \
    /opt/homebrew/bin/claude \
    /usr/local/bin/claude; do
    [ -x "$cand" ] && { printf '%s\n' "$cand"; return 0; }
  done
  return 1
}

model=""
effort=""
sandbox="read-only"
workdir="$PWD"
resume_id=""
no_persist=0
web=0
timeout_s=7200
idle_s=1200
full=0
logfile=""
control=""

while getopts ":m:e:s:C:r:t:i:l:S:Nwfh" opt; do
  case "$opt" in
    m) model="$OPTARG" ;;
    e) effort="$OPTARG" ;;
    s) sandbox="$OPTARG" ;;
    C) workdir="$OPTARG" ;;
    r) resume_id="$OPTARG" ;;
    t) timeout_s="$OPTARG" ;;
    i) idle_s="$OPTARG" ;;
    l) logfile="$OPTARG" ;;
    S) control="$OPTARG" ;;
    N) no_persist=1 ;;
    w) web=1 ;;
    f) full=1 ;;
    h) usage; exit 0 ;;
    *) usage >&2; exit 2 ;;
  esac
done
shift $((OPTIND - 1))

case "$effort" in
  ""|low|medium|high|xhigh|max) ;;
  *)
    echo "error: invalid -e effort '$effort' (expected: low | medium | high | xhigh | max)" >&2
    exit 2
    ;;
esac

case "$sandbox" in
  read-only|accept-edits|auto|bypass) ;;
  *)
    echo "error: invalid -s mode '$sandbox' (expected: read-only | accept-edits | auto | bypass)" >&2
    exit 2
    ;;
esac

if [ ! -d "$workdir" ]; then
  echo "error: working directory does not exist: $workdir" >&2
  exit 2
fi

prompt="${*:-}"
if [ -z "$prompt" ]; then
  if [ -t 0 ]; then
    echo "error: no prompt given (as argument or on stdin)" >&2
    usage >&2
    exit 2
  fi
  prompt="$(cat)"
fi

claude_bin=$(resolve_claude) || {
  echo "error: claude CLI not found. Install Claude Code and authenticate with: claude auth login" >&2
  exit 127
}

last_msg=$(mktemp "${TMPDIR:-/tmp}/claude-last-XXXXXX")
trap 'rm -f "$last_msg"' EXIT

: "${logfile:=${TMPDIR:-/tmp}/claude-run-$$.log}"
: >"$logfile"
echo "claude transcript: $logfile" >&2

# Portable process-tree teardown (pgrep -P works on Linux and macOS; falls back
# to signaling the direct child PID if pgrep is unavailable).
descendants() {
  local child
  command -v pgrep >/dev/null 2>&1 || return 0
  for child in $(pgrep -P "$1" 2>/dev/null || true); do
    descendants "$child"
    echo "$child"
  done
}
kill_tree() {
  local pids
  pids="$(descendants "$claude_pid") $claude_pid"
  kill -TERM $pids 2>/dev/null || true
  for _ in 1 2 3 4 5 6; do kill -0 "$claude_pid" 2>/dev/null || break; sleep 5; done
  kill -KILL $pids 2>/dev/null || true
}

if [ -n "$control" ]; then
  command -v python3 >/dev/null 2>&1 || {
    echo "error: live messages (-S) require Python 3" >&2
    exit 127
  }
  script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
  live_args=(
    --claude "$claude_bin"
    --control "$control"
    --output "$last_msg"
    --workdir "$workdir"
    --sandbox "$sandbox"
  )
  [ -n "$model" ] && live_args+=(--model "$model")
  [ -n "$effort" ] && live_args+=(--effort "$effort")
  [ -n "$resume_id" ] && live_args+=(--resume "$resume_id")
  [ "$web" -eq 1 ] && live_args+=(--web)
  [ "$no_persist" -eq 1 ] && live_args+=(--no-persist)
  echo "claude control: $control" >&2
  python3 "$script_dir/claude-live.py" "${live_args[@]}" -- "$prompt" </dev/null >"$logfile" 2>&1 &
else
  args=(-p --output-format stream-json --verbose --permission-prompts none)
  allowed=""
  disallowed=""
  case "$sandbox" in
    read-only)
      args+=(--permission-mode plan)
      disallowed="Edit,Write,NotebookEdit"
      allowed="Read,Glob,Grep,Bash(git status:*),Bash(git diff:*),Bash(git log:*),Bash(git show:*)"
      ;;
    accept-edits)
      args+=(--permission-mode acceptEdits)
      ;;
    auto)
      args+=(--permission-mode auto)
      ;;
    bypass)
      args+=(--permission-mode bypassPermissions)
      ;;
  esac
  if [ "$web" -eq 1 ]; then
    allowed="${allowed:+$allowed,}WebSearch,WebFetch"
  else
    disallowed="${disallowed:+$disallowed,}WebSearch,WebFetch"
  fi
  [ -n "$allowed" ] && args+=(--allowedTools "$allowed")
  [ -n "$disallowed" ] && args+=(--disallowedTools "$disallowed")
  [ -n "$model" ] && args+=(--model "$model")
  [ -n "$effort" ] && args+=(--effort "$effort")
  [ -n "$resume_id" ] && args+=(--resume "$resume_id")
  [ "$no_persist" -eq 1 ] && args+=(--no-session-persistence)

  (
    cd -- "$workdir"
    exec "$claude_bin" "${args[@]}" -- "$prompt"
  ) </dev/null >"$logfile" 2>&1 &
fi
claude_pid=$!

started=$SECONDS
last_growth=$SECONDS
last_size=0
reason=""
while kill -0 "$claude_pid" 2>/dev/null; do
  sleep 5
  size=$(wc -c <"$logfile" 2>/dev/null | tr -d ' ')
  if [ "${size:-0}" != "$last_size" ]; then
    last_size=${size:-0}
    last_growth=$SECONDS
  fi
  if [ $((SECONDS - started)) -ge "$timeout_s" ]; then
    reason="hit the ${timeout_s}s hard ceiling"
  elif [ $((SECONDS - last_growth)) -ge "$idle_s" ]; then
    reason="was idle (no transcript output) for ${idle_s}s"
  fi
  if [ -n "$reason" ]; then
    kill_tree
    break
  fi
done

status=0
wait "$claude_pid" || status=$?

if [ -n "$reason" ]; then
  echo "error: claude $reason" >&2
  tail -n 40 "$logfile" >&2
  exit 124
fi

# In one-shot mode, extract final result text and session_id from the NDJSON log.
session_id=""
if [ -z "$control" ] && command -v python3 >/dev/null 2>&1; then
  session_id=$(python3 - "$logfile" "$last_msg" <<'PY'
import json, sys
log_path, out_path = sys.argv[1], sys.argv[2]
sid = ""
final = None
is_err = False
with open(log_path, "r", encoding="utf-8", errors="replace") as fh:
    for line in fh:
        line = line.strip()
        if not line:
            continue
        try:
            ev = json.loads(line)
        except ValueError:
            continue
        if isinstance(ev, dict):
            if ev.get("session_id"):
                sid = ev["session_id"]
            if ev.get("type") == "result":
                final = ev.get("result") or ""
                is_err = bool(ev.get("is_error"))
if final is not None:
    with open(out_path, "w", encoding="utf-8") as out:
        out.write(final + "\n")
print(sid)
if is_err:
    sys.exit(3)
PY
  ) || {
    py_rc=$?
    if [ "$py_rc" -eq 3 ] && [ "$status" -eq 0 ]; then
      status=1
    fi
  }
elif [ -n "$control" ] && [ -f "$control/session.json" ] && command -v python3 >/dev/null 2>&1; then
  session_id=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get("sessionId") or "")' "$control/session.json" 2>/dev/null || true)
fi

[ -n "$session_id" ] && echo "claude session_id: $session_id" >&2

if [ "$full" -eq 1 ]; then
  cat "$logfile"
elif [ -s "$last_msg" ]; then
  cat "$last_msg"
else
  # No final message captured — surface the transcript so the failure is visible.
  cat "$logfile"
fi

exit "$status"
