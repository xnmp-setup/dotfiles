-- untiled_mode.lua — workspace-scoped opt-out from automatic tiling.
--
-- Hyprland has per-workspace layout selection, but no "floating layout". This
-- controller therefore owns the distinction that matters: windows it floated
-- for an untiled workspace versus windows that were already floating because
-- they are dialogs, scratchpads, or explicitly configured that way.

local window_model = require("window_model")

local M = {}

-- A window floated for the first time shrinks to this share of its tile, about
-- the tile's centre: still where it was, but with wallpaper showing round it,
-- so the switch to floating is visible rather than looking like nothing ran.
M.FIRST_FLOAT_SCALE = 0.95

--- Pure: `box` scaled by `scale` about its centre, in whole pixels.
function M.shrink(box, scale)
    local w = math.max(1, math.floor(box.w * scale + 0.5))
    local h = math.max(1, math.floor(box.h * scale + 0.5))
    return {
        x = box.x + math.floor((box.w - w) / 2 + 0.5),
        y = box.y + math.floor((box.h - h) / 2 + 0.5),
        w = w,
        h = h,
    }
end

local function workspace_id(workspace)
    local id = workspace and workspace.id
    if type(id) == "number" and id > 0 then return id end
end

local function window_id(window)
    local id = window_model.id(window)
    if id ~= nil then return tostring(id) end
end

local function on_workspace(window, id)
    return window and window.workspace and window.workspace.id == id
end

