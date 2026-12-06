#!/usr/bin/env python3
"""Drive a Claude Code headless stream-json session with authenticated loopback live messages.

Uses only Python's standard library on Linux, macOS, and WSL. Claude Code CLI is an
external, authenticated dependency. The shell wrapper owns timeout enforcement.
"""
import argparse
import asyncio
import contextlib
import json
import os
from pathlib import Path
import secrets
import signal
import sys

MESSAGE_LIMIT = 1024 * 1024


def build_claude_command(args):
    cmd = [
        args.claude,
        "-p",
        "--input-format", "stream-json",
        "--output-format", "stream-json",
        "--verbose",
        "--replay-user-messages",
        "--permission-prompts", "none",
    ]
    disallowed = []
    allowed = []

    if args.sandbox == "read-only":
        cmd += ["--permission-mode", "plan"]
        disallowed += ["Edit", "Write", "NotebookEdit"]
        allowed += [
            "Read", "Glob", "Grep",
            "Bash(git status:*)", "Bash(git diff:*)",
            "Bash(git log:*)", "Bash(git show:*)",
        ]
    elif args.sandbox == "accept-edits":
        cmd += ["--permission-mode", "acceptEdits"]
    elif args.sandbox == "auto":
        cmd += ["--permission-mode", "auto"]
    elif args.sandbox == "bypass":
        cmd += ["--permission-mode", "bypassPermissions"]
    else:
        raise ValueError(f"Unsupported sandbox mode: {args.sandbox}")

    if args.web:
        allowed += ["WebSearch", "WebFetch"]
    else:
        disallowed += ["WebSearch", "WebFetch"]

    if allowed:
        cmd += ["--allowedTools", ",".join(allowed)]
    if disallowed:
        cmd += ["--disallowedTools", ",".join(disallowed)]
    if args.model:
        cmd += ["--model", args.model]
    if args.effort:
        cmd += ["--effort", args.effort]
    if args.resume:
        cmd += ["--resume", args.resume]
    if args.no_persist:
        cmd += ["--no-session-persistence"]
    return cmd


