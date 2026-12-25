-- mission_overlay.lua — F1 as macOS Mission Control: live pictures of the
-- windows glide into a spread while the real windows are never moved.
--
-- Resizing the real windows (expose.lua) cannot look like Mission Control: apps
-- have minimum sizes, so they overrun the boxes they are given and overlap, and
-- each one reflows its content on the way. Pictures scale to any size.
--
-- Split of work: this module decides which windows take part, where each goes
-- (mission_control.arrange) and what choosing one does. The Quickshell config
-- quickshell/mission-control draws it and reports the choice.
--   Lua -> QML: custom events on Hyprland's event socket, tab-separated:
--     mission-control  open     <generation>
--     mission-control  monitor  <name> <x> <y> <reserved left top right bottom>
--     mission-control  window   <monitor> <address> <visible 0|1> <box> <target box>
--     mission-control  show     <generation> [1: following fingers]
--     mission-control  follow   <0..1, how far the fingers have spread it>
--     mission-control  settle   finish spreading once the fingers lift
--     mission-control  close    [address of the chosen window]
--   One event per window: Hyprland cuts an event off at 1024 bytes.
--   QML -> Lua: dispatches calling the methods of _G.mission_overlay.
--
-- Quickshell is optional. If nothing answers `show` within ANSWER_MS, F1 falls
-- back to expose.lua and the overlay is started in the background, so a crashed
-- one is back for the next press. Without `qs` that start fails silently and
-- the fallback is used at once from then on.

local window_model = require("window_model")

local M = {}

M.ANSWER_MS = 400
M.MARGIN = 16   -- logical px kept clear inside the work area
M.SWIPE_DISTANCE = 180    -- touchpad travel that spreads the windows fully
local SWIPE_COMMIT = 0.12 -- lifting past this fraction finishes the move
local FLICK = 0.15        -- as does lifting while moving this fast, in px/ms
local FLICK_MS = 100      -- measured over the end of the swipe, not its last event:
                          -- fingers slow down as they lift
local QUICK_MS = 250      -- a swipe this brief always counts: a touchpad may report
                          -- only a few px of one before the fingers are gone
local REGRIP_MS = 120     -- how long a swipe waits for its fingers to be recounted
M.START_COMMAND = "command -v qs >/dev/null 2>&1 && exec qs -c mission-control -n"
local FOCUS_RETRY_MS = 16
local FOCUS_ATTEMPTS = 15

local function box_of(window)
    local at, size = window.at, window.size
    if not (type(at) == "table" and type(size) == "table") then return nil end
    return { x = at.x, y = at.y, w = size.x, h = size.y }
end

-- Whether the window is on screen, rather than a background tab or hidden app.
local function showing(window, workspace)
    if window.hidden or not (window.workspace and window.workspace.id == workspace.id) then
        return false
    end
    local group = window.group
    return not (group and (group.size or 0) > 1 and group.current
        and not window_model.same(group.current, window))
end

