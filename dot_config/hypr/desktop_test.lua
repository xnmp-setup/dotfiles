-- Offline behavior tests for focus-sensitive desktop features.
-- Run: lua desktop_test.lua

package.path = (arg[0]:match("^(.*)/") or ".") .. "/?.lua;" .. package.path

local app_switcher   = require("app_switcher")
local display_mirrors = require("display_mirror")
local exposes        = require("expose")
local focus_dims     = require("focus_dim")
local fullscreen_escapes = require("fullscreen_escape")
local fullscreen_raises  = require("fullscreen_raise")
local gap_steps      = require("gaps")
local group_actions  = require("group_actions")
local host_capabilities = require("host_capabilities")
local minimize_bridge = require("minimize_bridge")
local nightlights     = require("nightlight")
local page_key_routing = require("page_key_routing")
local scratchpads    = require("scratchpad")
local spotlights     = require("spotlight")
local startup_pairing = require("startup_pairing")
local terminal_groups = require("terminal_grouping")
local untiled_modes   = require("untiled_mode")
local window_actions = require("window_actions")
local window_model   = require("window_model")
local window_navigation = require("window_navigation")
local window_resize  = require("window_resize")

local checks, failures = 0, 0

local function check(label, value)
    checks = checks + 1
    if value then return end
    failures = failures + 1
    io.write("FAIL  " .. label .. "\n")
end

local function equal(label, got, want)
    check(("%s (got %s, want %s)"):format(label, tostring(got), tostring(want)), got == want)
end

local page_marker = "prompt-owned"
local vicinae_page = page_key_routing.plan(
    { class = "vicinae" }, "", page_marker, "Next", "Down")
