-- expose.lua — temporarily tile untiled workspaces and unfold grouped tabs
-- into selectable panes, then restore their mode with the chosen window raised.

local window_model = require("window_model")

local M = {}

local function copy_box(window)
    local at, size = window and window.at, window and window.size
    if not (at and size) then return nil end
    return { x = at.x, y = at.y, w = size.x, h = size.y }
end

local function grid_boxes(box, count, columns)
    local boxes = {}
    if not (box and count > 0 and columns > 0) then return boxes end

    local rows = math.ceil(count / columns)
    for index = 1, count do
        local column = (index - 1) % columns
        local row = math.floor((index - 1) / columns)
        local left = math.floor(box.x + box.w * column / columns)
        local right = math.floor(box.x + box.w * (column + 1) / columns)
        local top = math.floor(box.y + box.h * row / rows)
        local bottom = math.floor(box.y + box.h * (row + 1) / rows)
        boxes[index] = {
            x = left,
            y = top,
            w = right - left,
            h = bottom - top,
        }
    end
    return boxes
end

-- How many columns to use for `n` panes in a tile. Every count is tried and
-- scored by cell squareness plus the unevenness of an incomplete last row.
function M.grid_columns(w, h, n)
    if n < 2 or not w or not h or w <= 0 or h <= 0 then return 1 end

    local best, best_cost = 1, nil
    for cols = n, 1, -1 do
        local rows = math.ceil(n / cols)
        local aspect = (w / cols) / (h / rows)
        local cost = math.abs(math.log(aspect)) + (rows * cols - n) / n
        if not best_cost or cost < best_cost then
            best, best_cost = cols, cost
        end
    end
    return best
end

