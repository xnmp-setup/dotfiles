-- spotlight.lua — temporarily pull one window onto a dimmed special workspace.

local M = {}

function M.centred_size(monitor)
    if not (monitor and monitor.width and monitor.height) then return nil end
    local scale = monitor.scale or 1
    return {
        math.floor(monitor.width / scale * 0.5),
        math.floor(monitor.height / scale * 0.8),
    }
end

function M.new(hl, window_actions, options)
    options = options or {}
    local workspace = options.workspace or "spotlight"
    local default_dim = options.default_dim or 0.4
    local spotlit
    -- Home workspace of the latest spotlit window, kept after hiding: a window
    -- that mapped onto the spotlight just before focus moved off it still needs
    -- somewhere to go once the spotlight is gone.
    local last_home

    local function is_visible()
        for _, monitor in ipairs(hl.get_monitors() or {}) do
            local special = monitor.active_special_workspace
            if special and (special.name == workspace
                or special.name == "special:" .. workspace)
            then
                return true
            end
        end
        return false
    end

    local function hide(hide_options)
        hide_options = hide_options or {}
        local held = spotlit
        spotlit = nil
        hl.config({ decoration = { dim_special = default_dim } })
        if not held then return false end

        for _, window in ipairs(hl.get_windows() or {}) do
            if window.address == held.address then
                if is_visible() then
                    hl.dispatch(hl.dsp.workspace.toggle_special(workspace))
                end
                hl.dispatch(hl.dsp.window.move({
                    workspace = tostring(held.home),
                    follow = false,
                    window = window,
                }))
                if held.floated then
                    if window.floating then
                        hl.dispatch(hl.dsp.window.float({
                            action = "off",
                            window = window,
                        }))
                        hl.dispatch(hl.dsp.layout("restore"))
                    end
                elseif held.geometry then
                    hl.dispatch(hl.dsp.window.resize({
                        x = held.geometry.size.x,
                        y = held.geometry.size.y,
                        window = window,
                    }))
                    hl.dispatch(hl.dsp.window.move({
                        x = held.geometry.at.x,
                        y = held.geometry.at.y,
                        window = window,
                    }))
                end
                if hide_options.refocus ~= false then
                    window_actions.focus_exact(window)
                end
                return true
            end
        end
        return false
    end

    local function show(window, show_options)
        if not window then return false end
        show_options = show_options or {}

        local home = window.workspace and window.workspace.id
        if not home then return false end

        -- tile_on_hide: treat the window as tiled even if it is already
        -- floating. Auto-spotlit windows (imv) are floated by window rules
        -- before this handler sees them; without the override, hide() would
        -- "restore" them to that rule-made floating state instead of tiling.
        local floated = show_options.tile_on_hide or not window.floating
        local geometry
        if floated then
            hl.dispatch(hl.dsp.layout("hold"))
            if not window.floating then
                hl.dispatch(hl.dsp.window.float({
                    action = "on",
                    window = window,
                }))
            end
        else
            geometry = { at = window.at, size = window.size }
        end

        last_home = home
        spotlit = {
            address = window.address,
            home = home,
            floated = floated,
            geometry = geometry,
            transitioning = true,
        }
        hl.config({
            decoration = {
                dim_special = show_options.dim or default_dim,
            },
        })
        hl.dispatch(hl.dsp.window.move({
            workspace = "special:" .. workspace,
            follow = false,
            window = window,
        }))
        hl.dispatch(hl.dsp.workspace.toggle_special(workspace))
        hl.dispatch(hl.dsp.focus({ window = window }))
        if show_options.size then
            hl.dispatch(hl.dsp.window.resize({
                x = show_options.size[1],
                y = show_options.size[2],
                window = window,
            }))
        end
        hl.dispatch(hl.dsp.window.center({ window = window }))
        spotlit.transitioning = false
        return true
    end

    local function toggle()
        local active = hl.get_active_window()
        if not active then return false end

        if spotlit and spotlit.address == active.address then
            return hide()
        end
        return show(active, {
            size = M.centred_size(hl.get_active_monitor()),
            dim = options.toggle_dim or 0.2,
        })
    end

    local function visible_workspace_id()
        local monitor = hl.get_active_monitor()
        local shown = monitor and monitor.active_workspace
        return shown and shown.id
    end

    hl.on("window.open", function(window)
        if not window then return end
        if window.class == (options.auto_class or "imv") then
            show(window, { tile_on_hide = true })
            return
        end

        -- Hyprland maps a new window onto the focused monitor's shown special
        -- workspace, so an app launched a moment before the spotlight came up
        -- lands in it, and would vanish when the spotlight hides. Send it to
        -- the workspace underneath; it is what the user just opened, so focus
        -- follows (which also closes the spotlight's workspace). This includes
        -- the spotlit app's own dialogs: one would take focus, which ends the
        -- spotlight, and left on its workspace it would be stranded unseen.
        if spotlit and spotlit.address == window.address then return end
        -- Another module's window (a scratchpad adopting its launch) is placed
        -- by that module; moving it here as well would only flicker.
        if options.owned_elsewhere and options.owned_elsewhere(window) then return end
        -- Re-read where it is now: an earlier window.open handler (the
        -- launcher's) may already have moved it off the spotlight.
        local current
        for _, candidate in ipairs(hl.get_windows() or {}) do
            if candidate.address == window.address then current = candidate end
        end
        local landed = current and current.workspace and current.workspace.name
        if landed ~= "special:" .. workspace then return end

        local destination = (spotlit and spotlit.home) or last_home
            or visible_workspace_id()
        if destination and destination > 0 then
            hl.dispatch(hl.dsp.window.move({
                workspace = tostring(destination),
                follow = true,
                window = window,
            }))
        end
    end)

    hl.on("window.active", function()
        if not spotlit or spotlit.transitioning then return end
        local active = hl.get_active_window()
        if not active or active.address ~= spotlit.address then
            -- The window the user just focused keeps focus; don't let the
            -- restore pull it back to the spotlit window.
            local keep = active
            hide({ refocus = false })
            if keep then window_actions.focus_exact(keep) end
        end
    end)

    -- A special workspace renders above every workspace, so without this the
    -- spotlit window would follow the user around; send it home instead.
    hl.on("workspace.active", function(target)
        if not spotlit or spotlit.transitioning then return end
        hide({ refocus = false })
        -- Un-floating the hidden window focuses it, which would drag the view
        -- back to its home workspace; re-assert the workspace being switched to.
        if target and target.id then
            hl.dispatch(hl.dsp.focus({ workspace = target.id }))
        end
    end)

    hl.on("window.close", function(window)
        if spotlit and window and window.address == spotlit.address then hide() end
    end)

    return {
        hide = hide,
        is_active = function() return spotlit ~= nil end,
        show = show,
        toggle = toggle,
    }
end

return M
