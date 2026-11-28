-- Clipboard routing for terminal applications.
--
-- Terminals can paste text themselves, but doing so consumes Ctrl+V before a
-- TUI can inspect an image clipboard. Route image clipboards to the child as
-- ^V; keep ordinary text paste in WezTerm.
local wezterm = require 'wezterm'
local act = wezterm.action

local M = {}

function M.has_image_mime(types)
  if type(types) ~= 'string' then return false end

  for mime in types:gmatch('[^\r\n]+') do
    if mime:lower():match('^%s*image/') then return true end
  end

  return false
end

function M.clipboard_type_command(target_triple)
  target_triple = (target_triple or ''):lower()

  if target_triple:find('linux', 1, true) then
    -- The probe runs synchronously on the GUI thread before every paste, and
    -- wl-paste blocks indefinitely when the clipboard owner is dead or busy —
    -- a common Wayland state that would otherwise wedge the whole window.
    -- A timed-out probe exits non-zero and falls back to plain text paste.
    -- GNU coreutils `timeout` is present on every Linux target (incl. WSL);
    -- macOS ships no `timeout`, so the other branches stay unwrapped.
    return { 'timeout', '0.2', 'wl-paste', '--list-types' }
  end

  if target_triple:find('darwin', 1, true) then
    return {
      '/usr/bin/osascript',
      '-e',
      'try',
      '-e',
      'the clipboard as «class PNGf»',
      '-e',
      'return "image/png"',
      '-e',
      'on error',
      '-e',
      'try',
      '-e',
      'the clipboard as TIFF picture',
      '-e',
      'return "image/tiff"',
      '-e',
      'end try',
      '-e',
      'end try',
    }
  end

  if target_triple:find('windows', 1, true) then
    return {
      'powershell.exe',
      '-NoProfile',
      '-NonInteractive',
      '-Command',
      "if (Get-Clipboard -Format Image -ErrorAction SilentlyContinue) { 'image/png' }",
    }
  end

  return nil
end

function M.clipboard_has_image(run_child_process, target_triple)
  local command = M.clipboard_type_command(target_triple)
  if not command then return false end

  local ok, success, stdout = pcall(run_child_process, command)
  return ok and success and M.has_image_mime(stdout)
end

-- Windows only. Runs detached (wezterm.background_child_process), so a slow or
-- wedged clipboard owner can never stall the GUI thread. Clipboard.ContainsImage
-- only enumerates formats — it never asks the owner to render data, so it can't
-- deadlock against WezTerm itself owning the clipboard. When the clipboard is
-- image-only (screenshots, "Copy image"), ^V is delivered to the pane through
-- the mux, where Claude Code (incl. under WSL) reads the image via PowerShell.
-- The ^V goes as an argv string, not stdin: a PowerShell pipe appends CRLF,
-- which would submit the prompt.
function M.windows_image_forward_command(wezterm_exe, pane_id)
  local script = table.concat({
    'Add-Type -AssemblyName System.Windows.Forms',
    'try { $img = [System.Windows.Forms.Clipboard]::ContainsImage();'
      .. ' $txt = [System.Windows.Forms.Clipboard]::ContainsText() } catch { exit 0 }',
    'if ($img -and -not $txt) {'
      .. " & '" .. wezterm_exe:gsub("'", "''") .. "'"
      .. ' cli send-text --no-paste --pane-id ' .. tostring(math.floor(tonumber(pane_id) or 0))
      .. ' ([string][char]22) }',
  }, '; ')

  return {
    'powershell.exe',
    '-NoProfile',
    '-NonInteractive',
    '-Sta',
    '-WindowStyle',
    'Hidden',
    '-Command',
    script,
  }
end

function M.paste_action(options)
  options = options or {}
  local run_child_process = options.run_child_process or wezterm.run_child_process
  local background_child_process = options.background_child_process
    or wezterm.background_child_process
  local executable_dir = options.executable_dir or wezterm.executable_dir
  local target_triple = options.target_triple or wezterm.target_triple

  -- Windows: wezterm.run_child_process is synchronous and a clipboard probe can
  -- block behind the clipboard owner, freezing the GUI. So text always pastes
  -- natively and immediately (an image-only clipboard pastes nothing), and the
  -- image check runs detached, forwarding ^V afterwards only if it finds one.
  if (target_triple or ''):find('windows') then
    return wezterm.action_callback(function(window, pane)
      window:perform_action(act.PasteFrom 'Clipboard', pane)
      if not (executable_dir and background_child_process) then return end
      local wezterm_exe = executable_dir .. '\\wezterm.exe'
      pcall(background_child_process, M.windows_image_forward_command(wezterm_exe, pane:pane_id()))
    end)
  end

  return wezterm.action_callback(function(window, pane)
    if M.clipboard_has_image(run_child_process, target_triple) then
      window:perform_action(act.SendKey { key = 'v', mods = 'CTRL' }, pane)
    else
      window:perform_action(act.PasteFrom 'Clipboard', pane)
    end
  end)
end

return M