--- The windows Mission Control shows for `workspace`, back to front: those not
--- on screen first, then tiles, then floats in stacking order. Hyprland lists
--- windows bottom to top.
function M.collect(windows, workspace, hidden_name)
    local layers = { {}, {}, {} }
    for _, window in ipairs(windows or {}) do
        local home = window.workspace
        if window.mapped and not window.pinned and home and box_of(window)
            and (home.id == workspace.id or (hidden_name and home.name == hidden_name))
        then
            local visible = showing(window, workspace)
            local fullscreen = (tonumber(window.fullscreen) or 0) ~= 0
            local layer = not visible and 1 or (window.floating or fullscreen) and 3 or 2
            table.insert(layers[layer], { window = window, box = box_of(window), visible = visible })
        end
    end
    local out = {}
    for _, layer in ipairs(layers) do
        for _, entry in ipairs(layer) do out[#out + 1] = entry end
    end
    return out
end

local function inset(area, by)
    if area.w <= 4 * by or area.h <= 4 * by then return area end
    return { x = area.x + by, y = area.y + by, w = area.w - 2 * by, h = area.h - 2 * by }
end

--- Whether a swipe that was lifted meant to go through. `travel` is how far it
--- went and `samples` its { time, distance } events, both positive in the
--- direction it set out in. Turning back at the end undoes it.
function M.committed(travel, samples, now)
    local recent = 0
    for _, sample in ipairs(samples) do
        if now - sample[1] <= FLICK_MS then recent = recent + sample[2] end
    end
    local speed = recent / FLICK_MS
    if speed < -FLICK or travel <= 0 then return false end
    if now - samples[1][1] <= QUICK_MS then return true end
    return speed > FLICK or travel / M.SWIPE_DISTANCE > SWIPE_COMMIT
end

local function sides(value)
    if type(value) == "number" then return { value, value, value, value } end
    value = type(value) == "table" and value or {}
    return { value.left or 0, value.top or 0, value.right or 0, value.bottom or 0 }
end

--- @param options table {
---   arrange = function(boxes, area): boxes,
---   work_area = function(monitor): box,
---   focus = function(window),              -- focus and raise one exact window
---   hidden_workspace = function(id): name, -- where Cmd+H keeps windows
---   fallback = exposé,                     -- used while Quickshell is absent
--- }
function M.new(hl, options)
    local fallback = options.fallback
    local generation = 0
    local open             -- { generation, answered, active_id } while shown
    local available = true -- false once a press went unanswered

    local function emit(...)
        hl.dispatch(hl.dsp.event(table.concat({ "mission-control", ... }, "\t")))
    end

    local function numbers(...)
        local out = {}
        for i, value in ipairs({ ... }) do out[i] = ("%d"):format(math.floor(value + 0.5)) end
        return table.concat(out, "\t")
    end

    -- Every monitor spreads its own workspace, as displays do on macOS.
    local function plan()
        local windows, screens, count = hl.get_windows() or {}, {}, 0
        for _, monitor in ipairs(hl.get_monitors() or {}) do
            local workspace = monitor.active_workspace
            if workspace and workspace.id and not monitor.is_mirror then
                local hidden = options.hidden_workspace and workspace.id > 0
                    and options.hidden_workspace(workspace.id) or nil
                local entries = M.collect(windows, workspace, hidden)
                local boxes = {}
                for i, entry in ipairs(entries) do boxes[i] = entry.box end
                local targets = options.arrange(boxes, inset(options.work_area(monitor), M.MARGIN))
                -- A fullscreen window also covers the panels, so the overlay does too.
                local covered = false
                for i, entry in ipairs(entries) do
                    entry.target = targets[i]
                    if entry.target then count = count + 1 end
                    covered = covered or (entry.visible and (tonumber(entry.window.fullscreen) or 0) == 2)
                end
                screens[#screens + 1] = {
                    monitor = monitor, entries = entries,
                    reserved = covered and { 0, 0, 0, 0 } or sides(monitor.reserved),
                }
            end
        end
        return screens, count
    end

    local function find(address)
        for _, window in ipairs(hl.get_windows() or {}) do
            if window.mapped and window.address == address then return window end
        end
    end

    local function origin_of(window)
        for _, monitor in ipairs(hl.get_monitors() or {}) do
            local workspace = monitor.active_workspace
            if workspace and workspace.id and window.workspace and options.hidden_workspace
                and window.workspace.name == options.hidden_workspace(workspace.id)
            then
                return workspace
            end
        end
    end

    -- Hyprland refuses to focus a window while a layer holds the keyboard
    -- exclusively, and the overlay's release travels over Wayland while this
    -- call came over the dispatch socket, so either may arrive first. Ask again
    -- until the focus has taken.
    local function focus(window, attempts)
        if not window.mapped or open then return end
        options.focus(window)
        if attempts <= 1 or window_model.same(hl.get_active_window(), window) then return end
        hl.timer(function() focus(window, attempts - 1) end, {
            timeout = FOCUS_RETRY_MS, type = "oneshot",
        })
    end

    local function select(window)
        local hidden_from = origin_of(window)
        if hidden_from then
            hl.dispatch(hl.dsp.window.move({
                workspace = tostring(hidden_from.id), follow = false, window = window,
            }))
        end
        -- A fullscreen window would go on covering the chosen one.
        for _, other in ipairs(hl.get_windows() or {}) do
            local mode = tonumber(other.fullscreen) or 0
            if mode ~= 0 and other.mapped and not window_model.same(other, window)
                and other.workspace and window.workspace and other.workspace.id == window.workspace.id
            then
                hl.dispatch(hl.dsp.window.fullscreen({
                    mode = mode == 1 and "maximized" or "fullscreen", action = "unset", window = other,
                }))
            end
        end
        focus(window, FOCUS_ATTEMPTS)
    end

    local function close(address)
        if not open then return false end
        open = nil
        if address then emit("close", address) else emit("close") end
        return true
    end

    -- `following`: a swipe drives the spread (see `gesture`) rather than a key.
    local function show(following)
        local screens, count = plan()
        if count == 0 then return false end

        generation = generation + 1
        local active = hl.get_active_window()
        local view = { generation = generation, active_id = active and window_model.id(active) }
        open = view
        emit("open", generation)
        for _, screen in ipairs(screens) do
            local monitor, r = screen.monitor, screen.reserved
            emit("monitor", monitor.name, numbers(monitor.x or 0, monitor.y or 0, r[1], r[2], r[3], r[4]))
            for _, entry in ipairs(screen.entries) do
                local b, t = entry.box, entry.target
                if t then
                    emit("window", monitor.name, entry.window.address, entry.visible and 1 or 0,
                        numbers(b.x, b.y, b.w, b.h, t.x, t.y, t.w, t.h))
                end
            end
        end
        if following then emit("show", generation, 1) else emit("show", generation) end

        hl.timer(function()
            if open ~= view or view.answered then return end
            available = false
            close()
            hl.exec_cmd(M.START_COMMAND)
            fallback.toggle()
        end, { timeout = M.ANSWER_MS, type = "oneshot" })
        return true
    end

    -- Anything else that changes focus or workspace (a new window, a drop-down,
    -- Cmd+2) ends the overview in favour of what it brought up. Hyprland withholds
    -- focus from those while the overlay has the keyboard, so they are given it
    -- here once the overlay lets go.
    hl.on("window.active", function()
        local active = open and hl.get_active_window()
        if active and window_model.id(active) ~= open.active_id then close(active.address) end
    end)
    hl.on("workspace.active", function() close() end)
    hl.on("window.open", function(window)
        if not (open and window and window.mapped and not window.pinned) then return end
        for _, monitor in ipairs(hl.get_monitors() or {}) do
            local workspace = monitor.active_workspace
            if workspace and window.workspace and workspace.id == window.workspace.id then
                close()
                return focus(window, FOCUS_ATTEMPTS)
            end
        end
    end)
    hl.on("workspace.special_active", function()
        if not open then return end
        local monitor = hl.get_active_monitor()
        local special = monitor and monitor.active_special_workspace
        close()
        if special and special.last_window then focus(special.last_window, FOCUS_ATTEMPTS) end
    end)
    -- A reload forgets `open`; an overlay left on screen would outlive it.
    hl.on("config.reloaded", function() if not open then emit("close") end end)

    local function toggle()
        if fallback.is_active() then return fallback.toggle() end
        if open then return close() end
        if not available then
            hl.exec_cmd(M.START_COMMAND)
            return fallback.toggle()
        end
        return show()
    end

    --- Callbacks for a vertical touchpad swipe (hl.gesture's `action`). Swiping up
    --- spreads the windows under the fingers and down puts them back; lifting
    --- early undoes it. A plain function as the action would only run once the
    --- fingers have lifted.
    ---
    --- A finger landing late makes the touchpad cancel the swipe and begin another
    --- with the new count, so a cancelled swipe waits a moment to be taken up
    --- again where it was. One set of callbacks must serve every finger count.
    local function gesture()
        local view, origin, travel, samples
        local regrip -- the view whose swipe was cancelled a moment ago

        local function finish(committed)
            if committed == (origin == 0) then emit("settle") else close() end
            view = nil
        end

        return {
            start = function(event)
                local resumed = regrip
                regrip = nil
                if resumed and resumed == open then
                    view = resumed
                    return
                end
                view, travel, samples = nil, 0, {}
                local up = event.direction == "UP"
                if fallback.is_active() or (up and not open and not available) then
                    toggle()
                elseif up and not open then
                    if show(true) then view, origin = open, 0 end
                elseif not up and open then
                    view, origin = open, 1
                end
            end,
            update = function(event)
                if not view or view ~= open then return end
                travel = travel - event.delta.y
                samples[#samples + 1] = { event.time_ms, -event.delta.y }
                emit("follow", ("%.3f"):format(math.max(0, math.min(1, origin + travel / M.SWIPE_DISTANCE))))
            end,
            finish = function(event)
                if not view or view ~= open then return end
                local forward = origin == 0 and 1 or -1
                for _, sample in ipairs(samples) do sample[2] = sample[2] * forward end
                if not event.cancelled then
                    return finish(M.committed(travel * forward, samples, event.time_ms))
                end
                for _, sample in ipairs(samples) do sample[2] = sample[2] * forward end
                local waiting = view
                regrip, view = waiting, nil
                hl.timer(function()
                    if regrip ~= waiting then return end
                    regrip = nil
                    if waiting == open then finish(false) end
                end, { timeout = REGRIP_MS, type = "oneshot" })
            end,
        }
    end

    local overlay = {
        is_active = function() return open ~= nil or fallback.is_active() end,
        toggle = toggle,
        gesture = gesture,
        -- Close without choosing; true if the overlay was open.
        dismiss = function() return close() end,
        select_target = function(window)
            if not open then return fallback.select_target(window) end
            close(window.address)
            select(window)
            return true
        end,

        -- Called by Quickshell through `hyprctl dispatch`, which wants a
        -- dispatcher back.
        ready = function()
            available, open = true, nil -- it has just started, so shows nothing
            return hl.dsp.no_op()
        end,
        shown = function(shown_generation)
            available = true -- however late, something is answering
            if open and open.generation == shown_generation then open.answered = true end
            return hl.dsp.no_op()
        end,
        choose = function(address, shown_generation)
            if open and open.generation ~= shown_generation then return hl.dsp.no_op() end
            open = nil
            local window = find(address)
            if window then select(window) end
            return hl.dsp.no_op()
        end,
        cancel = function(shown_generation)
            if open and open.generation == shown_generation then open = nil end
            return hl.dsp.no_op()
        end,
    }
    return overlay
end

return M
