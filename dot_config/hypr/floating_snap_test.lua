-- Offline contracts for floating-window snapping. Run: lua floating_snap_test.lua
package.path = (arg[0]:match("^(.*)/") or ".") .. "/?.lua;" .. package.path
local snap = require("floating_snap")

local checks, failures = 0, 0
local function check(label, ok)
    checks = checks + 1
    if not ok then
        failures = failures + 1
        io.write("FAIL  " .. label .. "\n")
    end
end
local function equal(label, got, want)
    check(("%s (got %s, want %s)"):format(label, tostring(got), tostring(want)), got == want)
end
local function fmt(c)
    return ("{%.3f %.3f %.3f %.3f}"):format(c.x, c.y, c.w, c.h)
end
local function cell_is(label, got, want)
    check(("%s (got %s, want %s)"):format(label, got and fmt(got) or "nil", fmt(want)),
        got ~= nil and snap.same(got, want))
end
local function box_is(label, got, want)
    check(("%s (got %s, want %s)"):format(label, got and fmt(got) or "nil", fmt(want)),
        got ~= nil and got.x == want.x and got.y == want.y and got.w == want.w and got.h == want.h)
end

local function cell(x, y, w, h) return { x = x, y = y, w = w, h = h } end
local LEFT_HALF, RIGHT_HALF = cell(0, 0, 0.5, 1), cell(0.5, 0, 0.5, 1)
local LEFT_THIRD, MIDDLE_THIRD, RIGHT_THIRD = cell(0, 0, 1/3, 1), cell(1/3, 0, 1/3, 1), cell(2/3, 0, 1/3, 1)
local FREE = cell(0.2, 0.15, 0.4, 0.5)

--------------------------------------------------------------------------------
-- Left / Right ladder
--------------------------------------------------------------------------------

local plan = snap.step_side(FREE, "right")
cell_is("a free float snaps to the right half", plan.cell, RIGHT_HALF)
check("snapping a free float stays on the monitor", not plan.cross)

plan = snap.step_side(RIGHT_HALF, "right")
cell_is("right half pressed right becomes the right third", plan.cell, RIGHT_THIRD)
check("half to third stays on the monitor", not plan.cross)
cell_is("left half pressed left becomes the left third",
    snap.step_side(LEFT_HALF, "left").cell, LEFT_THIRD)

plan = snap.step_side(RIGHT_THIRD, "right")
check("right third pressed right crosses to the next monitor", plan.cross)
cell_is("crossing right enters as the left third", plan.cell, LEFT_THIRD)
plan = snap.step_side(LEFT_THIRD, "left")
check("left third pressed left crosses", plan.cross)
cell_is("crossing left enters as the right third", plan.cell, RIGHT_THIRD)

cell_is("left third steps right to the middle", snap.step_side(LEFT_THIRD, "right").cell, MIDDLE_THIRD)
cell_is("middle third steps right to the right", snap.step_side(MIDDLE_THIRD, "right").cell, RIGHT_THIRD)
cell_is("right third steps left to the middle", snap.step_side(RIGHT_THIRD, "left").cell, MIDDLE_THIRD)
cell_is("a third keeps its vertical extent while stepping",
    snap.step_side(cell(0, 0.4, 1/3, 0.6), "right").cell, cell(1/3, 0.4, 1/3, 0.6))
cell_is("an off-grid third steps from its nearest column",
    snap.step_side(cell(0.30, 0, 0.34, 1), "right").cell, RIGHT_THIRD)

cell_is("right half pressed left slides to the left half", snap.step_side(RIGHT_HALF, "left").cell, LEFT_HALF)
cell_is("a full-width float snaps to a half", snap.step_side(cell(0, 0, 1, 1), "left").cell, LEFT_HALF)
cell_is("a top-right corner pressed right narrows to a corner third",
    snap.step_side(cell(0.5, 0, 0.5, 0.6), "right").cell, cell(2/3, 0, 1/3, 0.6))

plan = snap.step_side(cell(1/3, 0, 2/3, 1), "right")
check("a right two-thirds pressed right crosses", plan.cross)
cell_is("and keeps its width on the far side", plan.cell, cell(0, 0, 2/3, 1))
cell_is("a right two-thirds pressed left slides across at its width",
    snap.step_side(cell(1/3, 0, 2/3, 1), "left").cell, cell(0, 0, 2/3, 1))
