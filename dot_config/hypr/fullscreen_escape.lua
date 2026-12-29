-- fullscreen_escape.lua — exit fullscreen on a quick double-tap of Escape.
--
-- Wayland key events are one-way (compositor -> client), so Hyprland cannot
-- know whether the focused app handled a single Escape press. Binding Escape
-- non-consuming and requiring two taps within WINDOW_MS lets ordinary single
-- Escape taps (Vim, modals, menus, search bars) work normally while giving a
-- fast keyboard exit from fullscreen without reaching for Super+F.

local M = {}

M.WINDOW_MS = 300

local function window_key(window)
    return window and (window.address or window.stable_id)
end

local function is_fullscreen(window)
    return window ~= nil and (tonumber(window.fullscreen) or 0) == 2
end

--- @param options table|nil {
---   window_ms  = number: max milliseconds between taps (default M.WINDOW_MS),
---   suppressed = function(): true while an overlay (e.g. Mission Control)
---                owns Escape,
--- }
function M.new(hl, options)
    options = options or {}
    local window_ms = options.window_ms or M.WINDOW_MS
    local suppressed = options.suppressed or function() return false end

    local pending_window
    local generation = 0

    local function clear()
        pending_window = nil
        generation = generation + 1
    end

    local function press()
        if suppressed() then
            clear()
            return false
        end

        local active = hl.get_active_window()
        local key = window_key(active)
        if not (key and is_fullscreen(active)) then
            clear()
            return false
        end

        if pending_window == key then
            clear()
            hl.dispatch(hl.dsp.window.fullscreen({
                mode = "fullscreen",
                action = "unset",
                window = active,
            }))
            return true
        end

        pending_window = key
        generation = generation + 1
        local token = generation
        hl.timer(function()
            if generation == token then
                pending_window = nil
            end
        end, { timeout = window_ms, type = "oneshot" })
        return false
    end

    hl.on("window.active", clear)
    hl.on("window.close", function(window)
        if pending_window and window_key(window) == pending_window then
            clear()
        end
    end)

    return {
        press = press,
        reset = clear,
    }
end

return M
