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
--   4. Spatial shelves: when pairwise pushing still traps windows into a
--      cramped stack (e.g. three windows piled on one side of an ultrawide
--      while the rest sits sparse), partition the centre-ordered windows into
--      balanced columns or rows and water-fill shorter shelves into leftover
--      space, keeping every shelf within MAX_GROWTH of the base scale. Shelves
--      replace the natural spread only when they buy clearly more coverage, or
--      when separation gave up with windows still overlapping.
-- Windows piled on one centre carry no order to keep; they are laid out as a
-- grid first, shaped for the screen.

local M = {}

M.SPACING = 24        -- logical px between spread windows, before scaling
M.MAX_SCALE = 0.85    -- never larger than this, so F1 always visibly zooms out
M.NATURAL_LIMIT = 15  -- more windows than this go straight to shelves: see arrange
M.MAX_GROWTH = 1.5    -- filling gaps grows a window at most this much past the fit
local MAX_PASSES = 200
local GROW_STEP = 0.02
local SPREAD_GAIN = 1.05  -- spreading must buy this much more covered area
local SHELF_GAIN = 1.10   -- shelf packing must beat the natural spread by this much
local SHELF_TIE = 1.02    -- within this ratio, prefer less window movement
local MAX_EXHAUSTIVE = 10 -- exact contiguous partitions up to this many windows

local function overlap(a, b, spacing)
    local px = math.min(a.x + a.w, b.x + b.w) - math.max(a.x, b.x) + spacing
    local py = math.min(a.y + a.h, b.y + b.h) - math.max(a.y, b.y) + spacing
    if px > 0 and py > 0 then return px, py end
    return nil
end

local function any_overlap(rects)
    for i = 1, #rects - 1 do
        for j = i + 1, #rects do
            if overlap(rects[i], rects[j], 0) then return true end
        end
    end
    return false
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

--- Water-fill per-shelf scales from the uniform base scale `s0` up into any
--- leftover primary span `p_avail`, bounded by each shelf's secondary headroom,
--- `M.MAX_SCALE`, and `s0 * M.MAX_GROWTH`.
local function waterfill_shelves(primary, sec_sum, counts, p_avail, s_avail, spacing)
    local k = #primary
    local sum_p, max_s_raw = 0, 0
    for i = 1, k do
        sum_p = sum_p + primary[i]
        max_s_raw = math.max(max_s_raw, sec_sum[i] + (counts[i] - 1) * spacing)
    end
    local base_p = sum_p + (k - 1) * spacing
    if base_p <= 0 or max_s_raw <= 0 then return nil, 0 end

    local s0 = math.min(M.MAX_SCALE, p_avail / base_p, s_avail / max_s_raw)
    if s0 <= 0 then return nil, 0 end

    local gap = spacing * s0
    local net_p = p_avail - (k - 1) * gap
    local scales, ceiling = {}, {}
    for i = 1, k do
        scales[i] = s0
        local avail_s = s_avail - (counts[i] - 1) * gap
        ceiling[i] = math.max(s0, math.min(M.MAX_SCALE, s0 * M.MAX_GROWTH, avail_s / sec_sum[i]))
    end

    for _ = 1, k do
        local used, active_p = 0, 0
        for i = 1, k do
            used = used + scales[i] * primary[i]
            if scales[i] < ceiling[i] - 1e-9 then active_p = active_p + primary[i] end
        end
        local rem = net_p - used
        if rem <= 1e-6 or active_p <= 0 then break end
        local delta = rem / active_p
        for i = 1, k do
            if scales[i] < ceiling[i] - 1e-9 then
                delta = math.min(delta, ceiling[i] - scales[i])
            end
        end
        if delta <= 1e-9 then break end
        for i = 1, k do
            if scales[i] < ceiling[i] - 1e-9 then scales[i] = scales[i] + delta end
        end
    end

    -- Guard against floating-point overshoot past `net_p`.
    local used = 0
    for i = 1, k do used = used + scales[i] * primary[i] end
    if used > net_p and used > 0 then
        local fix = net_p / used
        for i = 1, k do scales[i] = scales[i] * fix end
    end
    return scales, gap
