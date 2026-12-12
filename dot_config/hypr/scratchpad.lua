-- scratchpad.lua — drop-down windows for Hyprland's Lua config.
--
-- A scratchpad is one window parked in a special workspace and toggled over the
-- current workspace, so the same key summons it wherever you are and dismisses
-- it again. Hyprland's special-workspace compositor path blurs and dims
-- everything behind it, and it hides itself the moment focus goes elsewhere.
--
-- This was two bash scripts (toggle-scratchpad.sh, scratchpad-autohide.sh)
-- driving `hyprctl dispatch` and `hyprctl keyword`, tailing the event socket
-- through socat and passing window addresses between them in /tmp files. None of
-- that survives a Lua config: `hyprctl dispatch` now parses Lua, and
-- `hyprctl keyword` is refused outright ("can't work with non-legacy parsers"),
-- so both scripts failed on their first line. In here a window handle is just a
-- value, focus is an event, and the /tmp files have nothing left to carry.

-- How long a launch counts as in flight. Long enough for a cold Chrome start.
local LAUNCH_TIMEOUT_MS = 15000

-- Exec rule tag marking the window a pad's own launch produced. Hyprland applies
-- exec rules by tracing the launched PID, so only that window carries it.
local function launch_tag(name)
    return "scratchpad-" .. name
end

-- Hyprland reports a rule-set tag with a trailing "*" (dynamic tag).
local function has_tag(w, tag)
    if type(w.tags) ~= "table" then return false end
    for _, value in ipairs(w.tags) do
        if tostring(value):gsub("%*$", "") == tag then return true end
    end
    return false
end

