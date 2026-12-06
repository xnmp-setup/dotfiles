-- floating_snap.lua — Ctrl+Cmd+arrow snapping for FLOATING windows, ported
-- from the macOS Hammerspoon bindings (dot_hammerspoon/init.lua, helpers.lua)
-- so both machines answer the same keys the same way. Tiled windows keep the
-- nary tree moves; the bind falls through to them when press() returns false.
--
--   Left/Right  anywhere -> that half -> that third -> neighbouring monitor.
--               A third steps through left/middle/right columns first; a
--               window flush on the far side slides across at its width.
--   Up          top-centre <-> maximised; the first Up remembers where the
--               window was so Down can put it back.
--   Down        restore the place remembered by Up, if any.
--   Two arrows  on different axes within CHORD_MS: a corner, half-wide and
--               CORNER_HEIGHT tall. The first arrow has already acted; the
--               corner replaces its result, as on macOS.
--
-- The rules work on CELLS: fractions { x, y, w, h } of a monitor's work area,
-- so they are independent of resolution, scale and gaps. Only the adapter at
-- the bottom (M.new) touches pixels or Hyprland.

local M = {}

M.CORNER_HEIGHT = 0.6
M.CHORD_MS = 100

-- Cell-space slack for "is it already there": about 14px on a 1440px axis,
-- enough to absorb rounding and clients that snap their size to a grid.
local EPSILON = 0.01
-- How close a width must be to a third or a half to count as one (macOS: 5%).
local RATIO_TOLERANCE = 0.05

local FULL = { x = 0, y = 0, w = 1, h = 1 }
local OPPOSITE = { left = "right", right = "left" }
local AXIS = { up = "vertical", down = "vertical", left = "horizontal", right = "horizontal" }

local function near(a, b, tolerance)
    return math.abs(a - b) <= (tolerance or EPSILON)
end

function M.same(a, b)
    return near(a.x, b.x) and near(a.y, b.y) and near(a.w, b.w) and near(a.h, b.h)
end

-- The edge a cell is flush against: "left", "right", or nil for neither/both.
local function flush_side(cell)
    local left, right = near(cell.x, 0), near(cell.x + cell.w, 1)
    if left and not right then return "left" end
    if right and not left then return "right" end
    return nil
end

local function against(side, w, y, h)
    return { x = side == "left" and 0 or 1 - w, y = y, w = w, h = h }
end

--------------------------------------------------------------------------------
-- Rules
--------------------------------------------------------------------------------

-- Left/Right. Returns { cell = c } for this monitor, or { cross = true, cell = c }
-- for the neighbouring monitor in that direction.
function M.step_side(cell, side)
    if near(cell.w, 1/3, RATIO_TOLERANCE) then
        local column = math.max(0, math.min(2, math.floor(cell.x * 3 + 0.5)))
        local next_column = column + (side == "right" and 1 or -1)
        if next_column >= 0 and next_column <= 2 then
            return { cell = { x = next_column / 3, y = cell.y, w = 1/3, h = cell.h } }
        end
        return { cross = true, cell = against(OPPOSITE[side], 1/3, 0, 1) }
    end

    local flush = flush_side(cell)
    if not flush then
        return { cell = against(side, 1/2, 0, 1) }
    end
    if flush == side then
        if near(cell.w, 1/2, RATIO_TOLERANCE) then
            -- Keeps its height, so a corner narrows into a corner third.
            return { cell = against(side, 1/3, cell.y, cell.h) }
        end
        return { cross = true, cell = against(OPPOSITE[side], cell.w, 0, 1) }
    end
    return { cell = against(side, cell.w, 0, 1) }
end

-- macOS geometry: half the width on an ultrawide, three quarters otherwise.
function M.top_centre(aspect)
    local w = aspect > 2.0 and 0.5 or 0.75
    return { x = (1 - w) / 2, y = 0, w = w, h = 0.8 }
end

-- Up. `remember` asks the caller to keep the starting place for Down.
function M.step_up(cell, aspect)
    local centre = M.top_centre(aspect)
    if M.same(cell, FULL) then return { cell = centre } end
    if M.same(cell, centre) then return { cell = FULL } end
    return { cell = centre, remember = true }
end