end

--- Partition `rects` ordered along `axis` ("x" = columns, "y" = rows) into
--- contiguous shelves, preserving order both across shelves and within each
--- shelf, and water-filling shorter shelves into leftover space.
local function pack_shelves(rects, area, spacing, axis)
    local n = #rects
    local p_pos, p_len, s_pos, s_len
    if axis == "x" then
        p_pos, p_len, s_pos, s_len = "x", "w", "y", "h"
    else
        p_pos, p_len, s_pos, s_len = "y", "h", "x", "w"
    end

    local order = {}
    for i = 1, n do order[i] = i end
    table.sort(order, function(a, b)
        local ca = rects[a][p_pos] + rects[a][p_len] / 2
        local cb = rects[b][p_pos] + rects[b][p_len] / 2
        if math.abs(ca - cb) > 1 then return ca < cb end
        local sa = rects[a][s_pos] + rects[a][s_len] / 2
        local sb = rects[b][s_pos] + rects[b][s_len] / 2
        if math.abs(sa - sb) > 1 then return sa < sb end
        return a < b
    end)

    local best_placed, best_area, best_gap = nil, -1, 0
    local primary, sec_sum, counts = {}, {}, {}

    local function evaluate(groups)
        local k = #groups
        for g = 1, k do
            local gp, gs = 0, 0
            for _, idx in ipairs(groups[g]) do
                gp = math.max(gp, rects[idx][p_len])
                gs = gs + rects[idx][s_len]
            end
            primary[g], sec_sum[g], counts[g] = gp, gs, #groups[g]
        end
        for g = k + 1, #primary do primary[g], sec_sum[g], counts[g] = nil, nil, nil end

        local scales, gap = waterfill_shelves(
            primary, sec_sum, counts, area[p_len], area[s_len], spacing
        )
        if not scales then return end

        local total_area = 0
        for g = 1, k do
            local sc2 = scales[g] * scales[g]
            for _, idx in ipairs(groups[g]) do
                total_area = total_area + rects[idx].w * rects[idx].h * sc2
            end
        end
        if total_area <= best_area * (1 + 1e-6) then return end

        local placed = {}
        local total_p = (k - 1) * gap
        for g = 1, k do total_p = total_p + primary[g] * scales[g] end
        local p_cursor = area[p_pos] + math.max(0, (area[p_len] - total_p) / 2)
        for g = 1, k do
            local grp = {}
            for i, idx in ipairs(groups[g]) do grp[i] = idx end
            table.sort(grp, function(a, b)
                local sa = rects[a][s_pos] + rects[a][s_len] / 2
                local sb = rects[b][s_pos] + rects[b][s_len] / 2
                if math.abs(sa - sb) > 1 then return sa < sb end
                return a < b
            end)
            local sc = scales[g]
            local gp = primary[g] * sc
            local gs = sec_sum[g] * sc + (#grp - 1) * gap
            local s_cursor = area[s_pos] + math.max(0, (area[s_len] - gs) / 2)
            for _, idx in ipairs(grp) do
                local pw = rects[idx][p_len] * sc
                local sw = rects[idx][s_len] * sc
                local box = {}
                box[p_pos] = p_cursor + (gp - pw) / 2
                box[p_len] = pw
                box[s_pos] = s_cursor
                box[s_len] = sw
                placed[idx] = box
                s_cursor = s_cursor + sw + gap
            end
            p_cursor = p_cursor + gp + gap
        end
        best_area, best_placed, best_gap = total_area, placed, gap
    end

    if n <= MAX_EXHAUSTIVE then
        local masks = 2 ^ (n - 1)
        for mask = 0, masks - 1 do
            local groups = { { order[1] } }
            local m = mask
            for i = 2, n do
                if m % 2 == 1 then
                    groups[#groups + 1] = { order[i] }
                else
                    groups[#groups][#groups[#groups] + 1] = order[i]
                end
                m = math.floor(m / 2)
            end
            evaluate(groups)
        end
    else
        local max_k = math.min(n, math.max(12, math.ceil(math.sqrt(n * 4))))
        local dp, prev = {}, {}
        for g = 1, max_k do dp[g], prev[g] = {}, {} end
        local ps = 0
        for i = 1, n do
            ps = ps + rects[order[i]][s_len] + (i > 1 and spacing or 0)
            dp[1][i], prev[1][i] = ps, 0
        end
        for g = 2, max_k do
            for i = g, n do
                local best_v, best_j = math.huge, g - 1
                local gs = 0
                for j = i, g, -1 do
                    gs = gs + rects[order[j]][s_len] + (j < i and spacing or 0)
                    local v = math.max(dp[g - 1][j - 1], gs)
                    if v < best_v then best_v, best_j = v, j - 1 end
                end
                dp[g][i], prev[g][i] = best_v, best_j
            end
        end
        for K = 1, max_k do
            local groups, cur = {}, n
            for g = K, 1, -1 do
                local p = prev[g][cur]
                local grp = {}
                for idx = p + 1, cur do grp[#grp + 1] = order[idx] end
                groups[g], cur = grp, p
            end
            evaluate(groups)
        end
    end

    return best_placed, best_gap
end

local function displacement(placed, originals)
    local sum = 0
    for k, r in ipairs(placed) do
        local dx = (r.x + r.w / 2) - (originals[k].x + originals[k].w / 2)
        local dy = (r.y + r.h / 2) - (originals[k].y + originals[k].h / 2)
        sum = sum + dx * dx + dy * dy
    end
    return sum
end

local function polish_shelf(shelf, originals, area, gap)
    if not shelf then return nil, 0 end
    local min_s = math.huge
    for k, r in ipairs(shelf) do
        min_s = math.min(min_s, r.w / originals[k].w)
    end
    local cap = math.min(M.MAX_SCALE, min_s * M.MAX_GROWTH)
    fill_gaps(shelf, originals, area, math.max(0, gap - 1e-4), cap)
    return shelf, covered(shelf)
end

local function round(value) return math.floor(value + 0.5) end

local function valid(box)
    return type(box) == "table" and type(box.x) == "number" and type(box.y) == "number"
        and type(box.w) == "number" and type(box.h) == "number"
        and box.x == box.x and box.y == box.y and box.w == box.w and box.h == box.h
        and math.abs(box.x) < math.huge and math.abs(box.y) < math.huge
        and box.w > 0 and box.h > 0 and box.w < math.huge and box.h < math.huge
end

--- The arrangement that keeps the windows' own layout.
local function natural(rects, area, spacing)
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
    return placed
end

--- Whether shelves could still help: windows overlap, or are not all full size.
local function improvable(placed, rects)
    if #rects < 2 then return false end
    return any_overlap(placed)
        or covered(placed) < covered(rects) * M.MAX_SCALE * M.MAX_SCALE * 0.999
end

--- The better of column and row shelves, and the area it covers.
local function shelves(rects, area, spacing)
    local cols, cols_gap = pack_shelves(rects, area, spacing, "x")
    local rows, rows_gap = pack_shelves(rects, area, spacing, "y")
    local cols_area, rows_area
    cols, cols_area = polish_shelf(cols, rects, area, cols_gap)
    rows, rows_area = polish_shelf(rows, rects, area, rows_gap)

    if rows and (not cols
        or rows_area > cols_area * SHELF_TIE
        or (cols_area <= rows_area * SHELF_TIE
            and displacement(rows, rects) < displacement(cols, rects)))
    then
        return rows, rows_area
    end
    return cols, cols_area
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
    -- Separating many windows takes longer than a frame, during which the
    -- compositor is stopped, and leaves nothing recognisable of the layout.
    local crowded = #rects > M.NATURAL_LIMIT
    local placed = not crowded and natural(rects, area, spacing) or nil
    if not placed or improvable(placed, rects) then
        local shelf, shelf_area = shelves(rects, area, spacing)
        if shelf and (not placed or any_overlap(placed)
            or shelf_area > covered(placed) * SHELF_GAIN)
        then
            placed = shelf
        end
    end
    placed = placed or natural(rects, area, spacing)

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