function M.new(hl, options)
    options = options or {}
    local dissolve_lone_groups = options.dissolve_lone_groups or function() end
    local hidden_workspace_for = options.hidden_workspace

    local exposed
    local armed = false
    local busy = false
    local select_button = options.select_button or "mouse:272"
    local expose_click
    -- The handle of the click capture, removed on its own when the spread folds.
    -- hl.unbind(key) would also drop every other unmodified bind on the button,
    -- such as window_drag's release observer and the scratchpad click watcher.
    local click_capture

    local function current_workspace()
        local monitor = hl.get_active_monitor()
        local workspace = monitor and monitor.active_workspace
        if workspace and type(workspace.id) == "number" and workspace.id > 0 then
            return workspace
        end
        local active = hl.get_active_workspace()
        if active and type(active.id) == "number" and active.id > 0 then
            return active
        end
    end

    local function hidden_windows(workspace)
        if not (hidden_workspace_for and workspace and type(workspace.id) == "number" and workspace.id > 0) then
            return {}, nil
        end
        local name = hidden_workspace_for(workspace.id)
        if not name then return {}, nil end
        local result = {}
        for _, window in ipairs(hl.get_windows() or {}) do
            if window.mapped and not window.pinned
                and window.workspace and window.workspace.name == name
            then
                result[#result + 1] = window
            end
        end
        return result, name
    end

    -- The window covering the workspace, if any, and whether it shares that
    -- workspace with others the overview could show.
    local function fullscreen_window(workspace)
        local covering, others = nil, false
        for _, window in ipairs(workspace and hl.get_windows() or {}) do
            if window.mapped and not window.pinned
                and window.workspace and window.workspace.id == workspace.id
            then
                local mode = tonumber(window.fullscreen) or 0
                if mode ~= 0 and not covering then
                    covering = { window = window, mode = mode == 1 and "maximized" or "fullscreen" }
                else
                    others = true
                end
            end
        end
        return covering, others
    end

    local function set_fullscreen(covering, action)
        hl.dispatch(hl.dsp.window.fullscreen({
            mode = covering.mode, action = action, window = covering.window,
        }))
    end

    local function visible_workspaces()
        local ids = {}
        for _, monitor in ipairs(hl.get_monitors() or {}) do
            local workspace = monitor.active_workspace
            local special = monitor.active_special_workspace
            if workspace and workspace.id then ids[workspace.id] = true end
            if special and special.id then ids[special.id] = true end
        end
        return ids
    end

    local function window_at_cursor(pos)
        pos = pos or hl.get_cursor_pos()
        if not pos then return nil end

        local visible = visible_workspaces()
        local best
        for _, window in ipairs(hl.get_windows() or {}) do
            local at, size = window.at, window.size
            if window.mapped and not window.hidden and at and size
                and window.workspace and visible[window.workspace.id]
                and pos.x >= at.x and pos.x < at.x + size.x
                and pos.y >= at.y and pos.y < at.y + size.y
            then
                local over = not best
                    or (window.floating and not best.floating)
                    or (window.floating == best.floating
                        and (window.focus_history_id or 0)
                            < (best.focus_history_id or 0))
                if over then best = window end
            end
        end
        return best
    end

    local function tabbed_groups()
        local workspace = hl.get_active_workspace()
        local seen, groups = {}, {}

        for _, window in ipairs(hl.get_windows() or {}) do
            local group = window.group
            if group and group.size > 1 and group.current
                and workspace and window.workspace
                and window.workspace.id == workspace.id
            then
                local anchor = group.current
                local key = tostring(window_model.id(anchor))
                if not seen[key] then
                    seen[key] = true
                    local rest = {}
                    for _, member in ipairs(window_model.group_members(group)) do
                        if not window_model.same(member, anchor) then
                            rest[#rest + 1] = member
                        end
                    end
                    groups[#groups + 1] = {
                        anchor = anchor,
                        rest = rest,
                        floating = anchor.floating or false,
                        box = copy_box(anchor),
                    }
                end
            end
        end
        return groups
    end

    local function unfold()
        busy = true
        local workspace = current_workspace()
        local hidden, hidden_ws = hidden_windows(workspace)
        -- An untiled workspace spreads its floats Mission Control-style when a
        -- spreader is wired in; otherwise it is tiled for the selection.
        local spreading = options.spread and options.untiled and options.untiled.is_active()
        local groups = tabbed_groups()
        local has_untiled = not spreading and options.untiled and options.untiled.is_active()
        local fullscreen, covers_others = fullscreen_window(workspace)
        if #groups == 0 and #hidden == 0 and not has_untiled and not spreading
            and not (fullscreen and covers_others)
        then
            busy = false
            return false
        end

        -- A fullscreen window covers every pane, so it steps down for the
        -- overview; folding puts it back unless another window was chosen.
        -- Group boxes are read again because they were the fullscreen ones.
        if fullscreen then
            set_fullscreen(fullscreen, "unset")
            groups = tabbed_groups()
        end

        -- Bring hidden windows onto the active workspace before begin_selection
        -- or spread so they participate in the overview as selectable panes.
        for _, window in ipairs(hidden) do
            hl.dispatch(hl.dsp.window.move({
                workspace = tostring(workspace.id),
                follow = false,
                window = window,
            }))
        end

        local resume = not spreading and options.untiled and options.untiled.begin_selection()
        if #groups == 0 and #hidden == 0 and not resume and not spreading and not fullscreen then
            busy = false
            return false
        end

        for _, group in ipairs(groups) do
            local size = group.anchor.size
            group.cols = M.grid_columns(
                size and size.x,
                size and size.y,
                #group.rest + 1
            )
            hl.dispatch(hl.dsp.layout(
                ("explode %s %d"):format(window_model.id(group.anchor), group.cols)
            ))
        end
        for _, group in ipairs(groups) do
            hl.dispatch(hl.dsp.group.toggle({ window = group.anchor }))
        end
        -- A floating group is absent from nary's target list, so the layout
        -- message above cannot place its newly freed members. Arrange that one
        -- group directly inside its original box; folding restores the box.
        for _, group in ipairs(groups) do
            if group.floating and group.box then
                local members = { group.anchor }
                for _, window in ipairs(group.rest) do members[#members + 1] = window end
                local boxes = grid_boxes(group.box, #members, group.cols)
                for index, window in ipairs(members) do
                    local box = boxes[index]
                    hl.dispatch(hl.dsp.window.resize({
                        x = box.w, y = box.h, window = window,
                    }))
                    hl.dispatch(hl.dsp.window.move({
                        x = box.x, y = box.y, window = window,
                    }))
                end
            end
        end
        -- After the tab grids, so freed tabs spread as windows of their own.
        local unspread = spreading and options.spread() or nil
        busy = false
        if spreading and not unspread and #groups == 0 and #hidden == 0 and not fullscreen then
            return false
        end

        local view = {
            groups = groups,
            resume = resume,
            unspread = unspread,
            hidden = hidden,
            hidden_workspace = hidden_ws,
            fullscreen = fullscreen,
        }
        exposed, armed = view, false
        hl.timer(function() if exposed == view then armed = true end end, {
            timeout = 120,
            type = "oneshot",
        })
        click_capture = hl.bind(select_button, expose_click)
        return true
    end

    local function fold(selected, fold_options)
        if not exposed then return false end
        local cancelled = fold_options and fold_options.cancel == true

        local focus_target = selected or hl.get_active_window()
        local focus_id = focus_target and window_model.id(focus_target)
        local chosen_id = not cancelled and focus_id or nil
        local view = exposed
        local groups = view.groups
        exposed, armed = nil, false
        if click_capture then click_capture:remove() end
        click_capture = nil

        busy = true
        -- Back to the pre-spread boxes first: folding tabs back relies on the
        -- grid positions they were unfolded into, and re-hiding relies on the
        -- restored floating box so a hidden window does not keep its spread size.
        if view.unspread then view.unspread() end
        for _, group in ipairs(groups) do
            local merged, raise = 0, 1
            for index, window in ipairs(group.rest) do
                if window.mapped then
                    local direction = (index < (group.cols or 1))
                        and "left" or "up"
                    hl.dispatch(hl.dsp.window.move({
                        window = window,
                        into_or_create_group = direction,
                    }))
                    merged = merged + 1
                    if window_model.id(window) == focus_id then
                        raise = merged + 1
                    end
                end
            end

            if merged > 0 and group.anchor.mapped then
                hl.dispatch(hl.dsp.group.active({
                    index = raise,
                    window = group.anchor,
                }))
            end

            if group.floating and group.box and group.anchor.mapped then
                hl.dispatch(hl.dsp.window.resize({
                    x = group.box.w, y = group.box.h, window = group.anchor,
                }))
                hl.dispatch(hl.dsp.window.move({
                    x = group.box.x, y = group.box.y, window = group.anchor,
                }))
            end
        end

        dissolve_lone_groups()
        local resumed = view.resume and view.resume()

        -- Any window that was hidden before Mission Control goes back to hiding
        -- unless it was the one chosen.
        local rehidden = {}
        if view.hidden_workspace then
            for _, window in ipairs(view.hidden or {}) do
                local id = window_model.id(window)
                if window.mapped and (chosen_id == nil or id ~= chosen_id) then
                    rehidden[id] = true
                    hl.dispatch(hl.dsp.window.move({
                        workspace = view.hidden_workspace,
                        follow = false,
                        window = window,
                    }))
                end
            end
        end

        if focus_target and focus_target.mapped and not rehidden[focus_id] then
            hl.dispatch(hl.dsp.focus({ window = focus_target }))
            if resumed or view.unspread then
                hl.dispatch(hl.dsp.window.alter_zorder({ mode = "top", window = focus_target }))
            end
        end
        local covering = view.fullscreen
        if covering and covering.window.mapped
            and (cancelled or chosen_id == window_model.id(covering.window))
        then
            set_fullscreen(covering, "set")
        end
        busy = false
        return true
    end

    hl.on("window.active", function()
        if exposed and armed and not busy then fold() end
    end)

    expose_click = function()
        if not exposed then return end
        local pos = hl.get_cursor_pos()
        if not pos then return end
        local window = window_at_cursor(pos)
        if window then
            fold(window)
        else
            fold(nil, { cancel = true })
        end
    end

    return {
        is_active = function() return exposed ~= nil end,
        select_target = fold,
        toggle = function()
            if exposed then return fold(nil, { cancel = true }) end
            return unfold()
        end,
    }
end

return M
