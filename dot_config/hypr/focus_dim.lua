-- focus_dim.lua — dim every window but the focused one, until it loses focus.
--
-- Uses decoration:dim_inactive rather than a special workspace: nothing is
-- moved, floated or re-tiled, so there is no layout to restore and no
-- workspace-toggle ordering to race against. The cost is that only windows
-- dim; the wallpaper does not, and nothing blurs (Hyprland can only blur a
-- whole set of windows through decoration:blur.special). Strength comes from
-- decoration:dim_strength in the main config.

local M = {}

function M.new(hl)
    local held -- address of the window being focused on

    local function set(on)
        hl.config({ decoration = { dim_inactive = on } })
    end

    local function stop()
        if not held then return false end
        held = nil
        set(false)
        return true
    end

    local function toggle()
        if held then return stop() end
        local active = hl.get_active_window()
        if not (active and active.address) then return false end
        held = active.address
        set(true)
        return true
    end

    -- Any focus change away from the held window ends the mode, including
    -- switching to an empty workspace (no active window at all).
    hl.on("window.active", function()
        if not held then return end
        local active = hl.get_active_window()
        if not active or active.address ~= held then stop() end
    end)

    hl.on("window.close", function(window)
        if held and window and window.address == held then stop() end
    end)

    return {
        is_active = function() return held ~= nil end,
        stop = stop,
        toggle = toggle,
    }
end

return M
