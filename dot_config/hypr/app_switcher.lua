-- app_switcher.lua — per-workspace application toggles.
--
-- Selection is pure; launching, delayed window adoption, and focus dispatching
-- stay in the runtime shell created by `new`.

local window_model = require("window_model")

local M = {}

-- Wayland app IDs and X11 WM_CLASS values for the same application can differ
-- only in case (Chrome is `google-chrome` natively and `Google-chrome` through
-- XWayland). Treat application identities case-insensitively so switching does
-- not depend on which backend an application used for a particular launch.
function M.matches(classes, class)
    if type(class) ~= "string" then return false end
    if classes and classes[class] then return true end

    local folded = class:lower()
    for candidate, enabled in pairs(classes or {}) do
        if enabled and type(candidate) == "string" and candidate:lower() == folded then
            return true
        end
    end
    return false
end

function M.select(windows, classes, workspace_id)
    local target
    local running = false

    for _, window in ipairs(windows or {}) do
        if window.mapped and M.matches(classes, window.class) then
            running = true
            if window.workspace and window.workspace.id == workspace_id
                and (not target
                    or (window.focus_history_id or math.huge)
                        < (target.focus_history_id or math.huge))
            then
                target = window
            end
        end
    end

    return target, running
end

-- A hidden app window waits on a special workspace named after the workspace it
-- left, so the way back survives `hyprctl reload` and session restore: nothing
-- has to be remembered in Lua. Special workspaces never show in the status bar.
M.HIDDEN_PREFIX = "special:app-hidden-"

-- Long enough for the current dispatch to finish, too short to draw a frame.
M.FOCUS_SETTLE_MS = 1

function M.hidden_workspace(workspace_id)
    return M.HIDDEN_PREFIX .. tostring(workspace_id)
end

