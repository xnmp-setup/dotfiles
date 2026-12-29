-- Offline contracts for the Mission Control spread. Run: lua mission_control_test.lua
package.path = (arg[0]:match("^(.*)/") or ".") .. "/?.lua;" .. package.path
local mission = require("mission_control")

local checks, failures = 0, 0
local function check(label, ok)
    checks = checks + 1
    if not ok then
        failures = failures + 1
        io.write("FAIL  " .. label .. "\n")
    end
end
local function box(x, y, w, h) return { x = x, y = y, w = w, h = h } end
local function cx(b) return b.x + b.w / 2 end
local function cy(b) return b.y + b.h / 2 end
local function overlaps(a, b)
    return a.x < b.x + b.w and b.x < a.x + a.w and a.y < b.y + b.h and b.y < a.y + a.h
end
local function inside(b, area)
    return b.x >= area.x and b.y >= area.y and b.x + b.w <= area.x + area.w and b.y + b.h <= area.y + area.h
end
local function none_overlap(boxes)
    for i = 1, #boxes do
        for j = i + 1, #boxes do
            if overlaps(boxes[i], boxes[j]) then return false end
        end
    end
    return true
end
local function all_inside(boxes, area)
    for _, b in ipairs(boxes) do if not inside(b, area) then return false end end
    return true
end

local AREA = box(10, 10, 3420, 1420)

-- The user's case: two big floats, one clearly left of the other, overlapping.
local left, right = box(126, 156, 1145, 1067), box(1000, 86, 1198, 1242)
local out = mission.arrange({ left, right }, AREA)
check("a window clearly left of another stays left of it", cx(out[1]) < cx(out[2]))
check("overlapping windows are pushed apart", not overlaps(out[1], out[2]))
check("the spread fits the work area", all_inside(out, AREA))
check("separating a left/right pair moves it sideways, not vertically",
    math.abs(cy(out[1]) - cy(out[2])) < math.abs(cy(left) - cy(right)) + 2)

out = mission.arrange({ box(400, 100, 800, 500), box(500, 450, 800, 500) }, AREA)
check("a window clearly above another stays above it", cy(out[1]) < cy(out[2]))
check("and they no longer overlap", not overlaps(out[1], out[2]))

-- Already apart and on screen: they still zoom out a little, in place.
local apart = { box(100, 100, 500, 400), box(1500, 600, 500, 400) }
out = mission.arrange(apart, AREA)
check("windows already apart still shrink, as Mission Control does",
    out[1].w == math.floor(500 * mission.MAX_SCALE + 0.5) and out[2].h == math.floor(400 * mission.MAX_SCALE + 0.5))
check("they shrink about the arrangement's centre",
    math.abs((cx(out[1]) + cx(out[2])) / 2 - (cx(apart[1]) + cx(apart[2])) / 2) <= 1
    and math.abs((cy(out[1]) + cy(out[2])) / 2 - (cy(apart[1]) + cy(apart[2])) / 2) <= 1)
check("and keep their relative layout", cx(out[1]) < cx(out[2]) and cy(out[1]) < cy(out[2]))
check("windows are never enlarged",
    mission.arrange({ box(500, 500, 100, 100) }, AREA)[1].w < 100)

