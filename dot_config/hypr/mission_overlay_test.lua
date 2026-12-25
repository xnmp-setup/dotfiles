-- Offline contracts for the Mission Control overlay. Run: lua mission_overlay_test.lua
package.path = (arg[0]:match("^(.*)/") or ".") .. "/?.lua;" .. package.path
local overlays = require("mission_overlay")

local checks, failures = 0, 0
local mission_half = overlays.SWIPE_DISTANCE / 2
local function check(label, ok)
    checks = checks + 1
    if ok then return end
    failures = failures + 1
    io.write("FAIL  " .. label .. "\n")
end

local WS = { id = 1, name = "1" }
local HIDDEN = { name = "special:app-hidden-1" }
local function window(address, extra)
    local w = { address = address, stable_id = address, mapped = true, floating = true, hidden = false,
        fullscreen = 0, workspace = WS, at = { x = 10, y = 20 }, size = { x = 300, y = 200 } }
    for k, v in pairs(extra or {}) do w[k] = v end
    return w
end

-- A desktop that records what the overlay would be told and what gets focus.
-- `refusals` is how often Hyprland refuses a focus before it takes.
local function desktop(windows, refusals)
    local d = { windows = windows, active = windows[1], events = {}, started = 0, spread = 0,
        timers = {}, callbacks = {}, refusals = refusals or 0 }
    local folded = false
    local function command(kind) return function(args) return { kind = kind, args = args } end end
    local hl = {
        dsp = { event = command("event"), no_op = command("no_op"),
            window = { move = command("move"), fullscreen = command("fullscreen") } },
        dispatch = function(c)
            if c.kind == "event" then
                local fields = {}
                for field in (c.args .. "\t"):gmatch("(.-)\t") do fields[#fields + 1] = field end
                d.events[#d.events + 1] = fields
            elseif c.kind == "move" then
                c.args.window.workspace = { id = tonumber(c.args.workspace), name = c.args.workspace }
            elseif c.kind == "fullscreen" then
                c.args.window.fullscreen = c.args.action == "set" and 2 or 0
            end
        end,
        exec_cmd = function() d.started = d.started + 1 end,
        get_windows = function() return d.windows end,
        get_active_window = function() return d.active end,
        get_monitors = function()
            return { { name = "eDP-1", x = 0, y = 0, active_workspace = WS,
                reserved = { left = 0, top = 30, right = 0, bottom = 60 } } }
        end,
        on = function(event, callback) d.callbacks[event] = callback end,
        timer = function(callback) d.timers[#d.timers + 1] = callback end,
    }
    d.overlay = overlays.new(hl, {
        arrange = function(boxes) return boxes end,
        work_area = function() return { x = 0, y = 0, w = 1920, h = 1080 } end,
        hidden_workspace = function(id) return "special:app-hidden-" .. id end,
        focus = function(w)
            if d.refusals > 0 then d.refusals = d.refusals - 1 else d.active = w end
        end,
        fallback = {
            is_active = function() return folded end,
            toggle = function() folded = not folded; d.spread = d.spread + 1; return true end,
            select_target = function() return false end,
        },
    })
    function d.run_timers()
        local due = d.timers
        d.timers = {}
        for _, callback in ipairs(due) do callback() end
    end
    function d.sent(kind)
        local out = {}
        for _, e in ipairs(d.events) do if e[2] == kind then out[#out + 1] = e end end
        return out
    end
    function d.answer() d.overlay.shown(tonumber(d.sent("show")[#d.sent("show")][3])) end
    function d.choose(address) d.overlay.choose(address, tonumber(d.sent("show")[#d.sent("show")][3])) end
    return d
end

-- Which windows take part, and in what order they are drawn.
do
    local tab_front, tab_back = window("0x3", { floating = false }), window("0x4", { floating = false, hidden = true })
    local group = { size = 2, current = tab_front }
    tab_front.group, tab_back.group = group, group
    local d = desktop({ window("0x1"), tab_front, tab_back, window("0x5", { workspace = HIDDEN }),
        window("0x6", { workspace = { id = 2, name = "2" } }), window("0x7", { pinned = true }),
        window("0x8", { mapped = false }), window("0x9") })
    check("F1 opens the overlay", d.overlay.toggle() and d.overlay.is_active())
    local order, visible = {}, {}
    for _, e in ipairs(d.sent("window")) do
        order[#order + 1], visible[e[4]] = e[4], e[5]
    end
    check("background tabs and hidden windows, then tiles, then floats in stacking order",
        table.concat(order, " ") == "0x4 0x5 0x3 0x1 0x9")
    check("only windows on screen count as visible",
        visible["0x4"] == "0" and visible["0x5"] == "0" and visible["0x3"] == "1" and visible["0x1"] == "1")
    check("panels keep their reserved space", d.sent("monitor")[1][7] == "30" and d.sent("monitor")[1][9] == "60")
    local real = d.windows[1]
    check("the real windows stay put", real.at.x == 10 and real.size.x == 300 and d.spread == 0)
end

-- Choosing and cancelling.
do
    local a, b = window("0xa"), window("0xb")
    local d = desktop({ a, b }, 3)
    d.overlay.toggle(); d.answer()
    d.choose("0xb")
    check("choosing closes the overlay", not d.overlay.is_active())
    for _ = 1, 5 do d.run_timers() end
    check("focus is asked for again until Hyprland grants it", d.active == b)

    d.overlay.toggle(); d.answer(); d.overlay.toggle()
    check("F1 again closes without changing focus",
        not d.overlay.is_active() and d.active == b and #d.sent("close") == 1 and d.spread == 0)
    d.choose("0xdead")
    check("choosing a window that has closed is harmless", d.active == b)
end

do
    local full, hidden = window("0xa", { fullscreen = 2 }), window("0xb", { workspace = HIDDEN })
    local d = desktop({ full, hidden })
    d.overlay.toggle(); d.answer()
    check("a fullscreen window's overlay covers the panels too", d.sent("monitor")[1][9] == "0")
    d.choose("0xb")
    check("a chosen hidden window comes back to its workspace", hidden.workspace.id == 1 and d.active == hidden)
    check("and a fullscreen window makes way for it", full.fullscreen == 0)
end

do
    local full, other = window("0xa", { fullscreen = 2 }), window("0xb")
    local d = desktop({ full, other })
    d.overlay.toggle(); d.answer(); d.choose("0xa")
    check("choosing the fullscreen window keeps it fullscreen", full.fullscreen == 2)
end

-- Focus moving elsewhere ends the overview.
do
    local a, b = window("0xa"), window("0xb")
    local d = desktop({ a, b })
    d.overlay.toggle(); d.answer()
    d.callbacks["window.active"]()
    check("the same window reporting focus does not close it", d.overlay.is_active())
    d.active = nil; d.callbacks["window.active"]()
    check("nor does the overlay taking the keyboard", d.overlay.is_active())
    d.active = b; d.callbacks["window.active"]()
    check("another window taking focus does", not d.overlay.is_active() and d.sent("close")[1][3] == "0xb")
    d.overlay.toggle(); d.callbacks["workspace.active"]()
    check("so does switching workspace", not d.overlay.is_active())
    d.overlay.toggle()
    check("an app switcher key closes it on that app", d.overlay.select_target(a) and d.active == a)
    check("with nothing open the switcher does its own work", d.overlay.select_target(a) == false)
end

-- Quickshell absent.
do
    local d = desktop({ window("0xa") })
    d.overlay.toggle(); d.run_timers()
    check("an unanswered press falls back and starts Quickshell", d.spread == 1 and d.started == 1)
    d.overlay.toggle()
    check("the next press folds the fallback", d.spread == 2 and not d.overlay.is_active())
    local shows = #d.sent("show")
    d.overlay.toggle()
    check("while it stays absent F1 does not wait for it", d.spread == 3 and #d.sent("show") == shows)
    d.overlay.toggle(); d.overlay.ready(); d.overlay.toggle(); d.answer(); d.run_timers()
    check("once it reports in the overlay is used again", d.overlay.is_active() and d.spread == 4)

    local late = desktop({ window("0xa") })
    late.overlay.toggle(); late.answer(); late.overlay.toggle(); late.overlay.toggle()
    late.timers[1]()
    check("an old press's timer does not end a newer view", late.overlay.is_active() and late.spread == 0)
end

do
    local d = desktop({ window("0xa") })
    d.overlay.toggle(); d.run_timers(); d.overlay.toggle()
    d.overlay.shown(1); d.overlay.toggle()
    check("a slow answer still counts as Quickshell being there", #d.sent("show") == 2 and d.spread == 2)
end

-- Things that come up while the overlay is open.
do
    local d = desktop({ window("0xa") }, 2)
    local new = window("0xb")
    d.overlay.toggle(); d.answer(); d.windows[2] = new
    d.callbacks["window.open"](window("0xc", { workspace = { id = 9, name = "9" } }))
    check("a window opening on another workspace leaves it open", d.overlay.is_active())
    d.callbacks["window.open"](new)
    for _ = 1, 4 do d.run_timers() end
    check("a new window closes the overlay and gets the focus", not d.overlay.is_active() and d.active == new)

    d.overlay.toggle(); d.answer(); d.overlay.toggle(); d.overlay.toggle(); d.answer()
    d.overlay.cancel(1)
    check("a late cancel from an earlier opening is ignored", d.overlay.is_active())
    d.overlay.ready()
    check("a restarted Quickshell shows nothing", not d.overlay.is_active())
    d.callbacks["config.reloaded"]()
    check("a reload clears an overlay left on screen", d.events[#d.events][2] == "close")
end

-- Touchpad. Positive dy is downwards.
do
    local d = desktop({ window("0xa") })
    local swipe = d.overlay.gesture()
    local function run(direction, dy, steps, cancelled, interval)
        interval = interval or 10
        swipe.start({ direction = direction })
        for i = 1, steps do swipe.update({ time_ms = i * interval, delta = { x = 0, y = dy } }) end
        swipe.finish({ time_ms = steps * interval, cancelled = cancelled or false })
    end
    local function last() return d.events[#d.events][2] end

    swipe.start({ direction = "UP" })
    check("the overlay opens as the swipe starts, not when it ends",
        d.overlay.is_active() and d.sent("show")[1][4] == "1")
    d.answer()
    swipe.update({ time_ms = 10, delta = { x = 0, y = -mission_half } })
    check("the spread follows the fingers", tonumber(d.sent("follow")[1][3]) == 0.5)
    swipe.update({ time_ms = 10, delta = { x = 0, y = -9999 } })
    check("and stops at fully spread", tonumber(d.sent("follow")[2][3]) == 1)
    swipe.finish({ time_ms = 20, cancelled = false })
    check("lifting finishes the spread", last() == "settle" and d.overlay.is_active())

    run("DOWN", 1, 5, false, 100)
    check("a slight swipe down springs back open", last() == "settle" and d.overlay.is_active())
    run("DOWN", 20, 6)
    check("a swipe down closes it", last() == "close" and not d.overlay.is_active())
    local before = #d.events
    run("DOWN", 20, 6)
    check("a swipe down with nothing open does nothing", #d.events == before)

    run("UP", -1, 5, false, 100)
    check("a slight swipe up undoes itself", not d.overlay.is_active())
    run("UP", -10, 3)
    check("a short flick opens it", d.overlay.is_active() and last() == "settle"); d.answer()
    run("DOWN", 20, 6, true); d.run_timers()
    check("a cancelled swipe changes nothing", d.overlay.is_active())
    before = #d.events
    run("UP", -20, 6)
    check("swiping up again leaves it open", d.overlay.is_active() and #d.events == before)

    -- A fourth finger landing late: cancelled as three, begun again as four.
    run("DOWN", 20, 6)
    local shows, closes = #d.sent("show"), #d.sent("close")
    swipe.start({ direction = "UP" }); d.answer()
    swipe.update({ time_ms = 10, delta = { x = 0, y = -mission_half / 2 } })
    swipe.finish({ time_ms = 20, cancelled = true })
    swipe.start({ direction = "UP" })
    d.run_timers()
    swipe.update({ time_ms = 60, delta = { x = 0, y = -mission_half / 2 } })
    check("a finger landing late carries the swipe on", #d.sent("show") == shows + 1
        and #d.sent("close") == closes and tonumber(d.events[#d.events][3]) == 0.5)
    swipe.finish({ time_ms = 70, cancelled = false })
    check("and lifting finishes it", last() == "settle" and d.overlay.is_active())

    local committed = overlays.committed
    check("a swipe the touchpad saw only 8 px of counts", committed(8, { { 0, 5 }, { 7, 3 } }, 60))
    check("a flick counts even though the fingers slow down as they lift",
        committed(20, { { 0, 9 }, { 10, 9 }, { 20, 2 }, { 30, 0 } }, 40))
    check("a short slow drag does not", not committed(15, { { 0, 5 }, { 200, 5 }, { 400, 5 } }, 500))
    check("a long drag held still before lifting does", committed(100, { { 0, 50 }, { 50, 50 } }, 900))
    check("a long drag that turns back does not",
        not committed(80, { { 0, 100 }, { 300, -10 }, { 310, -10 } }, 320))
    check("a swipe with no movement does not", not committed(0, {}, 0))

    local bare = desktop({ window("0xa") })
    bare.overlay.toggle(); bare.run_timers(); bare.overlay.toggle()
    bare.overlay.gesture().start({ direction = "UP" })
    check("without Quickshell a swipe still opens the fallback", bare.spread == 3)
    bare.overlay.gesture().start({ direction = "DOWN" })
    check("and a swipe down closes it", bare.spread == 4)
end

local empty = desktop({})
check("an empty workspace opens nothing", empty.overlay.toggle() == false and not empty.overlay.is_active())
local many = {}
for i = 1, 200 do many[i] = window(("0x%x"):format(i)) end
local crowd = desktop(many)
crowd.overlay.toggle()
local longest = 0
for _, e in ipairs(crowd.events) do longest = math.max(longest, #table.concat(e, "\t")) end
check("every event fits Hyprland's 1024 byte limit", #crowd.sent("window") == 200 and longest < 1000)

io.write(("%d checks, %d failures\n"):format(checks, failures))
os.exit(failures == 0 and 0 or 1)