-- The id of the workspace a hidden window left, or nil when `workspace` is not
-- one of the hidden specials.
function M.hidden_origin(workspace)
    local name = workspace and workspace.name
    if type(name) ~= "string" or name:sub(1, #M.HIDDEN_PREFIX) ~= M.HIDDEN_PREFIX then
        return nil
    end
    local id = tonumber(name:sub(#M.HIDDEN_PREFIX + 1))
    if id and id > 0 and id == math.floor(id) then return id end
    return nil
end

-- Hyprland gained `window.minimize` in 0.57. Subscribing to it on an older one
-- puts a config error on screen, so minimizing just stays inert there.
function M.has_minimize_event(version)
    local major, minor = tostring(version):match("^v?(%d+)%.(%d+)")
    major, minor = tonumber(major), tonumber(minor)
    if not major then return false end
    return major > 0 or minor >= 57
end

-- Hiding is reserved for a lone floating window. A tiled one would leave a
-- hole for the layout to fill, several windows of the app are cycled through
-- instead, and a tab group keeps toggling back to its previous tab. The focused
-- window must itself be that lone window: a drop-down shares its app's class
-- (F9's terminal, F8's browser) but lives on a special workspace, and hiding
-- it would strand it away from the scratchpad that owns it.
function M.can_hide(active, local_windows)
    if not (active and active.floating == true) then return false end
    if #(local_windows or {}) ~= 1 then return false end
    if not window_model.same(active, local_windows[1]) then return false end
    local group = active.group
    return not (group and (group.size or 0) > 1)
end

-- The app's windows hidden from `workspace_id`, most recently focused first.
function M.hidden_windows(windows, classes, workspace_id)
    local name = M.hidden_workspace(workspace_id)
    local result = {}
    for _, window in ipairs(windows or {}) do
        if window.mapped and M.matches(classes, window.class)
            and window.workspace and window.workspace.name == name
        then
            result[#result + 1] = window
        end
    end
    table.sort(result, function(left, right)
        return (left.focus_history_id or math.huge) < (right.focus_history_id or math.huge)
    end)
    return result
end

local function app_windows(windows, classes, workspace_id)
    local result = {}
    for _, window in ipairs(windows or {}) do
        if window.mapped
            and M.matches(classes, window.class)
            and window.workspace and window.workspace.id == workspace_id
        then
            result[#result + 1] = window
        end
    end
    return result
end

local function ids_of(windows)
    local ids = {}
    for _, window in ipairs(windows) do
        local id = window_model.id(window)
        if id then ids[#ids + 1] = tostring(id) end
    end
    table.sort(ids)
    return ids
end

local function same_ids(left, right)
    if #left ~= #right then return false end
    for index, id in ipairs(left) do
        if right[index] ~= id then return false end
    end
    return true
end

local function windows_by_id(windows)
    local result = {}
    for _, window in ipairs(windows or {}) do
        local id = window_model.id(window)
        if id then result[tostring(id)] = window end
    end
    return result
end

-- Snapshot focus history once per cycle. Focus changes mutate Hyprland's
-- history, so sorting again on every keypress would bounce between the two
-- most recently focused app windows instead of visiting the full set.
local function cycle_targets(windows, active, return_target)
    local active_id = tostring(window_model.id(active))
    local return_id = return_target and tostring(window_model.id(return_target))
    local targets = {}

    for _, window in ipairs(windows) do
        local id = tostring(window_model.id(window))
        if id ~= active_id and id ~= return_id then targets[#targets + 1] = window end
    end
    table.sort(targets, function(left, right)
        local left_rank = left.focus_history_id or math.huge
        local right_rank = right.focus_history_id or math.huge
        if left_rank ~= right_rank then return left_rank < right_rank end
        return tostring(window_model.id(left)) < tostring(window_model.id(right))
    end)

    -- Preserve the old toggle-back destination as the final step. An app that
    -- is not grouped has no such destination, so close the cycle at its anchor.
    targets[#targets + 1] = return_target or active
    return targets
end

function M.new(hl, window_actions, options)
    options = options or {}

    local pending = {}
    local managed_launches = {}

    local function current_workspace()
        local monitor = hl.get_active_monitor()
        local workspace = monitor and monitor.active_workspace
        if workspace and workspace.id then return workspace end
        return hl.get_active_workspace()
    end

    -- A hidden window can be focused from outside this module: the dock and any
    -- taskbar activate it through wlr-foreign-toplevel, and an app can raise
    -- itself through xdg-activation. Hyprland answers by showing the special
    -- workspace over the blurred desktop, where Cmd+H cannot hide it again.
    -- Focusing a hidden window therefore unhides it. The move follows, so
    -- Hyprland closes the special it left and focuses the window.
    local function unhide(window)
        local origin = window and window.mapped and M.hidden_origin(window.workspace)
        if not origin then return end
        hl.dispatch(hl.dsp.window.move({ workspace = tostring(origin), window = window }))
        window_actions.focus_exact(window)
    end
    -- Showing the special first focuses whichever window was last used there and
    -- only then the requested one, with an event for each. Wait for that to
    -- settle, or every raise would also bring back the last window hidden.
    local settling = false
    hl.on("window.active", function()
        local active = hl.get_active_window()
        if settling or not (active and M.hidden_origin(active.workspace)) then return end
        settling = true
        hl.timer(function()
            settling = false
            unhide(hl.get_active_window())
        end, { timeout = M.FOCUS_SETTLE_MS, type = "oneshot" })
    end)

    hl.on("window.open", function(window)
        if not window then return end

        for name, launch in pairs(pending) do
            if M.matches(launch.classes, window.class) then
                pending[name] = nil
                local id = window_model.id(window)
                if id then
                    local launch_id = tostring(id)
                    managed_launches[launch_id] = true
                    hl.timer(function()
                        managed_launches[launch_id] = nil
                    end, { timeout = 500, type = "oneshot" })
                end
                hl.timer(function()
                    if not window.mapped then return end
                    if not (window.workspace and window.workspace.id == launch.workspace_id) then
                        hl.dispatch(hl.dsp.window.move({
                            workspace = tostring(launch.workspace_id),
                            window = window,
                        }))
                    end
                    window_actions.focus_exact(window)
                end, { timeout = 60, type = "oneshot" })
                return
            end
        end
    end)

    local function toggle(app)
        local cycle

        return function()
            local workspace = current_workspace()
            if not (workspace and workspace.id) then return end

            local active = hl.get_active_window()
            -- In Mission Control the key picks the app, so it never hides or
            -- cycles the one that happens to be focused underneath.
            if active and M.matches(app.classes, active.class)
                and options.overview_open and options.overview_open()
                and options.select_target and options.select_target(active)
            then
                return
            end
            if active and M.matches(app.classes, active.class) then
                local windows = hl.get_windows() or {}
                local local_windows = app_windows(windows, app.classes, workspace.id)

                if M.can_hide(active, local_windows) then
                    cycle = nil
                    -- Hyprland's Lua window.move ignores `silent`; only
                    -- `follow = false` keeps the view where it is.
                    hl.dispatch(hl.dsp.window.move({
                        workspace = M.hidden_workspace(workspace.id),
                        follow = false,
                        window = active,
                    }))
                    return
                end

                if app.cycle_windows and #local_windows > 1 then
                    local active_id = tostring(window_model.id(active))
                    local current_ids = ids_of(local_windows)
                    local by_id = windows_by_id(windows)
                    local valid = cycle
                        and cycle.workspace_id == workspace.id
                        and cycle.expected_id == active_id
                        and same_ids(cycle.app_ids, current_ids)
                        and cycle.index < #cycle.target_ids

                    if not valid then
                        local return_plan = window_model.previous_group_plan(active, windows)
                            or window_model.next_group_plan(active)
                        local targets = cycle_targets(
                            local_windows,
                            active,
                            return_plan and return_plan.target
                        )
                        local target_ids = {}
                        for _, target in ipairs(targets) do
                            target_ids[#target_ids + 1] = tostring(window_model.id(target))
                        end
                        cycle = {
                            app_ids = current_ids,
                            expected_id = active_id,
                            index = 0,
                            target_ids = target_ids,
                            workspace_id = workspace.id,
                        }
                    end

                    cycle.index = cycle.index + 1
                    local target = by_id[cycle.target_ids[cycle.index]]
                    if target then
                        cycle.expected_id = tostring(window_model.id(target))
                        window_actions.focus_exact(target)
                        return
                    end
                    cycle = nil
                else
                    cycle = nil
                end

                -- Pressing an app's key while it already has focus puts its
                -- group back to whatever tab it was showing before, so the key
                -- reads as a toggle. Cycling to the next tab is the fallback
                -- for a group nobody has focused elsewhere yet.
                if not window_actions.previous_group(active, hl.get_windows()) then
                    window_actions.next_group(active)
                end
                return
            end

            cycle = nil

            local windows = hl.get_windows() or {}
            local target, running = M.select(windows, app.classes, workspace.id)

            if not target then
                local hidden = M.hidden_windows(windows, app.classes, workspace.id)
                if #hidden > 0 then
                    for _, window in ipairs(hidden) do
                        hl.dispatch(hl.dsp.window.move({
                            workspace = tostring(workspace.id),
                            follow = false,
                            window = window,
                        }))
                    end
                    if options.select_target and options.select_target(hidden[1]) then return end
                    window_actions.focus_exact(hidden[1])
                    return
                end

                pending[app.name] = {
                    classes = app.classes,
                    workspace_id = workspace.id,
                }
                if options.dismiss_overview then options.dismiss_overview() end
                local command = running and (app.new_window or app.launch) or app.launch
                hl.exec_cmd(command, { workspace = tostring(workspace.id) })
                return
            end

            if options.select_target and options.select_target(target) then return end
            window_actions.focus_exact(target)
        end
    end

    local function hide(window)
        if options.suspended and options.suspended() then return false end
        local workspace = window and window.workspace
        if not (window and window.mapped and not window.pinned
            and workspace and type(workspace.id) == "number" and workspace.id > 0)
        then
            return false
        end

        local tabbed = window.group and (window.group.size or 0) > 1
        if tabbed then
            hl.dispatch(hl.dsp.window.move({ out_of_group = true, window = window }))
        end
        -- Hyprland's Lua window.move ignores `silent`; only `follow = false`
        -- keeps the view where it is.
        hl.dispatch(hl.dsp.window.move({
            workspace = M.hidden_workspace(workspace.id),
            follow = false,
            window = window,
        }))
        if tabbed and options.dissolve_lone_groups then
            options.dissolve_lone_groups()
        end
        return true
    end

    -- Hyprland has no minimized state of its own, so minimizing is hiding.
    -- Taskbars raise this event natively; an app's own minimize button raises
    -- it only while plugins/minimize_bridge.cpp is loaded.
    if M.has_minimize_event(hl.version()) then
        hl.on("window.minimize", function(window, minimized)
            if minimized then hide(window) else unhide(window) end
        end)
    end

    return {
        toggle = toggle,
        hide_active = function() return hide(hl.get_active_window()) end,
        consume_managed_launch = function(window)
            local id = window_model.id(window)
            if not id then return false end
            local launch_id = tostring(id)
            if not managed_launches[launch_id] then return false end
            managed_launches[launch_id] = nil
            return true
        end,
    }
end

return M
