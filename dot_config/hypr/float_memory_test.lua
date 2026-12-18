-- Offline contracts for float position memory. Run: lua float_memory_test.lua
package.path = (arg[0]:match("^(.*)/") or ".") .. "/?.lua;" .. package.path
local memory = require("float_memory")
local snap = require("floating_snap")

local checks, failures = 0, 0
local function check(label, ok)
    checks = checks + 1
    if not ok then failures = failures + 1; io.write("FAIL  " .. label .. "\n") end
end
local function same_cell(a, b)
    return a ~= nil and b ~= nil and snap.same(a, b)
end
local function cell(x, y, w, h) return { x = x, y = y, w = w, h = h } end

-- key
check("class is the key", memory.key({ class = "kitty" }) == "kitty")
check("no class, no key", memory.key({ class = "" }) == nil and memory.key({}) == nil and memory.key(nil) == nil)

-- clamp
check("a cell on the area is kept", same_cell(memory.clamp(cell(0.1, 0.2, 0.3, 0.4)), cell(0.1, 0.2, 0.3, 0.4)))
check("a cell hanging off the right edge is pulled back", same_cell(memory.clamp(cell(0.9, 0, 0.3, 0.5)), cell(0.7, 0, 0.3, 0.5)))
check("a cell above/left of the area is pulled in", same_cell(memory.clamp(cell(-0.2, -1, 0.5, 0.5)), cell(0, 0, 0.5, 0.5)))
check("a cell larger than the area fills it", same_cell(memory.clamp(cell(-1, -1, 3, 2)), cell(0, 0, 1, 1)))
check("zero size is no cell", memory.clamp(cell(0, 0, 0, 0.5)) == nil)
check("NaN is no cell", memory.clamp(cell(0 / 0, 0, 0.5, 0.5)) == nil)
check("infinity is no cell", memory.clamp(cell(math.huge, 0, 0.5, 0.5)) == nil)
check("non-table is no cell", memory.clamp("x") == nil and memory.clamp(nil) == nil)

-- sanitize
local clean = memory.sanitize({
    good = { cell = cell(0.1, 0.1, 0.5, 0.5), t = 5 },
    nocell = { t = 5 },
    badcell = { cell = { x = "a" }, t = 5 },
    notime = { cell = cell(0, 0, 1, 1) },
    [7] = { cell = cell(0, 0, 1, 1), t = 1 },
    [""] = { cell = cell(0, 0, 1, 1), t = 1 },
    scalar = 3,
})
local n = 0
for _ in pairs(clean) do n = n + 1 end
check("sanitize keeps only well-formed entries", n == 1 and clean.good ~= nil)
check("sanitize of garbage is empty", next(memory.sanitize("junk")) == nil and next(memory.sanitize(nil)) == nil)

-- record / lookup
local empty = {}
local one = memory.record(empty, "kitty", cell(0.1, 0.1, 0.4, 0.4), 1)
check("record leaves its input untouched", next(empty) == nil)
check("lookup finds a recorded cell", same_cell(memory.lookup(one, "kitty"), cell(0.1, 0.1, 0.4, 0.4)))
check("lookup of an unknown app is nil", memory.lookup(one, "firefox") == nil and memory.lookup(one, nil) == nil)
local two = memory.record(one, "kitty", cell(0.5, 0.5, 0.4, 0.4), 2)
check("the last close wins", same_cell(memory.lookup(two, "kitty"), cell(0.5, 0.5, 0.4, 0.4)))
check("an off-area close is stored clamped", same_cell(memory.lookup(memory.record(empty, "a", cell(0.9, 0.9, 0.5, 0.5), 1), "a"), cell(0.5, 0.5, 0.5, 0.5)))
check("an invalid record is a no-op", memory.record(one, "x", cell(0, 0, 0, 0), 3) == one
    and memory.record(one, "", cell(0, 0, 1, 1), 3) == one
    and memory.record(one, nil, cell(0, 0, 1, 1), 3) == one)

local lru = {}
for i = 1, 5 do lru = memory.record(lru, "app" .. i, cell(0, 0, 0.5, 0.5), i, 3) end
check("the oldest apps are dropped past the limit",
    lru.app1 == nil and lru.app2 == nil and lru.app3 and lru.app4 and lru.app5)
lru = memory.record(lru, "app3", cell(0, 0, 0.5, 0.5), 6, 3)
lru = memory.record(lru, "app6", cell(0, 0, 0.5, 0.5), 7, 3)
check("re-closing an app keeps it fresh", lru.app3 ~= nil and lru.app4 == nil)