function M.corner(vertical, side)
    local h = M.CORNER_HEIGHT
    return {
        x = side == "left" and 0 or 0.5,
        y = vertical == "up" and 0 or 1 - h,
        w = 0.5,
        h = h,
    }
end

-- One arrow press against the chord window. `pending` is the arrow pressed
-- within the last CHORD_MS (or nil). Returns the action, which is either
-- { arrow = direction } or { corner = { vertical, side } }, plus the arrow that
-- stays open for a chord afterwards. A chord closes the window, so a third
-- arrow starts afresh.
function M.chord(pending, direction)
    if not pending then return { arrow = direction }, direction end
    if AXIS[pending] == AXIS[direction] then return { arrow = direction }, nil end
    local vertical = AXIS[pending] == "vertical" and pending or direction
    local side = AXIS[pending] == "horizontal" and pending or direction
    return { corner = { vertical, side } }, nil
end

--------------------------------------------------------------------------------
-- Pixels
--------------------------------------------------------------------------------

local function round(value)
    return math.floor(value + 0.5)
end

-- Hyprland reports gaps as { top, right, bottom, left }; accept a bare number too.
local function sides(value)
    if type(value) == "number" then
        return { top = value, right = value, bottom = value, left = value }
    end
    value = type(value) == "table" and value or {}
    return {
        top = tonumber(value.top) or 0,
        right = tonumber(value.right) or 0,
        bottom = tonumber(value.bottom) or 0,
        left = tonumber(value.left) or 0,
    }
end
M.sides = sides

-- A monitor's work area in logical pixels: the monitor, less panel
-- reservations (already logical), less the outer gaps. Hyprland reports the
-- mode size in physical pixels, before rotation.
function M.work_area(monitor, gaps_out)
    local scale = tonumber(monitor.scale) or 1
    if scale <= 0 then scale = 1 end
    local w, h = (monitor.width or 0) / scale, (monitor.height or 0) / scale
    if (tonumber(monitor.transform) or 0) % 2 == 1 then w, h = h, w end

    local reserved, gaps = sides(monitor.reserved), sides(gaps_out)
    local left, top = reserved.left + gaps.left, reserved.top + gaps.top
    return {
        x = (monitor.x or 0) + left,
        y = (monitor.y or 0) + top,
        w = math.max(1, w - left - reserved.right - gaps.right),
        h = math.max(1, h - top - reserved.bottom - gaps.bottom),
    }
end

-- Gap model, as for tiles: lay the cell out edge-to-edge in the area, then
-- shrink it by `inset` (gaps_in + border) on every side. Edges are rounded
-- rather than sizes, so two halves leave exactly the same seam.
function M.cell_to_box(area, inset, cell)
    local left = round(area.x + cell.x * area.w + inset)
    local top = round(area.y + cell.y * area.h + inset)
    local right = round(area.x + (cell.x + cell.w) * area.w - inset)
    local bottom = round(area.y + (cell.y + cell.h) * area.h - inset)
    return { x = left, y = top, w = math.max(1, right - left), h = math.max(1, bottom - top) }
end

function M.box_to_cell(area, inset, box)
    return {
        x = (box.x - inset - area.x) / area.w,
        y = (box.y - inset - area.y) / area.h,
        w = (box.w + 2 * inset) / area.w,
        h = (box.h + 2 * inset) / area.h,
    }
end

--------------------------------------------------------------------------------
-- Hyprland adapter
--------------------------------------------------------------------------------

--- A monitor's work area from the live config, plus the per-box inset
--- (gaps_in + border) that tiles get. Shared with mission_control.lua.
function M.live_geometry(hl, monitor)
    local function config(key)
        local ok, value = pcall(hl.get_config, key)
        if ok then return value end
    end
    local area = M.work_area(monitor, config("general.gaps_out"))
    local gaps_in = sides(config("general.gaps_in"))
    local inset = math.max(gaps_in.top, gaps_in.left) + (tonumber(config("general.border_size")) or 0)
    return area, inset
end

local function box_of(window)
    local at, size = window.at, window.size
    if not (type(at) == "table" and type(size) == "table") then return nil end
    local x, y, w, h = tonumber(at.x), tonumber(at.y), tonumber(size.x), tonumber(size.y)
    if not (x and y and w and h) then return nil end
    return { x = x, y = y, w = w, h = h }
end

