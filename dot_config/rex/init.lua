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

-- Plain PageUp/PageDown scroll Rex's scrollback half a screen while a shell or
-- Codex owns the pane, like the Ghostty/Hyprland routing; other foreground
-- programs receive the key. Policy lives in page_scroll.lua (tested offline by
-- page_scroll_test.lua).
local page_scroll = require("page_scroll")
local terminal = "com.superlogical.terminal"

local function read_file(path)
  local f = io.open(path, "r")
  if f == nil then return nil end
  local text = f:read("*a")
  f:close()
  return text
end

-- Rex sees a pty proxy such as lig as the foreground program for the pane's
-- whole life. Ask the kernel which process group owns the proxy's inner pty:
-- the tpgid of the proxy's first child (the shell). Needs Linux /proc; where
-- it is missing (macOS) the proxy's name stands, and the key passes through.
local function inner_foreground(pid)
  local kids = read_file(("/proc/%d/task/%d/children"):format(pid, pid))
  local child = kids and tonumber(kids:match("%d+"))
  if child == nil then return nil end
  local tpgid = page_scroll.tpgid_from_stat(read_file(("/proc/%d/stat"):format(child)))
  if tpgid == nil then return nil end
  local comm = read_file(("/proc/%d/comm"):format(tpgid))
  return comm and comm:match("[^\n]+")
end

local function foreground_name(block_id)
  local proc = rex.block.call(terminal, "process", { block_id = block_id })
  local fg = proc and proc.foreground
  if fg == nil then return nil end
  if page_scroll.is_pty_proxy(fg.name) and tonumber(fg.pid) then
    return inner_foreground(tonumber(fg.pid)) or fg.name
  end
  return fg.name
end

-- Rex 1.0.1: a key bound to a Lua function cannot queue client actions such
-- as pane.scroll (only a named action can), and an action cannot decline its
-- key. So the action types the key itself when the program should get it.
-- Plain PageUp/PageDown are CSI 5~/6~ in legacy and kitty keyboard modes alike.
local page_key_bytes = { [-1] = "\27[5~", [1] = "\27[6~" }

rex.action{
  name     = "page_key",
  title    = "Page Key (scroll at a prompt or in Codex)",
  args     = { direction = "integer" },
  repeats  = true,
  run      = function(ctx, args)
    local direction = args.direction
    if ctx.block_id == nil or page_key_bytes[direction] == nil then return end
    local size = rex.block.call(terminal, "size", { block_id = ctx.block_id })
    local lines = page_scroll.plan(
      foreground_name(ctx.block_id), size and size.rows, direction)
    if lines ~= nil then
      rex.client.queue("pane.scroll", { lines = lines })
    else
      rex.block.call(terminal, "write",
        { block_id = ctx.block_id, data = page_key_bytes[direction] })
    end
  end,
}

rex.bind("pageup", "page_key", { direction = -1 })
rex.bind("pagedown", "page_key", { direction = 1 })
