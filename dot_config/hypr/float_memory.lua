-- float_memory.lua — reopen an app's float where it was last closed.
--
-- When a window that untiled mode floated is closed, its box is remembered
-- per app (window class) as a cell: fractions of its monitor's work area, so
-- the spot carries over to a monitor of another size or scale. The next window
-- of that class to open on an untiled workspace goes back to that cell on
-- whichever monitor it opened on; an app with no memory falls through to the
-- caller's default placement.
--
-- Memory outlives the compositor (a file under $XDG_STATE_HOME), unlike
-- untiled mode's own per-instance state: "where I last closed it" should
-- survive a logout. Without the file (first run, unwritable state dir) the
-- module works from memory only and nothing else changes.

local M = {}

M.MAX_ENTRIES = 256
-- Electron and Chromium map under a placeholder class and are renamed a frame
-- later; a rename this soon after opening still counts as the opening.
M.RENAME_GRACE_S = 2

--------------------------------------------------------------------------------
-- Pure domain
--------------------------------------------------------------------------------

local function finite(n)
    return type(n) == "number" and n == n and n ~= math.huge and n ~= -math.huge
end

--- The app identity a position is remembered under, or nil.
function M.key(window)
    local class = window and window.class
    if type(class) == "string" and class ~= "" then return class end
end

--- Pure: `cell` pulled fully onto the work area, or nil if it is not a cell.
--- A cell that hung off a larger monitor, or a hand-edited file, must still
--- put the window somewhere it can be seen and grabbed.
function M.clamp(cell)
    if type(cell) ~= "table" then return nil end
    local x, y, w, h = cell.x, cell.y, cell.w, cell.h
    if not (finite(x) and finite(y) and finite(w) and finite(h)) or w <= 0 or h <= 0 then
        return nil
    end
    w, h = math.min(w, 1), math.min(h, 1)
    return {
        x = math.max(0, math.min(x, 1 - w)),
        y = math.max(0, math.min(y, 1 - h)),
        w = w,
        h = h,
    }
end

--- Pure: only well-formed entries of a loaded or foreign table.
function M.sanitize(data)
    local clean = {}
    if type(data) ~= "table" then return clean end
    for key, entry in pairs(data) do
        local cell = type(entry) == "table" and M.clamp(entry.cell)
        if type(key) == "string" and key ~= "" and cell and finite(entry.t) then
            clean[key] = { cell = cell, t = entry.t }
        end
    end
    return clean
end

--- Pure: a new memory with `key` at `cell`, last used at `now`, holding at most
--- `limit` apps (least recently closed dropped first). The input is untouched.
function M.record(memory, key, cell, now, limit)
    limit = limit or M.MAX_ENTRIES
    cell = M.clamp(cell)
    if type(key) ~= "string" or key == "" or not cell or not finite(now) then return memory end

    local entries = {}
    for k, entry in pairs(memory) do
        if k ~= key then entries[#entries + 1] = { key = k, entry = entry } end
    end
    table.sort(entries, function(a, b)
        if a.entry.t ~= b.entry.t then return a.entry.t > b.entry.t end
        return a.key < b.key
    end)

    local result = { [key] = { cell = cell, t = now } }
    for i = 1, math.min(#entries, limit - 1) do
        result[entries[i].key] = entries[i].entry
    end
    return result
end

--- Pure: the remembered cell for `key`, or nil.
function M.lookup(memory, key)
    local entry = key and memory[key]
    return entry and M.clamp(entry.cell) or nil
end

--------------------------------------------------------------------------------
-- Hyprland adapter
--------------------------------------------------------------------------------

local function box_of(window)
    local at, size = window.at, window.size
    if not (type(at) == "table" and type(size) == "table") then return nil end
    local x, y, w, h = tonumber(at.x), tonumber(at.y), tonumber(size.x), tonumber(size.y)
    if not (x and y and w and h) or w <= 0 or h <= 0 then return nil end
    return { x = x, y = y, w = w, h = h }
end

function M.default_path(getenv)
    getenv = getenv or os.getenv
    local state = getenv("XDG_STATE_HOME")
    if not (state and state ~= "") then
        local home = getenv("HOME")
        if not (home and home ~= "") then return nil end
        state = home .. "/.local/state"
    end
    return state .. "/hypr/float_positions.lua"
end

--- @param options table {
---   geometry = function(monitor): area, inset (floating_snap.live_geometry),
---   cell_to_box, box_to_cell = floating_snap's conversions,
---   load = function(): table|nil, save = function(table),
---   now = function(): seconds (os.time),
--- }
function M.new(hl, options)
    local now = options.now or os.time
    local memory = M.sanitize(options.load and options.load())
    -- address -> opened-at, for windows placed by default that may still be
    -- renamed to their real class.
    local unplaced = {}

    local function monitor_of(window)
        return window.monitor or hl.get_active_monitor()
    end

    local function apply(window, cell)
        local monitor = monitor_of(window)
        if not monitor then return false end
        local area, inset = options.geometry(monitor)
        local box = options.cell_to_box(area, inset, cell)
        hl.dispatch(hl.dsp.window.resize({ x = box.w, y = box.h, window = window }))
        hl.dispatch(hl.dsp.window.move({ x = box.x, y = box.y, window = window }))
        return true
    end

    --- Put a just-opened float at its app's last spot. False when there is
    --- none (the caller places it), or the window asked for fullscreen.
    local function place(window)
        if not window or (tonumber(window.fullscreen) or 0) ~= 0 then return false end
        local cell = M.lookup(memory, M.key(window))
        if cell and apply(window, cell) then
            if window.address then unplaced[window.address] = nil end
            return true
        end
        if window.address then unplaced[window.address] = now() end
        return false
    end

    --- A window renamed right after opening gets its real class's spot.
    local function renamed(window)
        local opened = window and window.address and unplaced[window.address]
        if not opened then return false end
        unplaced[window.address] = nil
        if now() - opened > M.RENAME_GRACE_S then return false end
        if not (window.mapped and window.floating) then return false end
        local cell = M.lookup(memory, M.key(window))
        return cell ~= nil and apply(window, cell)
    end

    --- Remember a closing float's spot under its class.
    local function closing(window)
        if not window then return end
        if window.address then unplaced[window.address] = nil end
        local key = M.key(window)
        local box = window.floating and (tonumber(window.fullscreen) or 0) == 0 and box_of(window)
        local monitor = box and monitor_of(window)
        if not (key and monitor) then return end
        local area, inset = options.geometry(monitor)
        local updated = M.record(memory, key, options.box_to_cell(area, inset, box), now())
        if updated ~= memory then
            memory = updated
            if options.save then options.save(memory) end
        end
    end

    return { place = place, renamed = renamed, closing = closing }
end

return M