-- Not by id sign: named workspaces have negative ids too.
local function on_ordinary_workspace(window)
    local workspace = window.workspace
    return workspace ~= nil and not workspace.special
        and not tostring(workspace.name or ""):match("^special")
end

--- @param options table { cross_monitor = function(direction): boolean }
---   cross_monitor moves the active window onto the neighbouring monitor's
---   workspace (window_navigation does this for tiles too, so a float that
---   lands on a tiled workspace and gets tiled there enters at the right edge).
function M.new(hl, options)
    options = options or {}
    local remembered = {}   -- stable_id -> { box, monitor } saved by Up
    local pending, generation = nil, 0

    local function geometry(monitor) return M.live_geometry(hl, monitor) end

    local function monitor_of(window)
        return window.monitor or hl.get_active_monitor()
    end

    local function snappable(window)
        return window and window.mapped and window.floating and not window.hidden
            and (tonumber(window.fullscreen) or 0) == 0
            and box_of(window) ~= nil
            and monitor_of(window) ~= nil
    end

    local function set_box(window, box)
        hl.dispatch(hl.dsp.window.resize({ x = box.w, y = box.h, window = window }))
        hl.dispatch(hl.dsp.window.move({ x = box.x, y = box.y, window = window }))
    end

    local function place(window, monitor, cell)
        local area, inset = geometry(monitor)
        set_box(window, M.cell_to_box(area, inset, cell))
    end

    local function cell_of(window, monitor)
        local area, inset = geometry(monitor)
        return M.box_to_cell(area, inset, box_of(window)), area
    end

    local function side(window, direction)
        local monitor = monitor_of(window)
        local plan = M.step_side(cell_of(window, monitor), direction)
        if not plan.cross then return place(window, monitor, plan.cell) end

        -- A scratchpad crossing would be pulled off its special workspace.
        if not (on_ordinary_workspace(window) and options.cross_monitor) then return end
        if not options.cross_monitor(direction) then return end
        -- Arriving on a workspace that tiles may have tiled it; that layout wins.
        local moved = hl.get_active_window()
        if snappable(moved) then place(moved, monitor_of(moved), plan.cell) end
    end

    local function up(window)
        local monitor = monitor_of(window)
        local cell, area = cell_of(window, monitor)
        local plan = M.step_up(cell, area.w / area.h)
        if plan.remember then
            remembered[tostring(window.stable_id)] = { box = box_of(window), monitor = monitor.id }
        end
        place(window, monitor, plan.cell)
    end

    local function down(window)
        local key = tostring(window.stable_id)
        local saved = remembered[key]
        remembered[key] = nil
        -- A box saved on another monitor would land the window outside its
        -- workspace's monitor; drop it rather than strand the window.
        if saved and saved.monitor == monitor_of(window).id then set_box(window, saved.box) end
    end

    local ARROWS = { left = side, right = side, up = up, down = down }

    local function act(window, action)
        if action.corner then
            place(window, monitor_of(window), M.corner(action.corner[1], action.corner[2]))
        else
            ARROWS[action.arrow](window, action.arrow)
        end
    end

    -- Returns false, doing nothing, when the active window is not a float this
    -- can place; the caller then runs the tiled behaviour.
    local function press(direction)
        local window = hl.get_active_window()
        if not (ARROWS[direction] and snappable(window)) then
            pending = nil
            return false
        end

        local action
        action, pending = M.chord(pending, direction)
        generation = generation + 1
        if pending then
            local mine = generation
            hl.timer(function()
                if generation == mine then pending = nil end
            end, { timeout = M.CHORD_MS, type = "oneshot" })
        end
        act(window, action)
        return true
    end

    hl.on("window.close", function(window)
        if window then remembered[tostring(window.stable_id)] = nil end
    end)

    -- Where Up would put the window: the spot a new float on an untiled
    -- workspace opens at, rather than the full-screen box of the tile it
    -- briefly was.
    local function place_top_centre(window)
        -- A window that asked for fullscreen keeps it.
        if not window or (tonumber(window.fullscreen) or 0) ~= 0 then return false end
        local monitor = monitor_of(window)
        if not monitor then return false end
        local area = geometry(monitor)
        place(window, monitor, M.top_centre(area.w / area.h))
        return true
    end

    return { press = press, place_top_centre = place_top_centre }
end

return M
