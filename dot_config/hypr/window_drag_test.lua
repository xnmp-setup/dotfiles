-- Offline contracts for the native drag adapter. Run: lua window_drag_test.lua
package.path = (arg[0]:match("^(.*)/") or ".") .. "/?.lua;" .. package.path
local drags = require("window_drag")
local checks = 0
local function check(label, got, want)
    checks = checks + 1
    assert(got == want, label .. ": got " .. tostring(got) .. ", want " .. tostring(want))
end
local WS = { id = 1 }
local function setup(floating, miss, tab_modifier)
    local target = { stable_id = 7, mapped = true, floating = floating or false,
        layout = { name = "lua:nary" }, workspace = WS,
        at = { x = 0, y = 0 }, size = { x = 500, y = 1000 } }
    local other = { stable_id = 9, mapped = true, floating = false, layout = { name = "lua:nary" },
        workspace = WS, at = { x = 500, y = 0 }, size = { x = 500, y = 1000 } }
    local active, pos = other, { x = 100, y = 100 }
    local callbacks, bindings, messages = {}, {}, {}
    local hl = {
        get_windows = function() return { target, other } end,
        get_active_window = function() return active end,
        get_cursor_pos = function() return pos end,
        dsp = { window = { drag = function() return function()
            if miss then return { ok = true, pass_event = true } end
            active = target
            target.floating = true
            return { ok = true, pass_event = false }
        end end, move = function(args) return args end }, layout = function(msg) return msg end },
        dispatch = function(msg)
            if type(msg) == "function" then return msg() end
            messages[#messages + 1] = msg
        end,
        bind = function(key, fn, opts) bindings[#bindings + 1] = { key = key, fn = fn, opts = opts } end,
        on = function(name, fn) callbacks[name] = fn end,
    }
    local control = drags.new(hl, "SUPER", { tab_modifier = tab_modifier })
    local function pickup(mode)
        control.begin(mode)
        -- Native dispatch picks and focuses the target, including a decorated
        -- hit for which the adapter has no content rectangle to consult.
        bindings[2].fn()
    end
    return {
        target = target, other = other, control = control, callbacks = callbacks, bindings = bindings,
        messages = messages, pickup = pickup,
        move = function(x, y) pos = { x = x, y = y } end,
        retile = function() target.floating = false end,
    }
end
local c = setup()
c.pickup(); c.move(800, 300); c.retile(); c.control.finish()
check("release names the native hit target, regardless of earlier focus", c.messages[1], "drop 7 800 300")
c.control.finish(); check("a second release cannot drop twice", #c.messages, 1)
check("pickup observer precedes native dispatch", type(c.bindings[1].fn), "function")
check("native drag stays bound", type(c.bindings[2].fn), "function")
check("release survives modifier changes", c.bindings[3].opts.ignore_mods, true)

c = setup(); c.pickup(); c.move(800, 300); c.callbacks["input.keyboard.key"]()
c.move(900, 400); c.retile(); c.control.finish()
check("keyboard interruption uses the position at native drag end", c.messages[1], "drop 7 800 300")

c = setup(true); c.pickup(); c.move(800, 300); c.control.finish()
check("originally floating windows keep native free positioning", #c.messages, 0)
c = setup(); c.pickup(); c.move(800, 300); c.target.mapped = false; c.control.finish()
check("a closed window cannot be rearranged", #c.messages, 0)
c = setup(); c.pickup(); c.move(800, 300); c.callbacks["window.close"](c.target); c.retile(); c.control.finish()
check("close cancels a pending release", #c.messages, 0)
c = setup(); c.pickup(); c.move(102, 101); c.retile(); c.control.finish()
check("a click or tiny motion does not rearrange", #c.messages, 0)
c = setup(); c.pickup(); c.move(105, 100); c.retile(); c.control.finish()
check("the native threshold boundary does not rearrange", #c.messages, 0)
c = setup(); c.control.finish()
check("ordinary releases do not rearrange", #c.messages, 0)
c = setup(); c.pickup(); c.move(800, 300); c.retile(); c.target.layout = { name = "dwindle" }; c.control.finish()
check("changing layouts cancels the nary drop", #c.messages, 0)
c = setup(); c.pickup(); c.move(800, 300); c.retile()
c.target.group = { members = { c.target, { stable_id = 99 } } }; c.control.finish()
check("a native tab-strip join is not rearranged afterward", #c.messages, 0)
c = setup(false, true); c.pickup(); c.move(800, 300); c.control.finish()
check("dragging wallpaper does not rearrange the old focused window", #c.messages, 0)


-- ---------------------------------------------------------------------------
-- Tabs: a fake group with Hyprland's add/remove semantics (1-based index; an
-- added window becomes current; only the current tab is visible).
local function new_group(...)
    local g = { members = {}, locked = false }
    local function settle()
        g.size = #g.members
        for i, m in ipairs(g.members) do
            m.group = g
            m.visible = (m == g.current)
            if m == g.current then g.current_index = i end
        end
    end
    function g:add(w, index)
        if w.group and w.group ~= self then w.group:remove(w) end
        table.insert(self.members, index or #self.members + 1, w)
        self.current = w
        settle()
    end
    function g:remove(w)
        for i, m in ipairs(self.members) do
            if m == w then table.remove(self.members, i) break end
        end
        w.group, w.visible = nil, true
        if self.current == w then self.current = self.members[1] end
        settle()
    end
    for _, w in ipairs({ ... }) do g:add(w) end
    return g
end

local function win(id, x, y, w, h, extra)
    local window = { stable_id = id, mapped = true, floating = true, visible = true,
        workspace = WS, at = { x = x, y = y }, size = { x = w, y = h }, focus_history_id = id }
    for k, v in pairs(extra or {}) do window[k] = v end
    return window
end

-- A floating workspace. `grab` is what the native drag hit-tests to (Hyprland
-- picks the topmost window under the pointer; the fake is told which).
local function world(windows)
    local pos, active, grab = { x = 0, y = 0 }, nil, nil
    local bindings, callbacks, log = {}, {}, {}
    local hl = {
        get_windows = function() return windows end,
        get_active_window = function() return active end,
        get_cursor_pos = function() return pos end,
        get_monitor_at_cursor = function() return { active_workspace = WS } end,
        dsp = {
            window = {
                drag = function() return function()
                    if not grab then return { ok = true, pass_event = true } end
                    active = grab
                    return { ok = true, pass_event = false }
                end end,
                alter_zorder = function(args)
                    assert(args.mode == "top" and args.window, "alter_zorder takes { mode, window }")
                    return { kind = "top", window = args.window }
                end,
            },
            group = { toggle = function(args) return { kind = "toggle", window = args.window } end },
            layout = function(msg) return msg end,
        },
        dispatch = function(msg)
            if type(msg) == "function" then return msg() end
            log[#log + 1] = msg
            if type(msg) == "table" and msg.kind == "toggle" then
                if msg.window.group then msg.window.group:remove(msg.window) else new_group(msg.window) end
            end
        end,
        bind = function(key, fn, opts) bindings[#bindings + 1] = { key = key, fn = fn, opts = opts } end,
        on = function(name, fn) callbacks[name] = fn end,
    }
    local control = drags.new(hl, "SUPER", { tab_modifier = "ALT", detach_modifier = "CTRL" })
    local self = { log = log, bindings = bindings, control = control }
    -- Press at (x, y) with the drop (bindings 1, 2), tab (3, 4) or detach
    -- (5, 6) chord.
    function self.press(mode, x, y, hit)
        pos = { x = x, y = y }
        local first = ({ drop = 1, tab = 3, detach = 5 })[mode]
        bindings[first].fn()
        grab = hit == nil and drags.topmost_at(windows, pos, {}, { [WS.id] = true }) or hit or nil
        bindings[first + 1].fn()
    end
    function self.release(x, y, moved_window)
        pos = { x = x, y = y }
        if moved_window then moved_window.at = { x = x - 10, y = y - 10 } end
        control.finish()
    end
    function self.kinds()
        local out = {}
        for _, m in ipairs(log) do out[#out + 1] = type(m) == "table" and m.kind or m end
        return table.concat(out, ",")
    end
    return self
end

local A, B, C, D, w, group
check("tab chord binds its own pickup", world({}).bindings[3].key, "SUPER + ALT + mouse:272")
check("tab chord keeps the native drag", world({}).bindings[4].opts.mouse, true)
check("detach chord binds its own pickup", world({}).bindings[5].key, "SUPER + CTRL + mouse:272")
check("detach chord keeps the native drag", world({}).bindings[6].opts.mouse, true)
c = setup(); check("without a tab modifier no tab gesture is bound", #c.bindings, 3 + 8)

-- Joining.
A, B = win(1, 0, 0, 400, 400), win(2, 1000, 0, 400, 400)
w = world({ A, B }); w.press("tab", 50, 50); w.release(1100, 100, A)
check("Cmd+Alt dropping a window on another makes them one group", A.group and A.group == B.group, true)
check("the dropped window becomes the visible tab", A.group.current, A)

A, B, C = win(1, 0, 0, 400, 400), win(2, 1000, 0, 400, 400), win(3, 1000, 0, 400, 400)
new_group(B, C)
w = world({ A, B, C }); w.press("tab", 50, 50); w.release(1100, 100, A)
check("dropping on a tabbed window joins its existing group", C.group.size, 3)
check("without making a new one", w.kinds(), "")

A, B = win(1, 0, 0, 400, 400), win(2, 1000, 0, 400, 400)
w = world({ A, B }); w.press("tab", 50, 50); w.release(2500, 900, A)
check("released over nothing, a floating tab drag just moves", A.group, nil)
check("and dispatches nothing", w.kinds(), "")

A, B, C = win(1, 0, 0, 400, 400), win(2, 1000, 0, 400, 400), win(3, 1000, 0, 400, 400)
new_group(B, C); B.group.locked = true
w = world({ A, B, C }); w.press("tab", 50, 50); w.release(1100, 100, A)
check("a locked group is not joined", A.group, nil)

-- The window on top wins: floating over tiled, then most recently focused.
A = win(1, 0, 0, 400, 400)
B = win(2, 900, 0, 600, 600, { focus_history_id = 5 })
C = win(3, 1000, 0, 400, 400, { focus_history_id = 2 })
D = win(4, 0, 0, 3000, 1000, { floating = false, focus_history_id = 0 })
w = world({ A, D, B, C }); w.press("tab", 50, 50); w.release(1100, 100, A)
check("the most recently focused floating window under the pointer is the target", A.group == C.group, true)
check("not the one beneath it", B.group, nil)

-- A plain drag of a floating tab carries its whole group.
A, B, C = win(1, 0, 0, 400, 400), win(2, 0, 0, 400, 400), win(3, 1000, 0, 400, 400)
new_group(B, A)
group = A.group
w = world({ A, B, C }); w.press("drop", 50, 50)
check("Cmd+drag on a floating tab leaves its group intact", A.group == group and group.size, 2)
check("and does not raise the tab out of it", w.kinds(), "")
w.release(1100, 100, A)
check("after the drag the group is still whole", A.group == B.group and group.size, 2)
check("and has not joined the window it was released over", C.group, nil)

-- Taking a tab out of its group.
A, B, C = win(1, 0, 0, 400, 400), win(2, 0, 0, 400, 400), win(3, 0, 0, 400, 400)
new_group(B, C); B.group:add(A, 2)  -- order B, A, C with A showing
group = B.group
w = world({ A, B, C }); w.press("detach", 50, 50)
check("pressing on a floating tab takes just that tab out", A.group, nil)
check("raised so the native drag grabs it, not the group", w.kinds(), "top")
check("the rest of the group stays together", group.size, 2)
w.release(900, 500, A)
check("after a real drag it stays out", A.group, nil)
check("Cmd+Ctrl+drag of a tab never joins anything", B.group == group and group.size, 2)

A, B, C = win(1, 0, 0, 400, 400), win(2, 0, 0, 400, 400), win(3, 0, 0, 400, 400)
new_group(B, C); B.group:add(A, 2)
w = world({ A, B, C }); w.press("detach", 50, 50); w.release(52, 51)
check("a click puts the tab back", A.group, B.group)
check("in the same place", B.group.members[2], A)
check("still the visible tab", B.group.current, A)

A, B = win(1, 0, 0, 400, 400), win(2, 0, 0, 400, 400)
new_group(B, A)
w = world({ A, B }); w.press("detach", 50, 50)
B.group:remove(B) -- the lone-group sweep dissolved what was left
w.release(51, 50)
check("a click restores the tab even after its lone partner was ungrouped", A.group and A.group == B.group, true)

A, B, C = win(1, 0, 0, 400, 400), win(2, 0, 0, 400, 400), win(3, 1000, 0, 400, 400)
new_group(B, A)
w = world({ A, B, C }); w.press("tab", 50, 50); w.release(1100, 100, A)
check("Cmd+Alt drags one tab out and onto another window", A.group == C.group, true)
check("leaving its old partner behind", B.group == nil or B.group.size == 1, true)

A, B = win(1, 0, 0, 400, 400), win(2, 0, 0, 400, 400)
new_group(B, A)
w = world({ A, B }); w.press("detach", 50, 50, B)
check("if the native drag grabs something else, the tab goes straight back", A.group, B.group)

A, B = win(1, 0, 0, 400, 400), win(2, 0, 0, 400, 400)
new_group(B, A)
w = world({ A, B }); w.press("detach", 50, 50, false)
check("a press that starts no drag puts the tab back", A.group, B.group)

-- Tiled tabs leave their group at release, then drop where released.
c = setup()
local mate = { stable_id = 99, mapped = true, floating = false, layout = { name = "lua:nary" } }
local tiled = new_group(c.target, mate)
c.pickup(); c.move(800, 300); c.retile(); c.control.finish()
check("a tiled tab leaves its group when dragged", c.target.group, nil)
check("and drops beside the tile under the pointer", c.messages[#c.messages], "drop 7 800 300")
check("its partner keeps the tile", tiled.size, 1)
c = setup()
tiled = new_group(c.target, { stable_id = 99, mapped = true, floating = false, layout = { name = "lua:nary" } })
c.pickup("detach"); c.move(800, 300); c.retile(); c.control.finish()
check("a tiled detach drag behaves as a plain one", c.messages[#c.messages], "drop 7 800 300")
check("taking only the tab", c.target.group == nil and tiled.size, 1)

-- Pure helper edges.
check("topmost_at: boundary is outside",
    drags.topmost_at({ win(1, 0, 0, 10, 10) }, { x = 10, y = 5 }, {}, { [1] = true }), nil)
check("topmost_at: windows without geometry are skipped",
    drags.topmost_at({ { mapped = true, workspace = WS, stable_id = 1 } }, { x = 1, y = 1 }, {}, { [1] = true }), nil)
check("topmost_at: background tabs are skipped",
    drags.topmost_at({ win(1, 0, 0, 10, 10, { visible = false }) }, { x = 1, y = 1 }, {}, { [1] = true }), nil)
check("topmost_at: other workspaces are skipped",
    drags.topmost_at({ win(1, 0, 0, 10, 10) }, { x = 1, y = 1 }, {}, { [2] = true }), nil)
check("topmost_at: nil window list", drags.topmost_at(nil, { x = 1, y = 1 }, {}, {}), nil)
print(checks .. " checks, 0 failures")