local function new(hl, window_actions)
    local M = {}

    -- name -> { class, cmd, w, h, x, y }
    local pads = {}
    -- name -> address of the window claimed for it
    local live = {}
    -- name -> token, while a launch is in flight and its window has yet to appear.
    -- Expires after LAUNCH_TIMEOUT_MS so a launch that never produced a window
    -- cannot leave a class claim armed for whatever opens next, hours later.
    local launching = {}
    -- name -> true once the summoned window has actually held focus.
    --
    -- Autohide cannot simply be "this is not the active window": between unparking a
    -- scratchpad and focus arriving on it there is a window of exactly that shape,
    -- and hiding then would dismiss it as it appeared. Suppressing on a timer only
    -- moves the race, so instead a scratchpad becomes eligible to autohide by having
    -- been focused — a state it reaches by observation rather than by clock.
    local focused_once = {}
    -- name -> address that held focus immediately before the scratchpad was shown.
    -- Keeping the exact window matters for groups: an arbitrary workspace fallback
    -- may be a hidden member and would switch the visible tab on dismissal.
    local return_focus = {}
    -- name -> ordinary workspace underneath the scratchpad on its latest showing.
    -- Keep this after hiding: a child window can map on the special workspace just
    -- before the focus event dismisses it, then ask for its destination afterwards.
    local host_workspace = {}

    --------------------------------------------------------------------------------
    -- Window handles
    --------------------------------------------------------------------------------

    -- Addresses, not window objects: a handle held across events can outlive the
    -- window it names, and a stale address simply fails to resolve.
    local function window_at(address)
        if not address then return nil end
        for _, w in ipairs(hl.get_windows() or {}) do
            if w.address == address then return w end
        end
        return nil
    end

    local function window_for(name)
        local w = window_at(live[name])
        if not w then live[name] = nil end
        return w
    end

    -- A shown special workspace is the monitor's active_special_workspace, matched
    -- by name. Not by ID: Hyprland 0.57's Lua API reports `id = nil` for special
    -- workspaces (HL.Workspace.id is `integer|nil`), so an ID comparison never
    -- matches and a shown pad reads as hidden -- F9 then re-summons instead of
    -- dismissing. Special workspace names are unique, so the name is the identity.
    local function shown_monitor(w)
        local name = w and w.workspace and w.workspace.name
        if not name then return nil end

        for _, m in ipairs(hl.get_monitors() or {}) do
            local special = m.active_special_workspace
            if special and special.name == name then return m end
        end
    end

    local function is_shown(w)
        return shown_monitor(w) ~= nil
    end

    -- A `hyprctl reload` re-runs this config from scratch, so the table of claimed
    -- windows is gone while the windows themselves are still parked exactly where it
    -- left them. The special workspace plus the declared class is the record: the pad
    -- is the one window there of the class the pad launches. The class check is not a
    -- formality -- an application started from the drop-down inherits its workspace
    -- from Hyprland, and taking that window back as the pad would summon and focus it
    -- instead of the terminal.
    local function reclaim(name)
        local pad = pads[name]
        for _, w in ipairs(hl.get_windows() or {}) do
            local ws = w.workspace and w.workspace.name
            if ws == "special:" .. name and pad and w.class == pad.class then
                live[name] = w.address
                return w
            end
        end
    end

    local function claimed(address)
        for _, held in pairs(live) do
            if held == address then return true end
        end
        return false
    end

    local function declared_workspace_name(w)
        local workspace_name = w.workspace and w.workspace.name
        local name = workspace_name
            and workspace_name:match("^special:(.+)$")
        return name and pads[name] and name or nil
    end

    local function scratchpad_name(w)
        if not w then return nil end

        for name, address in pairs(live) do
            if address == w.address then return name end
        end

        local name = declared_workspace_name(w)
        local pad = name and pads[name]
        return pad and w.class == pad.class and name or nil
    end

    --------------------------------------------------------------------------------
    -- Geometry
    --------------------------------------------------------------------------------

    -- A pad can be pinned to the primary display, built-in panel, or a named output.
    -- The primary display is the monitor assigned to workspace 1, which this config
    -- declares as its default workspace. Unavailable targets fall back to the focused
    -- monitor. A pad without a target follows focus.
    local function is_builtin(monitor)
        local name = monitor.name or ""
        return name:match("^eDP") or name:match("^LVDS") or name:match("^DSI")
    end

    local function builtin_monitor()
        local first
        for _, m in ipairs(hl.get_monitors() or {}) do
            if is_builtin(m) then return m end
            if not first or (m.id or 0) < (first.id or 0) then first = m end
        end
        return first
    end

    local function primary_monitor()
        local workspace = hl.get_workspace and hl.get_workspace(1)
        if workspace and workspace.monitor then return workspace.monitor end

        -- Workspace 1 can briefly be absent while outputs are being reconciled. Its
        -- active monitor still gives us the same answer without coupling to a name.
        for _, monitor in ipairs(hl.get_monitors() or {}) do
            local active = monitor.active_workspace
            if active and active.id == 1 then return monitor end
        end
    end

    local function target_monitor(pad)
        if pad.monitor == "builtin" then return builtin_monitor() end
        if pad.monitor == "primary" then
            return primary_monitor() or hl.get_active_monitor()
        end
        if pad.monitor then
            for _, monitor in ipairs(hl.get_monitors() or {}) do
                if monitor.name == pad.monitor then return monitor end
            end
        end
        return hl.get_active_monitor()
    end

    -- Sizes and offsets are read as a share of the monitor when they are 0..1 and as
    -- logical pixels above that. A max extent makes the sizing fluid on a laptop but
    -- keeps a terminal at a readable width on an ultrawide. No extent may exceed the
    -- monitor itself, including an oversized absolute declaration.
    local function extent(value, available)
        if not value then return nil end
        if value <= 1 then return math.floor((available * value) + 0.5) end
        return math.floor(value)
    end

    -- Layer-shell panels contribute live reserved margins to their monitor. Reading
    -- that compositor-owned value keeps a top-anchored pad aligned whether the panel
    -- is shown or hidden, without mirroring visibility in a file or racing an IPC
    -- toggle. Hyprland exposes reserved margins in logical pixels.
    local function reserved_top(mon)
        local reserved = mon and mon.reserved
        local top = type(reserved) == "table" and tonumber(reserved.top) or nil
        return math.max(top or 0, 0)
    end

    -- Absolute logical geometry for a pad, or nil if no monitor could be resolved.
    -- Hyprland reports monitors in physical pixels; windows are placed in logical
    -- ones, hence the division by scale.
    local function layout(pad)
        local mon = target_monitor(pad)
        if not (mon and mon.width and mon.height) then return nil end

        local scale = mon.scale or 1
        local screen_w = math.floor(mon.width / scale)
        local screen_h = math.floor(mon.height / scale)

        local w = math.min(
            extent(pad.w, screen_w) or screen_w,
            extent(pad.max_w, screen_w) or screen_w
        )
        local h = math.min(
            extent(pad.h, screen_h) or screen_h,
            extent(pad.max_h, screen_h) or screen_h
        )
        local gap = extent(pad.gap, screen_h) or 0

        local x = (mon.x or 0) + math.floor((screen_w - w) / 2)
        local top_reservation = pad.respect_reserved and reserved_top(mon) or 0
        local y = (mon.y or 0) + (pad.anchor == "top"
            and top_reservation + gap
            or math.floor((screen_h - h) / 2))

        return { w = w, h = h, x = x, y = y, monitor = mon }
    end

    --------------------------------------------------------------------------------
    -- Showing and hiding
    --------------------------------------------------------------------------------

    -- The ordinary workspace in front of the user. NOT hl.get_active_workspace():
    -- while a scratchpad is up, focus is on a window that came out of a special
    -- workspace, and Hyprland reports that special workspace as the active one — so
    -- asking it where to put things back gives the answer "where they already are".
    -- The monitor tracks the two separately.
    local function visible_workspace()
        local mon = hl.get_active_monitor()
        local ws  = mon and mon.active_workspace
        if ws and ws.id then return ws end
        return hl.get_active_workspace()
    end

    local function workspace_under(name, w, monitor)
        monitor = monitor or shown_monitor(w)
        if monitor and monitor.active_workspace then
            host_workspace[name] = monitor.active_workspace
            return monitor.active_workspace
        end

        return host_workspace[name]
    end

    local function place(w, box)
        hl.dispatch(hl.dsp.window.float({ action = "on", window = w }))

        if box then
            hl.dispatch(hl.dsp.window.resize({ x = box.w, y = box.h, window = w }))
            hl.dispatch(hl.dsp.window.move({ x = box.x, y = box.y, window = w }))
        else
            hl.dispatch(hl.dsp.focus({ window = w }))
            hl.dispatch(hl.dsp.window.center())
        end
        hl.dispatch(hl.dsp.focus({ window = w }))
    end

    local function in_group(w)
        local group = w.group
        return (group and (group.size or 0) > 1) and true or false
    end

    -- Hyprland moves and floats a tab group as one unit, so summoning a window
    -- that sits in a group summons every tab beside it. A launched pad can be
    -- in one without anybody having put it there: Chrome forwards
    -- `--new-window` to its running browser process, so the exec rule that
    -- floats the launch never reaches the window, and it maps tiled -- straight
    -- into the focused tab group under group:auto_group. A summon therefore
    -- moves exactly one window: take it out of its group first, and if
    -- Hyprland refuses (the global `lockgroups`), leave everything where it is.
    local function detached(w)
        if not in_group(w) then return true end
        hl.dispatch(hl.dsp.window.move({ out_of_group = true, window = w }))
        return not in_group(w)
    end

    -- A special workspace is shown on whichever monitor is focused, and the ordinary
    -- workspace underneath is read from the same place, so a pad pinned to a monitor
    -- has to have that monitor focused before either happens. The window to restore
    -- on dismissal was recorded by its address before this, so moving focus here does
    -- not lose it.
    local function show(name, w)
        -- Grouped by someone else: not ours to move, and no longer our pad.
        if not detached(w) then
            live[name] = nil
            return
        end

        local box = layout(pads[name])
        if box and box.monitor and not box.monitor.focused then
            hl.dispatch(hl.dsp.focus({ monitor = box.monitor }))
        end

        focused_once[name] = nil
        host_workspace[name] = visible_workspace()
        -- `follow = false`, not `silent`: Hyprland's Lua window.move reads only
        -- `follow`, and a followed move shows the special on the monitor it last
        -- lived on -- which then counts as shown, so the toggle below that would
        -- bring it to this monitor never runs.
        hl.dispatch(hl.dsp.window.move({
            workspace = "special:" .. name,
            follow = false,
            window = w,
        }))
        if not is_shown(w) then
            hl.dispatch(hl.dsp.workspace.toggle_special(name))
        end
        place(w, box)
    end

    -- Something on the visible workspace to hand focus to, that is not itself a
    -- scratchpad on its way out.
    local function focus_fallback(leaving, workspace)
        local ws = workspace or visible_workspace()
        if not (ws and ws.id) then return nil end

        for _, window in ipairs(hl.get_windows() or {}) do
            local candidate = window.group and window.group.current or window
            if candidate.mapped and candidate.address ~= leaving
                and candidate.workspace and candidate.workspace.id == ws.id
                and not claimed(candidate.address)
            then
                return candidate
            end
        end
    end

    local function remember_return(name)
        local active = hl.get_active_window()
        return_focus[name] = active and not claimed(active.address)
            and active.address or nil
    end

    -- `next_focus` is where focus should end up. Parking a window leaves Hyprland's
    -- focus ON it, so without this the keyboard would still be pointed at a terminal
    -- that is no longer on screen — dismissing a scratchpad would swallow whatever
    -- was typed next.
    local function hide(name, w, next_focus)
        focused_once[name] = nil

        local shown_on = shown_monitor(w)
        local workspace = workspace_under(name, w, shown_on) or visible_workspace()
        local remembered = window_at(return_focus[name])
        if not (remembered and remembered.workspace and workspace
            and remembered.workspace.id == workspace.id)
        then
            remembered = nil
        end

        local restore = next_focus
            or remembered
            or focus_fallback(w.address, workspace)
        return_focus[name] = nil

        -- togglespecialworkspace acts on the focused monitor. Invoking it from a
        -- monitor the pad is not shown on transfers the named special workspace
        -- there instead of dismissing it, so close it from its owning monitor.
        if shown_on then
            if not shown_on.focused then
                hl.dispatch(hl.dsp.focus({ monitor = shown_on }))
            end
            hl.dispatch(hl.dsp.workspace.toggle_special(name))
        end
        window_actions.focus_exact(restore)
    end

    -- A freshly launched window is floated and sized by the exec rules, but it still
    -- has to be positioned, and it is not reliably addressable the instant it opens.
    local function adopt(name, w)
        live[name] = w.address
        hl.timer(function()
            local win = window_for(name)
            if win then
                show(name, win)
            end
        end, { timeout = 80, type = "oneshot" })
    end

    --------------------------------------------------------------------------------
    -- Public API
    --------------------------------------------------------------------------------

    --- Declare a scratchpad.
    ---
    --- `w`/`h`/`gap` are a share of the monitor at 0..1 and logical pixels above it.
    --- Optional `max_w`/`max_h` cap the resolved size using the same units.
    --- `anchor` is "top" or, by default, centred. A top anchor can set
    --- `respect_reserved` to sit below live panel reservations. `monitor` pins the pad
    --- to a named output; "primary" selects workspace 1's monitor and "builtin" the
    --- laptop panel. `dismiss_on_click_outside` hides the pad on a left click
    --- anywhere outside it, including bare wallpaper, where no focus change
    --- happens to dismiss it. Leave it off for apps whose popups (menus, autofill)
    --- can extend past the window's edge: a click on one would dismiss the pad.
    --- @param name string   also the special workspace it is parked in
    --- `handoff` marks a command that passes the launch to an already-running
    --- instance, so its window cannot be traced to the launch; see claim().
    --- @param spec table    { class, cmd, w, h, max_w?, max_h?, anchor?, gap?, monitor?, respect_reserved?, isolate?, handoff?, dismiss_on_click_outside? }
    function M.define(name, spec)
        pads[name] = spec
        if spec.dismiss_on_click_outside then M.watch_outside_clicks() end
    end

    --- Whether a window belongs to one of the declared scratchpads.
    ---
    --- The workspace check recovers ownership after a config reload, before the
    --- first toggle has had a chance to reclaim the window into `live`.
    function M.is_scratchpad(w)
        return scratchpad_name(w) ~= nil
    end

    -- An isolated scratchpad owns its special workspace outright. Applications
    -- opened from it inherit that workspace from Hyprland, so move any unclaimed
    -- window straight onto the ordinary workspace underneath.
    --
    -- Focus follows an app the user just launched, but not a stray being swept out
    -- from under a pad that is about to be summoned -- that one leaves silently, or
    -- the summon would hand the keyboard to the window it is evicting.
    local function move_out(w, name, follow)
        local destination = workspace_under(name, w) or visible_workspace()
        if not (destination and destination.id and destination.id > 0) then
            return
        end

        hl.dispatch(hl.dsp.window.move({
            workspace = tostring(destination.id),
            follow = follow and true or false,
            window = w,
        }))
    end

    -- Deliberately not gated on `mapped`: what makes a window a stray is where it
    -- sits, not how far along its map is, and a window still settling is exactly the
    -- one that most needs ejecting before the pad is summoned over it.
    --
    -- Hyprland maps every new window onto the focused monitor's shown special
    -- workspace, so an app launched a moment before a pad was summoned lands in
    -- the pad and would vanish with its dismissal. An isolated pad ejects
    -- everything. Any other pad keeps windows from its own process -- popups and
    -- dialogs it opened, which belong with it -- and ejects the rest; a window
    -- whose process cannot be told apart stays, as it did before.
    local function stray_of(w)
        if not w or claimed(w.address) then return nil end

        local name = declared_workspace_name(w)
        local pad = name and pads[name]
        if not pad then return nil end
        if pad.isolate then return name end

        local owner = window_for(name)
        if owner and owner.pid and w.pid and owner.pid ~= w.pid then return name end
        return nil
    end

    local function redirect_foreign_window(w)
        local name = stray_of(w)
        if name then move_out(w, name, true) end
    end

    -- Windows that mapped onto the pad's workspace while the redirect had nowhere to
    -- put them -- before the pad had ever been shown in this config generation, so no
    -- host workspace was known -- are still sitting there. Summoning the pad would
    -- reveal them stacked on top of it, so they leave first.
    local function evict_strays(name)
        if not pads[name] then return end

        for _, w in ipairs(hl.get_windows() or {}) do
            if stray_of(w) == name then move_out(w, name, false) end
        end
    end

    -- The claim on a window lasts only as long as the window still looks like a
    -- drop-down. A pad that has been pulled onto an ordinary workspace and tiled
    -- there, or absorbed into a tab group, has been repurposed as a regular
    -- window, and summoning it would drag it back into the special workspace --
    -- and since Hyprland moves a group whole, every tab beside it too. Tiled on an
    -- ordinary workspace is the same shape test open-link.sh uses to tell the
    -- drop-down from an ordinary browser window; a window parked in the pad's own
    -- special workspace is the pad by definition, floated or not.
    local function repurposed(w)
        if in_group(w) then return true end

        local id = w.workspace and w.workspace.id
        return (id and id > 0 and not w.floating) and true or false
    end

    -- A claimed window that has lost the drop-down shape has been taken over by
    -- the user. Release it; the next press launches a fresh one instead of
    -- hijacking theirs.
    local function claimed_window(name)
        local w = window_for(name) or reclaim(name)
        if w and not is_shown(w) and repurposed(w) then
            live[name] = nil
            return nil
        end
        return w
    end

    --- Summon the named scratchpad, or dismiss it if it is already up.
    function M.toggle(name)
        local pad = pads[name]
        if not pad then return end

        local w = claimed_window(name)
        if not w then
            -- Nothing to toggle yet. Rules do the floating and sizing so the window
            -- never flashes tiled at its natural size first — in resolved pixels,
            -- since an exec rule cannot express a share of a monitor.
            -- A second press while the first launch is still starting would
            -- launch a second window, and only one of them can be the pad.
            if launching[name] then return end
            local box = layout(pad)
            remember_return(name)
            local token = {}
            launching[name] = token
            hl.timer(function()
                if launching[name] ~= token then return end
                launching[name] = nil
                -- Nothing was recognised as this launch's window. Say so: if the
                -- command stops starting a fresh process (a wrapper, single-
                -- instance activation), the tag never arrives and every press
                -- would otherwise leave an orphan window without a word.
                hl.exec_cmd(("command -v notify-send >/dev/null && notify-send "
                    .. "'Scratchpad %s' 'Its launch produced no window it could recognise.'")
                    :format(name))
            end, { timeout = LAUNCH_TIMEOUT_MS, type = "oneshot" })
            hl.dispatch(hl.dsp.exec_cmd(pad.cmd, {
                tag = launch_tag(name),
                float = true,
                size = box and { box.w, box.h } or nil,
            }))
        elseif is_shown(w) then
            hide(name, w)
        else
            remember_return(name)
            evict_strays(name)
            show(name, w)
        end
    end

    --------------------------------------------------------------------------------
    -- Events
    --------------------------------------------------------------------------------

    -- Claim a launched window.
    --
    -- By default only the window carrying the launch's exec-rule tag: class alone
    -- would hand the pad to any same-class window that maps first, such as a
    -- terminal opened a moment before F9. A `handoff` pad's command passes the
    -- request to an already-running instance (Chrome, single-instance Electron),
    -- so Hyprland cannot trace it and no tag arrives; those fall back to class,
    -- but only while their own launch is in flight.
    --
    -- Both events matter: Electron and Chromium windows map with a placeholder
    -- class and are renamed a frame later, so window.open alone would miss them
    -- and window.class alone would miss everything else.
    local function claim(w)
        if not w or claimed(w.address) then return end
        for name, pad in pairs(pads) do
            local ours = has_tag(w, launch_tag(name))
                or (pad.handoff and launching[name] and w.class == pad.class)
            if ours and not window_for(name) then
                launching[name] = nil
                adopt(name, w)
                return
            end
        end
    end

    hl.on("window.open", function(w)
        claim(w)
        redirect_foreign_window(w)
    end)
    hl.on("window.class", claim)

    -- Any scratchpad that is up and is not what the user just focused goes away.
    hl.on("window.active", function()
        local active = hl.get_active_window()
        local address = active and active.address

        for name in pairs(live) do
            local w = window_for(name)
            if w and is_shown(w) then
                if w.address == address then
                    focused_once[name] = true
                elseif focused_once[name] then
                    -- Focus goes back to whatever the user just picked, which is the
                    -- very thing parking would otherwise take it away from.
                    hide(name, w, active)
                end
            end
        end
    end)

    -- A click on bare wallpaper or a gap moves no focus, so the window.active
    -- autohide above never sees it. Watch the button itself instead. The bind is
    -- non-consuming and transparent: the click still reaches whatever is under
    -- the cursor, and other mouse:272 binds still run. Clicks with modifiers held
    -- (window dragging) do not match it.
    local function contains(w, pos)
        local at, size = w.at, w.size
        if type(at) ~= "table" or type(size) ~= "table" then return true end
        return pos.x >= at.x and pos.x < at.x + size.x
            and pos.y >= at.y and pos.y < at.y + size.y
    end

    local function dismiss_outside_click()
        local pos = hl.get_cursor_pos()
        if not pos then return end

        for name in pairs(live) do
            local pad = pads[name]
            local w = pad and pad.dismiss_on_click_outside and window_for(name)
            if w and is_shown(w) and not contains(w, pos) then
                hide(name, w)
            end
        end
    end

    local watching_clicks = false
    function M.watch_outside_clicks()
        if watching_clicks then return end
        watching_clicks = true
        hl.bind("mouse:272", dismiss_outside_click, {
            non_consuming = true, transparent = true,
        })
    end

    -- Closing a scratchpad releases the name, so the next press launches a new one.
    hl.on("window.close", function(w)
        local address = w and w.address
        if not address then return end
        for name, held in pairs(live) do
            if held == address then
                live[name] = nil
                host_workspace[name] = nil
            end
        end
    end)

    return M
end

return { new = new }
