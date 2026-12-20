-- Capture a drag at press and act only after Hyprland has finished it. Native
-- drag ends before release binds run (ensureMouseBindState), so a release bind
-- can issue layout and group commands without a timer or floating toggle.
--
-- Three gestures share the native drag:
--   <modifier> + drag            tiled: drop beside the tile under the pointer
--                                floating: move freely (native), a tab group
--                                as a whole
--   <modifier> + <detach> + drag as above, but a floating tab leaves its group
--   <modifier> + <tab> + drag    drop onto the window under the pointer,
--                                joining it as a tab
-- Started on a tiled tab, any of them moves only that tab: it leaves the group
-- and the rest stays where it was. On a floating tab only the detach and tab
-- gestures do; a plain drag carries the whole group.
local M = {}
local window_model = require("window_model")

local function key(window)
    return tostring(window.stable_id)
end

local function contains(window, pos)
    local at, size = window.at, window.size
    return at and size and pos.x >= at.x and pos.x < at.x + size.x
        and pos.y >= at.y and pos.y < at.y + size.y
end

-- Most recently focused first; Hyprland raises a floating window on focus,
-- so among floating windows this is also stacking order.
local function recency(window)
    local rank = window.focus_history_id
    if type(rank) ~= "number" or rank < 0 then return math.huge end
    return rank
end

local function above(a, b)
    if (a.floating or false) ~= (b.floating or false) then return a.floating == true end
    return recency(a) < recency(b)
end

--- The window drawn on top at `pos`, among windows on a workspace in `shown`
--- (workspace id -> true), skipping `exclude` (stable id strings -> true).
--- Floating windows sit above tiles; a group counts only as its current tab.
function M.topmost_at(windows, pos, exclude, shown)
    local best
    for _, window in ipairs(windows or {}) do
        local ws = window.workspace
        if window.mapped and not window.hidden and window.visible ~= false
            and ws and shown[ws.id]
            and not exclude[key(window)]
            and contains(window, pos)
            and (not best or above(window, best))
        then
            best = window
        end
    end
    return best
end

-- The workspaces on screen under the pointer: the monitor's active one and a
-- special workspace open over it.
local function shown_workspaces(hl)
    local monitor = hl.get_monitor_at_cursor and hl.get_monitor_at_cursor()
    local shown = {}
    if monitor then
        for _, ws in ipairs({ monitor.active_workspace, monitor.active_special_workspace }) do
            if ws and ws.id then shown[ws.id] = true end
        end
    end
    return shown
end

local function other_member(group, window)
    for _, member in ipairs(window_model.group_members(group)) do
        if key(member) ~= key(window) then return member end
    end
end

