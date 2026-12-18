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

local function base_name(name)
  return (name:gsub("^%-", "")) -- login shells report argv0 as "-zsh"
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