-- Adapter, against a fake hl
local function fake_hl(monitor)
    local dispatched = {}
    local hl = {
        dsp = { window = {
            resize = function(a) return { kind = "resize", a = a } end,
            move = function(a) return { kind = "move", a = a } end,
        } },
        dispatch = function(d) dispatched[#dispatched + 1] = d end,
        get_active_monitor = function() return monitor end,
    }
    return hl, dispatched
end
local MONITOR = { name = "A" }
local AREA = { x = 0, y = 0, w = 1000, h = 500 }
local function geometry(monitor)
    if monitor == MONITOR then return AREA, 0 end
    return { x = 2000, y = 0, w = 2000, h = 1000 }, 0
end
local function adapter(saved, clock)
    local hl, dispatched = fake_hl(MONITOR)
    local store = { data = saved }
    local m = memory.new(hl, {
        geometry = geometry, cell_to_box = snap.cell_to_box, box_to_cell = snap.box_to_cell,
        load = function() return store.data end,
        save = function(data) store.data = data end,
        now = function() return clock.t end,
    })
    return m, dispatched, store
end
local function final_box(dispatched)
    local box = {}
    for _, d in ipairs(dispatched) do
        if d.kind == "resize" then box.w, box.h = d.a.x, d.a.y end
        if d.kind == "move" then box.x, box.y = d.a.x, d.a.y end
    end
    return box
end

local clock = { t = 100 }
local m, dispatched, store = adapter(nil, clock)
check("an app never closed is left to the default", m.place({ class = "kitty", address = "0x1", monitor = MONITOR }) == false and #dispatched == 0)
m.closing({ class = "kitty", address = "0x1", floating = true, monitor = MONITOR, at = { x = 100, y = 50 }, size = { x = 400, y = 200 } })
check("a close is persisted", store.data and store.data.kitty ~= nil)
check("a reopen goes back to the closed box", m.place({ class = "kitty", address = "0x2", monitor = MONITOR }) == true)
local box = final_box(dispatched)
check("reopened box matches", box.x == 100 and box.y == 50 and box.w == 400 and box.h == 200)

-- Survives a reload/restart: a new adapter reading the saved file.
local m2, dispatched2 = adapter(store.data, clock)
m2.place({ class = "kitty", address = "0x3", monitor = MONITOR })
box = final_box(dispatched2)
check("memory survives a restart", box.x == 100 and box.y == 50 and box.w == 400)

-- Another monitor: same fractions of its area.
local OTHER = { name = "B" }
local m3, dispatched3 = adapter(store.data, clock)
m3.place({ class = "kitty", address = "0x4", monitor = OTHER })
box = final_box(dispatched3)
check("on a larger monitor the spot scales", box.x == 2200 and box.y == 100 and box.w == 800 and box.h == 400)

-- Not remembered: tiled, fullscreen, classless, no geometry.
local m4, _, store4 = adapter(nil, clock)
m4.closing({ class = "a", floating = false, monitor = MONITOR, at = { x = 0, y = 0 }, size = { x = 10, y = 10 } })
m4.closing({ class = "b", floating = true, fullscreen = 1, monitor = MONITOR, at = { x = 0, y = 0 }, size = { x = 10, y = 10 } })
m4.closing({ class = "", floating = true, monitor = MONITOR, at = { x = 0, y = 0 }, size = { x = 10, y = 10 } })
m4.closing({ class = "c", floating = true, monitor = MONITOR })
m4.closing(nil)
check("tiled, fullscreen, classless and boxless closes are not remembered", store4.data == nil)

-- Fullscreen request on open is respected.
local m5, dispatched5 = adapter(store.data, clock)
check("a window asking for fullscreen is left alone",
    m5.place({ class = "kitty", fullscreen = 2, monitor = MONITOR }) == false and #dispatched5 == 0)

-- Placeholder class renamed right after opening.
clock.t = 200
local m6, dispatched6 = adapter(store.data, clock)
local win = { class = "electron-placeholder", address = "0x9", monitor = MONITOR, mapped = true, floating = true }
check("placeholder class has no spot", m6.place(win) == false)
win.class = "kitty"
clock.t = 201
check("a rename within the grace period takes the real class's spot", m6.renamed(win) == true and final_box(dispatched6).x == 100)
check("a second rename does nothing", m6.renamed(win) == false)
local late = { class = "placeholder", address = "0xa", monitor = MONITOR, mapped = true, floating = true }
m6.place(late)
late.class = "kitty"
clock.t = 201 + memory.RENAME_GRACE_S + 1
check("a late rename does not yank a window the user may have moved", m6.renamed(late) == false)
check("a rename of a window never seen does nothing", m6.renamed({ class = "kitty", address = "0xff" }) == false)

-- Malformed stored file does not break loading.
local m7 = adapter({ kitty = "nonsense", firefox = { cell = { x = 1 / 0 }, t = 1 } }, clock)
check("malformed memory loads as empty", m7.place({ class = "kitty", monitor = MONITOR }) == false)

-- Default path
check("state path honours XDG_STATE_HOME", memory.default_path(function(k) return ({ XDG_STATE_HOME = "/s", HOME = "/h" })[k] end) == "/s/hypr/float_positions.lua")
check("state path falls back to HOME", memory.default_path(function(k) return ({ HOME = "/h" })[k] end) == "/h/.local/state/hypr/float_positions.lua")
check("no HOME, no path", memory.default_path(function() return nil end) == nil)

io.write(("%d checks, %d failures\n"):format(checks, failures))
os.exit(failures == 0 and 0 or 1)
