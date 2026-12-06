// Mirror Pi agent lifecycle state into the terminal tab bar (Ghostty / WezTerm)
// via ~/.local/bin/wezterm-agent-status. Degrades silently when the helper is
// absent or when running in an unmanaged terminal.

import { execFile, execFileSync } from "node:child_process";
import { homedir } from "node:os";
import { join } from "node:path";

const STATUS_BIN = join(homedir(), ".local", "bin", "wezterm-agent-status");

function publish(status, { sync = false } = {}) {
  const args = [status, "pi"];
  if (sync) {
    try {
      execFileSync(STATUS_BIN, args, {
        input: "{}",
        stdio: ["pipe", "ignore", "ignore"],
        timeout: 500,
      });
    } catch {
      // Missing helper, unsupported platform, or timeout — never disturb Pi.
    }
    return;
  }

  try {
    const child = execFile(
      STATUS_BIN,
      args,
      { timeout: 2000, stdio: ["pipe", "ignore", "ignore"] },
      () => {},
    );
    child.on("error", () => {});
    if (child.stdin) {
      child.stdin.on("error", () => {});
      child.stdin.end("{}");
    }
  } catch {
    // Missing helper or unsupported platform — degrade silently.
  }
}

export default function (pi) {
  pi.on("session_start", async () => {
    publish("done");
  });

  pi.on("agent_start", async () => {
    publish("working");
  });

  pi.on("agent_end", async (event) => {
    publish(event?.willRetry ? "working" : "done");
  });

  pi.on("session_shutdown", async () => {
    publish("done", { sync: true });
  });
}