function M.new(hl, modifier, opts)
    opts = opts or {}
    local gesture
    local function uses_nary(window)
        local layout = window.layout
        return layout and layout.name == "lua:nary"
    end

    -- Joins `target`'s group, creating one around it when it has none.
    local function join(window, target)
        local group = target.group
        if group and group.locked then return false end
        if not group then
            hl.dispatch(hl.dsp.group.toggle({ window = target }))
            group = target.group
        end
        if not group then return false end
        group:add(window)
        return true
    end

    -- Puts a tab taken out at press back where it was: the press was a click.
    -- The group left behind may have been dissolved meanwhile (group_actions
    -- sweeps single-window groups), so it is re-formed around the other tab.
    local function restore(taken)
        if not (taken and taken.window.mapped and taken.anchor and taken.anchor.mapped) then return end
        if taken.window.group then return end
        if not taken.anchor.group then hl.dispatch(hl.dsp.group.toggle({ window = taken.anchor })) end
        if taken.anchor.group then taken.anchor.group:add(taken.window, taken.index) end
    end

    local pickup
    local function begin(mode)
        gesture, pickup = nil, nil
        local pos = hl.get_cursor_pos()
        if not pos then return end
        local windows = hl.get_windows() or {}
        local eligible = {}
        for _, window in ipairs(windows) do
            if window.mapped and not window.hidden and not window.floating and uses_nary(window) then
                local members = { [key(window)] = true }
                for _, member in ipairs(window_model.group_members(window.group)) do
                    members[key(member)] = true
                end
                eligible[key(window)] = members
            end
        end
        pickup = { eligible = eligible, start = { x = pos.x, y = pos.y }, mode = mode or "drop" }

        -- A floating tab leaves its group now, before the native drag picks a
        -- target, so the drag carries this tab alone instead of the group.
        -- A plain drag ("drop") leaves the group whole and the native drag
        -- moves all of it. Tiled tabs leave at release instead: taking one out
        -- now would retile under the pointer before the native hit test.
        local hit = M.topmost_at(windows, pos, {}, shown_workspaces(hl))
        if hit and hit.floating and pickup.mode ~= "drop" then
            local group = hit.group
            if group and (group.size or 0) > 1 and not group.locked then
                local taken = { window = hit, anchor = other_member(group, hit), index = group.current_index }
                group:remove(hit)
                hl.dispatch(hl.dsp.window.alter_zorder({ mode = "top", window = hit }))
                pickup.taken = taken
            end
            eligible[key(hit)] = { [key(hit)] = true }
        end
    end

    local function arm()
        -- Native dragBegin focuses its actual hit-tested target. Read that
        -- after dispatch so decoration extents and animations use Hyprland's
        -- own hit test, rather than duplicating it with content rectangles.
        local window = hl.get_active_window()
        local taken = pickup and pickup.taken
        if pickup and window and pickup.eligible[key(window)] then
            local mine = taken and key(taken.window) == key(window)
            gesture = { window = window, start = pickup.start, mode = pickup.mode,
                members = pickup.eligible[key(window)], taken = mine and taken or nil }
            if taken and not mine then restore(taken) end
        elseif taken then
            restore(taken)
        end
        pickup = nil
    end

    local function finish()
        local drag = gesture
        gesture = nil
        if not drag then return end
        local window = drag.window
        local pos = drag.interrupted_at or hl.get_cursor_pos()
        if not pos or not window.mapped then return end
        local dx, dy = pos.x - drag.start.x, pos.y - drag.start.y
        if dx * dx + dy * dy <= 25 then
            restore(drag.taken)
            return
        end
        -- A native tab-strip drop may have joined another group. Let that
        -- explicit grouping stand instead of acting on the window again.
        for _, member in ipairs(window_model.group_members(window.group)) do
            if not drag.members[key(member)] then return end
        end
        if not window.floating then
            if not uses_nary(window) then return end
            -- Only the dragged tab moves; the rest of its group keeps the tile.
            local group = window.group
            if group and (group.size or 0) > 1 and not group.locked then group:remove(window) end
        end
        if drag.mode == "tab" then
            local target = M.topmost_at(hl.get_windows(), pos, drag.members, shown_workspaces(hl))
            if target and join(window, target) then return end
            -- Released over no other window: a plain drag's result.
        end
        if window.floating then return end
        hl.dispatch(hl.dsp.layout(("drop %s %.17g %.17g"):format(window.stable_id, pos.x, pos.y)))
    end

    -- Observe the press before the native dispatcher picks its target. These
    -- observers are transparent so the native drag binding still runs.
    local native_drag = hl.dsp.window.drag()
    local function bind_gesture(mods, mode)
        hl.bind(mods .. " + mouse:272", function() begin(mode) end,
            { transparent = true, non_consuming = true })
        hl.bind(mods .. " + mouse:272", function()
            local result = hl.dispatch(native_drag)
            -- The dispatcher also runs on release (releasePending), when pickup
            -- has already been spent. A miss passes the event through; do not
            -- arm whichever unrelated tile happened to have focus on wallpaper.
            if pickup then
                if result.ok and not result.pass_event then
                    arm()
                else
                    restore(pickup.taken)
                    pickup = nil
                end
            end
            return result
        end, { mouse = true })
    end
    bind_gesture(modifier, "drop")
    if opts.tab_modifier then bind_gesture(modifier .. " + " .. opts.tab_modifier, "tab") end
    -- Tiled, "detach" is a plain drop: finish already moves only the tab.
    if opts.detach_modifier then bind_gesture(modifier .. " + " .. opts.detach_modifier, "detach") end
    hl.bind("mouse:272", finish, {
        release = true, ignore_mods = true, transparent = true, non_consuming = true,
    })
    -- Native dragging also ends on keyboard input. Save that position before
    -- the native handler runs, including when Cmd is released first.
    hl.on("input.keyboard.key", function()
        if gesture and not gesture.interrupted_at then
            local pos = hl.get_cursor_pos()
            if pos then gesture.interrupted_at = { x = pos.x, y = pos.y } end
        end
    end)
    for _, name in ipairs({ "Super_L", "Super_R", "Control_L", "Control_R", "Alt_L", "Alt_R", "Shift_L", "Shift_R" }) do
        hl.bind(name, finish, {
            release = true, ignore_mods = true, transparent = true, non_consuming = true,
        })
    end
    hl.on("window.close", function(window)
        if gesture and window.stable_id == gesture.window.stable_id then gesture = nil end
    end)
    return { begin = begin, arm = arm, finish = finish }
end

return M
