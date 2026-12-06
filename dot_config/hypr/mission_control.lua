-- mission_control.lua — macOS Mission Control-style spread for floating
-- windows: every window keeps its place relative to the others, overlapping
-- ones are pushed apart, and the arrangement is fitted to the screen. Used by
-- exposé (F1) on untiled workspaces instead of tiling.
--
-- The layout is KWin's "natural" Present Windows strategy, which models
-- Mission Control:
--   1. Separate: resolve overlaps by pushing each overlapping pair apart along
--      one axis, then fit the bounding box into the work area, never enlarging.
--      Pushing along the shallower overlap (the minimum translation vector)
--      keeps a window that is clearly left of another left of it. On a screen
--      whose shape differs from the windows' (an ultrawide), that can stack
--      windows that would sit better side by side, so a second run weighs each
--      push by how the bounding box compares with the screen's shape, and wins
--      when it fits noticeably larger.
--   2. Spread: the fitted arrangement is uniformly scaled, so the screen's
--      other dimension is usually left part empty. Moving the window centres
--      apart along an axis (never past their full-size distances) keeps every
--      order and gap while opening room around the windows.
--   3. Fill gaps (KWin's fillGaps): each window then grows outward into the
--      free space around it, aspect kept, up to MAX_GROWTH times the fitted
--      scale so sizes stay comparable. The spread is kept only when it lets
--      windows grow; otherwise they stay compact about their centre.
-- Windows piled on one centre carry no order to keep; they are laid out as a
-- grid first, shaped for the screen.

local M = {}

M.SPACING = 24        -- logical px between spread windows, before scaling
M.MAX_SCALE = 0.85    -- never larger than this, so F1 always visibly zooms out
M.MAX_GROWTH = 1.5    -- filling gaps grows a window at most this much past the fit
local MAX_PASSES = 200
local GROW_STEP = 0.02
local SPREAD_GAIN = 1.05  -- spreading must buy this much more covered area

local function overlap(a, b, spacing)
    local px = math.min(a.x + a.w, b.x + b.w) - math.max(a.x, b.x) + spacing
    local py = math.min(a.y + a.h, b.y + b.h) - math.max(a.y, b.y) + spacing
    if px > 0 and py > 0 then return px, py end
    return nil
end

local function bounds(rects)
    local left, top, right, bottom = math.huge, math.huge, -math.huge, -math.huge
    for _, r in ipairs(rects) do
        left, top = math.min(left, r.x), math.min(top, r.y)
        right, bottom = math.max(right, r.x + r.w), math.max(bottom, r.y + r.h)
    end
    return { x = left, y = top, w = right - left, h = bottom - top }
end

local function copy(rects)
    local out = {}
    for i, r in ipairs(rects) do out[i] = { x = r.x, y = r.y, w = r.w, h = r.h } end
    return out
end

local function covered(rects)
    local sum = 0
    for _, r in ipairs(rects) do sum = sum + r.w * r.h end
    return sum
end

--- Push overlapping pairs apart until none overlap. `sideways(px, py, b)`
--- picks the axis for a pair overlapping by px, py; b is the pass's bounds.
local function separate(rects, spacing, sideways)
    for _ = 1, MAX_PASSES do
        local moved = false
        local b = bounds(rects)
        for i = 1, #rects - 1 do
            for j = i + 1, #rects do
                local a, c = rects[i], rects[j]
                local px, py = overlap(a, c, spacing)
                if px then
                    moved = true
                    local dx = (c.x + c.w / 2) - (a.x + a.w / 2)
                    local dy = (c.y + c.h / 2) - (a.y + a.h / 2)
                    if sideways(px, py, b) then
                        local sign = dx < 0 and -1 or 1
                        a.x, c.x = a.x - sign * px / 2, c.x + sign * px / 2
                    else
                        local sign = dy < 0 and -1 or 1
                        a.y, c.y = a.y - sign * py / 2, c.y + sign * py / 2
                    end
                end
            end
        end
        if not moved then return end
    end
end

--- Separate a copy of `rects`, then shrink it uniformly about its own centre
--- into `area`. Returns the placement and its scale.
local function fit(rects, area, spacing, sideways)
    local placed = copy(rects)
    separate(placed, spacing, sideways)
    local b = bounds(placed)
    local scale = math.min(M.MAX_SCALE, area.w / b.w, area.h / b.h)
    local w, h = b.w * scale, b.h * scale
    local ox = math.max(area.x, math.min(b.x + (b.w - w) / 2, area.x + area.w - w))
    local oy = math.max(area.y, math.min(b.y + (b.h - h) / 2, area.y + area.h - h))
    for _, r in ipairs(placed) do
        r.x, r.y = ox + (r.x - b.x) * scale, oy + (r.y - b.y) * scale
        r.w, r.h = r.w * scale, r.h * scale
    end
    return placed, scale
end

--- Lay each pile of windows sharing a centre out as a grid about that centre.
local function grid_piles(rects, area, spacing)
    local piles, keys = {}, {}
    for i, r in ipairs(rects) do
        local key = math.floor(r.x + r.w / 2 + 0.5) .. ":" .. math.floor(r.y + r.h / 2 + 0.5)
        if not piles[key] then piles[key] = {}; keys[#keys + 1] = key end
        table.insert(piles[key], i)
    end
    for _, key in ipairs(keys) do
        local pile = piles[key]
        if #pile > 1 then
            local cw, ch = 0, 0
            for _, i in ipairs(pile) do
                cw, ch = math.max(cw, rects[i].w + spacing), math.max(ch, rects[i].h + spacing)
            end
            local ideal = math.sqrt(#pile * (area.w / area.h) / (cw / ch))
            local cols = math.max(1, math.min(#pile, math.floor(ideal + 0.5)))
            local rows = math.ceil(#pile / cols)
            for m, i in ipairs(pile) do
                local col, row = (m - 1) % cols, math.floor((m - 1) / cols)
                rects[i].x = rects[i].x + (col - (cols - 1) / 2) * cw
                rects[i].y = rects[i].y + (row - (rows - 1) / 2) * ch
            end
        end
    end
end

--- Move centres apart along one axis (pos/len name its fields), by at most
--- `limit` times, as far as `lo`..`lo + span` allows; sizes stay. Scaling
--- centre distances by a factor >= 1 keeps every order and widens every gap.
--- The centres' midpoint stays put where the edges allow.
local function spread_axis(placed, lo, span, pos, len, limit)
    local cmin, cmax = math.huge, -math.huge
    for _, r in ipairs(placed) do
        local c = r[pos] + r[len] / 2
        cmin, cmax = math.min(cmin, c), math.max(cmax, c)
    end
    -- Offsets that keep every box inside at factor f.
    local function offsets(f)
        local low, high = -math.huge, math.huge
        for _, r in ipairs(placed) do
            local d = f * (r[pos] + r[len] / 2 - cmin)
            low = math.max(low, lo + r[len] / 2 - d)
            high = math.min(high, lo + span - r[len] / 2 - d)
        end
        return low, high
    end
    local function feasible(f) local low, high = offsets(f); return low <= high end
    if not (limit > 1 and feasible(1)) then return end
    local good, bad = 1, limit
    if feasible(limit) then
        good = limit
    else
        for _ = 1, 30 do
            local mid = (good + bad) / 2
            if feasible(mid) then good = mid else bad = mid end
        end
    end
    local low, high = offsets(good)
    local base = math.max(low, math.min(high, cmin + (cmax - cmin) * (1 - good) / 2))
    for _, r in ipairs(placed) do
        r[pos] = base + good * (r[pos] + r[len] / 2 - cmin) - r[len] / 2
    end
end

local function inside(r, area)
    return r.x >= area.x and r.y >= area.y
        and r.x + r.w <= area.x + area.w and r.y + r.h <= area.y + area.h
end

local function clear(placed, k, candidate, area, spacing)
    if not inside(candidate, area) then return false end
    for j, other in ipairs(placed) do
        if j ~= k and overlap(candidate, other, spacing) then return false end
    end
    return true
end

-- Where a growing box may sit relative to its current one: centred, against
-- an edge, or in a corner. The current box always stays inside the grown one.
local ANCHORS = {
    { 0.5, 0.5 }, { 0, 0.5 }, { 1, 0.5 }, { 0.5, 0 }, { 0.5, 1 },
    { 0, 0 }, { 1, 0 }, { 0, 1 }, { 1, 1 },
}

--- Round-robin, each window grows a step while it stays inside the area,
--- clear of the others and no wider than `cap` times its real width.
local function fill_gaps(placed, originals, area, spacing, cap)
    local grew = true
    while grew do
        grew = false
        for k, r in ipairs(placed) do
            local w = math.min(r.w * (1 + GROW_STEP), originals[k].w * cap)
            if w > r.w + 0.5 then
                local h = r.h * w / r.w
                for _, anchor in ipairs(ANCHORS) do
                    local candidate = {
                        x = r.x - (w - r.w) * anchor[1], y = r.y - (h - r.h) * anchor[2], w = w, h = h,
                    }
                    if clear(placed, k, candidate, area, spacing) then
                        placed[k] = candidate
                        grew = true
                        break
                    end
                end
            end
        end
    end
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

    grid_piles(rects, area, spacing)
    local placed, scale = fit(rects, area, spacing, function(px, py) return px <= py end)
    local shaped, shaped_scale = fit(rects, area, spacing, function(px, py, b)
        return px * b.w * area.h <= py * b.h * area.w
    end)
    if shaped_scale > scale * SPREAD_GAIN then placed, scale = shaped, shaped_scale end

    local gap, cap = spacing * scale, math.min(M.MAX_SCALE, scale * M.MAX_GROWTH)
    local spread = copy(placed)
    spread_axis(spread, area.x, area.w, "x", "w", 1 / scale)
    spread_axis(spread, area.y, area.h, "y", "h", 1 / scale)
    fill_gaps(spread, rects, area, gap, cap)
    fill_gaps(placed, rects, area, gap, cap)
    if covered(spread) > covered(placed) * SPREAD_GAIN then placed = spread end

    for k, r in ipairs(placed) do
        local left, top = round(r.x), round(r.y)
        out[index[k]] = {
            x = left,
            y = top,
            w = math.max(1, round(r.x + r.w) - left),
            h = math.max(1, round(r.y + r.h) - top),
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