cell_is("a window hanging off-screen snaps to a half",
    snap.step_side(cell(-0.2, -0.1, 0.5, 0.5), "right").cell, RIGHT_HALF)

--------------------------------------------------------------------------------
-- Up / corners / chords
--------------------------------------------------------------------------------

local ULTRAWIDE, WIDE = 3420 / 1420, 1900 / 1060
plan = snap.step_up(FREE, ULTRAWIDE)
cell_is("Up sends a free float to top-centre", plan.cell, cell(0.25, 0, 0.5, 0.8))
check("Up remembers where it came from", plan.remember)
cell_is("top-centre is three quarters wide on a 16:9 screen",
    snap.step_up(FREE, WIDE).cell, cell(0.125, 0, 0.75, 0.8))
plan = snap.step_up(cell(0.25, 0, 0.5, 0.8), ULTRAWIDE)
cell_is("Up on top-centre maximises", plan.cell, cell(0, 0, 1, 1))
check("maximising does not overwrite the remembered place", not plan.remember)
plan = snap.step_up(cell(0, 0, 1, 1), ULTRAWIDE)
cell_is("Up on a maximised float returns to top-centre", plan.cell, cell(0.25, 0, 0.5, 0.8))
check("and does not remember the maximised box", not plan.remember)

cell_is("up+right is the top-right corner, 60% tall", snap.corner("up", "right"), cell(0.5, 0, 0.5, 0.6))
cell_is("up+left is the top-left corner, 60% tall", snap.corner("up", "left"), cell(0, 0, 0.5, 0.6))
cell_is("down+right is bottom-anchored, 60% tall", snap.corner("down", "right"), cell(0.5, 0.4, 0.5, 0.6))
cell_is("down+left is bottom-anchored, 60% tall", snap.corner("down", "left"), cell(0, 0.4, 0.5, 0.6))

local action, pending = snap.chord(nil, "up")
equal("a lone arrow acts at once", action.arrow, "up")
equal("and stays open for a chord", pending, "up")
action, pending = snap.chord("up", "right")
check("an arrow on the other axis makes a corner",
    action.corner and action.corner[1] == "up" and action.corner[2] == "right")
equal("a chord closes the window", pending, nil)
action = snap.chord("left", "down")
check("chord order does not matter", action.corner and action.corner[1] == "down" and action.corner[2] == "left")
action, pending = snap.chord("left", "right")
equal("a same-axis second arrow just acts", action.arrow, "right")
equal("and does not open a new chord", pending, nil)

--------------------------------------------------------------------------------
-- Pixels
--------------------------------------------------------------------------------

local area = snap.work_area({ x = 0, y = 1440, width = 3440, height = 1440, scale = 1,
    reserved = { top = 40, right = 0, bottom = 0, left = 0 } }, { top = 10, right = 10, bottom = 10, left = 10 })
box_is("work area removes reservations and outer gaps", area, cell(10, 1490, 3420, 1380))

local scaled = snap.work_area({ x = 100, y = 0, width = 2880, height = 1800, scale = 1.5 }, 0)
box_is("work area is in logical pixels", scaled, cell(100, 0, 1920, 1200))
local rotated = snap.work_area({ x = 0, y = 0, width = 2560, height = 1440, scale = 1, transform = 1 }, nil)
box_is("a rotated monitor swaps its axes", rotated, cell(0, 0, 1440, 2560))
box_is("a 270-degree monitor swaps its axes",
    snap.work_area({ x = 0, y = 0, width = 2560, height = 1440, scale = 2, transform = 3 }, nil),
    cell(0, 0, 720, 1280))
box_is("a negative scale is treated as 1",
    snap.work_area({ x = 0, y = 0, width = 800, height = 600, scale = -2 }, nil), cell(0, 0, 800, 600))
local broken = snap.work_area({ x = 0, y = 0, width = 100, height = 100, scale = 0,
    reserved = "garbage" }, { top = 80, bottom = 80 })
check("a degenerate monitor still yields a positive area", broken.w >= 1 and broken.h >= 1)

