-- mission_control.lua — macOS Mission Control-style spread for floating
-- windows: every window keeps its place relative to the others, overlapping
-- ones are pushed apart, and the whole arrangement is scaled down uniformly to
-- fit the screen. Used by exposé (F1) on untiled workspaces instead of tiling.
--
-- The layout is KWin's "natural" Present Windows strategy, which models
-- Mission Control: resolve overlaps by separating each overlapping pair along
-- its axis of least penetration (the minimum translation vector), then fit the
-- bounding box into the work area, never enlarging. Separating along the
-- shallower overlap is what keeps a window that is clearly left of another
-- left of it, and uniform scaling preserves every such relation.

local M = {}

M.SPACING = 24        -- logical px between spread windows, before scaling
M.MAX_SCALE = 0.85    -- never larger than this, so F1 always visibly zooms out
local MAX_PASSES = 200

local function overlap(a, b, spacing)
    local px = math.min(a.x + a.w, b.x + b.w) - math.max(a.x, b.x) + spacing
    local py = math.min(a.y + a.h, b.y + b.h) - math.max(a.y, b.y) + spacing
    if px > 0 and py > 0 then return px, py end
    return nil
end

local function separate(rects, spacing)
    for _ = 1, MAX_PASSES do
        local moved = false
        for i = 1, #rects - 1 do
            for j = i + 1, #rects do
                local a, b = rects[i], rects[j]
                local px, py = overlap(a, b, spacing)
                if px then
                    moved = true
                    local dx = (b.x + b.w / 2) - (a.x + a.w / 2)
                    local dy = (b.y + b.h / 2) - (a.y + a.h / 2)
                    -- Coincident centres (a stacked pile) fan out by list order.
                    if px <= py then
                        local sign = dx < 0 and -1 or 1
                        a.x, b.x = a.x - sign * px / 2, b.x + sign * px / 2
                    else
                        local sign = dy < 0 and -1 or 1
                        a.y, b.y = a.y - sign * py / 2, b.y + sign * py / 2
                    end
                end
            end
        end
        if not moved then return end
    end
end

local function bounds(rects)
    local left, top, right, bottom = math.huge, math.huge, -math.huge, -math.huge
    for _, r in ipairs(rects) do
        left, top = math.min(left, r.x), math.min(top, r.y)
        right, bottom = math.max(right, r.x + r.w), math.max(bottom, r.y + r.h)
    end
    return { x = left, y = top, w = right - left, h = bottom - top }
end

local function round(value) return math.floor(value + 0.5) end

local function valid(box)
    return type(box) == "table" and type(box.x) == "number" and type(box.y) == "number"
        and type(box.w) == "number" and type(box.h) == "number"
        and box.x == box.x and box.y == box.y and box.w == box.w and box.h == box.h
        and math.abs(box.x) < math.huge and math.abs(box.y) < math.huge
        and box.w > 0 and box.h > 0 and box.w < math.huge and box.h < math.huge
end

--- Spread `boxes` ({x, y, w, h}, logical px) into `area`. Returns new boxes in
--- the same order; entries that are not usable boxes come back as nil.
function M.arrange(boxes, area, spacing)
    spacing = spacing or M.SPACING
    local rects, index = {}, {}
    for i, box in ipairs(boxes or {}) do
        if valid(box) then
            rects[#rects + 1] = { x = box.x, y = box.y, w = box.w, h = box.h }
            index[#rects] = i
        end
    end
    local out = {}
    if #rects == 0 or not valid(area) then return out end

    separate(rects, spacing)
    local b = bounds(rects)
    -- Mission Control always shrinks a little, even windows that already fit,
    -- so the overview reads as one. Shrink about the arrangement's own centre
    -- and then keep it on screen.
    local scale = math.min(M.MAX_SCALE, area.w / b.w, area.h / b.h)
    local w, h = b.w * scale, b.h * scale
    local ox = math.max(area.x, math.min(b.x + (b.w - w) / 2, area.x + area.w - w))
    local oy = math.max(area.y, math.min(b.y + (b.h - h) / 2, area.y + area.h - h))
    for k, r in ipairs(rects) do
        local left = round(ox + (r.x - b.x) * scale)
        local top = round(oy + (r.y - b.y) * scale)
        out[index[k]] = {
            x = left,
            y = top,
            w = math.max(1, round(ox + (r.x + r.w - b.x) * scale) - left),
            h = math.max(1, round(oy + (r.y + r.h - b.y) * scale) - top),
        }
    end
    return out
end

--------------------------------------------------------------------------------
-- Hyprland adapter
--------------------------------------------------------------------------------

local function box_of(window)
    local at, size = window.at, window.size
    if not (type(at) == "table" and type(size) == "table") then return nil end
    return { x = at.x, y = at.y, w = size.x, h = size.y }
end

--- @param options table { work_area = function(monitor): {x, y, w, h} }
function M.new(hl, options)
    options = options or {}

    local function set_box(window, box)
        hl.dispatch(hl.dsp.window.resize({ x = box.w, y = box.h, window = window }))
        hl.dispatch(hl.dsp.window.move({ x = box.x, y = box.y, window = window }))
    end

    --- Spread the floating windows on the monitor's visible workspace. Returns
    --- a function that puts every one back where it was, or nil if there was
    --- nothing to spread.
    local function spread()
        local monitor = hl.get_active_monitor()
        local workspace = monitor and monitor.active_workspace
        if not (workspace and workspace.id and options.work_area) then return nil end

        local windows, boxes = {}, {}
        for _, window in ipairs(hl.get_windows() or {}) do
            local box = box_of(window)
            if window.mapped and not window.hidden and window.floating and not window.pinned
                and (tonumber(window.fullscreen) or 0) == 0
                and window.workspace and window.workspace.id == workspace.id
                and valid(box)
            then
                windows[#windows + 1] = window
                boxes[#boxes + 1] = box
            end
        end
        if #windows == 0 then return nil end

        local targets = M.arrange(boxes, options.work_area(monitor))
        for i, window in ipairs(windows) do
            if targets[i] then set_box(window, targets[i]) end
        end

        return function()
            for i, window in ipairs(windows) do
                if window.mapped then set_box(window, boxes[i]) end
            end
        end
    end

    return { spread = spread }
end

return M