equal("Vicinae PageDown moves exactly eight rows", #vicinae_page, 8)
for index, action in ipairs(vicinae_page) do
    equal("Vicinae PageDown row " .. index .. " is a Down shortcut", action.key, "Down")
    equal("Vicinae PageDown row " .. index .. " has no modifiers", action.mods, "")
end

local ghostty_page = page_key_routing.plan(
    { class = "com.mitchellh.ghostty" }, "shell " .. page_marker,
    page_marker, "Prior", "Up")
equal("Ghostty prompt PageUp keeps one routed action", #ghostty_page, 1)
equal("Ghostty prompt PageUp keeps its native key", ghostty_page[1].key, "Prior")
equal("Ghostty prompt PageUp keeps its modifier", ghostty_page[1].mods, "CTRL_ALT")

local ordinary_page = page_key_routing.plan(
    { class = "google-chrome" }, "Browser", page_marker, "Next", "Down")
equal("ordinary clients receive the original page key", ordinary_page[1].kind, "pass")

local function window(id, class, workspace, history)
    return {
        address = "address:" .. id,
        stable_id = id,
        mapped = true,
        class = class,
        workspace = workspace,
        focus_history_id = history,
        at = { x = 0, y = 0 },
        size = { x = 100, y = 100 },
    }
end

-- Takes the members as a list, so the large-group case below does not have to
-- unpack ten thousand of them onto the stack (LuaJIT refuses well before that).
local function group_of(members)
    local value = {
        current = members[1],
        current_index = 1,
        members = members,
        size = #members,
    }
    for _, member in ipairs(members) do member.group = value end
    return value
end

local function group(...)
    return group_of({ ... })
end

local function fake_runtime(spec)
    spec = spec or {}
    local active = spec.active
    local top = active
    local windows = spec.windows or {}
    local normal_workspace = spec.workspace or { id = 1, name = "1" }
    local callbacks, timers, dispatches, executions, configs, monitors = {}, {}, {}, {}, {}, {}
    local bindings = {}
    local active_monitor = spec.active_monitor or {
        id = 0,
        x = 0,
        y = 0,
        active_workspace = normal_workspace,
        width = spec.monitor_width or 3440,
        height = spec.monitor_height or 1440,
        scale = spec.monitor_scale or 1,
    }

    local function command(kind)
        return function(args) return { kind = kind, args = args } end
    end

    local hl = {
        dsp = {
            -- The only dispatcher taking a second argument: the window rules applied
            -- to whatever the command opens.
            exec_cmd = function(cmd, rules)
                return { kind = "exec", args = cmd, rules = rules }
            end,
            focus = command("focus"),
            group = {
                active = command("group_active"),
                toggle = command("group_toggle"),
            },
            layout = command("layout"),
            window = {
                alter_zorder = command("zorder"),
                center = command("center"),
                float = command("float"),
                fullscreen = command("fullscreen"),
                move = command("move"),
                resize = command("resize"),
            },
            workspace = {
                move = command("workspace_move"),
                toggle_special = command("toggle_special"),
            },
        },
        version = function() return spec.version or "0.57.2" end,
        exec_cmd = function(cmd, options)
            executions[#executions + 1] = { cmd = cmd, options = options }
        end,
        config = function(value) configs[#configs + 1] = value end,
        get_active_monitor = function() return active_monitor end,
        get_active_window = function() return active end,
        get_active_workspace = function() return normal_workspace end,
        get_cursor_pos = function() return spec.cursor end,
        get_monitors = function() return spec.monitors or { active_monitor } end,
        get_workspaces = function() return spec.workspaces or { normal_workspace } end,
        get_workspace = function(selector)
            for _, workspace in ipairs(spec.workspaces or { normal_workspace }) do
                if workspace.id == selector or workspace.name == tostring(selector) then
                    return workspace
                end
            end
        end,
        get_windows = function() return windows end,
        monitor = function(value) monitors[#monitors + 1] = value end,
        on = function(event, callback)
            callbacks[event] = callbacks[event] or {}
            callbacks[event][#callbacks[event] + 1] = callback
        end,
        timer = function(callback, options)
            timers[#timers + 1] = { callback = callback, timeout = options.timeout }
        end,
        bind = function(key, callback)
            bindings[key] = callback
            -- Like HL.Keybind: removing it drops this bind, not others on the key.
            return {
                remove = function()
                    if bindings[key] == callback then bindings[key] = nil end
                end,
            }
        end,
        unbind = function(key) bindings[key] = nil end,
    }

    -- Every monitor the runtime has seen, so a shown special workspace can be
    -- found wherever it is.
    local known_monitors = {}
    local function know(monitor)
        for _, seen in ipairs(known_monitors) do
            if seen == monitor then return end
        end
        known_monitors[#known_monitors + 1] = monitor
    end
    for _, monitor in ipairs(spec.monitors or {}) do know(monitor) end
    know(active_monitor)

    local function focus_monitor(monitor)
        active_monitor.focused = false
        active_monitor = monitor
        active_monitor.focused = true
        know(monitor)
    end

    -- Hyprland keeps one special workspace per name. A test that declares
    -- spec.special_workspace gets that one workspace for every name.
    local specials = {}
    local function special_named(name)
        if spec.special_workspace then return spec.special_workspace end
        name = tostring(name):gsub("^special:", "")
        if not specials[name] then
            -- No id: Hyprland 0.57's Lua API reports `id = nil` for special
            -- workspaces, so code under test must identify them by name.
            specials[name] = { name = "special:" .. name }
        end
        return specials[name]
    end

    local function showing(workspace)
        for _, monitor in ipairs(known_monitors) do
            local shown = monitor.active_special_workspace
            if shown and shown.name == workspace.name then return monitor end
        end
    end

    -- Hyprland moves and floats a tab group as one unit: acting on any member
    -- acts on every member.
    local function affected(target)
        local target_group = target.group
        return target_group and target_group.members or { target }
    end

    local function leave_group(target)
        local target_group = target.group
        if not target_group then return end
        for index = #target_group.members, 1, -1 do
            if target_group.members[index] == target then
                table.remove(target_group.members, index)
            end
        end
        target_group.size = #target_group.members
        if target_group.current == target then
            target_group.current = target_group.members[1]
            target_group.current_index = 1
        end
        target.group = nil
    end

    local last_exec
    function hl.dispatch(value)
        dispatches[#dispatches + 1] = value
        local args = value.args or {}
        if value.kind == "exec" then last_exec = value end

        if value.kind == "focus" then
            if args.monitor then
                focus_monitor(args.monitor)
            else
                active = args.window
            end
        elseif value.kind == "group_active" then
            local target_group = args.window and args.window.group
            if target_group then
                target_group.current_index = args.index
                target_group.current = target_group.members[args.index]
                active = target_group.current
            end
        elseif value.kind == "float" and args.window then
            for _, member in ipairs(affected(args.window)) do
                member.floating = args.action == "on"
            end
        elseif value.kind == "fullscreen" and args.window then
            local mode = args.mode == "maximized" and 1 or 2
            args.window.fullscreen = args.action == "set" and mode or 0
        elseif value.kind == "resize" and args.window then
            for _, member in ipairs(affected(args.window)) do
                member.size = { x = args.x, y = args.y }
            end
        elseif value.kind == "move" and args.window and args.x and args.y then
            for _, member in ipairs(affected(args.window)) do
                member.at = { x = args.x, y = args.y }
            end
        elseif value.kind == "zorder" and args.mode == "top" then
            top = args.window
            if args.window then args.window.allowed_over_fullscreen = true end
        elseif value.kind == "zorder" and args.mode == "bottom" then
            if args.window then args.window.allowed_over_fullscreen = false end
            if top == args.window then top = nil end
        elseif value.kind == "toggle_special" then
            local workspace = special_named(args)
            local shown_on = showing(workspace)
            if shown_on == active_monitor then
                active_monitor.active_special_workspace = nil
                if spec.fallback_on_hide then
                    active = spec.fallback_on_hide
                    local fallback_group = active.group
                    if fallback_group then
                        fallback_group.current = active
                        fallback_group.current_index = window_model.group_index(active)
                    end
                end
            else
                if shown_on then shown_on.active_special_workspace = nil end
                active_monitor.active_special_workspace = workspace
                workspace.monitor = active_monitor
            end
        elseif value.kind == "move" and args.window and args.out_of_group then
            leave_group(args.window)
        elseif value.kind == "move" and args.window and args.workspace then
            local destination
            if tostring(args.workspace):match("^special:") then
                destination = special_named(args.workspace)
            else
                destination = {
                    id = tonumber(args.workspace),
                    name = tostring(args.workspace),
                }
            end
            local origin = args.window.workspace
            for _, member in ipairs(affected(args.window)) do
                member.workspace = destination
            end
            -- Hyprland's Lua window.move is silent only for an explicit
            -- `follow = false`; it ignores `silent`, and anything else follows:
            -- it focuses the destination's own monitor, shows a special
            -- destination there, and closes a special the window left
            -- (ConfigActions.cpp moveToWorkspace, v0.56.1).
            if args.follow ~= false then
                if destination.name:match("^special:") then
                    local monitor = destination.monitor or active_monitor
                    focus_monitor(monitor)
                    local shown_on = showing(destination)
                    if shown_on then shown_on.active_special_workspace = nil end
                    monitor.active_special_workspace = destination
                    destination.monitor = monitor
                elseif origin and origin.name
                    and origin.name:match("^special:")
                then
                    local shown_on = showing(origin)
                    if shown_on then shown_on.active_special_workspace = nil end
                end
                active = args.window
            end
        end
    end

    local control = {
        active = function() return active end,
        top = function() return top end,
        binding = function(key) return bindings[key] end,
        configs = configs,
        dispatches = dispatches,
        emit = function(event, ...)
            for _, callback in ipairs(callbacks[event] or {}) do callback(...) end
        end,
        executions = executions,
        monitors = monitors,
        remove_window = function(target)
            for index = #windows, 1, -1 do
                if windows[index] == target then table.remove(windows, index) end
            end
        end,
        set_active_monitor = focus_monitor,
        -- Hyprland traces a dispatched exec's PID and applies its rules to the
        -- window that process maps, reporting a rule-set tag with a trailing "*".
        -- A launch handed off to an already-running instance gets none of this.
        launched = function(target)
            local rules = last_exec and last_exec.rules
            if rules and rules.tag then target.tags = { rules.tag .. "*" } end
            return target
        end,
        -- Hyprland's mapWindow for a window the test launched. It opens on the
        -- focused monitor's shown special workspace, else its active workspace,
        -- and takes focus. With group:auto_group (on by default, and unset in
        -- this config) it joins the focused window's tab group when that group
        -- is on the same workspace, unless it is floating and the group is tiled
        -- (Window.cpp mapWindow, v0.56.1).
        map_window = function(target)
            target.workspace = active_monitor.active_special_workspace
                or active_monitor.active_workspace
            local focused = active
            local focused_group = focused and focused.group
            if focused_group and focused.workspace
                and focused.workspace.name == target.workspace.name
                and not (target.floating and not focused.floating)
            then
                focused_group.members[#focused_group.members + 1] = target
                focused_group.size = #focused_group.members
                focused_group.current = target
                focused_group.current_index = focused_group.size
                target.group = focused_group
            end
            windows[#windows + 1] = target
            active = target
        end,
        special = special_named,
        run_timer = function(timeout)
            for index, timer in ipairs(timers) do
                if timer and timer.timeout == timeout then
                    timers[index] = false
                    timer.callback()
                    return true
                end
            end
            return false
        end,
        set_active = function(value) active = value end,
        special_shown = function()
            for _, monitor in ipairs(known_monitors) do
                if monitor.active_special_workspace then return true end
            end
            return false
        end,
    }

    return hl, control
end

--------------------------------------------------------------------------------
-- Host capabilities
--------------------------------------------------------------------------------

do
    check("a BAT power supply identifies a laptop",
        host_capabilities.has_battery(function(path)
            if path:match("/BAT3/type$") then return "Battery" end
        end))
    check("a CMB power supply identifies a laptop",
        host_capabilities.has_battery(function(path)
            if path:match("/CMB1/type$") then return "Battery" end
        end))
    check("mains power is not a battery",
        not host_capabilities.has_battery(function() return "Mains" end))
    check("missing power supplies identify a desktop",
        not host_capabilities.has_battery(function() return nil end))
end

--------------------------------------------------------------------------------
-- Night light
--------------------------------------------------------------------------------

do
    local laptop = nightlights.command(true)
    check("laptops use the pre-clone shader",
        laptop:match("hyprshade_solar%.py") ~= nil)
    check("laptop shader follows the sun rather than fixed hours",
        laptop:match("%-%-lat") ~= nil and laptop:match("%-%-lon") ~= nil)
    check("laptop shader exports its Hyprland instance",
        laptop:match("HYPRLAND_INSTANCE_SIGNATURE") ~= nil)
    check("laptop shader falls back to fixed hours without python3",
        laptop:match("command %-v python3") ~= nil
        and laptop:match("hyprshade auto") ~= nil)
    check("laptop shader does not start wlsunset", laptop:match("wlsunset") == nil)

    local desktop = nightlights.command(false)
    check("desktops retain solar-time wlsunset", desktop:match("^wlsunset") ~= nil)
    check("desktops do not start hyprshade", desktop:match("hyprshade") == nil)

    -- Both backends must warm the screen at the same moments, so they have to
    -- be reading the same coordinates.
    local lat, lon = laptop:match("%-%-lat ([%-%d%.]+) %-%-lon ([%-%d%.]+)")
    check("both night lights share one latitude",
        lat ~= nil and desktop:find("-l " .. lat .. " ", 1, true) ~= nil)
    check("both night lights share one longitude",
        lon ~= nil and desktop:find("-L " .. lon .. " ", 1, true) ~= nil)

    for _, is_laptop in ipairs({ true, false }) do
        local commands = {}
        nightlights.start({ exec_cmd = function(command)
            commands[#commands + 1] = command
        end }, is_laptop)
        equal("starting night light preserves its backend", commands[1],
            nightlights.command(is_laptop))
        equal("starting night light also starts the theme and G560 schedulers", #commands, 3)
        check("sunrise themes follow the same solar coordinates",
            commands[2]:find("desktop_theme_solar.py --lat " .. lat .. " --lon " .. lon, 1, true) ~= nil)
        check("sunrise themes require Python at runtime",
            commands[2]:find("command -v python3", 1, true) ~= nil)
        check("speaker night tint follows the same solar coordinates",
            commands[3]:find("g560_nightlight.py --lat " .. lat .. " --lon " .. lon, 1, true) ~= nil)
        check("speaker night tint requires Python at runtime",
            commands[3]:find("command -v python3", 1, true) ~= nil)
    end
end

--------------------------------------------------------------------------------
-- Display mirroring
--------------------------------------------------------------------------------

do
    equal("no display pair exists without monitors", display_mirrors.plan(nil), nil)
    equal("a panel alone stays a normal output",
        display_mirrors.plan({ { name = "eDP-1" } }), nil)
    equal("an external alone stays a normal output",
        display_mirrors.plan({ { name = "DP-2" } }), nil)
    equal("malformed output names are ignored",
        display_mirrors.plan({ { name = "eDP-1" }, { name = "DP-2; reboot" } }), nil)

    local plan = display_mirrors.plan({
        { name = "DP-2" },
        { name = "eDP-1" },
        { name = "HDMI-A-1" },
    })
    equal("the built-in panel is the mirror target", plan.target, "eDP-1")
    equal("external selection is deterministic", plan.source, "DP-2")

    local many = { { name = "eDP-1" } }
    for index = 10000, 1, -1 do
        many[#many + 1] = { name = ("DP-%05d"):format(index) }
    end
    equal("large output lists retain deterministic selection",
        display_mirrors.plan(many).source, "DP-00001")
end

do
    local hl, control = fake_runtime({ monitors = { { name = "DP-1" } } })
    display_mirrors.new(hl)
    control.emit("hyprland.start")
    equal("desktop-only systems have no mirroring side effects", #control.monitors, 0)
end

do
    local hl, control = fake_runtime({ monitors = {
        { name = "eDP-1" },
        { name = "DP-2" },
    } })
    display_mirrors.new(hl, { enabled = false })
    control.emit("hyprland.start")
    equal("battery capability gates laptop mirroring", #control.monitors, 0)
end

do
    local present = { { name = "eDP-1" } }
    local attached = { id = 2, monitor = { name = "eDP-1" } }
    local orphaned = { id = 1, monitor = { name = "DP-2" } }
    local unknown = { id = 3, monitor = nil }
    local special = { id = -99, monitor = { name = "DP-2" } }
    local malformed = { id = "4", monitor = { name = "DP-2" } }
    local huge = { id = 2147483648, monitor = { name = "DP-2" } }
    local planned = display_mirrors.orphaned_workspaces({
        attached, unknown, special, malformed, huge, orphaned,
    }, present)
    equal("orphan detection keeps only valid ordinary workspaces", #planned, 2)
    equal("orphan migration order is deterministic", planned[1], orphaned)
    equal("a workspace without an owner is recoverable", planned[2], unknown)
end

do
    local outputs = { { name = "eDP-1" } }
    local workspaces = { { id = 2, monitor = { name = "eDP-1" } } }
    local hl, control = fake_runtime({ monitors = outputs, workspaces = workspaces })
    display_mirrors.new(hl)

    equal("registration has no eager side effects", #control.executions, 0)
    control.emit("hyprland.start")
    equal("panel-alone startup configures one output", #control.monitors, 1)
    equal("panel-alone startup targets the panel", control.monitors[1].output, "eDP-1")
    equal("panel-alone startup has no mirror", control.monitors[1].mirror, nil)

    outputs[2] = { name = "HDMI-A-3" }
    control.emit("monitor.added", outputs[2])
    equal("hotplug configures source and follower", #control.monitors, 3)
    equal("external owns the source canvas", control.monitors[2].output, "HDMI-A-3")
    equal("built-in panel is the follower", control.monitors[3].output, "eDP-1")
    equal("built-in panel mirrors the external", control.monitors[3].mirror, "HDMI-A-3")

    local orphaned = { id = 1, monitor = { name = "HDMI-A-3" } }
    workspaces[#workspaces + 1] = orphaned
    outputs[2] = nil
    control.emit("monitor.removed", { name = "HDMI-A-3" })
    equal("unplug restores one standalone panel spec", #control.monitors, 4)
    equal("unplug restores the built-in panel", control.monitors[4].output, "eDP-1")
    equal("unplug removes the mirror source", control.monitors[4].mirror, nil)
    equal("unplug migrates one orphaned workspace", #control.dispatches, 1)
    equal("unplug migrates the orphaned workspace itself",
        control.dispatches[1].args.workspace, orphaned)
    equal("unplug migrates onto the built-in panel",
        control.dispatches[1].args.monitor, "eDP-1")
end

--------------------------------------------------------------------------------
-- Pure window model
--------------------------------------------------------------------------------

do
    local ws = { id = 1 }
    local chrome = window("chrome", "google-chrome", ws)
    local obsidian = window("obsidian", "obsidian", ws)
    local tabs = group(chrome, obsidian)

    equal("stable ID defines identity", window_model.id(chrome), "chrome")
    check("same window compares stable IDs",
        window_model.same(chrome, { stable_id = "chrome" }))
    equal("group index follows member order", window_model.group_index(obsidian), 2)

    local exact = window_model.exact_focus_plan(obsidian)
    equal("exact focus plans the hidden member index", exact.group.index, 2)
    equal("exact focus targets the current group anchor", exact.group.window, chrome)

    local next_plan = window_model.next_group_plan(chrome)
    equal("next group plan advances one member", next_plan.index, 2)
    tabs.current, tabs.current_index = obsidian, 2
    equal("next group plan wraps", window_model.next_group_plan(obsidian).index, 1)

    chrome.mapped = false
    equal("unmapped windows have no focus plan",
        window_model.exact_focus_plan(chrome), nil)
    equal("nil windows have no focus plan",
        window_model.exact_focus_plan(nil), nil)
    check("nil windows never compare equal", not window_model.same(nil, nil))
    equal("ungrouped windows have no next-group plan",
        window_model.next_group_plan(window("plain", "plain", ws)), nil)
end

-- Going back is not the same as going forward: with three tabs the one after
-- the focused window in strip order is rarely the one it replaced on screen.
do
    local ws = { id = 1 }
    local terminal = window("terminal", "org.wezfurlong.wezterm", ws, 1)
    local chrome = window("chrome", "google-chrome", ws, 0)
    local obsidian = window("obsidian", "obsidian", ws, 2)
    local tabs = group(terminal, chrome, obsidian)
    tabs.current, tabs.current_index = chrome, 2
    local windows = { terminal, chrome, obsidian }

    equal("previous group plan returns to the last focused member",
        window_model.previous_group_plan(chrome, windows).index, 1)
    equal("previous group plan identifies the exact return target",
        window_model.previous_group_plan(chrome, windows).target, terminal)
    equal("next group plan would instead advance past it",
        window_model.next_group_plan(chrome).index, 3)
    equal("previous group plan anchors on the shown tab",
        window_model.previous_group_plan(chrome, windows).window, chrome)

    -- Focus moving on flips which tab each key goes back to.
    terminal.focus_history_id, chrome.focus_history_id = 0, 1
    tabs.current, tabs.current_index = terminal, 1
    equal("previous group plan follows the updated focus history",
        window_model.previous_group_plan(terminal, windows).index, 2)
    equal("next group plan identifies the exact target",
        window_model.next_group_plan(terminal).target, chrome)

    equal("ungrouped windows have no previous-group plan",
        window_model.previous_group_plan(window("plain", "plain", ws, 0), windows), nil)

    -- Members carry their own history when no window list is supplied.
    local left = window("left", "app", ws, 3)
    local right = window("right", "app", ws, 0)
    group(left, right)
    equal("group members supply their own focus history",
        window_model.previous_group_plan(right).index, 1)

    -- A group nobody has focused yet has nothing to go back to; the caller
    -- falls back to advancing a tab.
    local fresh_a = window("fresh-a", "app", ws)
    local fresh_b = window("fresh-b", "app", ws)
    group(fresh_a, fresh_b)
    equal("members without focus history have no previous-group plan",
        window_model.previous_group_plan(fresh_a, { fresh_a, fresh_b }), nil)
end

do
    local ws = { id = 1 }
    local members = {}
    for index = 1, 10000 do
        members[index] = window(tostring(index), "test", ws)
    end
    local tabs = group_of(members)
    tabs.current, tabs.current_index = members[#members], #members
    equal("large groups wrap without scanning past their bounds",
        window_model.next_group_plan(members[#members]).index, 1)
end

--------------------------------------------------------------------------------
-- Window action adapter
--------------------------------------------------------------------------------

do
    local ws = { id = 1 }
    local chrome = window("chrome", "google-chrome", ws)
    local obsidian = window("obsidian", "obsidian", ws)
    group(chrome, obsidian)
    local hl, control = fake_runtime({
        active = chrome,
        windows = { chrome, obsidian },
        workspace = ws,
    })
    local actions = window_actions.new(hl)

    check("exact grouped focus succeeds", actions.focus_exact(obsidian))
    equal("exact grouped focus selects the requested tab", control.active(), obsidian)
    equal("exact grouped focus dispatches group then focus",
        control.dispatches[1].kind .. "," .. control.dispatches[2].kind,
        "group_active,focus")
end

do
    -- Untiled workspace: every window floats and they overlap.
    local ws = { id = 1 }
    local terminal = window("terminal", "com.mitchellh.ghostty", ws)
    local explorer = window("explorer", "tauri-explorer", ws)
    terminal.floating, explorer.floating = true, true
    local hl, control = fake_runtime({
        active = terminal,
        windows = { terminal, explorer },
        workspace = ws,
    })

    check("exact floating focus succeeds", window_actions.new(hl).focus_exact(explorer))
    equal("exact floating focus moves keyboard focus", control.active(), explorer)
    equal("exact floating focus brings the window to the front", control.top(), explorer)
end

do
    local ws = { id = 1 }
    local terminal = window("terminal", "com.mitchellh.ghostty", ws)
    local explorer = window("explorer", "tauri-explorer", ws)
    local hl, control = fake_runtime({
        active = terminal,
        windows = { terminal, explorer },
        workspace = ws,
    })

    window_actions.new(hl).focus_exact(explorer)
    equal("exact tiled focus leaves stacking order alone", #control.dispatches, 1)
end

do
    -- The app switcher key is the reported path: F7 on an untiled workspace.
    local ws = { id = 1 }
    local terminal = window("terminal", "com.mitchellh.ghostty", ws, 0)
    local explorer = window("explorer", "tauri-explorer", ws, 1)
    terminal.floating, explorer.floating = true, true
    local hl, control = fake_runtime({
        active = terminal,
        windows = { terminal, explorer },
        workspace = ws,
    })

    app_switcher.new(hl, window_actions.new(hl)).toggle({
        name = "tauri-explorer",
        classes = { ["tauri-explorer"] = true },
        launch = "tauri-explorer",
    })()
    equal("app key focuses its floating window", control.active(), explorer)
    equal("app key shows its floating window in front", control.top(), explorer)
end

--------------------------------------------------------------------------------
-- App keys hide a lone floating window and bring it back
--------------------------------------------------------------------------------

local explorer_app = {
    name = "tauri-explorer",
    classes = { ["tauri-explorer"] = true },
    launch = "tauri-explorer",
    cycle_windows = true,
}

do
    local ws = { id = 1, name = "1" }
    local terminal = window("terminal", "com.mitchellh.ghostty", ws, 1)
    local explorer = window("explorer", "tauri-explorer", ws, 0)
    terminal.floating, explorer.floating = true, true
    explorer.at = { x = 300, y = 400 }
    local hl, control = fake_runtime({
        active = explorer,
        windows = { terminal, explorer },
        workspace = ws,
    })
    local toggle = app_switcher.new(hl, window_actions.new(hl)).toggle(explorer_app)

    toggle()
    equal("a focused lone floating window is hidden",
        explorer.workspace.name, app_switcher.hidden_workspace(1))
    equal("hiding launches nothing", #control.executions, 0)

    -- Hyprland hands focus to what is left on the workspace.
    hl.dispatch(hl.dsp.focus({ window = terminal }))
    toggle()
    equal("the hidden window returns to its workspace", explorer.workspace.id, 1)
    equal("the returned window has focus", control.active(), explorer)
    equal("the returned window is in front", control.top(), explorer)
    equal("the returned window keeps its position", explorer.at.x, 300)
    equal("bringing it back launches nothing", #control.executions, 0)
end

-- The dock activates windows through wlr-foreign-toplevel, bypassing the app
-- keys. Hyprland then focuses the hidden window and shows its special
-- workspace; the switcher must bring the window home instead.
do
    local ws = { id = 3, name = "3" }
    local terminal = window("dock-terminal", "org.wezfurlong.wezterm", ws, 1)
    local explorer = window("dock-explorer", "org.kde.dolphin", ws, 0)
    explorer.floating = true
    local hl, control = fake_runtime({
        active = explorer,
        windows = { terminal, explorer },
        workspace = ws,
    })
    local switcher = app_switcher.new(hl, window_actions.new(hl))
    check("hide_active hides the window the dock will raise", switcher.hide_active())
    hl.dispatch(hl.dsp.focus({ window = terminal }))
    control.emit("window.active")
    equal("focusing another window leaves the hidden one hidden",
        explorer.workspace.name, app_switcher.hidden_workspace(3))

    -- What Hyprland does for a foreign-toplevel activate of a hidden window.
    local special = control.special(app_switcher.hidden_workspace(3))
    hl.get_active_monitor().active_special_workspace = special
    special.monitor = hl.get_active_monitor()
    hl.dispatch(hl.dsp.focus({ window = explorer }))
    control.emit("window.active")
    control.run_timer(app_switcher.FOCUS_SETTLE_MS)
    equal("a hidden window the dock focuses returns to its workspace",
        explorer.workspace.id, 3)
    check("the hidden special is no longer shown",
        not hl.get_active_monitor().active_special_workspace)
    equal("the unhidden window has focus", control.active(), explorer)
    equal("the unhidden window is in front", control.top(), explorer)
    check("the unhidden window can be hidden again", switcher.hide_active())
    equal("hiding it again sends it back to the hidden special",
        explorer.workspace.name, app_switcher.hidden_workspace(3))
end

-- Minimize requests, from an app's own button or a taskbar, hide the window the
-- request names, which need not be the focused one.
do
    local ws = { id = 2, name = "2" }
    local notes = window("min-notes", "obsidian", ws, 1)
    local terminal = window("min-terminal", "org.wezfurlong.wezterm", ws, 0)
    local suspended = false
    local hl, control = fake_runtime({
        active = terminal,
        windows = { notes, terminal },
        workspace = ws,
    })
    app_switcher.new(hl, window_actions.new(hl), {
        suspended = function() return suspended end,
    })

    suspended = true
    control.emit("window.minimize", notes, true)
    equal("minimizing does nothing while hiding is suspended", notes.workspace.id, 2)
    suspended = false

    control.emit("window.minimize", notes, true)
    equal("a minimized window is hidden",
        notes.workspace.name, app_switcher.hidden_workspace(2))
    equal("minimizing leaves other windows alone", terminal.workspace.id, 2)
    equal("minimizing a background window keeps focus", control.active(), terminal)

    control.emit("window.minimize", notes, true)
    equal("minimizing a hidden window again keeps its way back",
        notes.workspace.name, app_switcher.hidden_workspace(2))

    control.emit("window.minimize", notes, false)
    equal("unminimizing returns the window to its workspace", notes.workspace.id, 2)
    equal("unminimizing focuses the window", control.active(), notes)

    local moves = #control.dispatches
    control.emit("window.minimize", terminal, false)
    control.emit("window.minimize", nil, true)
    control.emit("window.minimize", nil, false)
    equal("unminimizing a visible window or a gone one does nothing",
        #control.dispatches, moves)
end

do
    local function env(values) return function(name) return values[name] end end
    local path = minimize_bridge.path
    equal("the bridge is named after the running Hyprland's commit",
        path(env({ HYPRLAND_INSTANCE_SIGNATURE = "abc123_17_42", HOME = "/h" })),
        "/h/.cache/hypr/minimize_bridge-abc123.so")
    equal("the bridge follows XDG_CACHE_HOME",
        path(env({ HYPRLAND_INSTANCE_SIGNATURE = "abc123_17_42", HOME = "/h", XDG_CACHE_HOME = "/c" })),
        "/c/hypr/minimize_bridge-abc123.so")
    check("no bridge outside a Hyprland session", path(env({ HOME = "/h" })) == nil)
    check("no bridge for a malformed signature",
        path(env({ HYPRLAND_INSTANCE_SIGNATURE = "../x_1", HOME = "/h" })) == nil)
    check("no bridge without a home",
        path(env({ HYPRLAND_INSTANCE_SIGNATURE = "abc123_17_42" })) == nil)

    local loaded = {}
    local hl = { plugin = { load = function(value) loaded[#loaded + 1] = value end } }
    minimize_bridge.declare(hl, env({
        HYPRLAND_INSTANCE_SIGNATURE = "abc123_17_42", HOME = "/nonexistent",
    }))
    equal("a plugin that was never built is not declared", #loaded, 0)
end

do
    local supported = app_switcher.has_minimize_event
    check("0.57 has the minimize event", supported("0.57.2"))
    check("a tagged version has the minimize event", supported("v0.58.0"))
    check("1.0 has the minimize event", supported("1.0.0"))
    check("0.56 lacks the minimize event", not supported("0.56.1"))
    check("a malformed version lacks the minimize event", not supported("git"))
    check("a missing version lacks the minimize event", not supported(nil))
end

do
    -- Raising a hidden window shows its special, where Hyprland first focuses
    -- the window last used there and then the requested one. Only the requested
    -- window may come back.
    local ws = { id = 1, name = "1" }
    local wanted = window("pair-wanted", "obsidian", ws, 1)
    local last_used = window("pair-last-used", "tauri-explorer", ws, 0)
    local hl, control = fake_runtime({
        active = last_used, windows = { wanted, last_used }, workspace = ws,
    })
    app_switcher.new(hl, window_actions.new(hl))
    control.emit("window.minimize", wanted, true)
    control.emit("window.minimize", last_used, true)

    control.set_active(last_used)
    control.emit("window.active")
    control.set_active(wanted)
    control.emit("window.active")
    control.run_timer(app_switcher.FOCUS_SETTLE_MS)
    equal("raising a hidden window brings it back", wanted.workspace.id, 1)
    equal("the other hidden window stays hidden",
        last_used.workspace.name, app_switcher.hidden_workspace(1))
    equal("the raised window ends up focused", control.active(), wanted)

    control.set_active(last_used)
    control.emit("window.active")
    control.run_timer(app_switcher.FOCUS_SETTLE_MS)
    equal("the other window can be raised later", last_used.workspace.id, 1)
end

do
    -- A drop-down lives on a special workspace its scratchpad owns.
    local special = { name = "special:dropdown" }
    local dropdown = window("min-dropdown", "com.mitchellh.ghostty", special, 0)
    local hl, control = fake_runtime({ active = dropdown, windows = { dropdown } })
    app_switcher.new(hl, window_actions.new(hl))
    control.emit("window.minimize", dropdown, true)
    equal("a scratchpad cannot be minimized away", dropdown.workspace, special)
end

do
    local origin = app_switcher.hidden_origin
    equal("the origin of a hidden special is its workspace id",
        origin({ name = app_switcher.hidden_workspace(12) }), 12)
    check("an ordinary workspace has no origin", origin({ id = 1, name = "1" }) == nil)
    check("another special has no origin", origin({ name = "special:dropdown" }) == nil)
    check("a malformed hidden name has no origin",
        origin({ name = app_switcher.HIDDEN_PREFIX .. "x" }) == nil)
    check("a non-positive hidden id has no origin",
        origin({ name = app_switcher.HIDDEN_PREFIX .. "-1" }) == nil)
    check("a fractional hidden id has no origin",
        origin({ name = app_switcher.HIDDEN_PREFIX .. "1.5" }) == nil)
    check("a missing workspace has no origin", origin(nil) == nil)
    check("a nameless workspace has no origin", origin({}) == nil)
end

do
    -- Tiled: the key keeps its old meaning (toggle the tab group, if any).
    local ws = { id = 1, name = "1" }
    local explorer = window("explorer", "tauri-explorer", ws, 0)
    local hl = fake_runtime({ active = explorer, windows = { explorer }, workspace = ws })
    app_switcher.new(hl, window_actions.new(hl)).toggle(explorer_app)()
    equal("a tiled window is never hidden", explorer.workspace.id, 1)
end

do
    -- Several windows of the app: the key still cycles through them.
    local ws = { id = 1, name = "1" }
    local first = window("first", "tauri-explorer", ws, 0)
    local second = window("second", "tauri-explorer", ws, 1)
    first.floating, second.floating = true, true
    local hl, control = fake_runtime({ active = first, windows = { first, second }, workspace = ws })
    app_switcher.new(hl, window_actions.new(hl)).toggle(explorer_app)()
    equal("with two windows the key cycles", control.active(), second)
    check("and hides neither", first.workspace.id == 1 and second.workspace.id == 1)
end

do
    -- A floating tab group toggles tabs rather than vanishing with every tab.
    local ws = { id = 1, name = "1" }
    local explorer = window("explorer", "tauri-explorer", ws, 0)
    local notes = window("notes", "obsidian", ws, 1)
    explorer.floating, notes.floating = true, true
    group(explorer, notes)
    check("a window in a tab group is not hideable",
        not app_switcher.can_hide(explorer, { explorer }))
    local lone = window("lone", "tauri-explorer", ws, 0)
    lone.floating = true
    check("a lone floating window is hideable", app_switcher.can_hide(lone, { lone }))
    check("nothing is hideable without a focused window", not app_switcher.can_hide(nil, {}))
end

do
    -- F3 while the F9 drop-down (same class) has focus must not hide it.
    local ws = { id = 2, name = "2" }
    local tiled = window("tiled", "com.mitchellh.ghostty", ws, 1)
    local drop = window("drop", "com.mitchellh.ghostty", { name = "special:ghostty-drop" }, 0)
    drop.floating = true
    local hl = fake_runtime({ active = drop, windows = { tiled, drop }, workspace = ws })
    app_switcher.new(hl, window_actions.new(hl)).toggle({
        name = "terminal",
        classes = { ["com.mitchellh.ghostty"] = true },
        launch = "ghostty",
    })()
    equal("a focused drop-down of the same class is never hidden",
        drop.workspace.name, "special:ghostty-drop")
end

do
    -- Hidden windows belong to the workspace they were hidden from.
    local ws1, ws2 = { id = 1, name = "1" }, { id = 2, name = "2" }
    local explorer = window("explorer", "tauri-explorer",
        { name = app_switcher.hidden_workspace(2) }, 0)
    local hl, control = fake_runtime({
        windows = { explorer },
        workspace = ws1,
        workspaces = { ws1, ws2 },
    })
    app_switcher.new(hl, window_actions.new(hl)).toggle(explorer_app)()
    equal("another workspace's hidden window stays hidden",
        explorer.workspace.name, app_switcher.hidden_workspace(2))
    equal("so the key launches the app here", #control.executions, 1)
end

--------------------------------------------------------------------------------
-- Startup pairing
--------------------------------------------------------------------------------

do
    local ws = { id = 1 }
    local browser = window("browser", "google-chrome", ws)
    local notes = window("notes", "obsidian", ws)
    browser.at = { x = 0, y = 0 }
    notes.at = { x = 100, y = 0 }
    local hl, control = fake_runtime({
        windows = { browser, notes },
        workspace = ws,
    })
    local pairing = startup_pairing.new(hl, {
        browser_class = "google-chrome",
        notes_class = "obsidian",
        workspace = 1,
    })

    control.emit("window.open", browser)
    equal("startup pairing is inert until started", #control.executions, 0)

    pairing.start()
    control.emit("window.open", { class = "unrelated" })
    equal("startup pairing ignores unrelated windows", #control.executions, 0)
    control.emit("window.open", browser)
    equal("browser startup launches notes", control.executions[1].cmd, "obsidian")
    equal("startup notes launch targets the configured workspace",
        control.executions[1].options.workspace, "1")

    control.emit("window.open", notes)
    check("startup pairing stays in flight until the merge fires",
        pairing.is_waiting())
    check("startup merge waits for layout placement", control.run_timer(120))
    equal("startup pairing moves notes toward browser",
        control.dispatches[1].args.into_or_create_group, "left")
    equal("startup pairing moves the notes window",
        control.dispatches[1].args.window, notes)
    check("startup pairing completes after one pair", not pairing.is_waiting())
end

equal("window direction rejects incomplete geometry",
    window_model.direction_towards({}, {}), nil)
do
    local from = { at = { x = 100, y = 100 }, size = { x = 20, y = 20 } }
    equal("window direction uses horizontal centres",
        window_model.direction_towards(from, {
            at = { x = 0, y = 105 },
            size = { x = 20, y = 20 },
        }), "left")
    equal("window direction uses vertical centres",
        window_model.direction_towards(from, {
            at = { x = 105, y = 200 },
            size = { x = 20, y = 20 },
        }), "down")
end

--------------------------------------------------------------------------------
-- Group lifecycle
--------------------------------------------------------------------------------

do
    local ws = { id = 1 }
    local lone = window("lone", "app", ws)
    local paired_a = window("paired-a", "app", ws)
    local paired_b = window("paired-b", "app", ws)
    group(lone)
    group(paired_a, paired_b)

    local candidates = group_actions.lone_group_windows({
        lone,
        paired_a,
        paired_b,
        window("plain", "app", ws),
    })
    equal("group cleanup selects only one-member groups", #candidates, 1)
    equal("group cleanup returns the lone grouped window", candidates[1], lone)

    local hl, control = fake_runtime({
        active = paired_a,
        windows = { lone, paired_a, paired_b },
        workspace = ws,
    })
    local actions = group_actions.new(hl)

    control.emit("window.close")
    control.emit("window.active")
    check("group cleanup events coalesce into one timer", control.run_timer(60))
    equal("deferred group cleanup dissolves the lone group",
        control.dispatches[1].args.window, lone)
    check("coalesced cleanup leaves no second timer",
        not control.run_timer(60))

    local before = #control.dispatches
    check("untab succeeds for a multi-member group", actions.untab("right"))
    equal("untab gives nary the requested side",
        control.dispatches[before + 1].args, "untab r")
    equal("untab asks Hyprland to leave the group",
        control.dispatches[before + 2].args.out_of_group, "right")
    check("invalid untab directions are rejected", not actions.untab("diagonal"))

    check("ungroup dissolves the active group", actions.ungroup())
    equal("ungroup dispatches the native group toggle",
        control.dispatches[#control.dispatches].kind, "group_toggle")
end

do
    -- A tabbed window sent to another workspace must travel on its own: the
    -- native dispatcher would drag every sibling tab along with it.
    local ws = { id = 1 }
    local tabbed_a = window("tabbed-a", "app", ws)
    local tabbed_b = window("tabbed-b", "app", ws)
    group(tabbed_a, tabbed_b)

    local hl, control = fake_runtime({
        active = tabbed_a,
        windows = { tabbed_a, tabbed_b },
        workspace = ws,
    })
    local actions = group_actions.new(hl)

    check("moving a tabbed window reports that it left its group",
        actions.move_to_workspace(3))
    equal("a tabbed window leaves its group before travelling",
        control.dispatches[1].args.out_of_group, true)
    equal("only the focused tab is sent to the target workspace",
        control.dispatches[2].args.workspace, 3)
    equal("the departing tab is not carried along by its siblings",
        control.dispatches[2].args.window, nil)
    equal("the user does not follow the departing tab",
        control.dispatches[2].args.follow, false)
end

do
    local ws = { id = 1 }
    local solo = window("solo", "app", ws)
    local hl, control = fake_runtime({ active = solo, windows = { solo }, workspace = ws })
    local actions = group_actions.new(hl)

    check("moving an ungrouped window reports no group departure",
        not actions.move_to_workspace(2))
    equal("an ungrouped window is moved with a single dispatch", #control.dispatches, 1)
    equal("an ungrouped window is never asked to leave a group",
        control.dispatches[1].args.workspace, 2)
    equal("the user does not follow the moved window",
        control.dispatches[1].args.follow, false)
end

do
    -- A group whittled down to one member is a tab strip with a single tab, so
    -- the last window out has to leave the group intact rather than escape it.
    local ws = { id = 1 }
    local last = window("last", "app", ws)
    group(last)

    local hl, control = fake_runtime({ active = last, windows = { last }, workspace = ws })
    local actions = group_actions.new(hl)

    check("the sole member of a group needs no detaching",
        not actions.move_to_workspace(4))
    equal("a lone group member moves with a single dispatch", #control.dispatches, 1)
    equal("a lone group member still reaches the target workspace",
        control.dispatches[1].args.workspace, 4)
end

do
    local hl, control = fake_runtime({ active = nil, windows = {} })
    local actions = group_actions.new(hl)

    check("an empty workspace reports no group departure",
        not actions.move_to_workspace(2))
    equal("moving with no focused window dispatches only the move",
        #control.dispatches, 1)
end

--------------------------------------------------------------------------------
-- Window navigation
--------------------------------------------------------------------------------

do
    local ws1, ws2, ws3 = { id = 1 }, { id = 2 }, { id = 3 }
    local centre = {
        id = 1, x = 0, y = 1000, width = 2000, height = 1000, scale = 1,
        active_workspace = ws1,
    }
    local right = {
        id = 2, x = 2000, y = 1000, width = 2000, height = 1000, scale = 1,
        active_workspace = ws2,
    }
    local above = {
        id = 3, x = 500, y = 0, width = 2000, height = 1000, scale = 1,
        active_workspace = ws3,
    }
    equal("monitor navigation selects the monitor along the requested axis",
        window_navigation.monitor_in({ centre, above, right }, centre, "right"),
        right)
    equal("monitor navigation uses the nearest directional candidate",
        window_navigation.monitor_in({ centre, above }, centre, "right"), above)

    local active = window("active", "app", ws1)
    local hl, control = fake_runtime({
        active = active,
        active_monitor = centre,
        monitors = { centre, above, right },
        windows = { active },
        workspace = ws1,
    })
    local nary_fake = {
        space = function(id) return "space:" .. id end,
        shape = function() return "unchanged" end,
    }
    local navigation = window_navigation.new(hl, nary_fake, {
        untab = function() return false end,
    })

    navigation.step_or_cross("right")
    equal("tile movement first steps within the current layout",
        control.dispatches[1].args, "move r")
    equal("unchanged edge movement enters the adjacent workspace",
        control.dispatches[2].args, "enter r space:2")
    equal("edge movement transfers the window to that workspace",
        control.dispatches[3].args.workspace, "2")

    local blocked = window_navigation.new(hl, nary_fake, {
        untab = function() return true end,
    })
    local dispatch_count = #control.dispatches
    blocked.untab_or_step("left")()
    equal("successful untab suppresses tile movement",
        #control.dispatches, dispatch_count)
end

do
    local ws = { id = 1 }
    local a = window("a", "app", ws)
    local b = window("b", "app", ws)
    group(b, a)
    equal("tile identity is independent of member order",
        window_navigation.tile_id(a), "a,b")
    equal("ungrouped windows have an empty tile identity",
        window_navigation.tile_id(window("plain", "app", ws)), "")
end

--------------------------------------------------------------------------------
-- Window resizing
--------------------------------------------------------------------------------

do
    local ws = { id = 1 }
    local tiled = window("tiled", "app", ws)
    tiled.floating = false
    local hl, control = fake_runtime({ active = tiled, windows = { tiled } })
    local actions = window_resize.new(hl)

    actions.resize_tile(50, -50)()
    equal("tiled resize goes through the layout",
        control.dispatches[1].args, "resize 50 -50")

    tiled.floating = true
    actions.resize_tile(30, 20)()
    equal("floating resize goes through the window dispatcher",
        control.dispatches[2].kind, "resize")
    check("floating resize is relative",
        control.dispatches[2].args.relative)

    local grow = actions.accelerated(1)
    grow()
    grow()
    equal("held resize begins at the base step",
        control.dispatches[3].args, "resize 40 40")
    equal("held resize accelerates subsequent steps",
        control.dispatches[4].args, "resize 70 70")
    control.run_timer(400)
    control.run_timer(400)
    grow()
    equal("held resize resets after the idle interval",
        control.dispatches[5].args, "resize 40 40")
end

--------------------------------------------------------------------------------
-- Workspace-scoped untiled mode
--------------------------------------------------------------------------------

-- A logout loses untiled ownership; session restore hands windows back.
do
    local ws = { id = 1 }
    local editor = window("editor", "editor", ws, 0)
    local terminal = window("terminal", "terminal", ws, 1)
    local dialog = window("dialog", "dialog", ws, 2)
    dialog.floating = true
    local before = untiled_modes.new(fake_runtime({
        active = editor, windows = { editor, terminal, dialog }, workspace = ws,
    }))
    before.toggle()
    check("the controller reports windows it floated", before.owns(editor) and before.owns(terminal))
    check("but not windows that floated on their own", not before.owns(dialog))

    -- A fresh compositor: the restore has already re-floated the windows.
    local restored = untiled_modes.new(fake_runtime({
        active = editor, windows = { editor, terminal, dialog }, workspace = ws,
    }))
    check("adoption succeeds for a restored window",
        restored.adopt(1, editor) and restored.adopt(1, terminal))
    check("adoption makes the workspace untiled again", restored.is_active(ws))
    check("adopted windows stay floating", editor.floating and terminal.floating)
    restored.toggle()
    check("Super+F1 tiles adopted windows after a restore",
        not editor.floating and not terminal.floating)
    check("and tiles a dialog floating with them", not dialog.floating)

    local tiled = window("tiled", "editor", ws, 3)
    local fresh = untiled_modes.new(fake_runtime({ windows = { tiled }, workspace = ws }))
    check("adoption floats a window that came back tiled", fresh.adopt(1, tiled) and tiled.floating)
    check("adoption refuses a special workspace", not fresh.adopt(-98, window("s", "s", ws, 4)))
    check("adoption refuses a missing window", not fresh.adopt(1, nil))
end

-- A first untile keeps each window over its own tile, shrunk about the
-- tile's centre so the change is visible. Hyprland reflows the tiles still
-- left as each one floats, so a box read after the first float would be full
-- screen; every box must come from before any float.
do
    local ws = { id = 1 }
    local left = window("left", "terminal", ws, 0)
    local top_right = window("top-right", "obsidian", ws, 1)
    local bottom_right = window("bottom-right", "explorer", ws, 2)
    left.at, left.size = { x = 0, y = 0 }, { x = 1000, y = 1000 }
    top_right.at, top_right.size = { x = 1000, y = 0 }, { x = 1000, y = 500 }
    bottom_right.at, bottom_right.size = { x = 1000, y = 500 }, { x = 1000, y = 500 }
    local all = { left, top_right, bottom_right }
    local tiles = {}
    for _, w in ipairs(all) do
        tiles[w] = { x = w.at.x, y = w.at.y, w = w.size.x, h = w.size.y }
    end
    local hl = fake_runtime({ active = left, windows = all, workspace = ws })
    local real_dispatch = hl.dispatch
    hl.dispatch = function(value)
        real_dispatch(value)
        -- The layout reflowing what is still tiled to fill the screen.
        if value.kind == "float" then
            for _, w in ipairs(all) do
                if not w.floating then w.at, w.size = { x = 0, y = 0 }, { x = 2000, y = 1000 } end
            end
        end
    end
    untiled_modes.new(hl).toggle()
    local function shrunk_within_tile(w)
        local t = tiles[w]
        local cx, cy = w.at.x + w.size.x / 2, w.at.y + w.size.y / 2
        return w.floating
            and w.size.x < t.w and w.size.y < t.h
            and w.at.x > t.x and w.at.y > t.y
            and w.at.x + w.size.x < t.x + t.w and w.at.y + w.size.y < t.y + t.h
            and math.abs(cx - (t.x + t.w / 2)) <= 1 and math.abs(cy - (t.y + t.h / 2)) <= 1
    end
    check("a first untile shrinks every window inside its own tile, centred",
        shrunk_within_tile(left) and shrunk_within_tile(top_right) and shrunk_within_tile(bottom_right))
end

-- A window's saved float box wins over its tile: a re-untile puts it back
-- exactly where it was left, unshrunk.
do
    local ws = { id = 1 }
    local editor = window("editor", "editor", ws, 0)
    editor.at, editor.size = { x = 0, y = 0 }, { x = 2000, y = 1000 }
    local hl = fake_runtime({ active = editor, windows = { editor }, workspace = ws })
    local untiled = untiled_modes.new(hl)
    untiled.toggle()
    editor.at, editor.size = { x = 300, y = 200 }, { x = 640, y = 480 }
    untiled.toggle()
    untiled.toggle()
    check("a re-untile restores the window's last float box exactly",
        editor.floating and editor.at.x == 300 and editor.at.y == 200
        and editor.size.x == 640 and editor.size.y == 480)
end

-- Closing a float untiled mode owns reports it (for float_memory.lua), but
-- not a window that floated on its own, nor one exposé has tiled for now.
do
    local ws = { id = 1 }
    local editor = window("editor", "editor", ws, 0)
    local dialog = window("dialog", "dialog", ws, 1)
    dialog.floating = true
    local closed = {}
    local hl, control = fake_runtime({ active = editor, windows = { editor, dialog }, workspace = ws })
    local untiled = untiled_modes.new(hl, {
        closing = function(w) closed[#closed + 1] = w.class end,
    })
    untiled.toggle()
    control.emit("window.close", dialog)
    control.emit("window.close", editor)
    check("closing an owned float is reported, a dialog is not",
        #closed == 1 and closed[1] == "editor")

    local tiled_now = window("tiled-now", "terminal", ws, 2)
    local hl2, control2 = fake_runtime({ active = tiled_now, windows = { tiled_now }, workspace = ws })
    closed = {}
    local suspended = untiled_modes.new(hl2, {
        closing = function(w) closed[#closed + 1] = w.class end,
    })
    suspended.toggle()
    suspended.begin_selection()
    control2.emit("window.close", tiled_now)
    check("a window exposé tiled is not reported", #closed == 0)
end

-- Super+F1 trusts the screen: windows floating without any recorded
-- ownership (a restart, or moved in already floating) still tile.
do
    local ws = { id = 1 }
    local explorer = window("explorer", "tauri-explorer", ws, 0)
    local browser = window("browser", "google-chrome", ws, 1)
    local pinned = window("pinned", "mpv", ws, 2)
    explorer.floating, browser.floating, pinned.floating = true, true, true
    pinned.pinned = true
    local hl, control = fake_runtime({
        active = explorer, windows = { explorer, browser, pinned }, workspace = ws,
    })
    local untiled = untiled_modes.new(hl)

    check("an all-floating workspace with no memory toggles", untiled.toggle())
    check("Super+F1 tiles floating windows it never floated",
        not explorer.floating and not browser.floating)
    check("a pinned window is left floating", pinned.floating)
    check("the workspace is not untiled afterwards", not untiled.is_active(ws))
    check("tiled windows give tiling settings something to act on", not untiled.nothing_tiled())
    equal("nary restores its tree after tiling",
        control.dispatches[#control.dispatches].args, "restore")

    untiled.toggle()
    check("pressing again floats them back", explorer.floating and browser.floating)
    check("and marks the workspace untiled", untiled.is_active(ws))
    check("an all-floating workspace has nothing tiled", untiled.nothing_tiled())

    local empty_ws = { id = 4 }
    local armed = untiled_modes.new(fake_runtime({ windows = {}, workspace = empty_ws }))
    armed.toggle()
    check("an empty workspace can be armed for new windows", armed.is_active(empty_ws))
    check("an armed empty workspace has nothing tiled", armed.nothing_tiled())
    armed.toggle()
    check("and disarmed again", not armed.is_active(empty_ws))
    check("an ordinary empty workspace still takes tiling settings", not armed.nothing_tiled())
end

-- Tiling is drawn from where the floats are: untiled mode hands the layout
-- one box per tile before tiling and asks it to restore that drawing after.
do
    local ws = { id = 1 }
    local ghostty = window("ghostty", "com.mitchellh.ghostty", ws, 0)
    local front = window("front", "google-chrome", ws, 1)
    local back = window("back", "obsidian", ws, 2)
    ghostty.floating, front.floating, back.floating = true, true, true
    ghostty.at, ghostty.size = { x = 334, y = 1553 }, { x = 1181, y = 1214 }
    front.at, front.size = { x = 1837, y = 1554 }, { x = 1360, y = 1200 }
    back.at, back.size = front.at, front.size
    group(front, back)
    local staged
    local hl, control = fake_runtime({ active = ghostty, windows = { ghostty, front, back }, workspace = ws })
    untiled_modes.new(hl, {
        arrange_layout = function(id, rects) staged = { id = id, rects = rects } end,
    }).toggle()

    check("tiling stages a drawing of the floats", staged ~= nil)
    equal("for the toggled workspace", staged and staged.id, 1)
    equal("one box per tile: a tab group is one", staged and #staged.rects, 2)
    local by_key = {}
    for _, rect in ipairs(staged and staged.rects or {}) do by_key[rect.ids[1]] = rect end
    equal("a box carries the window's floating position", by_key.ghostty and by_key.ghostty.x, 334)
    equal("a group's box holds both tabs", by_key.front and #by_key.front.ids, 2)
    equal("the drawing is restored after tiling",
        control.dispatches[#control.dispatches].args, "restore")
end

-- A config reload builds a new controller over windows the old one floated.
do
    local ws = { id = 1 }
    local editor = window("editor", "editor", ws, 0)
    local terminal = window("terminal", "terminal", ws, 1)
    local dialog = window("dialog", "dialog", ws, 2)
    dialog.floating = true
    local windows = { editor, terminal, dialog }
    local state = {}
    local before = fake_runtime({ active = editor, windows = windows, workspace = ws })
    untiled_modes.new(before, { state = state }).toggle()
    check("untiled mode floats the workspace before the reload", editor.floating and terminal.floating)

    local after = fake_runtime({ active = editor, windows = windows, workspace = ws })
    local reloaded = untiled_modes.new(after, { state = state })
    check("a reloaded controller still knows the workspace is untiled", reloaded.is_active(ws))
    check("and switching it off after a reload tiles what it floated", reloaded.toggle())
    check("a reload does not strand mode-floated windows",
        not editor.floating and not terminal.floating)
    check("switching it off tiles every floating window on screen", not dialog.floating)

    local fresh = untiled_modes.new(fake_runtime({ windows = { window("x", "x", ws, 0) }, workspace = ws }))
    check("controllers without shared state start clean", not fresh.is_active(ws))
end

-- Hyprland 0.57 rebuilds the Lua state on reload, so the mode only survives
-- through what it persisted: a reload is modelled as encode -> decode.
do
    local state_store = require("state_store")
    local ws = { id = 1 }
    local editor = window("editor", "editor", ws, 0)
    local windows = { editor }
    local saved
    local persist = function(state) saved = state_store.encode(state) end
    untiled_modes.new(fake_runtime({ active = editor, windows = windows, workspace = ws }),
        { persist = persist }).toggle()
    check("arming the mode persists it", saved ~= nil)

    local hl, control = fake_runtime({ active = editor, windows = windows, workspace = ws })
    local placed = {}
    local reloaded = untiled_modes.new(hl, {
        state = state_store.decode(saved),
        persist = persist,
        place_new = function(w) placed[#placed + 1] = w end,
    })
    check("the mode survives a reload through persisted state", reloaded.is_active(ws))
    local opened = window("opened", "google-chrome", ws, 1)
    windows[#windows + 1] = opened
    control.emit("window.open", opened)
    check("a window opened after the reload floats", opened.floating)
    equal("and is placed", placed[1], opened)

    local again = untiled_modes.new(fake_runtime({ active = editor, windows = windows, workspace = ws }),
        { state = state_store.decode(saved), persist = persist })
    check("ownership of the new window was persisted too", again.toggle() and not opened.floating)
    local junk = untiled_modes.new(fake_runtime({ windows = windows, workspace = ws }),
        { state = { modes = { [1] = { suspended = false }, [2] = 7 }, geometries = 5, pending_tile = "x" } })
    check("a malformed persisted state loads as empty", not junk.is_active(ws))
    local failed_saved
    local hl2, control2 = fake_runtime({ active = editor, windows = windows, workspace = ws })
    local failing = untiled_modes.new(hl2, {
        place_new = function() error("odd monitor") end,
        persist = function(state) failed_saved = state_store.encode(state) end,
    })
    failing.toggle()
    local late = window("late", "terminal", ws, 2)
    windows[#windows + 1] = late
    control2.emit("window.open", late)
    check("a failed placement still floats the window", late.floating)
    check("and its ownership is persisted", failed_saved:find('"late"', 1, true) ~= nil)
    check("switching off persists the mode as off",
        not untiled_modes.new(fake_runtime({ windows = windows, workspace = ws }),
            { state = state_store.decode(saved) }).is_active(ws))
end

-- Workspace untiled status persists across compositor restarts (no instance
-- state file, only the persistent workspace set under $XDG_STATE_HOME).
do
    local state_store = require("state_store")
    local ws1, ws2 = { id = 1 }, { id = 2 }
    local saved_workspaces
    local persist_workspaces = function(workspaces)
        saved_workspaces = state_store.encode(workspaces)
    end

    local editor = window("editor", "editor", ws1, 0)
    local hl1, control1 = fake_runtime({ active = editor, windows = { editor }, workspace = ws1 })
    local before = untiled_modes.new(hl1, { persist_workspaces = persist_workspaces })
    before.toggle()
    check("toggling untiled persists the workspace", saved_workspaces ~= nil)

    -- Closing the workspace (e.g. apps exiting during shutdown) clears the live
    -- mode but must not erase the persisted preference.
    control1.emit("workspace.removed", ws1)
    check("workspace.removed clears live mode", not before.is_active(ws1))

    -- Fresh compositor boot: no per-instance state, empty desktop on ws1.
    local hl2, control2 = fake_runtime({ windows = {}, workspace = ws1 })
    local placed = {}
    local after = untiled_modes.new(hl2, {
        state = nil,
        persisted_workspaces = state_store.decode(saved_workspaces),
        persist_workspaces = persist_workspaces,
        place_new = function(w) placed[#placed + 1] = w end,
    })
    check("workspace 1 is still untiled after restart", after.is_active(ws1))
    check("empty untiled workspace reports nothing tiled", after.nothing_tiled())
    check("other workspaces remain tiled", not after.is_active(ws2))

    local opened = window("fresh", "terminal", ws1, 0)
    control2.emit("window.open", opened)
    check("a window opened after restart floats", opened.floating)
    equal("and is placed", placed[1], opened)

    -- Toggling back to tiled clears the persisted status so the next restart
    -- starts tiled.
    local hl3 = fake_runtime({ active = opened, windows = { opened }, workspace = ws1 })
    local toggled_off = untiled_modes.new(hl3, {
        state = { modes = { [1] = { owned = { fresh = true }, suspended = false } } },
        persisted_workspaces = state_store.decode(saved_workspaces),
        persist_workspaces = persist_workspaces,
    })
    check("toggling off tiles the workspace", toggled_off.toggle() and not opened.floating)
    local next_boot = untiled_modes.new(fake_runtime({ windows = {}, workspace = ws1 }), {
        state = nil,
        persisted_workspaces = state_store.decode(saved_workspaces),
    })
    check("toggling off persists as tiled across restart", not next_boot.is_active(ws1))

    -- Reloading an already-untiled session before any persistent file exists
    -- seeds the persistent file from live state.
    local migrated
    untiled_modes.new(fake_runtime({ windows = {}, workspace = ws1 }), {
        state = { modes = { [1] = { owned = {}, suspended = false } } },
        persisted_workspaces = nil,
        persist_workspaces = function(w) migrated = state_store.encode(w) end,
    })
    check("reload migrates live untiled workspaces when no persistent file exists",
        migrated ~= nil and state_store.decode(migrated)[1] == true)

    -- Malformed persistent data is ignored safely.
    local bad = untiled_modes.new(fake_runtime({ windows = {}, workspace = ws1 }), {
        state = nil,
        persisted_workspaces = { [-1] = true, [0] = true, [1.5] = true, ["1"] = true, [2] = "yes", [3] = true },
    })
    check("only valid positive integer true entries survive sanitization",
        not bad.is_active(ws1) and not bad.is_active(ws2) and bad.is_active(3))

    -- Session restore adopt also persists the workspace across restarts.
    local adopted_saved
    local restorer = untiled_modes.new(fake_runtime({ windows = {}, workspace = ws2 }), {
        persist_workspaces = function(w) adopted_saved = state_store.encode(w) end,
    })
    local restored_win = window("restored", "chrome", ws2, 0)
    check("adopt persists the workspace as untiled",
        restorer.adopt(2, restored_win) and adopted_saved ~= nil and state_store.decode(adopted_saved)[2] == true)
end

do
    local ws = { id = 1 }
    local tiled = window("tiled", "editor", ws, 0)
    local second = window("second", "browser", ws, 1)
    local dialog = window("dialog", "dialog", ws, 2)
    dialog.floating = true
    local windows = { tiled, second, dialog }
    local hl, control = fake_runtime({
        active = tiled,
        windows = windows,
        workspace = ws,
    })
    local placed = {}
    local untiled = untiled_modes.new(hl, {
        place_new = function(w) placed[#placed + 1] = w end,
    })

    check("untiled mode enables on the active workspace", untiled.toggle())
    check("untiled mode records workspace scope", untiled.is_active(ws))
    equal("untiled mode snapshots nary before floating", control.dispatches[1].args, "hold")
    check("untiled mode floats every tiled window", tiled.floating and second.floating)
    check("untiled mode leaves an existing floating window alone", dialog.floating)

    local opened = window("opened", "terminal", ws, 0)
    windows[#windows + 1] = opened
    control.emit("window.open", opened)
    check("windows opened on an untiled workspace also float", opened.floating)
    equal("and are handed over for placement", placed[1], opened)
    local opened_dialog = window("opened-dialog", "dialog", ws, 0)
    opened_dialog.floating = true
    windows[#windows + 1] = opened_dialog
    control.emit("window.open", opened_dialog)
    equal("a window that opens floating keeps its own placement", #placed, 1)
    control.emit("window.open", window("elsewhere", "terminal", { id = 2 }, 0))
    equal("windows on a tiling workspace are not placed", #placed, 1)

    local other = { id = 2 }
    opened.workspace = other
    control.emit("window.move_to_workspace", opened, other)
    check("a mode-owned window retiles when moved elsewhere", not opened.floating)

    local special = { id = -99, name = "special:spotlight" }
    second.workspace = special
    control.emit("window.move_to_workspace", second, special)
    check("parking on a special workspace preserves untiled ownership", second.floating)

    -- This is the user-arranged floating box that must survive the tiled phase.
    tiled.at = { x = 137, y = 241 }
    tiled.size = { x = 913, y = 577 }
    check("untiled mode disables on the same workspace", untiled.toggle())
    check("untiled mode clears workspace scope", not untiled.is_active(ws))
    check("disabling retiles mode-owned windows still on ordinary workspaces",
        not tiled.floating)
    check("disabling defers a parked window until it leaves the special workspace",
        second.floating)
    check("disabling tiles every floating window on the workspace", not dialog.floating)
    equal("disabling asks nary to restore the saved tree",
        control.dispatches[#control.dispatches].args, "restore")

    second.workspace = other
    control.emit("window.move_to_workspace", second, other)
    check("a deferred window retiles when it returns to an ordinary workspace",
        not second.floating)

    check("untiled mode can be enabled again", untiled.toggle())
    local restored_size, restored_position
    for index = #control.dispatches, 1, -1 do
        local dispatch = control.dispatches[index]
        if dispatch.args and dispatch.args.window == tiled then
            if not restored_position and dispatch.kind == "move"
                and dispatch.args.x and dispatch.args.y
            then
                restored_position = dispatch.args
            elseif not restored_size and dispatch.kind == "resize" then
                restored_size = dispatch.args
            end
        end
    end
    restored_size = restored_size or {}
    restored_position = restored_position or {}
    equal("untiled mode restores the moved x position", restored_position.x, 137)
    equal("untiled mode restores the moved y position", restored_position.y, 241)
    equal("untiled mode restores the resized width", restored_size.x, 913)
    equal("untiled mode restores the resized height", restored_size.y, 577)
end

--------------------------------------------------------------------------------
-- Exposé group state machine
--------------------------------------------------------------------------------

equal("wide four-tab tiles use two expose columns",
    exposes.grid_columns(1700, 1440, 4), 2)
equal("narrow four-tab tiles use one expose column",
    exposes.grid_columns(700, 1440, 4), 1)
equal("ultrawide four-tab tiles use four expose columns",
    exposes.grid_columns(3440, 1440, 4), 4)
equal("malformed expose geometry falls back to one column",
    exposes.grid_columns(nil, 0, 10000), 1)

do
    local ws = { id = 1 }
    local chrome = window("chrome", "google-chrome", ws, 0)
    local obsidian = window("obsidian", "obsidian", ws, 1)
    chrome.size = { x = 1700, y = 1440 }
    obsidian.size = chrome.size
    group(chrome, obsidian)
    local dissolved = 0
    local hl, control = fake_runtime({
        active = chrome,
        windows = { obsidian, chrome },
        workspace = ws,
    })
    local expose = exposes.new(hl, {
        dissolve_lone_groups = function() dissolved = dissolved + 1 end,
    })

    check("expose unfolds a tabbed group", expose.toggle())
    check("expose reports active while unfolded", expose.is_active())
    equal("expose asks the layout for the planned grid",
        control.dispatches[1].args, "explode chrome 2")
    equal("expose dissolves the group after planning",
        control.dispatches[2].kind, "group_toggle")
    check("expose captures plain left-click while unfolded",
        control.binding("mouse:272") ~= nil)

    check("expose accepts an explicit selected target",
        expose.select_target(obsidian))
    equal("expose restores the selected grouped tab", control.active(), obsidian)
    equal("expose raises the selected tab index",
        control.dispatches[#control.dispatches - 1].args.index, 2)
    equal("expose focuses the selected tab last",
        control.dispatches[#control.dispatches].kind, "focus")
    equal("expose sweeps one-member groups after folding", dissolved, 1)
    check("expose releases its click binding after folding",
        control.binding("mouse:272") == nil)
    check("expose reports inactive after folding", not expose.is_active())
end

do
    local ws = { id = 1 }
    local chrome = window("floating-chrome", "google-chrome", ws, 0)
    local obsidian = window("floating-obsidian", "obsidian", ws, 1)
    chrome.at = { x = 100, y = 200 }
    chrome.size = { x = 1000, y = 600 }
    chrome.floating = true
    obsidian.at = chrome.at
    obsidian.size = chrome.size
    obsidian.floating = true
    group(chrome, obsidian)
    local hl, control = fake_runtime({
        active = chrome,
        windows = { chrome, obsidian },
        workspace = ws,
    })
    local expose = exposes.new(hl)

    check("expose unfolds a floating tab group", expose.toggle())
    equal("floating expose keeps the first pane in the original column",
        control.dispatches[4].args.x, 100)
    equal("floating expose places the second pane beside it",
        control.dispatches[6].args.x, 600)
    equal("floating expose gives each pane half the group width",
        control.dispatches[3].args.x, 500)

    check("floating expose folds after a selection", expose.select_target(obsidian))
    local restored_size = control.dispatches[#control.dispatches - 2].args
    local restored_position = control.dispatches[#control.dispatches - 1].args
    equal("folding restores the floating group's width", restored_size.x, 1000)
    equal("folding restores the floating group's height", restored_size.y, 600)
    equal("folding restores the floating group's x position", restored_position.x, 100)
    equal("folding restores the floating group's y position", restored_position.y, 200)
end

--------------------------------------------------------------------------------
-- Application switching
--------------------------------------------------------------------------------

do
    local ws = { id = 1 }
    local editor, browser = window("select-editor", "editor", ws, 0), window("select-browser", "browser", ws, 1)
    local dialog = window("select-dialog", "dialog", ws, 2)
    dialog.floating = true
    local windows = { editor, browser, dialog }
    local hl, control = fake_runtime({ active = editor, windows = windows, workspace = ws })
    local untiled = untiled_modes.new(hl)
    local expose = exposes.new(hl, { untiled = untiled })
    untiled.toggle()
    editor.at, editor.size = { x = 200, y = 250 }, { x = 800, y = 500 }
    browser.at, browser.size = { x = 220, y = 270 }, { x = 900, y = 600 }

    check("F1 opens selection for untiled windows without tab groups", expose.toggle())
    check("selection retiles both ordinary windows", not editor.floating and not browser.floating)
    check("selection preserves the workspace's untiled preference", untiled.is_active(ws))
    check("selection leaves a pre-existing floating dialog alone", dialog.floating)
    -- The overview's tiled geometry must not overwrite either floating box.
    editor.at, editor.size = { x = 0, y = 0 }, { x = 500, y = 800 }
    browser.at, browser.size = { x = 500, y = 0 }, { x = 500, y = 800 }
    local opened = window("select-new", "terminal", ws, 3)
    windows[#windows + 1] = opened
    control.emit("window.open", opened)
    check("windows opened during selection remain tiled", not opened.floating)
    check("selecting a pane completes the overview", expose.select_target(browser))
    check("selection returns all ordinary windows to untiled mode", editor.floating and browser.floating and opened.floating)
    equal("selection restores editor floating x", editor.at.x, 200)
    equal("selection restores editor floating width", editor.size.x, 800)
    equal("selection restores browser floating y", browser.at.y, 270)
    equal("selection restores browser floating height", browser.size.y, 600)
    equal("selection focuses the chosen window", control.active(), browser)
    equal("selection places the chosen window in front", control.top(), browser)
    check("selection releases its click capture", control.binding("mouse:272") == nil)

    check("a second F1 selection can open", expose.toggle())
    control.run_timer(120)
    control.set_active(editor)
    control.emit("window.active", editor)
    check("an old selection timer cannot arm a new overview", expose.is_active())
    control.run_timer(120)
    control.emit("window.active", editor)
    check("keyboard focus also completes untiled selection", not expose.is_active() and editor.floating)
    equal("keyboard selection raises its chosen window", control.top(), editor)
    check("repeated F1 still opens selection", expose.toggle())
    check("F1 again cancels selection and restores untiled mode", expose.toggle() and editor.floating)

    untiled.toggle()
    check("Cmd-F1 still turns the workspace's untiled mode off", not untiled.is_active(ws) and not editor.floating)
end

-- A fullscreen window (Super+F) steps down for the overview, and returns to
-- fullscreen unless another window is chosen.
do
    local ws = { id = 1 }
    local video = window("full-video", "mpv", ws, 0)
    local editor = window("full-editor", "editor", ws, 1)
    local windows = { video, editor }
    local hl, control = fake_runtime({ active = video, windows = windows, workspace = ws })
    local expose = exposes.new(hl)

    video.fullscreen = 2
    check("F1 opens over a fullscreen window", expose.toggle())
    equal("the overview uncovers the workspace", video.fullscreen, 0)
    check("F1 again closes it", expose.toggle())
    equal("cancelling restores fullscreen", video.fullscreen, 2)

    expose.toggle()
    expose.select_target(video)
    equal("choosing the fullscreen window restores fullscreen", video.fullscreen, 2)

    expose.toggle()
    expose.select_target(editor)
    equal("choosing another window leaves fullscreen", video.fullscreen, 0)
    equal("choosing another window focuses it", control.active(), editor)

    video.fullscreen = 1
    expose.toggle()
    expose.toggle()
    equal("a maximized window comes back maximized", video.fullscreen, 1)

    expose.toggle()
    video.mapped = false
    expose.toggle()
    equal("a window closed during the overview is not made fullscreen", video.fullscreen, 0)

    video.mapped, video.fullscreen = true, 2
    windows[2] = nil
    check("F1 does nothing when the fullscreen window is alone", not expose.toggle())
    equal("and leaves it fullscreen", video.fullscreen, 2)
end

-- With a spreader wired in, F1 on an untiled workspace spreads its floats
-- (Mission Control) instead of tiling them.
do
    local ws = { id = 1 }
    local editor = window("spread-editor", "editor", ws, 0)
    local browser = window("spread-browser", "browser", ws, 1)
    local hl, control = fake_runtime({ active = editor, windows = { editor, browser }, workspace = ws })
    local untiled = untiled_modes.new(hl)
    untiled.toggle()
    local spreads, unspreads = 0, 0
    local expose = exposes.new(hl, {
        untiled = untiled,
        spread = function()
            spreads = spreads + 1
            return function() unspreads = unspreads + 1 end
        end,
    })
    check("F1 on an untiled workspace opens a spread", expose.toggle())
    equal("the spread runs once", spreads, 1)
    check("spreading keeps the windows floating", editor.floating and browser.floating)
    check("spreading keeps untiled mode on", untiled.is_active(ws))
    control.run_timer(120)
    check("selecting a spread window completes the overview", expose.select_target(browser))
    equal("selection puts the spread windows back", unspreads, 1)
    equal("selection focuses the chosen window", control.active(), browser)
    equal("selection raises the chosen window", control.top(), browser)

    local tiled_ws = { id = 3 }
    local lone = window("spread-tiled", "editor", tiled_ws, 0)
    local hl2 = fake_runtime({ active = lone, windows = { lone }, workspace = tiled_ws })
    local tiled_expose = exposes.new(hl2, { untiled = untiled_modes.new(hl2), spread = function()
        spreads = spreads + 1
        return function() end
    end })
    check("F1 on a tiled workspace with nothing tabbed does nothing", not tiled_expose.toggle())
    equal("and never spreads", spreads, 1)

    local empty = exposes.new(hl, { untiled = untiled, spread = function() return nil end })
    check("an untiled workspace with nothing to spread opens nothing", not empty.toggle())
end

-- Cmd+H hides the focused window to special:app-hidden-<ws>; Mission Control
-- (F1) temporarily reveals hidden windows and sends unclicked ones back to
-- hiding (restoring their pre-spread floating boxes first).
do
    local ws = { id = 1, name = "1" }
    local editor = window("hide-editor", "editor", ws, 0)
    local browser = window("hide-browser", "browser", ws, 1)
    local notes = window("hide-notes", "obsidian", ws, 2)
    local spec = { active = browser, windows = { editor, browser, notes }, workspace = ws }
    local hl, control = fake_runtime(spec)
    local untiled = untiled_modes.new(hl)
    local actions = window_actions.new(hl)
    local switcher = app_switcher.new(hl, actions)
    local mc = require("mission_control").new(hl, {
        work_area = function() return { x = 0, y = 0, w = 1920, h = 1080 } end,
    })
    local expose = exposes.new(hl, {
        untiled = untiled,
        spread = mc.spread,
        hidden_workspace = app_switcher.hidden_workspace,
    })

    untiled.toggle()
    -- The floating boxes the user has arranged since.
    editor.at, editor.size = { x = 100, y = 100 }, { x = 700, y = 500 }
    browser.at, browser.size = { x = 300, y = 200 }, { x = 800, y = 600 }
    notes.at, notes.size = { x = 400, y = 150 }, { x = 600, y = 500 }
    control.set_active(browser)

    check("hide_active hides the focused window", switcher.hide_active())
    equal("hidden window moves to this workspace's hidden special",
        browser.workspace.name, "special:app-hidden-1")
    check("hiding does not show the special workspace", not control.special_shown())

    -- Hidden window appears in F1 Mission Control; clicking another window
    -- restores its pre-spread box and sends it back to hiding.
    control.set_active(editor)
    check("F1 opens Mission Control with the hidden window revealed", expose.toggle())
    equal("Mission Control brings the hidden window onto the active workspace",
        browser.workspace.id, 1)
    check("Mission Control spreads the revealed hidden window",
        browser.size.x ~= 800 or browser.size.y ~= 600)

    local click = control.binding("mouse:272")
    spec.cursor = { x = editor.at.x + 10, y = editor.at.y + 10 }
    click()
    check("clicking another window finishes Mission Control", not expose.is_active())
    equal("unclicked hidden window returns to hiding",
        browser.workspace.name, "special:app-hidden-1")
    equal("unclicked hidden window restores its pre-spread width before hiding",
        browser.size.x, 800)
    equal("unclicked hidden window restores its pre-spread x before hiding",
        browser.at.x, 300)
    equal("the clicked visible window gets focus", control.active(), editor)

    -- Clicking empty desktop cancels Mission Control and returns hidden windows.
    check("F1 reveals the hidden window again", expose.toggle())
    equal("hidden window is back on workspace 1 during spread", browser.workspace.id, 1)
    click = control.binding("mouse:272")
    spec.cursor = { x = 1919, y = 1079 }
    click()
    check("clicking empty desktop cancels Mission Control", not expose.is_active())
    equal("cancelling by background click sends hidden window back to hiding",
        browser.workspace.name, "special:app-hidden-1")

    -- Pressing F1 again cancels Mission Control and sends hidden windows back.
    check("F1 reveals the hidden window a third time", expose.toggle())
    check("pressing F1 again cancels Mission Control", expose.toggle())
    equal("cancelling with F1 sends hidden window back to hiding",
        browser.workspace.name, "special:app-hidden-1")

    -- Hide a second window; clicking only one of the two keeps it visible and
    -- sends the other back to hiding.
    control.set_active(notes)
    check("hide_active hides a second window", switcher.hide_active())
    equal("second hidden window moves to special:app-hidden-1",
        notes.workspace.name, "special:app-hidden-1")
    control.set_active(editor)
    check("F1 reveals both hidden windows", expose.toggle())
    check("both hidden windows are on workspace 1 during spread",
        browser.workspace.id == 1 and notes.workspace.id == 1)
    click = control.binding("mouse:272")
    spec.cursor = { x = browser.at.x + 10, y = browser.at.y + 10 }
    click()
    check("clicking a hidden window finishes Mission Control", not expose.is_active())
    equal("the clicked hidden window stays on workspace 1", browser.workspace.id, 1)
    equal("the clicked hidden window restores its original width", browser.size.x, 800)
    equal("the clicked hidden window gets focus", control.active(), browser)
    equal("the clicked hidden window is raised to top", control.top(), browser)
    equal("the unclicked hidden window goes back to hiding",
        notes.workspace.name, "special:app-hidden-1")
end

-- Edge cases: cancelling F1 when all windows were hidden; hiding on a tiled
-- workspace; refusing to hide scratchpad/pinned windows; untabbing on hide.
do
    local ws = { id = 2, name = "2" }
    local solo = window("solo-hidden", "chrome", ws, 0)
    solo.at, solo.size = { x = 200, y = 200 }, { x = 900, y = 600 }
    local hl, control = fake_runtime({ active = solo, windows = { solo }, workspace = ws })
    local untiled = untiled_modes.new(hl)
    local switcher = app_switcher.new(hl, window_actions.new(hl))
    local mc = require("mission_control").new(hl, {
        work_area = function() return { x = 0, y = 0, w = 1920, h = 1080 } end,
    })
    local expose = exposes.new(hl, {
        untiled = untiled,
        spread = mc.spread,
        hidden_workspace = app_switcher.hidden_workspace,
    })
    untiled.toggle()
    check("sole window hides cleanly", switcher.hide_active())
    check("F1 opens even when the only window on the workspace is hidden", expose.toggle())
    control.set_active(solo)
    check("F1 again cancels and does not unhide the sole window", expose.toggle())
    equal("sole window goes back to hiding on cancel",
        solo.workspace.name, "special:app-hidden-2")
end

do
    local ws = { id = 3, name = "3" }
    local tiled_a = window("tiled-a", "terminal", ws, 0)
    local tiled_b = window("tiled-b", "chrome", ws, 1)
    local pad = window("pad", "ghostty", { name = "special:ghostty-drop" }, 2)
    local pip = window("pip", "firefox", ws, 3)
    pip.pinned = true
    local hl, control = fake_runtime({
        active = tiled_b,
        windows = { tiled_a, tiled_b, pad, pip },
        workspace = ws,
    })
    local switcher = app_switcher.new(hl, window_actions.new(hl))
    local expose = exposes.new(hl, {
        hidden_workspace = app_switcher.hidden_workspace,
    })

    check("hide_active works on a tiled window", switcher.hide_active())
    equal("tiled window moves to special:app-hidden-3",
        tiled_b.workspace.name, "special:app-hidden-3")

    control.set_active(pad)
    check("hide_active refuses to hide a window on a special workspace", not switcher.hide_active())
    equal("scratchpad stays on its own special workspace",
        pad.workspace.name, "special:ghostty-drop")

    control.set_active(pip)
    check("hide_active refuses to hide a pinned window", not switcher.hide_active())
    equal("pinned window stays on workspace 3", pip.workspace.id, 3)

    control.set_active(tiled_a)
    check("F1 opens on a tiled workspace when a hidden window exists", expose.toggle())
    equal("F1 brings hidden tiled window back to workspace 3", tiled_b.workspace.id, 3)
    check("selecting the visible tiled window finishes expose", expose.select_target(tiled_a))
    equal("unselected hidden tiled window goes back to hiding",
        tiled_b.workspace.name, "special:app-hidden-3")

    check("F1 opens again for the hidden tiled window", expose.toggle())
    check("selecting the hidden tiled window keeps it visible", expose.select_target(tiled_b))
    equal("chosen tiled window stays on workspace 3", tiled_b.workspace.id, 3)
    equal("chosen tiled window gets focus", control.active(), tiled_b)
end

do
    local ws = { id = 4, name = "4" }
    local tab_a = window("tab-a", "terminal", ws, 0)
    local tab_b = window("tab-b", "chrome", ws, 1)
    group(tab_a, tab_b)
    local dissolved = 0
    local hl = fake_runtime({ active = tab_a, windows = { tab_a, tab_b }, workspace = ws })
    local switcher = app_switcher.new(hl, window_actions.new(hl), {
        dissolve_lone_groups = function() dissolved = dissolved + 1 end,
    })

    check("hide_active hides a tabbed window", switcher.hide_active())
    equal("tabbed window leaves its group and moves to special:app-hidden-4",
        tab_a.workspace.name, "special:app-hidden-4")
    equal("sibling tab stays behind on workspace 4", tab_b.workspace.id, 4)
    equal("lone group dissolution runs after hiding a tab", dissolved, 1)
end

do
    local ws = { id = 1 }
    local editor = window("removed-selection", "editor", ws, 0)
    local hl, control = fake_runtime({ active = editor, windows = { editor }, workspace = ws })
    local untiled = untiled_modes.new(hl)
    untiled.toggle()
    local resume = untiled.begin_selection()
    check("a lone untiled window supports selection", resume ~= nil and not editor.floating)
    control.emit("workspace.removed", ws)
    check("closing the workspace invalidates selection resumption", not resume())
    check("selection cannot recreate a removed mode", not untiled.is_active(ws))
end

do
    local ws, other = { id = 1 }, { id = 2 }
    local editor = window("moved-selection", "editor", ws, 0)
    local neighbour = window("selection-neighbour", "editor", other, 1)
    local hl, control = fake_runtime({ active = editor, windows = { editor, neighbour }, workspace = ws })
    local photographed
    local untiled = untiled_modes.new(hl, { hold_layout = function(id) photographed = id end })
    untiled.toggle()
    local resume = untiled.begin_selection()
    control.set_active_monitor({ id = 2, active_workspace = other })
    local before = #control.dispatches
    check("selection can resume its source after monitor focus changes", resume())
    check("resumption floats only its own workspace", editor.floating and not neighbour.floating)
    equal("resumption photographs its source workspace", photographed, ws.id)
    local photographed_other = false
    for i = before + 1, #control.dispatches do
        if control.dispatches[i].kind == "layout" and control.dispatches[i].args == "hold" then photographed_other = true end
    end
    check("resumption cannot snapshot another monitor's layout", not photographed_other)
    check("selection resumption is spent only once", not resume())
end

do
    local ws1, ws2 = { id = 1 }, { id = 2 }
    local chrome = window("chrome", "google-chrome", ws1, 2)
    local obsidian = window("obsidian", "obsidian", ws1, 1)
    group(chrome, obsidian)
    local other_chrome = window("other", "google-chrome", ws2, 0)
    local hl, control = fake_runtime({
        active = chrome,
        windows = { other_chrome, obsidian, chrome },
        workspace = ws1,
    })
    local actions = window_actions.new(hl)
    local switcher = app_switcher.new(hl, actions)
    local toggle = switcher.toggle({
        name = "chrome",
        classes = { ["google-chrome"] = true },
        launch = "chrome",
        new_window = "chrome --new-window",
    })

    toggle()
    equal("focused app shortcut goes back within its own group",
        control.active(), obsidian)
    equal("focused app shortcut does not launch", #control.executions, 0)

    control.set_active(obsidian)
    toggle()
    equal("unfocused app shortcut selects workspace target", control.active(), chrome)

    control.set_active(obsidian)
    chrome.workspace = ws2
    toggle()
    equal("running app elsewhere launches a new window",
        control.executions[1].cmd, "chrome --new-window")
    equal("new app window is assigned to the visible workspace",
        control.executions[1].options.workspace, "1")

    local launched = window("launched", "google-chrome", ws2, 0)
    control.emit("window.open", launched)
    check("managed launch marker is visible to terminal grouping",
        switcher.consume_managed_launch(launched))
    check("malformed launched windows have no managed marker",
        not switcher.consume_managed_launch({}))
    control.run_timer(60)
    equal("launched window is moved to the requested workspace",
        launched.workspace.id, 1)
    equal("launched window receives focus", control.active(), launched)
end

-- Chrome exposes a capitalized X11 WM_CLASS under XWayland, despite using the
-- lower-case Wayland app ID. Both backends must satisfy the same F6 contract.
do
    local ws = { id = 1 }
    local terminal = window("terminal", "com.mitchellh.ghostty", ws, 0)
    local chrome = window("chrome", "Google-chrome", ws, 1)
    group(terminal, chrome)
    local hl, control = fake_runtime({
        active = terminal,
        windows = { terminal, chrome },
        workspace = ws,
    })
    local toggle = app_switcher.new(hl, window_actions.new(hl)).toggle({
        name = "chrome",
        classes = { ["google-chrome"] = true },
        launch = "google-chrome-stable",
        new_window = "google-chrome-stable --new-window",
    })

    toggle()
    equal("F6 focuses an existing XWayland Chrome window", control.active(), chrome)
    equal("F6 does not launch when XWayland Chrome exists locally",
        #control.executions, 0)

    toggle()
    equal("F6 toggles back from XWayland Chrome", control.active(), terminal)
    equal("F6 toggle-back does not launch another Chrome window",
        #control.executions, 0)
end

-- Exercise the actual F4 definition: Obsidian's Wayland app ID differs from
-- its legacy WM_CLASS. Either backend, including a mixed set, must cycle
-- existing vaults instead of executing the launcher and opening the picker.
do
    local config = assert(io.open((arg[0]:match("^(.*)/") or ".") .. "/hyprland.lua.tmpl"))
    local binding = assert(config:read("*a"):match('hl%.bind(%("F4".-%b()%))'))
    config:close()

    for _, classes in ipairs({
        { "obsidian", "obsidian" },
        { "md.obsidian.Obsidian", "md.obsidian.Obsidian" },
        { "obsidian", "md.obsidian.Obsidian" },
    }) do
        local ws = { id = 1 }
        local terminal = window("terminal", "com.mitchellh.ghostty", ws, 0)
        local personal = window("personal", classes[1], ws, 1)
        local technical = window("technical", classes[2], ws, 2)
        group(terminal, personal, technical)
        local hl, control = fake_runtime({
            active = terminal,
            windows = { terminal, personal, technical },
            workspace = ws,
        })
        local toggle
        assert(load("hl.bind" .. binding, "F4 binding", "t", {
            hl = { bind = function(_, callback) toggle = callback end },
            app_switcher = app_switcher.new(hl, window_actions.new(hl)),
        }))()

        local label = table.concat(classes, "/")
        toggle()
        equal("F4 selects an existing vault: " .. label, control.active(), personal)
        personal.focus_history_id, terminal.focus_history_id = 0, 1
        toggle()
        equal("F4 cycles to the other vault: " .. label, control.active(), technical)
        technical.focus_history_id, personal.focus_history_id = 0, 1
        terminal.focus_history_id = 2
        toggle()
        equal("F4 returns after cycling vaults: " .. label, control.active(), terminal)
        equal("F4 never launches a picker for existing vaults: " .. label,
            #control.executions, 0)
    end
end

-- The reported sequence: from the terminal, obsidian's key and back, then
-- chrome's key and back. Each "and back" has to land on the terminal.
do
    local ws = { id = 1 }
    local terminal = window("terminal", "org.wezfurlong.wezterm", ws, 0)
    local chrome = window("chrome", "google-chrome", ws, 1)
    local obsidian = window("obsidian", "obsidian", ws, 2)
    local tabs = group(terminal, chrome, obsidian)
    local windows = { terminal, chrome, obsidian }
    local hl, control = fake_runtime({
        active = terminal,
        windows = windows,
        workspace = ws,
    })
    -- The fake runtime tracks which tab is shown, not focus recency, so keep
    -- Hyprland's ordering in step with the focus the switcher asks for.
    local function focus(window)
        control.set_active(window)
        local rank = 1
        for _, candidate in ipairs(windows) do
            if window_model.same(candidate, window) then
                candidate.focus_history_id = 0
            else
                candidate.focus_history_id = rank
                rank = rank + 1
            end
        end
    end

    local switcher = app_switcher.new(hl, window_actions.new(hl))
    local to_obsidian = switcher.toggle({
        name = "obsidian",
        classes = { obsidian = true },
        launch = "obsidian",
    })
    local to_chrome = switcher.toggle({
        name = "chrome",
        classes = { ["google-chrome"] = true },
        launch = "chrome",
    })

    to_obsidian()
    equal("notes key focuses notes", control.active(), obsidian)
    focus(obsidian)

    to_obsidian()
    equal("notes key again returns to the terminal", control.active(), terminal)
    focus(terminal)

    to_chrome()
    equal("browser key focuses the browser", control.active(), chrome)
    focus(chrome)

    to_chrome()
    equal("browser key again returns to the terminal, not the notes tab",
        control.active(), terminal)
    equal("toggling back never launches anything", #control.executions, 0)
    equal("the group's shown tab tracks the toggles", tabs.current, terminal)
end

do
    local target, running = app_switcher.select(nil, { app = true }, 1)
    equal("empty window lists have no app target", target, nil)
    check("empty window lists report the app stopped", not running)

    local unmapped = {
        class = "app",
        mapped = false,
        workspace = { id = 1 },
    }
    target, running = app_switcher.select({ unmapped }, { app = true }, 1)
    equal("unmapped apps are not selectable", target, nil)
    check("unmapped apps do not count as running", not running)
end

do
    local ws = { id = 1 }
    local chrome = window("chrome", "google-chrome", ws, 0)
    local hl, control = fake_runtime({
        active = chrome,
        windows = { chrome },
        workspace = ws,
    })
    local toggle = app_switcher.new(
        hl,
        window_actions.new(hl)
    ).toggle({
        name = "chrome",
        classes = { ["google-chrome"] = true },
        launch = "chrome",
        cycle_windows = true,
    })

    toggle()
    equal("focused ungrouped apps remain focused", control.active(), chrome)
    equal("focused ungrouped apps do not dispatch", #control.dispatches, 0)
    equal("focused ungrouped apps do not launch", #control.executions, 0)
end

-- F4/F6/F7 keep the window that preceded the focused app as the return target,
-- but visit every other window of that app on the current workspace first.
do
    local ws, other_ws = { id = 1 }, { id = 2 }
    local w0 = window("terminal", "terminal", ws, 1)
    local chrome1 = window("chrome-1", "google-chrome", ws, 0)
    local chrome2 = window("chrome-2", "google-chrome", ws, 2)
    local chrome3 = window("chrome-3", "google-chrome", ws, 3)
    local remote = window("remote", "google-chrome", other_ws, 4)
    local tabs = group(w0, chrome1, chrome2, chrome3)
    tabs.current, tabs.current_index = chrome1, 2

    local hl, control = fake_runtime({
        active = chrome1,
        windows = { remote, chrome3, w0, chrome1, chrome2 },
        workspace = ws,
    })
    local toggle = app_switcher.new(hl, window_actions.new(hl)).toggle({
        name = "chrome",
        classes = { ["google-chrome"] = true },
        launch = "chrome",
        cycle_windows = true,
    })

    toggle()
    equal("focused app visits its next local window before w0",
        control.active(), chrome2)
    chrome2.focus_history_id, chrome1.focus_history_id = 0, 1
    w0.focus_history_id, chrome3.focus_history_id = 2, 3

    toggle()
    equal("focused app visits every local app window", control.active(), chrome3)
    chrome3.focus_history_id, chrome2.focus_history_id = 0, 1
    chrome1.focus_history_id, w0.focus_history_id = 2, 3

    toggle()
    equal("focused app returns to w0 only after the local app windows",
        control.active(), w0)
    equal("focused app cycle ignores windows on other workspaces",
        control.active() == remote, false)
end

do
    local ws = { id = 1 }
    local chrome = window("chrome", "google-chrome", ws, 0)
    local terminal = window("terminal", "terminal", ws, 1)
    local selected
    local hl, control = fake_runtime({
        active = terminal,
        windows = { chrome, terminal },
        workspace = ws,
    })
    local switcher = app_switcher.new(hl, window_actions.new(hl), {
        select_target = function(target)
            selected = target
            return true
        end,
    })

    switcher.toggle({
        name = "chrome",
        classes = { ["google-chrome"] = true },
        launch = "chrome",
    })()
    equal("expose owns app selection when active", selected, chrome)
    equal("app switcher does not race expose focus", control.active(), terminal)
end

--------------------------------------------------------------------------------
-- Spotlight state machine
--------------------------------------------------------------------------------

do
    local size = spotlights.centred_size({
        width = 3440,
        height = 1440,
        scale = 2,
    })
    equal("spotlight width accounts for monitor scale", size[1], 860)
    equal("spotlight height accounts for monitor scale", size[2], 576)
    equal("spotlight rejects incomplete monitor geometry",
        spotlights.centred_size({ width = 100 }), nil)
end

do
    local ws = { id = 1, name = "1" }
    local terminal = window("terminal", "terminal", ws, 0)
    terminal.floating = false
    local hl, control = fake_runtime({
        active = terminal,
        windows = { terminal },
        workspace = ws,
    })
    local spotlight = spotlights.new(hl, window_actions.new(hl))

    check("spotlight shows the active tiled window", spotlight.toggle())
    check("spotlight records active state", spotlight.is_active())
    equal("spotlight snapshots tiled layout before floating",
        control.dispatches[1].args, "hold")
    check("spotlight floats a tiled window", terminal.floating)
    check("spotlight opens its special workspace", control.special_shown())
    equal("spotlight moves the window to its special workspace",
        terminal.workspace.name, "special:spotlight")

    check("spotlight toggles the held window home", spotlight.toggle())
    check("spotlight clears active state", not spotlight.is_active())
    check("spotlight retiles a window it floated", not terminal.floating)
    equal("spotlight restores the original workspace", terminal.workspace.id, 1)
    equal("spotlight restores focus to the held window", control.active(), terminal)

    local saw_restore = false
    for _, dispatch in ipairs(control.dispatches) do
        if dispatch.kind == "layout" and dispatch.args == "restore" then
            saw_restore = true
        end
    end
    check("spotlight restores the nary layout snapshot", saw_restore)
end

do
    local ws = { id = 1, name = "1" }
    local image = window("image", "imv", ws, 0)
    image.floating = true
    image.at = { x = 20, y = 30 }
    image.size = { x = 640, y = 480 }
    local hl, control = fake_runtime({
        active = image,
        windows = { image },
        workspace = ws,
    })
    local spotlight = spotlights.new(hl, window_actions.new(hl))

    control.emit("window.open", image)
    check("configured image class spotlights on open", spotlight.is_active())
    check("an auto-spotlit image is shown", control.special_shown())
    spotlight.hide()
    -- imv is floated by window rules before spotlight sees it; hiding must tile
    -- it rather than restore that rule-made float (tile_on_hide).
    check("an auto-spotlit image re-tiles when hidden", not image.floating)
    equal("an auto-spotlit image returns home", image.workspace.id, 1)
end

do
    local ws = { id = 1, name = "1" }
    local editor = window("editor", "editor", ws, 0)
    editor.floating = true
    editor.at = { x = 20, y = 30 }
    editor.size = { x = 640, y = 480 }
    local hl, control = fake_runtime({
        active = editor,
        windows = { editor },
        workspace = ws,
    })
    local spotlight = spotlights.new(hl, window_actions.new(hl))

    check("spotlight shows an active floating window", spotlight.toggle())
    check("spotlight opens its special workspace for a float", control.special_shown())
    check("spotlight toggles a float home", spotlight.toggle())
    check("pre-floated windows remain floating after spotlight", editor.floating)
    check("spotlight closes its special workspace on hide", not control.special_shown())

    local restored_size, restored_position
    for _, dispatch in ipairs(control.dispatches) do
        if dispatch.kind == "resize"
            and dispatch.args.x == 640 and dispatch.args.y == 480
        then
            restored_size = true
        elseif dispatch.kind == "move"
            and dispatch.args.x == 20 and dispatch.args.y == 30
        then
            restored_position = true
        end
    end
    check("spotlight restores floating window size", restored_size)
    check("spotlight restores floating window position", restored_position)
end

--------------------------------------------------------------------------------
-- Focus dim (Super+D)
--------------------------------------------------------------------------------

do
    local function dim_state(control)
        local configs = control.configs
        local last = configs[#configs]
        return last and last.decoration and last.decoration.dim_inactive
    end

    local ws = { id = 1, name = "1" }
    local editor = window("editor", "editor", ws, 0)
    local browser = window("browser", "browser", ws, 1)
    local hl, control = fake_runtime({
        active = editor,
        windows = { editor, browser },
        workspace = ws,
    })
    local focus_dim = focus_dims.new(hl)

    check("focus dim turns on for the active window", focus_dim.toggle())
    equal("focus dim enables dim_inactive", dim_state(control), true)
    check("focus dim records active state", focus_dim.is_active())

    control.emit("window.active")
    check("focus dim survives a re-focus of the same window", focus_dim.is_active())

    control.set_active(browser)
    control.emit("window.active")
    check("focus dim ends when another window takes focus", not focus_dim.is_active())
    equal("focus dim disables dim_inactive on focus loss", dim_state(control), false)

    control.set_active(editor)
    control.emit("window.active")
    check("refocusing the old window does not resume focus dim", not focus_dim.is_active())

    check("focus dim can start again", focus_dim.toggle())
    check("toggling again ends focus dim", focus_dim.toggle())
    equal("toggling off disables dim_inactive", dim_state(control), false)
    check("toggling on with an inactive mode does nothing to stop",
        not focus_dim.stop())

    focus_dim.toggle()
    control.set_active(nil)
    control.emit("window.active")
    check("focus dim ends when focus goes to an empty workspace",
        not focus_dim.is_active())

    control.set_active(editor)
    focus_dim.toggle()
    control.emit("window.close", browser)
    check("closing another window keeps focus dim", focus_dim.is_active())
    control.emit("window.close", editor)
    check("closing the focused window ends focus dim", not focus_dim.is_active())
    equal("closing the focused window disables dim_inactive", dim_state(control), false)
end

do
    local hl = fake_runtime({ windows = {} })
    local focus_dim = focus_dims.new(hl)
    check("focus dim refuses without an active window", not focus_dim.toggle())
    check("focus dim stays off without an active window", not focus_dim.is_active())
end

--------------------------------------------------------------------------------
-- Terminal-launched GUI grouping
--------------------------------------------------------------------------------

do
    local ws = { id = 1 }
    local terminal = window("terminal", "com.mitchellh.ghostty", ws, 0)
    terminal.pid = 10
    local app = window("app", "custom-app", ws, 1)
    app.pid = 30
    local parents = { [30] = 20, [20] = 10, [10] = 1 }
    local hl, control = fake_runtime({
        active = terminal,
        windows = { terminal, app },
        workspace = ws,
    })

    terminal_groups.new(hl, {
        direction_towards = function() return "left" end,
        parent_pid = function(pid) return parents[pid] end,
    })
    control.emit("window.open", app)
    check("terminal child grouping is deferred", control.run_timer(80))
    equal("terminal child moves into its source group",
        control.dispatches[#control.dispatches].args.into_or_create_group,
        "left")
    equal("terminal child grouping targets the opened window",
        control.dispatches[#control.dispatches].args.window, app)
end

do
    local ws = { id = 1 }
    local terminal = window("terminal", "org.wezfurlong.wezterm", ws, 0)
    terminal.pid = 10
    local chrome = window("chrome", "google-chrome", ws, 1)
    chrome.pid = 99
    local managed = true
    local hl, control = fake_runtime({
        active = terminal,
        windows = { terminal, chrome },
        workspace = ws,
    })

    terminal_groups.new(hl, {
        consume_managed_launch = function()
            local value = managed
            managed = false
            return value
        end,
        direction_towards = function() return "right" end,
        parent_pid = function() return nil end,
    })
    control.emit("window.open", chrome)
    check("known single-instance apps use recent-terminal fallback",
        control.run_timer(80))
    equal("managed app launches are not grouped with terminals",
        #control.dispatches, 0)
end

do
    local ws = { id = 1 }
    local terminal = window("terminal", "org.wezfurlong.wezterm", ws, 0)
    local unrelated = window("unrelated", "unrelated-app", ws, 1)
    local hl, control = fake_runtime({
        active = terminal,
        windows = { terminal, unrelated },
        workspace = ws,
    })

    terminal_groups.new(hl, {
        direction_towards = function() return "right" end,
        parent_pid = function() return nil end,
    })
    control.emit("window.open", unrelated)
    check("unrelated windows do not use terminal focus fallback",
        not control.run_timer(80))
    equal("unrelated windows are never grouped", #control.dispatches, 0)
end

do
    local ws = { id = 1 }
    local terminal = window("dropdown", "com.mitchellh.ghostty", ws, 0)
    terminal.pid = 10
    local app = window("app", "custom-app", ws, 1)
    app.pid = 30
    local parents = { [30] = 10, [10] = 1 }
    local hl, control = fake_runtime({
        active = terminal,
        windows = { terminal, app },
        workspace = ws,
    })

    terminal_groups.new(hl, {
        exclude_source = function(source) return source == terminal end,
        direction_towards = function() return "left" end,
        parent_pid = function(pid) return parents[pid] end,
    })
    control.emit("window.open", app)
    check("excluded terminal sources do not schedule grouping",
        not control.run_timer(80))
    equal("excluded terminal sources never group their child",
        #control.dispatches, 0)
end

do
    local ws = { id = 1 }
    local terminal = window("terminal", "org.wezfurlong.wezterm", ws, 0)
    terminal.pid = 10
    local chrome = window("chrome", "google-chrome", ws, 1)
    chrome.pid = 99
    local hl, control = fake_runtime({
        active = terminal,
        windows = { terminal, chrome },
        workspace = ws,
    })

    terminal_groups.new(hl, {
        suppress = function() return true end,
        direction_towards = function() return "right" end,
        parent_pid = function() return nil end,
    })
    control.emit("window.open", chrome)
    check("suppressed windows do not schedule grouping",
        not control.run_timer(80))
    equal("suppressed windows are never grouped", #control.dispatches, 0)
end

--------------------------------------------------------------------------------
-- Scratchpad/group interaction
--------------------------------------------------------------------------------

do
    local ws = { id = 1, name = "1" }
    local special = { name = "special:ghostty-drop" }
    local chrome = window("chrome", "google-chrome", ws)
    local obsidian = window("obsidian", "obsidian", ws)
    local tabs = group(chrome, obsidian)
    local pad = window("pad", "com.mitchellh.ghostty", special)

    local hl, control = fake_runtime({
        active = chrome,
        fallback_on_hide = obsidian,
        special_workspace = special,
        windows = { obsidian, chrome, pad },
        workspace = ws,
    })
    local scratchpad = scratchpads.new(hl, window_actions.new(hl))
    scratchpad.define("ghostty-drop", {
        class = "com.mitchellh.ghostty",
        cmd = "ghostty",
        w = 1600,
        h = 1000,
        isolate = true,
    })

    check("declared special-workspace windows are scratchpads",
        scratchpad.is_scratchpad(pad))
    check("ordinary windows are not scratchpads",
        not scratchpad.is_scratchpad(chrome))

    scratchpad.toggle("ghostty-drop")
    equal("showing a scratchpad focuses it", control.active(), pad)
    check("showing a scratchpad opens its special workspace",
        control.special_shown())

    scratchpad.toggle("ghostty-drop")
    equal("dismissal restores the exact prior window", control.active(), chrome)
    equal("dismissal restores the exact prior group tab", tabs.current, chrome)
    check("dismissal closes the special workspace",
        not control.special_shown())

    scratchpad.toggle("ghostty-drop")
    control.emit("window.active")
    control.set_active(obsidian)
    control.emit("window.active")
    equal("clicking another tab while open preserves that selection",
        control.active(), obsidian)
    equal("autohide keeps the user-selected group tab", tabs.current, obsidian)

    -- Last: following a child out of the shown pad closes the pad, as Hyprland
    -- does for any followed move out of a shown special workspace.
    scratchpad.toggle("ghostty-drop")
    local child = window("pad-child", "custom-app", special)
    control.emit("window.open", child)
    equal("isolated scratchpads redirect foreign windows to their host",
        child.workspace.id, ws.id)
    check("redirected scratchpad children follow onto the host workspace",
        control.active() == child)
    equal("redirected scratchpad children are not grouped",
        control.dispatches[#control.dispatches].args.into_or_create_group, nil)
    check("following a redirected child closes the drop-down",
        not control.special_shown())
end

-- A click on bare wallpaper moves no focus, so the focus-driven autohide never
-- fires. A pad that opts in is dismissed by the click itself; a click inside it
-- keeps it up.
do
    local ws = { id = 1, name = "1" }
    local special = { name = "special:ghostty-drop" }
    local chrome = window("chrome", "google-chrome", ws)
    local pad = window("pad", "com.mitchellh.ghostty", special)
    local spec = {
        active = chrome,
        special_workspace = special,
        windows = { chrome, pad },
        workspace = ws,
    }
    local hl, control = fake_runtime(spec)
    local scratchpad = scratchpads.new(hl, window_actions.new(hl))
    scratchpad.define("ghostty-drop", {
        class = "com.mitchellh.ghostty",
        cmd = "ghostty",
        w = 1600,
        h = 1000,
        dismiss_on_click_outside = true,
    })
    local click = control.binding("mouse:272")
    check("a click-dismissable pad watches the left button", click ~= nil)

    scratchpad.toggle("ghostty-drop")
    control.emit("window.active")
    pad.at, pad.size = { x = 100, y = 50 }, { x = 1600, y = 1000 }

    spec.cursor = nil
    click()
    check("a click with no cursor position changes nothing", control.special_shown())

    spec.cursor = { x = 1699, y = 1049 }
    click()
    check("a click on the pad's last pixel keeps it up", control.special_shown())

    spec.cursor = { x = 1700, y = 600 }
    click()
    check("a click just past the pad's edge dismisses it", not control.special_shown())
    equal("a click-dismissal restores the prior window", control.active(), chrome)

    spec.cursor = { x = 5, y = 5 }
    click()
    check("a click with the pad hidden does not summon it", not control.special_shown())
end

do
    local ws = { id = 1, name = "1" }
    local hl, control = fake_runtime({ windows = {}, workspace = ws })
    local scratchpad = scratchpads.new(hl, window_actions.new(hl))
    scratchpad.define("chrome-drop", { class = "google-chrome", cmd = "chrome", w = 1, h = 1, handoff = true })
    check("pads that do not opt in leave the left button alone",
        control.binding("mouse:272") == nil)
end

-- A `hyprctl reload` drops the table of claimed windows, so the pad has to be
-- recognised again from what is parked in its special workspace. An app launched
-- from the drop-down lives there too, and taking that one back would summon and
-- focus it instead of the terminal.
do
    local ws = { id = 1, name = "1" }
    local special = { name = "special:ghostty-drop" }
    local other = window("other", "google-chrome", ws)
    -- Ahead of the pad in window order: whichever comes first is what an
    -- unqualified search would take.
    local stray = window("stray", "obsidian", special)
    local pad = window("pad", "com.mitchellh.ghostty", special)
    -- Still settling. Where it sits already makes it a stray; waiting for the map to
    -- finish would only let the pad be summoned on top of it.
    local settling = window("settling", "obsidian", special)
    settling.mapped = false

    local hl, control = fake_runtime({
        active = other,
        special_workspace = special,
        windows = { stray, pad, settling, other },
        workspace = ws,
    })
    local scratchpad = scratchpads.new(hl, window_actions.new(hl))
    scratchpad.define("ghostty-drop", {
        class = "com.mitchellh.ghostty",
        cmd = "ghostty",
        w = 1600,
        h = 1000,
        isolate = true,
    })

    check("a foreign window parked in a pad workspace is not the scratchpad",
        not scratchpad.is_scratchpad(stray))

    scratchpad.toggle("ghostty-drop")
    equal("reclaiming a pad after a reload focuses the declared class",
        control.active(), pad)
    equal("summoning an isolated pad evicts windows stranded in its workspace",
        stray.workspace.id, ws.id)
    equal("evicting a stray does not take focus off the pad",
        control.active(), pad)
    equal("eviction does not wait for a window to finish mapping",
        settling.workspace.id, ws.id)
end

do
    local ws = { id = 1, name = "1" }
    local special = { name = "special:ghostty-drop" }
    local chrome = window("chrome", "google-chrome", ws)
    local obsidian = window("obsidian", "obsidian", ws)
    local tabs = group(chrome, obsidian)
    local pad = window("pad", "com.mitchellh.ghostty", special)
    local hl, control = fake_runtime({
        active = chrome,
        fallback_on_hide = obsidian,
        special_workspace = special,
        windows = { obsidian, chrome, pad },
        workspace = ws,
    })
    local scratchpad = scratchpads.new(hl, window_actions.new(hl))
    scratchpad.define("ghostty-drop", {
        class = "com.mitchellh.ghostty",
        cmd = "ghostty",
        w = 1600,
        h = 1000,
    })

    scratchpad.toggle("ghostty-drop")
    control.remove_window(chrome)
    tabs.current, tabs.current_index = obsidian, 1
    scratchpad.toggle("ghostty-drop")
    equal("closed scratchpad return targets use a visible fallback",
        control.active(), obsidian)
end

do
    local first_ws = { id = 1, name = "1" }
    local second_ws = { id = 2, name = "2" }
    local special = { name = "special:ghostty-drop" }
    local first = window("first", "first-app", first_ws)
    local second = window("second", "second-app", second_ws)
    local pad = window("pad", "com.mitchellh.ghostty", special)
    local monitor = {
        id = 0,
        x = 0,
        y = 0,
        active_workspace = first_ws,
        width = 3440,
        height = 1440,
        scale = 1,
    }
    local hl, control = fake_runtime({
        active = first,
        active_monitor = monitor,
        fallback_on_hide = second,
        special_workspace = special,
        windows = { first, second, pad },
        workspace = first_ws,
    })
    local scratchpad = scratchpads.new(hl, window_actions.new(hl))
    scratchpad.define("ghostty-drop", {
        class = "com.mitchellh.ghostty",
        cmd = "ghostty",
        w = 1600,
        h = 1000,
    })

    scratchpad.toggle("ghostty-drop")
    monitor.active_workspace = second_ws
    scratchpad.toggle("ghostty-drop")
    equal("dismissal stays on a workspace selected while the scratchpad was open",
        control.active(), second)
end

do
    local primary_ws = { id = 1, name = "1" }
    local secondary_ws = { id = 6, name = "6" }
    local special = { name = "special:ghostty-drop" }
    local primary_window = window("primary", "primary-app", primary_ws)
    local secondary_window = window("secondary", "secondary-app", secondary_ws)
    local pad = window("pad", "com.mitchellh.ghostty", special)
    local primary = {
        id = 0,
        name = "DP-2",
        focused = true,
        active_workspace = primary_ws,
        width = 3440,
        height = 1440,
        scale = 1,
    }
    local secondary = {
        id = 1,
        name = "eDP-1",
        focused = false,
        active_workspace = secondary_ws,
        width = 1920,
        height = 1200,
        scale = 1,
    }
    primary_ws.monitor = primary
    secondary_ws.monitor = secondary

    local hl, control = fake_runtime({
        active = primary_window,
        active_monitor = primary,
        monitors = { primary, secondary },
        special_workspace = special,
        windows = { primary_window, secondary_window, pad },
        workspaces = { primary_ws, secondary_ws },
        workspace = primary_ws,
    })
    local scratchpad = scratchpads.new(hl, window_actions.new(hl))
    scratchpad.define("ghostty-drop", {
        class = "com.mitchellh.ghostty",
        cmd = "ghostty",
        w = 1600,
        h = 1000,
        monitor = "primary",
    })

    scratchpad.toggle("ghostty-drop")
    control.emit("window.active")
    control.set_active_monitor(secondary)
    control.set_active(secondary_window)
    control.emit("window.active")

    check("clicking another monitor does not transfer a primary scratchpad",
        not control.special_shown())
    equal("cross-monitor dismissal preserves the clicked window",
        control.active(), secondary_window)
end

-- The claim on a drop-down ends when the user repurposes the window. A pad pulled
-- out of its special workspace and tiled, or absorbed into a tab group, is a
-- regular window now; summoning it would drag it back -- with its whole group,
-- since Hyprland moves groups as one. The observed failure: F8 turned the main
-- browser, tabs and all, into the drop-down.
do
    local ws = { id = 1, name = "1" }
    local special = { name = "special:chrome-drop" }
    local terminal = window("terminal", "com.mitchellh.ghostty", ws)
    local windows = { terminal }
    local hl, control = fake_runtime({
        active = terminal,
        special_workspace = special,
        windows = windows,
        workspace = ws,
    })
    local scratchpad = scratchpads.new(hl, window_actions.new(hl))
    scratchpad.define("chrome-drop", {
        handoff = true,
        class = "google-chrome",
        cmd = "google-chrome-stable --new-window",
        w = 1800,
        h = 1100,
    })

    local function launches()
        local count = 0
        for _, dispatch in ipairs(control.dispatches) do
            if dispatch.kind == "exec" then count = count + 1 end
        end
        return count
    end

    scratchpad.toggle("chrome-drop")
    equal("an unclaimed pad launches its command", launches(), 1)

    local pad = window("pad", "google-chrome", ws)
    windows[#windows + 1] = pad
    control.emit("window.open", pad)
    control.run_timer(80)
    equal("the launched window is adopted and summoned", control.active(), pad)
    check("the adopted window is parked in the special workspace",
        control.special_shown())

    scratchpad.toggle("chrome-drop")
    check("the pad is dismissed", not control.special_shown())

    -- The user pulls the pad onto workspace 1 and tiles it.
    pad.workspace = ws
    pad.floating = false
    control.set_active(terminal)

    scratchpad.toggle("chrome-drop")
    equal("summoning a tiled ex-pad launches a fresh one instead", launches(), 2)
    equal("a tiled ex-pad stays where the user put it", pad.workspace, ws)
    check("a tiled ex-pad is not summoned", not control.special_shown())
    check("a tiled ex-pad is no longer a scratchpad",
        not scratchpad.is_scratchpad(pad))

    -- A second window arrives for the second launch and becomes the pad.
    local fresh = window("fresh", "google-chrome", ws)
    windows[#windows + 1] = fresh
    control.emit("window.open", fresh)
    control.run_timer(80)
    equal("the fresh window becomes the drop-down", control.active(), fresh)
    equal("the tiled ex-pad is untouched by the fresh launch", pad.workspace, ws)
    check("the fresh window is summoned", control.special_shown())
end

do
    local ws = { id = 1, name = "1" }
    local special = { name = "special:chrome-drop" }
    local terminal = window("terminal", "com.mitchellh.ghostty", ws)
    local windows = { terminal }
    local hl, control = fake_runtime({
        active = terminal,
        special_workspace = special,
        windows = windows,
        workspace = ws,
    })
    local scratchpad = scratchpads.new(hl, window_actions.new(hl))
    scratchpad.define("chrome-drop", {
        handoff = true,
        class = "google-chrome",
        cmd = "google-chrome-stable --new-window",
        w = 1800,
        h = 1100,
    })

    scratchpad.toggle("chrome-drop")
    local pad = window("pad", "google-chrome", ws)
    windows[#windows + 1] = pad
    control.emit("window.open", pad)
    control.run_timer(80)
    scratchpad.toggle("chrome-drop")

    -- Still floating, but the user has tabbed it with their notes on workspace 1.
    local obsidian = window("obsidian", "obsidian", ws)
    obsidian.floating = true
    windows[#windows + 1] = obsidian
    pad.workspace = ws
    local tabs = group(pad, obsidian)
    control.set_active(terminal)

    scratchpad.toggle("chrome-drop")
    equal("summoning a grouped ex-pad does not move the group", pad.workspace, ws)
    equal("the group's other tab is not dragged along", obsidian.workspace, ws)
    check("a grouped ex-pad is not summoned", not control.special_shown())
    equal("a grouped ex-pad keeps its tabs together", tabs.size, 2)
    equal("summoning a grouped ex-pad launches a fresh one",
        control.dispatches[#control.dispatches].kind, "exec")
end

-- Scratchpad geometry. The sizes below are shares of a monitor rather than pixel
-- counts, so the same declaration has to land on screens of different sizes — the
-- failure these replaced was a pad positioned entirely off a smaller display.
local function last_dispatch(control, kind)
    for index = #control.dispatches, 1, -1 do
        if control.dispatches[index].kind == kind then
            return control.dispatches[index].args
        end
    end
end

local function monitor(spec)
    return {
        id = spec.id,
        name = spec.name,
        x = spec.x or 0,
        y = spec.y or 0,
        width = spec.width,
        height = spec.height,
        scale = spec.scale or 1,
        reserved = spec.reserved,
        focused = spec.focused,
        active_workspace = spec.workspace,
    }
end

do
    local ws = { id = 1, name = "1" }
    local special = { name = "special:ghostty-drop" }
    local chrome = window("chrome", "google-chrome", ws)
    local pad = window("pad", "com.mitchellh.ghostty", special)

    local ultrawide = monitor({
        id = 0, name = "DP-1", width = 3440, height = 1440,
        focused = true, workspace = ws,
    })
    local panel = monitor({
        id = 1, name = "eDP-1", y = 1440, width = 1920, height = 1200,
        workspace = ws,
    })

    local hl, control = fake_runtime({
        active = chrome,
        active_monitor = ultrawide,
        monitors = { ultrawide, panel },
        windows = { chrome, pad },
        workspace = ws,
    })
    local scratchpad = scratchpads.new(hl, window_actions.new(hl))
    scratchpad.define("ghostty-drop", {
        class = "com.mitchellh.ghostty",
        cmd = "ghostty",
        w = 0.8, h = 0.7,
        anchor = "top", gap = 12,
        monitor = "builtin",
    })

    scratchpad.toggle("ghostty-drop")
    local size = last_dispatch(control, "resize")
    local at = last_dispatch(control, "move")

    equal("fractional width resolves against the built-in panel", size.x, 1536)
    equal("fractional height resolves against the built-in panel", size.y, 840)
    equal("a top-anchored pad is centred horizontally", at.x, 192)
    equal("a top-anchored pad hangs from the top edge by its gap", at.y, 1452)
    check("a pinned pad is placed on the panel, not the focused monitor",
        at.y >= panel.y and at.y + size.y <= panel.y + panel.height)
end

do
    -- The primary workspace stays authoritative even when another monitor has focus.
    local primary_ws = { id = 1, name = "1" }
    local other_ws = { id = 6, name = "6" }
    local special = { name = "special:ghostty-drop" }
    local pad = window("pad", "com.mitchellh.ghostty", special)
    local ultrawide = monitor({
        id = 0, name = "DP-2", width = 3440, height = 1440,
        reserved = { top = 40, right = 0, bottom = 0, left = 0 },
        workspace = primary_ws,
    })
    local panel = monitor({
        id = 1, name = "eDP-1", y = 1440, width = 1920, height = 1200,
        focused = true, workspace = other_ws,
    })
    primary_ws.monitor = ultrawide
    other_ws.monitor = panel

    local hl, control = fake_runtime({
        active_monitor = panel,
        monitors = { ultrawide, panel },
        workspaces = { primary_ws, other_ws },
        windows = { pad },
        workspace = other_ws,
    })
    local scratchpad = scratchpads.new(hl, window_actions.new(hl))
    scratchpad.define("ghostty-drop", {
        class = "com.mitchellh.ghostty",
        cmd = "ghostty",
        w = 0.8, h = 0.7, max_w = 1600,
        anchor = "top", gap = 12,
        monitor = "primary",
        respect_reserved = true,
    })

    scratchpad.toggle("ghostty-drop")
    local size = last_dispatch(control, "resize")
    local at = last_dispatch(control, "move")
    equal("the primary display determines scratchpad width", size.x, 1600)
    equal("the primary display determines scratchpad height", size.y, 1008)
    equal("the primary display determines scratchpad position", at.x, 920)
    equal("a visible panel moves its reserved-aware scratchpad down", at.y, 52)
    local focused_monitor
    for _, dispatch in ipairs(control.dispatches) do
        local args = dispatch.args or {}
        if dispatch.kind == "focus" and args.monitor then
            focused_monitor = args.monitor
        end
    end
    equal("a primary scratchpad focuses the primary display",
        focused_monitor, ultrawide)

    scratchpad.toggle("ghostty-drop")
    ultrawide.reserved.top = 0
    scratchpad.toggle("ghostty-drop")
    at = last_dispatch(control, "move")
    equal("hiding the panel restores the scratchpad's original top gap", at.y, 12)
end

do
    -- Scaling: Hyprland reports monitors in physical pixels but places windows in
    -- logical ones, so a HiDPI panel must not halve the share the pad occupies.
    local ws = { id = 1, name = "1" }
    local special = { name = "special:ghostty-drop" }
    local pad = window("pad", "com.mitchellh.ghostty", special)
    local hidpi = monitor({
        id = 0, name = "eDP-1", width = 3840, height = 2400, scale = 2,
        focused = true, workspace = ws,
    })

    local hl, control = fake_runtime({
        active_monitor = hidpi,
        monitors = { hidpi },
        windows = { pad },
        workspace = ws,
    })
    local scratchpad = scratchpads.new(hl, window_actions.new(hl))
    scratchpad.define("ghostty-drop", {
        class = "com.mitchellh.ghostty",
        cmd = "ghostty",
        w = 0.8, h = 0.7,
        anchor = "top",
        monitor = "builtin",
    })

    scratchpad.toggle("ghostty-drop")
    local size = last_dispatch(control, "resize")
    equal("fractional sizes are logical, not physical, pixels", size.x, 1536)
    equal("a pad with no gap sits flush against the top edge",
        last_dispatch(control, "move").y, 0)
end

do
    -- Fluid sizing should stop growing once a terminal reaches a readable width.
    -- On a desktop with no built-in panel the first output is the target monitor.
    local ws = { id = 1, name = "1" }
    local special = { name = "special:ghostty-drop" }
    local pad = window("pad", "com.mitchellh.ghostty", special)
    local ultrawide = monitor({
        id = 0, name = "DP-1", width = 3440, height = 1440,
        focused = true, workspace = ws,
    })

    local hl, control = fake_runtime({
        active_monitor = ultrawide,
        monitors = { ultrawide },
        windows = { pad },
        workspace = ws,
    })
    local scratchpad = scratchpads.new(hl, window_actions.new(hl))
    scratchpad.define("ghostty-drop", {
        class = "com.mitchellh.ghostty",
        cmd = "ghostty",
        w = 0.8, h = 0.7, max_w = 1600,
        anchor = "top", gap = 12,
        monitor = "builtin",
    })

    scratchpad.toggle("ghostty-drop")
    local size = last_dispatch(control, "resize")
    local at = last_dispatch(control, "move")
    equal("fractional widths are capped on an ultrawide", size.x, 1600)
    equal("a capped scratchpad remains horizontally centred", at.x, 920)
    equal("the width cap does not alter fractional height", size.y, 1008)
end

do
    -- Absolute sizes and the default anchor still behave as they always did.
    local ws = { id = 1, name = "1" }
    local special = { name = "special:chrome-drop" }
    local pad = window("pad", "google-chrome", special)
    local screen = monitor({
        id = 0, name = "DP-1", width = 3440, height = 1440,
        focused = true, workspace = ws,
    })

    local hl, control = fake_runtime({
        active_monitor = screen,
        monitors = { screen },
        windows = { pad },
        workspace = ws,
    })
    local scratchpad = scratchpads.new(hl, window_actions.new(hl))
    scratchpad.define("chrome-drop", {
        handoff = true,
        class = "google-chrome",
        cmd = "google-chrome-stable",
        w = 1800, h = 1100,
    })

    scratchpad.toggle("chrome-drop")
    local size = last_dispatch(control, "resize")
    local at = last_dispatch(control, "move")
    equal("sizes above one are taken as pixels", size.x, 1800)
    equal("an unanchored pad is centred horizontally", at.x, 820)
    equal("an unanchored pad is centred vertically", at.y, 170)
end

do
    -- The first press launches the app, and an exec rule cannot express a share of
    -- a monitor, so the fraction has to be resolved before the window exists.
    local ws = { id = 1, name = "1" }
    local panel = monitor({
        id = 0, name = "eDP-1", width = 1920, height = 1200,
        focused = true, workspace = ws,
    })

    local hl, control = fake_runtime({
        active_monitor = panel,
        monitors = { panel },
        windows = {},
        workspace = ws,
    })
    local scratchpad = scratchpads.new(hl, window_actions.new(hl))
    scratchpad.define("ghostty-drop", {
        class = "com.mitchellh.ghostty",
        cmd = "ghostty",
        w = 0.8, h = 0.7,
        anchor = "top",
        monitor = "builtin",
    })

    scratchpad.toggle("ghostty-drop")
    local launch = control.dispatches[#control.dispatches]
    equal("the first press launches the app", launch.args, "ghostty")
    equal("the launch rule sizes in resolved pixels", launch.rules.size[1], 1536)
    equal("the launch rule height is resolved too", launch.rules.size[2], 840)
end

-- F8 and F9 pressed together (2026-09-28): afterwards every tab group on
-- workspace 1 was floating in special:chrome-drop. The chrome drop-down had no
-- live claim, so F8 launched Chrome while F9 dismissed the terminal drop-down
-- and handed focus back to a tab -- both before Chrome had mapped a window.
-- Chrome forwards `--new-window` to its running browser process, so the exec
-- rule's float never reaches the new window: it maps tiled beside the focused
-- tab, and group:auto_group makes it another tab of that group. Adopting it
-- then summons the whole group, since Hyprland moves and floats a group as
-- one. Every later F8 that finds its claim grouped launches again, and the
-- next focused group goes the same way.
do
    local ws1 = { id = 1, name = "1" }
    local ws6 = { id = 6, name = "6" }
    local primary = monitor({
        id = 1, name = "DP-2", width = 3440, height = 1440,
        focused = true, workspace = ws1,
    })
    local secondary = monitor({
        id = 0, name = "DP-1", x = 3440, width = 2560, height = 1440,
        workspace = ws6,
    })
    ws1.monitor, ws6.monitor = primary, secondary

    local codex = window("codex", "com.mitchellh.ghostty", ws1)
    local progress = window("progress", "google-chrome", ws1)
    local explorer = window("explorer", "tauri-explorer", ws1)
    group(codex, progress, explorer)
    local notes = window("notes", "obsidian", ws1)
    local vault = window("vault", "obsidian", ws1)
    group(notes, vault)
    local browser = window("browser", "google-chrome", ws6)
    local ordinary = { codex, progress, explorer, notes, vault, browser }
    local home = {
        [codex] = 1, [progress] = 1, [explorer] = 1,
        [notes] = 1, [vault] = 1, [browser] = 6,
    }

    local windows = {}
    for index, w in ipairs(ordinary) do windows[index] = w end
    local hl, control = fake_runtime({
        active = codex,
        active_monitor = primary,
        monitors = { secondary, primary },
        windows = windows,
        workspace = ws1,
        workspaces = { ws1, ws6 },
    })
    local terminal = window("terminal", "com.mitchellh.ghostty",
        control.special("ghostty-drop"))
    terminal.floating = true
    windows[#windows + 1] = terminal

    local scratchpad = scratchpads.new(hl, window_actions.new(hl))
    scratchpad.define("chrome-drop", {
        handoff = true,
        class = "google-chrome",
        cmd = "google-chrome-stable --new-window",
        w = 1800, h = 1100,
    })
    scratchpad.define("ghostty-drop", {
        class = "com.mitchellh.ghostty",
        cmd = "ghostty",
        w = 0.8, h = 0.7, max_w = 1600,
        anchor = "top", gap = 12,
        monitor = "primary",
        isolate = true,
    })

    -- The ordinary windows no longer tiled on the workspace the user left them.
    local function displaced()
        local moved = {}
        for _, w in ipairs(ordinary) do
            if w.workspace.id ~= home[w] or w.floating then
                moved[#moved + 1] = w.stable_id
            end
        end
        return table.concat(moved, ",")
    end

    local function launches()
        local count = 0
        for _, dispatch in ipairs(control.dispatches) do
            if dispatch.kind == "exec" then count = count + 1 end
        end
        return count
    end

    -- Chrome maps its window some time after the key press, wherever focus is.
    local function chrome_maps(id)
        local opened = window(id, "google-chrome")
        control.map_window(opened)
        control.emit("window.open", opened)
        control.emit("window.active")
        control.run_timer(80)
        return opened
    end

    -- Working in the terminal drop-down, summoned from the Codex tab.
    scratchpad.toggle("ghostty-drop")
    control.emit("window.active")
    equal("precondition: the terminal drop-down has focus",
        control.active(), terminal)

    -- F8 and F9 together.
    local before = launches()
    scratchpad.toggle("chrome-drop")
    scratchpad.toggle("ghostty-drop")
    control.emit("window.active")
    equal("precondition: F8 without a drop-down launches Chrome",
        launches(), before + 1)
    equal("precondition: dismissing the terminal refocuses the tab",
        control.active(), codex)

    local fresh = chrome_maps("fresh")
    equal("F8+F9: every ordinary window stays tiled where it was",
        displaced(), "")
    equal("F8+F9: the tab group under focus is not dragged into the drop-down",
        codex.workspace.name, "1")
    check("F8+F9: the tab group under focus stays tiled", not codex.floating)
    equal("F8+F9: the launched window is what comes up", control.active(), fresh)

    -- Dismiss whatever came up, then summon the drop-down again.
    before = launches()
    scratchpad.toggle("chrome-drop")
    control.emit("window.active")
    scratchpad.toggle("chrome-drop")
    if launches() > before then chrome_maps("again") end
    equal("F8 twice more: the next tab group is not taken either",
        displaced(), "")
end

-- A launched pad is summoned onto its pinned monitor even when its special
-- workspace was last shown on the other one. Hyprland's Lua window.move ignores
-- `silent`; a followed move into the special would show it on the monitor it
-- last lived on and skip the toggle that brings it to the pinned one.
do
    local ws1 = { id = 1, name = "1" }
    local ws6 = { id = 6, name = "6" }
    local primary = monitor({
        id = 1, name = "DP-2", width = 3440, height = 1440,
        focused = true, workspace = ws1,
    })
    local secondary = monitor({
        id = 0, name = "DP-1", x = 3440, width = 2560, height = 1440,
        workspace = ws6,
    })
    ws1.monitor, ws6.monitor = primary, secondary
    local editor = window("editor", "zed", ws1)

    local windows = { editor }
    local hl, control = fake_runtime({
        active = editor,
        active_monitor = primary,
        monitors = { secondary, primary },
        windows = windows,
        workspace = ws1,
        workspaces = { ws1, ws6 },
    })
    local special = control.special("ghostty-drop")
    special.monitor = secondary

    local scratchpad = scratchpads.new(hl, window_actions.new(hl))
    scratchpad.define("ghostty-drop", {
        class = "com.mitchellh.ghostty",
        cmd = "ghostty",
        w = 0.8, h = 0.7,
        anchor = "top", gap = 12,
        monitor = "primary",
        isolate = true,
    })

    scratchpad.toggle("ghostty-drop")
    local terminal = control.launched(window("terminal", "com.mitchellh.ghostty"))
    terminal.floating = true
    control.map_window(terminal)
    control.emit("window.open", terminal)
    control.run_timer(80)

    equal("a launched pad comes up on its pinned monitor",
        primary.active_special_workspace, special)
    equal("a launched pad does not come up on the monitor it last lived on",
        secondary.active_special_workspace, nil)
    equal("a launched pad has focus", control.active(), terminal)
end

--------------------------------------------------------------------------------
-- Late-mapping windows: an app launched before a pad or the spotlight came up,
-- or a pad launch racing an ordinary window of the same class
--------------------------------------------------------------------------------

local function launches(control)
    local count = 0
    for _, dispatch in ipairs(control.dispatches) do
        if dispatch.kind == "exec" then count = count + 1 end
    end
    return count
end

-- Super+Return's terminal (handed to the running Ghostty, so untagged) maps
-- after F9 has started launching the drop-down.
do
    local ws = { id = 1, name = "1" }
    local editor = window("editor", "editor", ws, 0)
    local hl, control = fake_runtime({ active = editor, windows = { editor }, workspace = ws })
    local scratchpad = scratchpads.new(hl, window_actions.new(hl))
    scratchpad.define("ghostty-drop", {
        class = "com.mitchellh.ghostty", cmd = "ghostty", w = 1600, h = 1000, isolate = true,
    })

    scratchpad.toggle("ghostty-drop")
    local terminal = window("terminal", "com.mitchellh.ghostty", ws, 1)
    control.map_window(terminal)
    control.emit("window.open", terminal)
    control.run_timer(80)
    check("a same-class window opening during a pad launch is not adopted",
        not scratchpad.is_scratchpad(terminal))
    equal("that window stays on its workspace", terminal.workspace.id, 1)

    scratchpad.toggle("ghostty-drop")
    equal("pressing again while the launch is in flight launches nothing more",
        launches(control), 1)

    -- Slower than the in-flight window: the tag still identifies it.
    control.run_timer(15000)
    local pad = control.launched(window("pad", "com.mitchellh.ghostty", ws, 2))
    pad.floating = true
    control.map_window(pad)
    control.emit("window.open", pad)
    control.run_timer(80)
    check("the launch's own window becomes the pad, however late",
        scratchpad.is_scratchpad(pad))
    check("the late pad is summoned", control.special_shown())
end

-- A handoff pad claims by class, but only while its own launch is in flight.
do
    local ws = { id = 1, name = "1" }
    local editor = window("editor", "editor", ws, 0)
    local hl, control = fake_runtime({ active = editor, windows = { editor }, workspace = ws })
    local scratchpad = scratchpads.new(hl, window_actions.new(hl))
    scratchpad.define("chrome-drop", {
        class = "google-chrome", cmd = "chrome", w = 1800, h = 1100, handoff = true,
    })

    scratchpad.toggle("chrome-drop")
    check("the launch timeout is armed", control.run_timer(15000))
    local later = window("later", "google-chrome", ws, 1)
    control.map_window(later)
    control.emit("window.open", later)
    control.run_timer(80)
    check("a launch that never produced a window does not hijack a later one",
        not scratchpad.is_scratchpad(later))

    scratchpad.toggle("chrome-drop")
    equal("after the timeout the key launches again", launches(control), 2)
    local pad = window("pad", "google-chrome", ws, 2)
    control.map_window(pad)
    control.emit("window.open", pad)
    control.run_timer(80)
    check("a handoff window arriving in flight is claimed by class",
        scratchpad.is_scratchpad(pad))
end

-- An app launched a moment before F8 maps onto the shown, non-isolated pad.
do
    local ws = { id = 1, name = "1" }
    local editor = window("editor", "editor", ws, 0)
    local special = { name = "special:chrome-drop" }
    local pad = window("pad", "google-chrome", special, 1)
    pad.floating = true
    pad.pid = 100
    local hl, control = fake_runtime({ active = editor, windows = { editor, pad }, workspace = ws })
    local scratchpad = scratchpads.new(hl, window_actions.new(hl))
    scratchpad.define("chrome-drop", {
        class = "google-chrome", cmd = "chrome", w = 1800, h = 1100, handoff = true,
    })
    scratchpad.toggle("chrome-drop")

    local popup = window("popup", "google-chrome", ws, 2)
    popup.pid = 100
    control.map_window(popup)
    control.emit("window.open", popup)
    equal("a popup from the pad's own process stays with the pad",
        popup.workspace.name, "special:chrome-drop")

    local slow = window("slow", "obsidian", ws, 3)
    slow.pid = 200
    control.map_window(slow)
    control.emit("window.open", slow)
    equal("another process's window is sent to the workspace underneath",
        slow.workspace.id, 1)
    equal("focus follows the app the user launched", control.active(), slow)
    check("which closes the pad rather than hiding the app",
        not control.special_shown())
end

-- An app launched a moment before the spotlight maps onto it.
for _, order in ipairs({ "open-first", "focus-first" }) do
    local ws = { id = 1, name = "1" }
    local editor = window("editor", "editor", ws, 0)
    editor.floating = false
    local hl, control = fake_runtime({ active = editor, windows = { editor }, workspace = ws })
    local spotlight = spotlights.new(hl, window_actions.new(hl))
    spotlight.toggle()

    local slow = window("slow", "obsidian", ws, 1)
    control.map_window(slow)
    if order == "open-first" then
        control.emit("window.open", slow)
        control.emit("window.active")
    else
        control.emit("window.active")
        control.emit("window.open", slow)
    end
    equal(order .. ": a window landing on the spotlight goes to its home workspace",
        slow.workspace.id, 1)
    equal(order .. ": it keeps focus", control.active(), slow)
    check(order .. ": the spotlight is gone", not spotlight.is_active())
    check(order .. ": nothing is left shown over the workspace",
        not control.special_shown())
    equal(order .. ": the spotlit window is home too", editor.workspace.id, 1)
end

-- What the spotlight leaves alone among windows that land on it.
do
    local ws = { id = 1, name = "1" }
    local editor = window("editor", "editor", ws, 0)
    editor.floating = false
    local pad = window("pad", "google-chrome", ws, 1)
    local hl, control = fake_runtime({ active = editor, windows = { editor }, workspace = ws })
    local spotlight = spotlights.new(hl, window_actions.new(hl), {
        owned_elsewhere = function(w) return w == pad end,
    })
    spotlight.toggle()

    control.map_window(pad)
    control.emit("window.open", pad)
    equal("a window another module owns is not moved by the spotlight",
        pad.workspace.name, "special:spotlight")
    check("and the spotlight stays up for it", control.special_shown())

    -- The launcher's own handler ran first and already took it elsewhere.
    local launcher = window("launcher", "vicinae", ws, 2)
    control.map_window(launcher)
    launcher.workspace = control.special("vicinae")
    control.emit("window.open", launcher)
    equal("a window already moved off the spotlight is left where it went",
        launcher.workspace.name, "special:vicinae")
end

-- A pad launch that never produces a window says so when it expires.
do
    local ws = { id = 1, name = "1" }
    local editor = window("editor", "editor", ws, 0)
    local hl, control = fake_runtime({ active = editor, windows = { editor }, workspace = ws })
    local scratchpad = scratchpads.new(hl, window_actions.new(hl))
    scratchpad.define("ghostty-drop", {
        class = "com.mitchellh.ghostty", cmd = "ghostty", w = 1600, h = 1000, isolate = true,
    })
    scratchpad.toggle("ghostty-drop")
    equal("no notice while the launch is in flight", #control.executions, 0)
    control.run_timer(15000)
    local notice = control.executions[1]
    check("an unrecognised launch is reported on expiry",
        notice and notice.cmd:match("notify%-send") ~= nil and notice.cmd:match("ghostty%-drop") ~= nil)
    check("the notice is skipped where notify-send is missing",
        notice and notice.cmd:match("^command %-v notify%-send") ~= nil)

    scratchpad.toggle("ghostty-drop")
    local pad = control.launched(window("pad", "com.mitchellh.ghostty", ws, 1))
    control.map_window(pad)
    control.emit("window.open", pad)
    control.run_timer(80)
    check("a claimed launch's timeout passes silently",
        control.run_timer(15000) and #control.executions == 1)
end

--------------------------------------------------------------------------------
-- Tiling gaps (Super+Alt+-/=)
--------------------------------------------------------------------------------

do
    local base = { gaps_in = 5, gaps_out = 10 }
    -- Hyprland reports gaps_in as a per-side table; the runtime here keeps the
    -- last value written and reports it back the same way.
    local function gap_runtime(initial, failing)
        local current = initial
        local hl = {
            config = function(value)
                current = { top = value.general.gaps_in, right = value.general.gaps_in,
                    bottom = value.general.gaps_in, left = value.general.gaps_in,
                    out = value.general.gaps_out }
            end,
            get_config = function(key)
                if failing then error("no such option " .. key) end
                return current
            end,
        }
        return hl, function() return current end
    end

    local hl, current = gap_runtime({ top = 5, right = 5, bottom = 5, left = 5 })
    local g = gap_steps.new(hl, base)
    check("widening from the config's gaps succeeds", g.widen())
    equal("widening steps gaps_in by the base", current().top, 10)
    equal("widening keeps the outer gap in proportion", current().out, 20)
    g.narrow(); g.narrow()
    equal("narrowing reaches no gaps at all", current().top, 0)
    equal("no outer gap either", current().out, 0)
    check("narrowing past zero is refused", not g.narrow())
    equal("and leaves the gaps at zero", current().top, 0)

    for _ = 1, gap_steps.MAX_LEVEL + 3 do g.widen() end
    equal("widening stops at the maximum", current().top, base.gaps_in * gap_steps.MAX_LEVEL)
    check("widening past the maximum is refused", not g.widen())

    -- A value set by hand (hyprctl) snaps to the nearest step.
    hl, current = gap_runtime(7)
    g = gap_steps.new(hl, base)
    g.widen()
    equal("an off-step bare-number gap snaps to the nearest step first", current().top, 10)

    hl, current = gap_runtime(nil, true)
    g = gap_steps.new(hl, base)
    check("an unreadable gap option still widens", g.widen())
    equal("from the configured base", current().top, 10)

    -- On an untiled workspace a press explains itself and changes nothing.
    hl, current = gap_runtime({ top = 5, right = 5, bottom = 5, left = 5 })
    local notices, alive, message = {}, true, "untiled"
    hl.notification = { create = function(spec)
        notices[#notices + 1] = spec.text
        return { is_alive = function() return alive end }
    end }
    g = gap_steps.new(hl, base, { blocked = function() return message end })
    check("a blocked press is refused", not g.widen())
    equal("a blocked press leaves the gaps alone", current().top, 5)
    equal("a blocked press says why", notices[1], "untiled")
    g.widen(); g.narrow()
    equal("holding the key does not stack notices", #notices, 1)
    alive = false
    g.widen()
    equal("a press after the notice expires shows it again", #notices, 2)
    message = nil
    check("gaps step again once unblocked", g.widen())
    equal("by one step", current().top, 10)
    equal("without a notice", #notices, 2)
    message, hl.notification = "untiled", nil
    check("a missing notification API is harmless", not g.widen())

    equal("malformed reported gaps count as none",
        gap_steps.level_of({ top = "wide" }, 5), 0)
    equal("an absurdly large gap clamps to the maximum level",
        gap_steps.level_of(1e9, 5), gap_steps.MAX_LEVEL)
    equal("a zero base cannot divide", gap_steps.level_of(10, 0), 1)
end

--------------------------------------------------------------------------------
-- Fullscreen Escape double-tap
--------------------------------------------------------------------------------

do
    local ws = { id = 1, name = "1" }
    local term = window("term", "com.mitchellh.ghostty", ws, 1)
    local browser = window("browser", "google-chrome", ws, 2)
    term.fullscreen = 2
    browser.fullscreen = 2

    local hl, control = fake_runtime({ active = term, windows = { term, browser } })
    local suppressed = false
    local esc = fullscreen_escapes.new(hl, {
        suppressed = function() return suppressed end,
    })

    check("first Escape tap keeps fullscreen active", not esc.press())
    equal("fullscreen stays set after one tap", term.fullscreen, 2)
    check("second Escape tap within window exits fullscreen", esc.press())
    equal("fullscreen is unset after double-tap", term.fullscreen, 0)
    check("a third Escape tap does nothing once unfullscreened", not esc.press())
    equal("window remains unfullscreened", term.fullscreen, 0)

    -- Drain the first tap's cancelled timer before testing expiry.
    check("first tap's superseded timer fires harmlessly",
        control.run_timer(fullscreen_escapes.WINDOW_MS))

    -- Slow taps separated by more than WINDOW_MS never exit fullscreen.
    term.fullscreen = 2
    check("first tap arms the timer", not esc.press())
    check("timeout expires the pending tap", control.run_timer(fullscreen_escapes.WINDOW_MS))
    check("a tap after expiry starts fresh instead of exiting", not esc.press())
    equal("still fullscreen after two slow taps", term.fullscreen, 2)
    check("a fast follow-up tap then exits fullscreen", esc.press())
    equal("exited fullscreen on the fast pair", term.fullscreen, 0)
    check("drain timer from the fast pair", control.run_timer(fullscreen_escapes.WINDOW_MS))

    -- Stale timer from an earlier cancelled tap cannot clear a newly armed tap.
    term.fullscreen = 2
    esc.press() -- tap 1 (timer #1)
    esc.press() -- tap 2: exits fullscreen, bumps generation
    term.fullscreen = 2
    esc.press() -- fresh tap 1 (timer #2)
    check("stale timer runs without error", control.run_timer(fullscreen_escapes.WINDOW_MS))
    check("stale timer does not cancel the newer tap", esc.press())
    equal("the newer double-tap still exits fullscreen", term.fullscreen, 0)
    check("drain timer from the newer pair", control.run_timer(fullscreen_escapes.WINDOW_MS))

    -- Maximized (1) and normal (0) windows are left alone.
    term.fullscreen = 1
    check("maximized window ignores first Escape", not esc.press())
    check("maximized window ignores second Escape", not esc.press())
    equal("maximized state stays intact", term.fullscreen, 1)

    -- Switching focus to another fullscreen window resets the pending tap.
    term.fullscreen = 2
    browser.fullscreen = 2
    esc.press()
    control.set_active(browser)
    control.emit("window.active")
    check("first Escape on newly focused fullscreen window does not exit", not esc.press())
    equal("second window stays fullscreen after single tap", browser.fullscreen, 2)
    check("second Escape on that window exits fullscreen", esc.press())
    equal("second window exits fullscreen on its own double-tap", browser.fullscreen, 0)

    -- Closing the window clears the pending tap.
    term.fullscreen = 2
    control.set_active(term)
    control.emit("window.active")
    esc.press()
    control.emit("window.close", term)
    check("closing the window resets pending state", not esc.press())
    equal("re-tapping after close requires a full double-tap", term.fullscreen, 2)

    -- Suppressed while an overlay (e.g. Mission Control) owns Escape.
    suppressed = true
    check("suppressed first tap is ignored", not esc.press())
    check("suppressed second tap is ignored", not esc.press())
    equal("fullscreen unchanged while suppressed", term.fullscreen, 2)
    suppressed = false
    check("unsuppressed tap starts fresh", not esc.press())
    check("unsuppressed double-tap exits fullscreen", esc.press())
    equal("exits fullscreen once unsuppressed", term.fullscreen, 0)
end

-- Focusing a true-fullscreen window lowers covering windows and raises it to the top.
do
    local ws1 = { id = 1, name = "1" }
    local ws2 = { id = 2, name = "2" }
    local special = { id = -98, name = "special:hidden-1" }

    local game = window("game", "steam_app", ws1, 1)
    game.fullscreen = 2
    game.floating = false

    local dialog = window("dialog", "popup", ws1, 2)
    dialog.floating = true
    dialog.allowed_over_fullscreen = true

    local already_under = window("under", "notes", ws1, 3)
    already_under.floating = true
    already_under.allowed_over_fullscreen = false

    local pinned = window("pip", "firefox", ws1, 4)
    pinned.floating = true
    pinned.pinned = true
    pinned.allowed_over_fullscreen = true

    local other_ws = window("other", "ghostty", ws2, 5)
    other_ws.floating = true
    other_ws.allowed_over_fullscreen = true

    local hl, control = fake_runtime({
        active = dialog,
        windows = { game, dialog, already_under, pinned, other_ws },
    })
    fullscreen_raises.new(hl)

    -- Focusing a non-fullscreen window does nothing.
    control.emit("window.active")
    equal("non-fullscreen focus emits no z-order dispatches", #control.dispatches, 0)

    -- Focusing a tiled true-fullscreen window lowers covering windows on its workspace
    -- and raises the fullscreen window to the top.
    control.set_active(game)
    control.emit("window.active")
    equal("covering floating window loses allowed_over_fullscreen", dialog.allowed_over_fullscreen, false)
    equal("fullscreen window is raised to top", control.top(), game)
    equal("pinned window stays allowed over fullscreen", pinned.allowed_over_fullscreen, true)
    equal("other-workspace window is untouched", other_ws.allowed_over_fullscreen, true)
    equal("only covering window lowered plus fullscreen window raised", #control.dispatches, 2)
    equal("first dispatch lowers the covering window", control.dispatches[1].args.mode, "bottom")
    equal("first dispatch targets the covering window", control.dispatches[1].args.window, dialog)
    equal("second dispatch raises the fullscreen window", control.dispatches[2].args.mode, "top")
    equal("second dispatch targets the fullscreen window", control.dispatches[2].args.window, game)

    -- Maximized (1) windows are not treated as true fullscreen.
    game.fullscreen = 1
    dialog.allowed_over_fullscreen = true
    local before = #control.dispatches
    control.emit("window.active")
    equal("maximized window does not trigger fullscreen raise", #control.dispatches, before)
    equal("covering window unchanged for maximized focus", dialog.allowed_over_fullscreen, true)

    -- Fullscreen window on a special workspace is ignored.
    local sp_win = window("sp", "scratch", special, 6)
    sp_win.fullscreen = 2
    local hl_sp, ctrl_sp = fake_runtime({ active = sp_win, windows = { sp_win, dialog } })
    fullscreen_raises.new(hl_sp)
    ctrl_sp.emit("window.active")
    equal("special workspace fullscreen emits no dispatches", #ctrl_sp.dispatches, 0)

    -- Fallback when allowed_over_fullscreen is nil: lowers floating windows only.
    local fs_float = window("fs-float", "chrome", ws1, 10)
    fs_float.fullscreen = 2
    fs_float.floating = true
    local cover_float = window("cover-float", "calc", ws1, 11)
    cover_float.floating = true
    local tiled_peer = window("tiled-peer", "term", ws1, 12)
    tiled_peer.floating = false
    local plan = fullscreen_raises.plan(fs_float, { fs_float, cover_float, tiled_peer })
    equal("fallback plan raises the fullscreen window", plan.raise, fs_float)
    equal("fallback plan lowers only the floating window", #plan.lower, 1)
    equal("fallback plan targets the floating window", plan.lower[1], cover_float)

    -- Group peers of the fullscreen window are not lowered.
    local tab_a = window("tab-a", "ghostty", ws1, 20)
    local tab_b = window("tab-b", "ghostty", ws1, 21)
    tab_a.fullscreen = 2
    tab_b.allowed_over_fullscreen = true
    local grp = { size = 2, current = tab_a, members = { tab_a, tab_b } }
    tab_a.group = grp
    tab_b.group = grp
    local grp_plan = fullscreen_raises.plan(tab_a, { tab_a, tab_b })
    equal("group peer is not lowered", #grp_plan.lower, 0)
end

io.write(("%d checks, %d failures\n"):format(checks, failures))
os.exit(failures == 0 and 0 or 1)