local plain = cell(0, 0, 1000, 600)
local left_box = snap.cell_to_box(plain, 7, LEFT_HALF)
local right_box = snap.cell_to_box(plain, 7, RIGHT_HALF)
box_is("a left half is inset on every side", left_box, cell(7, 7, 486, 586))
equal("two halves leave a seam of twice the inset", right_box.x - (left_box.x + left_box.w), 14)
equal("the right half ends inset from the edge", right_box.x + right_box.w, 993)
for _, c in ipairs({ LEFT_THIRD, MIDDLE_THIRD, RIGHT_HALF, cell(0.25, 0, 0.5, 0.8), snap.corner("down", "right") }) do
    cell_is("box_to_cell inverts cell_to_box " .. fmt(c),
        snap.box_to_cell(plain, 7, snap.cell_to_box(plain, 7, c)), c)
end
local sides = snap.sides(5)
check("a scalar gap applies to every side", sides.top == 5 and sides.left == 5 and sides.bottom == 5)
equal("a missing gap is zero", snap.sides(nil).left, 0)

--------------------------------------------------------------------------------
-- Hyprland adapter
--------------------------------------------------------------------------------

local MONITORS = {
    { id = 0, x = 0, y = 0, width = 1000, height = 600, scale = 1,
      reserved = { top = 0, right = 0, bottom = 0, left = 0 } },
    { id = 1, x = 1000, y = 0, width = 1000, height = 600, scale = 1,
      reserved = { top = 0, right = 0, bottom = 0, left = 0 } },
}

