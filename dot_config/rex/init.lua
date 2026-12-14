-- Rex server configuration (~/.config/rex/init.lua).
-- Depends on the `rex` binary (ignored on machines without Rex).
--
-- Program Resume trust rule for Antigravity CLI (`agy`).
-- Rex ships built-in trust rules for claude, codex, copilot, crush, gemini,
-- opencode, pi, and vibe, but not agy. Paired with the OSC 7577 report emitted
-- by ~/.local/bin/rex-agy-hook, this lets Rex automatically restore interactive
-- `agy` conversations across Rex server restarts and reboots.
--
-- Non-interactive print-mode flags (-p/--print/--prompt/--output-format/...)
-- and subcommands (except) are intentionally omitted so one-shot invocations
-- are never re-run on restart.
rex.set("resume.trust.agy", {
  command = { "agy", "--conversation", rex.match.uuid },
  except = {
    "acp",
    "agent",
    "agents",
    "changelog",
    "help",
    "install",
    "mcp",
    "mic-serve",
    "models",
    "plugin",
    "plugins",
    "remote-control",
    "update",
  },
  flags = {
    -- Persistent interactive session flags: keep across restarts.
    ["--add-dir"] = { action = "keep", values = 1 },
    ["--agent"] = { action = "keep", values = 1 },
    ["--dangerously-skip-permissions"] = "keep",
    ["--effort"] = { action = "keep", values = 1 },
    ["--log-file"] = { action = "keep", values = 1 },
    ["--mode"] = { action = "keep", values = 1 },
    ["--model"] = { action = "keep", values = 1 },
    ["--project"] = { action = "keep", values = 1 },
    ["--remote-agent"] = "keep",
    ["--remote-control"] = "keep",
    ["--sandbox"] = "keep",
    ["--settings"] = { action = "keep", values = 1 },
    -- Session-selection / initial-prompt flags: drop so `--conversation <uuid>`
    -- resumes the active conversation cleanly without re-sending initial input.
    ["-c"] = "drop",
    ["--continue"] = "drop",
    ["--conversation"] = { action = "drop", values = 1 },
    ["--new-project"] = "drop",
    ["-i"] = { action = "drop", values = 1 },
    ["--prompt-interactive"] = { action = "drop", values = 1 },
  },
})