-- Several maximised windows piled on each other must still all be reachable.
local pile = {}
for i = 1, 6 do pile[i] = box(10, 10, 3420, 1420) end
out = mission.arrange(pile, AREA)
check("a pile of maximised windows fans out without overlap", none_overlap(out))
check("and shrinks to fit", all_inside(out, AREA))
check("every window in the pile gets a box", #out == 6)
local same_scale = true
for i = 2, 6 do same_scale = same_scale and math.abs(out[i].w - out[1].w) <= 1 end
check("identical windows shrink by the same factor", same_scale)

-- Relative order across a row of three survives.
out = mission.arrange({ box(0, 300, 1500, 900), box(900, 250, 1500, 900), box(1900, 350, 1500, 900) }, AREA)
check("a row of three keeps its left-to-right order", cx(out[1]) < cx(out[2]) and cx(out[2]) < cx(out[3]))
check("a row of three does not overlap", none_overlap(out))

-- Proportions are kept: scaling is uniform.
out = mission.arrange({ box(0, 0, 3000, 1400), box(200, 100, 1000, 500) }, AREA)
local ratio1, ratio2 = out[1].w / 3000, out[2].w / 1000
check("scaling is uniform across windows", math.abs(ratio1 - ratio2) < 0.01)

-- Windows partly off-screen are brought in.
out = mission.arrange({ box(-400, -200, 800, 600) }, AREA)
check("a window hanging off-screen is brought inside", all_inside(out, AREA))

-- Malformed input.
out = mission.arrange({ box(0, 0, 0, 100), false, { x = 0 / 0, y = 0, w = 10, h = 10 }, box(50, 50, 200, 200) }, AREA)
check("unusable boxes come back as nil", out[1] == nil and out[3] == nil)
check("usable boxes alongside them are still placed", out[4] ~= nil and inside(out[4], AREA))
check("no boxes gives no placements", next(mission.arrange({}, AREA)) == nil)
check("a nil list is tolerated", next(mission.arrange(nil, AREA)) == nil)
check("a degenerate area places nothing", next(mission.arrange({ box(0, 0, 10, 10) }, box(0, 0, 0, 0))) == nil)

local many = {}
for i = 1, 60 do many[i] = box((i * 37) % 2000, (i * 53) % 900, 900, 600) end
out = mission.arrange(many, AREA)
check("sixty windows all land inside the area", #out == 60 and all_inside(out, AREA))

-- Using the screen: an ultrawide holding four big, overlapping floats (the
-- recorded case). Uniform fit alone left the left third empty at ~40%.
local function coverage(boxes, area)
    local sum = 0
    for _, b in ipairs(boxes) do sum = sum + b.w * b.h end
    return sum / (area.w * area.h)
end
local function scales(outs, ins)
    local low, high = math.huge, 0
    for i, o in ipairs(outs) do
        low, high = math.min(low, o.w / ins[i].w), math.max(high, o.w / ins[i].w)
    end
    return low, high
end
local WIDE = box(10, 10, 3420, 1353)
local crowd = { box(2287, 119, 1351, 1078), box(1467, 193, 1696, 1068), box(1727, 17, 1696, 1339), box(415, 11, 1180, 1283) }
out = mission.arrange(crowd, WIDE)
check("a crowded ultrawide spread covers most of the screen", coverage(out, WIDE) > 0.6)
check("and nothing overlaps or leaves the screen", none_overlap(out) and all_inside(out, WIDE))
check("and the windows' left-to-right order survives",
    cx(out[4]) < cx(out[2]) and cx(out[2]) < cx(out[3]) and cx(out[3]) < cx(out[1]))
local low, high = scales(out, crowd)
check("growing into gaps keeps sizes comparable", high <= low * mission.MAX_GROWTH + 0.01)
check("and never past the cap", high <= mission.MAX_SCALE + 0.01)
local aspect_kept = true
for i, o in ipairs(out) do
    aspect_kept = aspect_kept and math.abs(o.w / o.h - crowd[i].w / crowd[i].h) < 0.01
end
check("every window keeps its aspect ratio", aspect_kept)

-- Floats opened at the same spot (untiled mode's top-centre) form a grid
-- shaped for the screen, not a single column.
local stack = {}
for i = 1, 4 do stack[i] = box(10, 10, 3420, 1353) end
out = mission.arrange(stack, WIDE)
check("four piled maximised windows fill the screen as a grid", coverage(out, WIDE) > 0.9)
check("the grid has two rows and two columns",
    math.abs(out[1].y - out[2].y) <= 1 and out[3].y > out[1].y + out[1].h
    and math.abs(out[1].x - out[3].x) <= 1 and out[2].x > out[1].x + out[1].w)

-- Five windows on an ultrawide with three overlapping on the right (the
-- recorded Mission Control case). Pairwise pushing built a 3-tall tower on the
-- right and shrank the left/centre windows into sparse islands (~50% covered).
local right_stack = {
    box(10, 45, 1580, 1360),
    box(1200, 45, 1000, 1360),
    box(1900, 60, 1500, 825),
    box(1620, 45, 1800, 1150),
    box(1900, 200, 1500, 1200),
}
local WIDE_BAR = box(10, 45, 3420, 1385)
out = mission.arrange(right_stack, WIDE_BAR)
check("left + centre + three stacked right windows fill most of the ultrawide",
    coverage(out, WIDE_BAR) > 0.75)
check("nothing overlaps or leaves the screen in the five-window shelf spread",
    none_overlap(out) and all_inside(out, WIDE_BAR))
check("left window stays leftmost and top-right stays above bottom-right",
    cx(out[1]) < cx(out[2]) and cx(out[2]) < cx(out[3]) and cy(out[3]) < cy(out[5]))
low, high = scales(out, right_stack)
check("five-window shelf spread keeps sizes comparable", high <= low * mission.MAX_GROWTH + 0.01)
check("and never past MAX_SCALE", high <= mission.MAX_SCALE + 0.01)

-- Asymmetric pile: one window on the left, four stacked on the right.
local asym = {
    box(10, 45, 1690, 1360),
    box(1720, 45, 1690, 1360),
    box(1800, 80, 1400, 800),
    box(1850, 250, 1400, 900),
    box(1900, 400, 1400, 900),
}
out = mission.arrange(asym, WIDE_BAR)
check("one left + four right stacked fills the screen instead of a 4-tall tower",
    coverage(out, WIDE_BAR) > 0.75 and none_overlap(out) and all_inside(out, WIDE_BAR))

-- Slightly offset maximised windows (missed by exact-centre grid_piles).
local offset_max = {
    box(10, 45, 3400, 1360),
    box(15, 50, 3400, 1360),
    box(20, 55, 3400, 1360),
}
out = mission.arrange(offset_max, WIDE_BAR)
check("slightly offset maximised windows still fill the screen cleanly",
    coverage(out, WIDE_BAR) > 0.70 and none_overlap(out) and all_inside(out, WIDE_BAR))

-- Wide windows stacked vertically use rows/columns instead of a skinny centre column.
local wide_stack = {
    box(500, 45, 2400, 900),
    box(500, 220, 2400, 900),
    box(500, 400, 2400, 900),
}
out = mission.arrange(wide_stack, WIDE_BAR)
check("three wide vertically-stacked windows fill most of the screen",
    coverage(out, WIDE_BAR) > 0.70 and none_overlap(out) and all_inside(out, WIDE_BAR))

-- Portrait monitor: row shelves pack tall displays symmetrically.
local PORTRAIT = box(10, 45, 1420, 2515)
local tall_stack = {
    box(10, 45, 1400, 1100),
    box(10, 900, 1400, 1100),
    box(10, 1400, 1400, 1100),
    box(80, 1500, 1200, 900),
    box(120, 1650, 1100, 850),
}
out = mission.arrange(tall_stack, PORTRAIT)
check("portrait display packs stacked windows cleanly",
    coverage(out, PORTRAIT) > 0.65 and none_overlap(out) and all_inside(out, PORTRAIT))
-- The recorded laptop case: four big floats all over each other. Keeping their
-- places made a clump covering a quarter of the screen.
local LAPTOP = box(10, 10, 1900, 1113)
local heap = { box(992, 41, 892, 1052), box(18, 18, 934, 1097), box(256, 18, 1414, 880), box(37, 41, 894, 1052) }
out = mission.arrange(heap, LAPTOP)
check("overlapping laptop windows use the screen", coverage(out, LAPTOP) > 0.5)
check("without overlap, inside the screen", none_overlap(out) and all_inside(out, LAPTOP))

-- Whatever the windows, nothing may overlap or leave the screen.
math.randomseed(7)
local sound = true
for _ = 1, 400 do
    local boxes = {}
    for i = 1, math.random(1, 14) do
        boxes[i] = box(math.random(-300, 1700), math.random(-200, 1000), math.random(80, 1920), math.random(60, 1200))
    end
    for _, area in ipairs({ LAPTOP, WIDE }) do
        local placed = mission.arrange(boxes, area)
        sound = sound and #placed == #boxes and none_overlap(placed) and all_inside(placed, area)
    end
end
check("random window sets never overlap or leave the screen", sound)
check("nor do sixty windows", none_overlap(mission.arrange(many, AREA)))

--------------------------------------------------------------------------------
-- Adapter
--------------------------------------------------------------------------------

local ws = { id = 1 }
local function window(id, at, size, extra)
    local w = { stable_id = id, mapped = true, floating = true, hidden = false, fullscreen = 0,
        workspace = ws, at = at, size = size }
    for k, v in pairs(extra or {}) do w[k] = v end
    return w
end
local a = window("a", { x = 126, y = 156 }, { x = 1145, y = 1067 })
local b = window("b", { x = 1000, y = 86 }, { x = 1198, y = 1242 })
local tiled = window("t", { x = 0, y = 0 }, { x = 100, y = 100 }, { floating = false })
local elsewhere = window("e", { x = 0, y = 0 }, { x = 100, y = 100 }, { workspace = { id = 2 } })
local pinned = window("p", { x = 0, y = 0 }, { x = 100, y = 100 }, { pinned = true })
local windows = { a, b, tiled, elsewhere, pinned }
local hl = {
    get_active_monitor = function() return { active_workspace = ws } end,
    get_windows = function() return windows end,
    dsp = { window = {
        resize = function(x) return { kind = "resize", args = x } end,
        move = function(x) return { kind = "move", args = x } end,
    } },
    dispatch = function(command)
        local x = command.args
        if command.kind == "resize" then x.window.size = { x = x.x, y = x.y } end
        if command.kind == "move" then x.window.at = { x = x.x, y = x.y } end
    end,
}
local control = mission.new(hl, { work_area = function() return AREA end })
local restore = control.spread()
local ba = box(a.at.x, a.at.y, a.size.x, a.size.y)
local bb = box(b.at.x, b.at.y, b.size.x, b.size.y)
check("spread separates the workspace's floats", not overlaps(ba, bb) and cx(ba) < cx(bb))
check("tiled, pinned and other-workspace windows are left alone",
    tiled.at.x == 0 and elsewhere.at.x == 0 and pinned.at.x == 0)
b.mapped = false
restore()
check("restore puts each float back exactly",
    a.at.x == 126 and a.at.y == 156 and a.size.x == 1145 and a.size.y == 1067)
check("a window that closed meanwhile is skipped", b.at.x == bb.x)

windows = { tiled }
check("nothing floating means nothing to spread", control.spread() == nil)
check("without a work area it declines", mission.new(hl, {}).spread() == nil)

io.write(("%d checks, %d failures\n"):format(checks, failures))
os.exit(failures == 0 and 0 or 1)