class LiveRun:
    def __init__(self, args):
        self.args = args
        self.process = None
        self.port = None
        self.session_id = None
        self.model = None
        self.final = ""
        self.is_error = False
        self.result_subtype = ""
        self.sent_count = 0
        self.replayed_count = 0
        self.accepting = False
        self.send_lock = asyncio.Lock()
        self.token = secrets.token_hex(32)
        loop = asyncio.get_running_loop()
        self.ready = loop.create_future()
        self.finished = loop.create_future()

    def write(self, value):
        self.process.stdin.write((json.dumps(value) + "\n").encode("utf-8"))

    async def readline(self):
        # Stream events can exceed any fixed buffer (e.g. a tool reading a large
        # file), so accumulate past the stream limit instead of failing.
        line = bytearray()
        while True:
            try:
                line += await self.process.stdout.readuntil(b"\n")
                return bytes(line)
            except asyncio.LimitOverrunError as error:
                line += await self.process.stdout.readexactly(error.consumed)
            except asyncio.IncompleteReadError as error:
                return bytes(line + error.partial)

    def _fail_futures(self, error):
        if not self.ready.done():
            self.ready.set_exception(error)
        if not self.finished.done():
            self.finished.set_exception(error)

    async def read(self):
        try:
            while True:
                raw = await self.readline()
                if not raw:
                    if not self.finished.done():
                        raise RuntimeError("Claude exited before completing the turn")
                    return
                text = raw.decode("utf-8", errors="replace").rstrip("\r\n")
                if not text:
                    continue
                print(text, flush=True)
                try:
                    event = json.loads(text)
                except ValueError:
                    continue
                if not isinstance(event, dict):
                    continue

                ev_type = event.get("type")
                subtype = event.get("subtype")

                if event.get("session_id") and not self.session_id:
                    self.session_id = event["session_id"]

                if ev_type == "system" and subtype == "init":
                    self.session_id = event.get("session_id") or self.session_id
                    self.model = event.get("model") or self.model
                    if not self.ready.done():
                        self.ready.set_result(event)
                    elif self.accepting:
                        self.persist("active")
                elif ev_type == "user" and event.get("isReplay") is True:
                    self.replayed_count += 1
                elif ev_type == "result":
                    self.session_id = event.get("session_id") or self.session_id
                    self.final = event.get("result") or ""
                    self.is_error = bool(event.get("is_error"))
                    self.result_subtype = subtype or ""
                    if not self.ready.done():
                        self.ready.set_result(event)
                    if self.is_error or self.replayed_count >= self.sent_count:
                        self.accepting = False
                        if not self.finished.done():
                            self.finished.set_result(event)
        except (OSError, RuntimeError) as error:
            self.accepting = False
            self._fail_futures(error)

    def persist(self, status):
        data = {
            "status": status,
            "port": self.port,
            "token": self.token,
            "sessionId": self.session_id,
            "model": self.model,
        }
        temporary = self.args.control / "session.tmp"
        with temporary.open("w", encoding="utf-8") as stream:
            json.dump(data, stream)
        temporary.replace(self.args.control / "session.json")

    async def receive(self, reader, writer):
        try:
            raw = await asyncio.wait_for(reader.readline(), 5)
            request = json.loads(raw)
            token = request.get("token") if isinstance(request, dict) else None
            if not isinstance(token, str) or not secrets.compare_digest(token.encode(), self.token.encode()):
                raise ValueError("Invalid control token")
            message = request.get("message")
            if not isinstance(message, str) or not message.strip():
                raise ValueError("Message must not be empty")
            async with self.send_lock:
                if not self.accepting or self.finished.done() or self.process.returncode is not None:
                    raise RuntimeError("No active turn; live messages require a running -S session")
                self.write({"type": "user", "message": {"role": "user", "content": message}})
                self.sent_count += 1
                await asyncio.wait_for(self.process.stdin.drain(), 30)
                idx = self.sent_count
            reply = {"accepted": True, "sessionId": self.session_id, "messageIndex": idx}
        except (OSError, ValueError, RuntimeError, asyncio.TimeoutError) as error:
            reply = {"error": str(error) or "Timed out; delivery is unknown. Do not automatically resend."}
        try:
            writer.write((json.dumps(reply) + "\n").encode("utf-8"))
            await writer.drain()
        finally:
            writer.close()
            await writer.wait_closed()

    async def run(self):
        # Refuse reuse, including symlinks. The token stays inside this directory.
        self.args.control.mkdir(mode=0o700)
        self.persist("starting")

        command = build_claude_command(self.args)
        env = os.environ.copy()
        env.pop("CLAUDECODE", None)

        self.process = await asyncio.create_subprocess_exec(
            *command,
            cwd=str(Path(self.args.workdir).resolve()),
            env=env,
            stdin=asyncio.subprocess.PIPE,
            stdout=asyncio.subprocess.PIPE,
            stderr=asyncio.subprocess.STDOUT,
            limit=16 * MESSAGE_LIMIT,
            # Its own session: signals from sub-processes must not reach this driver.
            start_new_session=True,
        )
        reader = asyncio.create_task(self.read())
        server = None
        status = "failed"
        try:
            self.write({"type": "user", "message": {"role": "user", "content": self.args.prompt}})
            self.sent_count += 1
            await self.process.stdin.drain()

            server = await asyncio.start_server(self.receive, "127.0.0.1", 0, limit=MESSAGE_LIMIT)
            self.port = server.sockets[0].getsockname()[1]
            self.accepting = True

            # Wait for init (or early result/error) so sessionId/model are populated
            await asyncio.wait_for(asyncio.shield(self.ready), 60)
            if not self.finished.done():
                self.persist("active")

            await self.finished
            if self.is_error:
                raise RuntimeError(self.final or f"Claude turn failed ({self.result_subtype or 'error'})")
            status = "completed"
            Path(self.args.output).write_text(self.final + "\n", encoding="utf-8")
        finally:
            self.accepting = False
            if server:
                server.close()
                await server.wait_closed()
            self.persist(status)
            if self.process is not None:
                if self.process.stdin and not self.process.stdin.is_closing():
                    with contextlib.suppress(OSError):
                        self.process.stdin.close()
                if self.process.returncode is None:
                    try:
                        await asyncio.wait_for(self.process.wait(), 10)
                    except asyncio.TimeoutError:
                        self.process.terminate()
                        try:
                            await asyncio.wait_for(self.process.wait(), 5)
                        except asyncio.TimeoutError:
                            self.process.kill()
                            await self.process.wait()
            reader.cancel()
            with contextlib.suppress(asyncio.CancelledError):
                await reader
            if self.finished.done() and not self.finished.cancelled():
                self.finished.exception()


async def main(args):
    task = asyncio.current_task()
    loop = asyncio.get_running_loop()

    def stop(sig):
        print(f"claude-live: received {signal.Signals(sig).name}", file=sys.stderr, flush=True)
        task.cancel()

    for sig in (signal.SIGTERM, signal.SIGINT):
        loop.add_signal_handler(sig, stop, sig)
    await LiveRun(args).run()


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--claude", required=True)
    parser.add_argument("--control", type=Path, required=True)
    parser.add_argument("--output", required=True)
    parser.add_argument("--workdir", required=True)
    parser.add_argument("--sandbox", required=True)
    parser.add_argument("--model")
    parser.add_argument("--effort")
    parser.add_argument("--resume")
    parser.add_argument("--web", action="store_true")
    parser.add_argument("--no-persist", action="store_true")
    parser.add_argument("prompt")
    try:
        asyncio.run(main(parser.parse_args()))
    except (OSError, ValueError, RuntimeError, asyncio.TimeoutError, asyncio.CancelledError) as error:
        parser.exit(1, f"claude-live: {type(error).__name__}: {error or 'cancelled'}\n")