--- @param options table|nil {
---   hold_layout = function(workspace_id),
---   arrange_layout = function(workspace_id, rects): stage a tiling drawn from
---     floating boxes, put in place by the layout("restore") after tiling,
---   state = table that outlives this controller (nil on a fresh compositor
---     start; a table on `hyprctl reload`),
---   persist = function(state): called after anything changes `state`, to
---     keep it somewhere a reload cannot reach (Hyprland 0.57 rebuilds the
---     whole Lua state on `hyprctl reload`, package.loaded included),
---   persisted_workspaces = table { [workspace_id] = true } of workspaces that
---     should start untiled across compositor restarts (seeded when `state` is
---     nil),
---   persist_workspaces = function(workspaces): called when the user explicitly
---     toggles a workspace's untiled status or session restore adopts one,
---   place_new = function(window): position a window this mode floated as it
---     opened; without it the float keeps its tile's (often full-screen) box,
---   closing = function(window): a window this mode floated is closing while
---     still floating (not while exposé has it tiled), e.g. to remember where,
--- }
--- `hyprctl reload` builds a new controller while the windows it floated stay
--- floating. Nothing on screen tells those apart from windows that float on
--- their own (dialogs), so without `state` a reload strands them: the mode
--- reads as off and switching it off again has nothing to tile.
function M.new(hl, options)
    options = options or {}
    local function sanitize_workspaces(value)
        local clean = {}
        if type(value) ~= "table" then return clean end
        for id, active in pairs(value) do
            if type(id) == "number" and id > 0 and math.floor(id) == id and active == true then
                clean[id] = true
            end
        end
        return clean
    end
    local remembered = sanitize_workspaces(options.persisted_workspaces)
    local fresh_instance = type(options.state) ~= "table"
    local state = fresh_instance and {} or options.state
    -- A persisted file may be foreign or hand-edited: keep only well-formed
    -- parts, so a bad file costs the remembered state, never the config load.
    local function table_or_new(value)
        return type(value) == "table" and value or {}
    end
    state.modes = table_or_new(state.modes)
    for id, mode in pairs(state.modes) do
        if type(mode) ~= "table" or type(mode.owned) ~= "table" then state.modes[id] = nil end
    end
    if fresh_instance then
        for id in pairs(remembered) do
            state.modes[id] = { owned = {}, suspended = false }
        end
    elseif options.persisted_workspaces == nil and next(state.modes) ~= nil then
        for id in pairs(state.modes) do
            if type(id) == "number" and id > 0 and math.floor(id) == id then
                remembered[id] = true
            end
        end
        if options.persist_workspaces and next(remembered) ~= nil then
            options.persist_workspaces(remembered)
        end
    end
    state.pending_tile = table_or_new(state.pending_tile)
    state.geometries = table_or_new(state.geometries)
    for id, saved in pairs(state.geometries) do
        if type(saved) ~= "table" then state.geometries[id] = nil end
    end
    -- modes[id].owned contains only windows changed from tiled to floating by
    -- this mode. pending_tile covers one of those windows temporarily parked
    -- on a special workspace when its home mode is switched off.
    local modes = state.modes
    local pending_tile = state.pending_tile
    -- Floating geometry survives ordinary tile/untile cycles for each live
    -- window on each workspace. Tables are copied because Hyprland's window
    -- handles expose live vector objects which change as soon as tiling runs.
    local geometries = state.geometries

    local function remember_workspace(id, active)
        local wanted = active and true or nil
        if remembered[id] == wanted then return end
        remembered[id] = wanted
        if options.persist_workspaces then options.persist_workspaces(remembered) end
    end

    -- Every entry point that can change `state` hands it to persist on exit.
    local function persisting(fn)
        return function(...)
            local results = table.pack(fn(...))
            if options.persist then options.persist(state) end
            return table.unpack(results, 1, results.n)
        end
    end
    local on = function(event, fn) hl.on(event, persisting(fn)) end

    local function copy_geometry(window)
        local at, size = window and window.at, window and window.size
        if not (at and size and type(at.x) == "number" and type(at.y) == "number"
            and type(size.x) == "number" and type(size.y) == "number")
        then
            return nil
        end
        return { x = at.x, y = at.y, w = size.x, h = size.y }
    end

    local function remember(workspace, identity, window)
        local geometry = copy_geometry(window)
        if not (workspace and identity and geometry) then return end
        geometries[workspace] = geometries[workspace] or {}
        geometries[workspace][identity] = geometry
    end

    local function forget(identity)
        for _, workspace_geometries in pairs(geometries) do
            workspace_geometries[identity] = nil
        end
    end

    -- One box per tile: a tab group floats as one window, so its members share
    -- a box and become one leaf holding all of them, visible tab first.
    local function layout_rects(windows)
        local rects, seen = {}, {}
        for _, window in ipairs(windows) do
            local group = window.group
            local tile = (group and (group.size or 0) > 1 and group.current) or window
            local box = copy_geometry(tile)
            local key = tile.stable_id
            if box and key ~= nil and not seen[tostring(key)] then
                seen[tostring(key)] = true
                local ids = { tostring(key) }
                if tile ~= window or (group and (group.size or 0) > 1) then
                    for _, member in ipairs(group.members or {}) do
                        local member_id = member.stable_id and tostring(member.stable_id)
                        if member_id and member_id ~= ids[1] then ids[#ids + 1] = member_id end
                    end
                end
                rects[#rects + 1] = { ids = ids, x = box.x, y = box.y, w = box.w, h = box.h }
            end
        end
        return rects
    end

    local function visible_workspace()
        local monitor = hl.get_active_monitor()
        local workspace = monitor and monitor.active_workspace
        if workspace_id(workspace) then return workspace end
        return hl.get_active_workspace()
    end

    local function float_for(mode, window)
        local id = window_id(window)
        if mode.suspended or not (id and window and window.mapped and not window.floating) then
            return false
        end

        mode.owned[id] = true
        pending_tile[id] = nil
        hl.dispatch(hl.dsp.window.float({ action = "on", window = window }))
        return true
    end

    local function owner_of(id)
        for workspace, mode in pairs(modes) do
            if mode.owned[id] then return workspace, mode end
        end
    end

    local function tile(window)
        if window and window.mapped and window.floating then
            hl.dispatch(hl.dsp.window.float({ action = "off", window = window }))
            return true
        end
        return false
    end

    local function disable(id, restore_layout)
        local mode = modes[id]
        if not mode then return false end
        modes[id] = nil

        local owned = {}
        for _, window in ipairs(hl.get_windows() or {}) do
            local identity = window_id(window)
            if identity and mode.owned[identity] then
                if workspace_id(window.workspace) then
                    if not mode.suspended then remember(id, identity, window) end
                    owned[#owned + 1] = window
                else
                    -- Tiling a window on a special workspace can pull it back
                    -- into the ordinary workspace. Defer until it returns.
                    pending_tile[identity] = true
                end
            end
        end
        -- Capture every box before tiling a grouped member updates its peers.
        for _, window in ipairs(owned) do tile(window) end

        if restore_layout then hl.dispatch(hl.dsp.layout("restore")) end
        return true
    end

    local function enable(id, mode)
        mode = mode or { owned = {} }
        mode.suspended = false
        modes[id] = mode

        -- nary restores this photograph only when the set of windows is still
        -- identical. If one opens or closes while untiled, its normal arrival
        -- layout is retained instead of resurrecting stale structure.
        -- Each window's tile box, copied before anything floats: once one
        -- floats, the layout reflows the rest to fill the screen, and a window
        -- floated after that would keep a full-screen box.
        local to_float, tile_boxes = {}, {}
        for _, window in ipairs(hl.get_windows() or {}) do
            local identity = window_id(window)
            if on_workspace(window, id) and identity and window.mapped
                and not window.floating
            then
                -- Build the complete ownership plan before dispatching. One
                -- float can update every member of a tab group immediately;
                -- observing between dispatches would otherwise own only its
                -- visible member and strand the others after F1 unfolds it.
                mode.owned[identity] = true
                pending_tile[identity] = nil
                to_float[#to_float + 1] = window
                local box = copy_geometry(window)
                tile_boxes[identity] = box and M.shrink(box, M.FIRST_FLOAT_SCALE)
            end
        end

        -- Selection may finish after focus crossed to another workspace.
        -- Photograph the source directly when the layout adapter supports it.
        if options.hold_layout then
            options.hold_layout(id)
        elseif workspace_id(visible_workspace()) == id then
            hl.dispatch(hl.dsp.layout("hold"))
        end
        for _, window in ipairs(to_float) do
            hl.dispatch(hl.dsp.window.float({ action = "on", window = window }))
        end
        -- Where the window last floated here, else its tile shrunk about its
        -- centre, so a first untile keeps the layout but visibly lets go.
        local saved = geometries[id] or {}
        for _, window in ipairs(to_float) do
            local identity = window_id(window)
            local geometry = saved[identity] or tile_boxes[identity]
            if geometry then
                hl.dispatch(hl.dsp.window.resize({
                    x = geometry.w, y = geometry.h, window = window,
                }))
                hl.dispatch(hl.dsp.window.move({
                    x = geometry.x, y = geometry.y, window = window,
                }))
            end
        end
        return true
    end

    -- What is on the workspace right now: how many windows are tiled, and which
    -- float. Pinned windows belong to every workspace, so they count as neither.
    local function survey(id)
        local tiled, floating = 0, {}
        for _, window in ipairs(hl.get_windows() or {}) do
            if on_workspace(window, id) and window.mapped and not window.pinned then
                if window.floating then
                    floating[#floating + 1] = window
                else
                    tiled = tiled + 1
                end
            end
        end
        return tiled, floating
    end

    -- Super+F1 reads the workspace as it is on screen rather than trusting
    -- remembered ownership, which a restart, a session restore or a window
    -- that arrived already floating can leave out of step with what is shown.
    -- Anything tiled: float the lot. Everything floating: tile the lot, dialogs
    -- included. Pinned windows belong to every workspace and are left alone.
    local toggle = persisting(function()
        local id = workspace_id(visible_workspace())
        if not id then return false end

        local tiled, floating = survey(id)
        if tiled > 0 then
            local ok = enable(id, modes[id])
            if ok then remember_workspace(id, true) end
            return ok
        end
        if #floating == 0 then
            -- Nothing to look at: arm or disarm the workspace for new windows.
            if modes[id] then
                local ok = disable(id, true)
                if ok then remember_workspace(id, false) end
                return ok
            end
            local ok = enable(id)
            if ok then remember_workspace(id, true) end
            return ok
        end

        -- Capture every box before tiling a grouped member updates its peers,
        -- and draw the tiling from those boxes so nothing swaps sides.
        for _, window in ipairs(floating) do remember(id, window_id(window), window) end
        if options.arrange_layout then options.arrange_layout(id, layout_rects(floating)) end
        disable(id, false)
        remember_workspace(id, false)
        for _, window in ipairs(floating) do tile(window) end
        hl.dispatch(hl.dsp.layout("restore"))
        return true
    end)

    -- Suspend the opt-out while exposé lays out selectable panes. Ownership
    -- stays attached to this mode, and the returned continuation can resume
    -- only that exact workspace/mode, even if focus changes or it is removed.
    local begin_selection = persisting(function()
        local id = workspace_id(visible_workspace())
        local mode = id and modes[id]
        if not mode or mode.suspended then return nil end
        local owned = {}
        for _, window in ipairs(hl.get_windows() or {}) do
            local identity = window_id(window)
            if identity and on_workspace(window, id) and window.mapped and mode.owned[identity] then
                remember(id, identity, window)
                owned[#owned + 1] = window
            end
        end
        mode.suspended = true
        for _, window in ipairs(owned) do tile(window) end
        hl.dispatch(hl.dsp.layout("restore"))
        return persisting(function()
            if modes[id] ~= mode or not mode.suspended then return false end
            return enable(id, mode)
        end)
    end)

    -- Ownership lives in memory and dies with the compositor, while session
    -- restore brings the windows back floating. The session asks `owns` when
    -- saving and hands each such window back to `adopt` when restoring, so
    -- Super+F1 can still tile what the mode floated before a logout.
    local function owns(window)
        local identity = window_id(window)
        return identity ~= nil and owner_of(identity) ~= nil
    end

    local adopt = persisting(function(id, window)
        local identity = window_id(window)
        if not (type(id) == "number" and id > 0 and identity and window and window.mapped) then
            return false
        end
        local mode = modes[id]
        if not mode then
            mode = { owned = {}, suspended = false }
            modes[id] = mode
        end
        mode.owned[identity] = true
        pending_tile[identity] = nil
        remember_workspace(id, true)
        if not window.floating then
            hl.dispatch(hl.dsp.window.float({ action = "on", window = window }))
        end
        return true
    end)

    on("window.open", function(window)
        local id = workspace_id(window and window.workspace)
        local mode = id and modes[id]
        if mode and float_for(mode, window) and options.place_new then
            -- Ownership is already taken; a placement failure must not stop
            -- it being persisted (the window just keeps its tile's box).
            pcall(options.place_new, window)
        end
    end)

    on("window.move_to_workspace", function(window, destination)
        local identity = window_id(window)
        if not identity then return end

        local old_id, old_mode = owner_of(identity)
        if old_mode and not old_mode.suspended then remember(old_id, identity, window) end
        local destination_id = workspace_id(destination or (window and window.workspace))
        if not destination_id then
            -- Special workspaces are overlays, not a change in ownership.
            return
        end

        local destination_mode = modes[destination_id]

        if destination_mode then
            if old_mode and old_id ~= destination_id then
                old_mode.owned[identity] = nil
                destination_mode.owned[identity] = true
                pending_tile[identity] = nil
            elseif not old_mode then
                float_for(destination_mode, window)
            end
            if destination_mode.suspended and destination_mode.owned[identity] then tile(window) end
            return
        end

        if old_mode then old_mode.owned[identity] = nil end
        if old_mode or pending_tile[identity] then
            pending_tile[identity] = nil
            tile(window)
        end
    end)

    on("window.close", function(window)
        local identity = window_id(window)
        if not identity then return end
        local _, mode = owner_of(identity)
        if options.closing and mode and not mode.suspended and window.floating then
            pcall(options.closing, window)
        end
        pending_tile[identity] = nil
        forget(identity)
        for _, mode in pairs(modes) do mode.owned[identity] = nil end
    end)

    on("workspace.removed", function(workspace)
        local id = workspace_id(workspace)
        if id then
            disable(id, false)
            geometries[id] = nil
        end
    end)

    return {
        toggle = toggle,
        begin_selection = begin_selection,
        owns = owns,
        adopt = adopt,
        -- Whether tiling settings have nothing to act on here: every window
        -- floats, or the workspace is empty but armed. Read from the screen,
        -- like toggle, so exposé's temporary tiling counts as tiled.
        nothing_tiled = function()
            local id = workspace_id(visible_workspace())
            if not id then return false end
            local tiled, floating = survey(id)
            return tiled == 0 and (#floating > 0 or modes[id] ~= nil)
        end,
        is_active = function(workspace)
            local id = type(workspace) == "number" and workspace
                or workspace_id(workspace or visible_workspace())
            return id ~= nil and modes[id] ~= nil
        end,
    }
end

return M
