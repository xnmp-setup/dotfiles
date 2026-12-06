#!/usr/bin/env -S uv run --script
"""Behavioral tests for the WezTerm agent lifecycle hook.

The hook itself stays with the WezTerm configuration; the status bar (now a
separate repository) only reads the runtime state files it writes.
"""

from __future__ import annotations

import os
import subprocess
import tempfile
import unittest
from pathlib import Path


class AgentHookStateTest(unittest.TestCase):
    def test_wezterm_hook_publishes_namespaced_state_atomically(self) -> None:
        script = Path(__file__).parents[1] / "dot_local/bin/executable_wezterm-agent-status"
        with tempfile.TemporaryDirectory() as directory:
            environment = dict(os.environ)
            environment.pop("CLAUDECODE", None)
            environment.pop("CLAUDE_PID", None)
            environment.update(
                {
                    "TERM_PROGRAM": "WezTerm",
                    "WEZTERM_PANE": "7",
                    "WEZTERM_UNIX_SOCKET": "/run/user/1000/wezterm/gui-sock-42",
                    "WEZTERM_EXECUTABLE": "/bin/false-gui",
                    "XDG_RUNTIME_DIR": directory,
                }
            )
            path = Path(directory) / "wezterm-agent-state.gui-sock-42.7.codex"
            for state in ("working", "attention", "done"):
                completed = subprocess.run(
                    ["/bin/sh", str(script), state],
                    input="{}",
                    text=True,
                    capture_output=True,
                    check=False,
                    env=environment,
                    timeout=5,
                )
                self.assertEqual(completed.returncode, 0, completed.stderr)
                self.assertEqual(path.read_text(), state + "\n")
                self.assertEqual(path.stat().st_mode & 0o777, 0o600)

    def test_explicit_agent_kind_agy_and_pi_in_ghostty_and_wezterm(self) -> None:
        script = Path(__file__).parents[1] / "dot_local/bin/executable_wezterm-agent-status"
        with tempfile.TemporaryDirectory() as directory:
            # Ghostty state dir for agy: writes status, agent-kind, session-id,
            # and emits valid JSON {} on stdout for Antigravity's hook contract.
            ghostty_dir = Path(directory) / "ghostty"
            ghostty_dir.mkdir()
            env_ghostty = dict(os.environ)
            env_ghostty.pop("CLAUDECODE", None)
            env_ghostty.pop("CLAUDE_PID", None)
            env_ghostty.update(
                {
                    "TERM_PROGRAM": "ghostty",
                    "GHOSTTY_AGENT_STATE_DIR": str(ghostty_dir),
                }
            )
            completed = subprocess.run(
                ["/bin/sh", str(script), "working", "agy"],
                input='{"conversationId":"conv-123","transcriptPath":"/tmp/t.jsonl"}',
                text=True,
                capture_output=True,
                check=False,
                env=env_ghostty,
                timeout=5,
            )
            self.assertEqual(completed.returncode, 0, completed.stderr)
            self.assertEqual(completed.stdout.strip(), "{}")
            self.assertEqual((ghostty_dir / "status").read_text(), "working\n")
            self.assertEqual((ghostty_dir / "agent-kind").read_text(), "agy\n")
            self.assertEqual((ghostty_dir / "session-id").read_text(), "conv-123\n")
            self.assertEqual((ghostty_dir / "transcript-path").read_text(), "/tmp/t.jsonl\n")

            # Outside Ghostty/WezTerm, agy must still emit {} on stdout.
            env_other = dict(os.environ)
            env_other["TERM_PROGRAM"] = "vscode"
            completed_other = subprocess.run(
                ["/bin/sh", str(script), "done", "agy"],
                input="{}",
                text=True,
                capture_output=True,
                check=False,
                env=env_other,
                timeout=5,
            )
            self.assertEqual(completed_other.returncode, 0, completed_other.stderr)
            self.assertEqual(completed_other.stdout.strip(), "{}")

            # WezTerm state cache for pi.
            env_wez = dict(os.environ)
            env_wez.pop("CLAUDECODE", None)
            env_wez.pop("CLAUDE_PID", None)
            env_wez.update(
                {
                    "TERM_PROGRAM": "WezTerm",
                    "WEZTERM_PANE": "9",
                    "WEZTERM_UNIX_SOCKET": "/run/user/1000/wezterm/gui-sock-42",
                    "WEZTERM_EXECUTABLE": "/bin/false-gui",
                    "XDG_RUNTIME_DIR": directory,
                }
            )
            pi_path = Path(directory) / "wezterm-agent-state.gui-sock-42.9.pi"
            completed_pi = subprocess.run(
                ["/bin/sh", str(script), "working", "pi"],
                input="{}",
                text=True,
                capture_output=True,
                check=False,
                env=env_wez,
                timeout=5,
            )
            self.assertEqual(completed_pi.returncode, 0, completed_pi.stderr)
            self.assertEqual(completed_pi.stdout, "")
            self.assertEqual(pi_path.read_text(), "working\n")


if __name__ == "__main__":
    unittest.main()
