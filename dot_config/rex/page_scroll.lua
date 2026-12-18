-- Pure routing policy for plain PageUp/PageDown in Rex. Mirrors the
-- Ghostty/Hyprland setup (dot_config/hypr/page_key_routing.lua): while a shell
-- or Codex owns the pane, the keys scroll Rex's scrollback by half a screen.
-- Codex's inline renderer leaves its transcript in scrollback and ignores the
-- keys. Every other foreground program (Claude Code, agy in its altscreen
-- mode, less, vim, ...) gets the key. Written for Lua 5.1 (Rex's Lua).

local M = {}

M.scrollers = {
  bash = true, dash = true, fish = true, ksh = true,
  nu = true, sh = true, zsh = true,
  codex = true,
}

-- Programs that run the shell on a pty of their own, so the terminal only ever
-- sees them in the foreground. The real foreground program is the one in
-- charge of the inner pty. lig: IDE-style autocomplete (~/.local/bin/lig).
M.pty_proxies = { lig = true }

local function base_name(name)
  return (name:gsub("^%-", "")) -- login shells report argv0 as "-zsh"
end

function M.is_pty_proxy(name)
  return type(name) == "string" and M.pty_proxies[base_name(name)] == true
end

-- The tpgid (foreground process group of the process's controlling terminal)
-- from the text of /proc/<pid>/stat, or nil. The command name in field 2 may
-- contain spaces and parentheses, so fields are counted after its last ")".
function M.tpgid_from_stat(stat)
  if type(stat) ~= "string" then return nil end
  local rest = stat:match("^%d+ %(.*%) (.*)$")
  if rest == nil then return nil end
  local fields = {}
  for field in rest:gmatch("%S+") do fields[#fields + 1] = field end
  -- rest starts at field 3 (state); tpgid is field 8.
  local tpgid = tonumber(fields[6])
  if tpgid == nil or tpgid <= 0 then return nil end
  return tpgid
end

-- Returns the signed number of lines to scroll (negative is up), or nil to
-- pass the key to the program. `direction` is -1 for PageUp, 1 for PageDown.
function M.plan(foreground_name, rows, direction)
  if type(foreground_name) ~= "string" then return nil end
  if not M.scrollers[base_name(foreground_name)] then return nil end
  if direction ~= -1 and direction ~= 1 then return nil end
  local half = math.floor((tonumber(rows) or 0) / 2)
  if half < 1 then half = 1 end
  return direction * half
end

return M