local function runtime(spec)
    spec = spec or {}
    local window = {
        stable_id = "w1", mapped = true, floating = spec.floating ~= false, hidden = false,
        fullscreen = spec.fullscreen or 0,
        workspace = spec.workspace or { id = 1, name = "1", special = false },
        monitor = spec.detached and nil or MONITORS[1],
        at = { x = 100, y = 100 }, size = { x = 200, y = 150 },
    }
    local timers, callbacks, crossings = {}, {}, {}
    local hl = {
        get_active_window = function() return window end,
        get_active_monitor = function() return window.monitor or MONITORS[1] end,
        get_config = function(key)
            if key == "general.gaps_out" then return spec.gaps_out end
            if key == "general.gaps_in" then return { top = 5, right = 5, bottom = 5, left = 5 } end
            if key == "general.border_size" then return 2 end
        end,
        dsp = { window = {
            resize = function(a) return { kind = "resize", args = a } end,
            move = function(a) return { kind = "move", args = a } end,
        } },
        -- Applies geometry like Hyprland so consecutive presses see the result.
        dispatch = function(command)
            local a = command.args
            if command.kind == "resize" then a.window.size = { x = a.x, y = a.y } end
            if command.kind == "move" then a.window.at = { x = a.x, y = a.y } end
        end,
        timer = function(fn, opts) timers[#timers + 1] = { fn = fn, opts = opts } end,
        on = function(name, fn) callbacks[name] = fn end,
    }
    local control = snap.new(hl, {
        cross_monitor = function(direction)
            crossings[#crossings + 1] = direction
            if spec.no_neighbour then return false end
            window.monitor = MONITORS[2]
            window.workspace = { id = 2 }
            if spec.tiles_on_arrival then window.floating = false end
            return true
        end,
    })
    local function box() return { x = window.at.x, y = window.at.y, w = window.size.x, h = window.size.y } end
    local function expire()
        local pending = timers
        timers = {}
        for _, t in ipairs(pending) do t.fn() end
    end
    return { window = window, control = control, box = box, expire = expire,
        timers = function() return timers end, callbacks = callbacks, crossings = crossings }
end

-- Inset is gaps_in 5 + border 2 = 7 in the 1000x600 area.
local R_HALF, R_THIRD = cell(507, 7, 486, 586), cell(674, 7, 319, 586)

local tiled = runtime({ floating = false })
equal("a tiled window is left to the tree", tiled.control.press("right"), false)
box_is("and is not moved", tiled.box(), cell(100, 100, 200, 150))
equal("a fullscreen float is left alone", runtime({ fullscreen = 1 }).control.press("right"), false)

local rt = runtime()
equal("a float is handled", rt.control.press("right"), true)
box_is("Right snaps a float to the right half", rt.box(), R_HALF)
equal("a single arrow opens one chord timer", #rt.timers(), 1)
equal("the chord window is CHORD_MS", rt.timers()[1].opts.timeout, snap.CHORD_MS)
rt.expire()
rt.control.press("right")
box_is("Right again narrows the half to a third", rt.box(), R_THIRD)

rt = runtime()
rt.control.press("up")
box_is("Up puts the float top-centre", rt.box(), cell(132, 7, 736, 466))
rt.expire()
rt.control.press("up")
box_is("Up again maximises", rt.box(), cell(7, 7, 986, 586))
rt.expire()
rt.control.press("down")
box_is("Down restores the box from before the first Up", rt.box(), cell(100, 100, 200, 150))
rt.expire()
rt.window.at = { x = 300, y = 300 }
rt.control.press("down")
box_is("Down with nothing remembered does nothing", rt.box(), cell(300, 300, 200, 150))

rt = runtime()
rt.control.press("up")
rt.control.press("right")
box_is("Up then Right inside the window makes the top-right corner", rt.box(), cell(507, 7, 486, 346))
rt.control.press("down")
box_is("a chord closes the window, so the next arrow acts alone", rt.box(), cell(100, 100, 200, 150))

rt = runtime()
rt.control.press("right")
rt.expire()
rt.control.press("down")
box_is("after the window expires a second arrow is not a chord", rt.box(), R_HALF)

rt = runtime()
rt.control.press("down")
rt.control.press("left")
box_is("Down+Left is the bottom-left corner, 60% tall", rt.box(), cell(7, 247, 486, 346))

rt = runtime()
rt.window.at, rt.window.size = { x = 674, y = 7 }, { x = 319, y = 586 }
rt.control.press("right")
equal("a right third pressed right crosses monitors", rt.crossings[1], "right")
box_is("and lands as the left third of the next monitor", rt.box(), cell(1007, 7, 319, 586))

rt = runtime({ tiles_on_arrival = true })
rt.window.at, rt.window.size = { x = 674, y = 7 }, { x = 319, y = 586 }
rt.control.press("right")
box_is("a float the destination tiles is left to the layout", rt.box(), cell(674, 7, 319, 586))

rt = runtime({ no_neighbour = true })
rt.window.at, rt.window.size = { x = 674, y = 7 }, { x = 319, y = 586 }
rt.control.press("right")
box_is("with no monitor that way the third stays put", rt.box(), cell(674, 7, 319, 586))

rt = runtime({ workspace = { id = -98, name = "special:scratch", special = true } })
rt.window.at, rt.window.size = { x = 674, y = 7 }, { x = 319, y = 586 }
rt.control.press("right")
equal("a scratchpad never crosses monitors", #rt.crossings, 0)

rt = runtime({ workspace = { id = -1337, name = "notes", special = false } })
rt.window.at, rt.window.size = { x = 674, y = 7 }, { x = 319, y = 586 }
rt.control.press("right")
equal("a named workspace (negative id) still crosses monitors", #rt.crossings, 1)

rt = runtime({ detached = true })
rt.control.press("right")
box_is("a window without a monitor uses the active one", rt.box(), R_HALF)

rt = runtime({ gaps_out = 10 })
rt.control.press("left")
box_is("a scalar gaps_out insets the area", rt.box(), cell(17, 17, 476, 566))

rt = runtime()
rt.control.press("up")
rt.callbacks["window.close"](rt.window)
rt.expire()
rt.window.at = { x = 1, y = 1 }
rt.control.press("down")
box_is("closing a window forgets its remembered box", rt.box(), cell(1, 1, 736, 466))

rt = runtime()
rt.window.at = nil
equal("a float without geometry is not handled", rt.control.press("right"), false)

rt = runtime()
equal("a new float can be placed top-centre", rt.control.place_top_centre(rt.window), true)
box_is("at the same spot Up uses", rt.box(), cell(132, 7, 736, 466))
rt = runtime({ fullscreen = 1 })
equal("a fullscreen window is not placed", rt.control.place_top_centre(rt.window), false)
box_is("and keeps its box", rt.box(), cell(100, 100, 200, 150))

io.write(("%d checks, %d failures\n"):format(checks, failures))
os.exit(failures == 0 and 0 or 1)
