-- fullscreen_raise.lua — keep a true fullscreen window on top when focused.
--
-- In Hyprland 0.57+, windows opened or raised over a fullscreen window have
-- `allowed_over_fullscreen = true` and continue rendering above it even after
-- the fullscreen window regains focus (and keyboard focus does not raise a
-- floating fullscreen window either). Lowering those covering windows on the
-- same workspace (`alter_zorder bottom`) clears `allowed_over_fullscreen` and
-- restores input to the fullscreen window; raising the fullscreen window
-- (`alter_zorder top`) puts it above any other floating or fullscreen window.

local window_model = require("window_model")

local M = {}

local function is_fullscreen(window)
    return window ~= nil and (tonumber(window.fullscreen) or 0) == 2
end

local function workspace_id(window)
    local id = window and window.workspace and window.workspace.id
    if type(id) == "number" and id > 0 then return id end
end

local function covers_fullscreen(window)
    if window.allowed_over_fullscreen ~= nil then
        return window.allowed_over_fullscreen == true
    end
    return window.floating == true
end

--- Pure: plan the z-order updates needed to put `active` on top, or nil when
--- `active` is not a mapped true-fullscreen window on a regular workspace.
function M.plan(active, windows)
    local ws_id = workspace_id(active)
    if not (ws_id and active.mapped and is_fullscreen(active)) then
        return nil
    end

    local skip = {}
    local active_id = window_model.id(active)
    if active_id ~= nil then skip[active_id] = true end
    for _, member in ipairs(window_model.group_members(active.group)) do
        local id = window_model.id(member)
        if id ~= nil then skip[id] = true end
    end

    local lower = {}
    for _, other in ipairs(windows or {}) do
        local id = window_model.id(other)
        if other.mapped and not other.pinned
            and (id == nil or not skip[id])
            and other.workspace and other.workspace.id == ws_id
            and covers_fullscreen(other)
        then
            lower[#lower + 1] = other
        end
    end

    return {
        raise = active,
        lower = lower,
    }
end

function M.new(hl)
    local raising = false

    local function apply(plan)
        for _, other in ipairs(plan.lower) do
            hl.dispatch(hl.dsp.window.alter_zorder({ mode = "bottom", window = other }))
        end
        hl.dispatch(hl.dsp.window.alter_zorder({ mode = "top", window = plan.raise }))
    end

    local function raise_active()
        if raising then return false end
        local plan = M.plan(hl.get_active_window(), hl.get_windows())
        if not plan then return false end

        raising = true
        local ok, err = pcall(apply, plan)
        raising = false
        if not ok then error(err, 0) end
        return true
    end

    hl.on("window.active", raise_active)

    return {
        raise_active = raise_active,
    }
end

return M
