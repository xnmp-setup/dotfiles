---
name: claude-subagent
description: >-
  Delegate a task to the local Claude Code CLI as a headless subagent with
  optional live mid-turn steering messages and session resumption. Use when the
  user asks to run a Claude Code subagent, wants a second opinion or adversarial
  review from Claude, wants a model only available via the local Claude CLI, or
  wants to steer a running headless Claude session.
---

# Claude Code Subagent

Runs the local `claude` CLI (`claude -p`) as a headless subagent and returns its
final answer. Uses Claude CLI's configured default model unless overridden with
`-m` (any alias or model ID your local Claude account offers), supports live
mid-turn messages via `-S DIR`, and supports post-completion follow-up turns via
`-r SESSION_ID`.

## Usage

```bash
~/.gemini/config/skills/claude-subagent/scripts/claude-run.sh [options] "<prompt>"
```

Options:

- `-m MODEL` — model alias or full name (e.g. `opus`, `sonnet`, `haiku`,
  `fable`, or a full model ID). Omit to use Claude's configured default.
- `-e EFFORT` — effort level: `low` | `medium` | `high` | `xhigh` | `max`.
  Omit for Claude's default. Use `high`/`xhigh` for hard reviews or debugging,
  `low` for quick mechanical checks.
- `-s MODE` — permission/safety mode:
  - `read-only` (default): `plan` mode; disallows `Edit`/`Write`/`NotebookEdit`
    and permits `Read`, `Glob`, `Grep`, and read-only `git` inspection.
  - `accept-edits`: edits files in the workspace without prompting.
  - `auto`: Claude Code's auto-mode safety classifier.
  - `bypass`: `bypassPermissions` — never use unless the user explicitly asks in
    an isolated environment.
- `-C DIR` — working directory (default `$PWD`). Pass the repo root explicitly
  when it matters.
- `-r ID` — resume a completed Claude session by `session_id` (printed to stderr
  as `claude session_id: ...`) for a follow-up turn.
- `-N` — disable session persistence (`--no-session-persistence`).
- `-w` — allow `WebSearch` and `WebFetch` (disabled by default).
- `-t SECONDS` — hard wall-clock ceiling (default `7200`).
- `-i SECONDS` — idle timeout when the transcript stops growing (default `1200`).
- `-l FILE` — transcript log path (default `${TMPDIR:-/tmp}/claude-run-<pid>.log`).
- `-f` — print the full `stream-json` transcript instead of only the final answer.
- `-S DIR` — enable live mid-turn messages using bidirectional `stream-json`.
  Creates a private `0700` control directory; use a fresh path per run. Requires
  Python 3.

Long prompts: write the prompt to a file and pipe it in —
`claude-run.sh -C /repo < prompt.md` — instead of fighting shell quoting.

## Running It from Antigravity

- **Run outside the terminal sandbox (`BypassSandbox: true`)**: Claude Code's
  binary, auth credentials, and session files live outside the workspace and
  require network access. (Keep any preparation steps separate and sandboxed.)
- **Background non-trivial runs** (`WaitMsBeforeAsync: 500`, with
  `NotificationTimeoutSeconds` set) so you are woken up automatically when the
  run finishes.
- **Watch progress via the transcript log**, not stdout. The wrapper writes
  `stream-json` events live to the log and prints only the final message on exit:
  ```bash
  tail -n 20 "$(ls -t "${TMPDIR:-/tmp}"/claude-run-*.log | head -1)"
  ```

## Sending Messages While It Runs

Start the run in the background with `-S DIR` (using a fresh path under `/tmp`):

```bash
~/.gemini/config/skills/claude-subagent/scripts/claude-run.sh \
  -e high -S /tmp/claude-review-1 -C /path/to/repo \
  "Review the current diff for correctness bugs."
```

Wait until `/tmp/claude-review-1/session.json` reports `"status": "active"`, then
send a steering message from another command:

```bash
~/.gemini/config/skills/claude-subagent/scripts/claude-send.py \
  /tmp/claude-review-1 "Also check how cancellation interacts with retries."
# Or pipe a longer follow-up:
~/.gemini/config/skills/claude-subagent/scripts/claude-send.py \
  /tmp/claude-review-1 < followup.md
```

Notes on live messaging:

- `claude-send.py` talks over `127.0.0.1` using the random auth token in
  `DIR/session.json` (needs `BypassSandbox: true` to reach loopback + control dir).
- A successful call returns `{"accepted": true, "sessionId": "...", "messageIndex": N}`.
  Claude injects the message into the active turn between steps (confirmed by a
  `"type":"user","isReplay":true` event in the transcript) or processes it as an
  immediate follow-up turn if sent right as the current turn finishes.
- When Claude completes its work, the wrapper closes `stdin` cleanly so the
  background task exits and notifies you with the final answer.
- Once ended, live sends are rejected — use `-r <sessionId>` to continue the
  conversation in a new run instead.
- Do not share `DIR/session.json`; it contains the loopback auth token.

## Choosing the Mode

Default to `-s read-only` for code review, analysis, architecture questions, and
second opinions. Use `-s accept-edits` or `-s auto` only when the user wants
Claude to modify files, and mention that before running.

## Prompting & Reporting Back

- Claude starts with none of this conversation's context: name the exact files,
  goal, constraints ("do not modify files"), and expected output shape.
- For adversarial reviews, describe the change neutrally without handing over
  your own conclusions.
- Treat Claude's output as a subagent report, not ground truth: summarize clearly
  that it came from Claude Code (noting the model) and verify key claims before
  acting on them.

## Requirements

Requires the `claude` CLI installed and authenticated (`claude auth login`). The
wrapper exits `127` with an install hint if `claude` is missing. Live messaging
(`-S`) requires Python 3.
