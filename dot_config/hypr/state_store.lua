-- state_store.lua — plain-data tables that outlive `hyprctl reload` or restarts.
--
-- Hyprland 0.57 builds a fresh Lua state on every reload, so package.loaded
-- (and every upvalue) is gone afterwards. State that must survive a reload but
-- not the compositor goes in `instance_path` (under the instance's runtime
-- directory, which vanishes at logout/reboot). State that must survive
-- restarts goes in `state_path` (under $XDG_STATE_HOME/hypr).
--
-- Only nil-free trees of strings, finite numbers, booleans and tables are
-- stored; anything else is dropped rather than written in a form that would
-- not read back.

local M = {}

local function key_literal(key)
    if type(key) == "string" then return ("[%q]"):format(key) end
    if type(key) == "number" and key == key and key ~= math.huge and key ~= -math.huge then
        return ("[%.17g]"):format(key)
    end
end

local function value_literal(value, depth)
    local kind = type(value)
    if kind == "string" then return ("%q"):format(value) end
    if kind == "boolean" then return tostring(value) end
    if kind == "number" then
        if value ~= value or value == math.huge or value == -math.huge then return nil end
        return ("%.17g"):format(value)
    end
    if kind == "table" and depth < 16 then
        local parts = {}
        for key, item in pairs(value) do
            local k, v = key_literal(key), value_literal(item, depth + 1)
            if k and v then parts[#parts + 1] = k .. "=" .. v end
        end
        table.sort(parts)
        return "{" .. table.concat(parts, ",") .. "}"
    end
end

--- Pure: the text `decode` turns back into an equal table.
function M.encode(data)
    return "return " .. (value_literal(data, 0) or "{}") .. "\n"
end

--- Pure: a table from `encode`'s text, or nil for anything else. The text runs
--- with an empty environment, so a tampered file can build tables but call
--- nothing.
function M.decode(text)
    if type(text) ~= "string" then return nil end
    local chunk = load(text, "state", "t", {})
    if not chunk then return nil end
    local ok, data = pcall(chunk)
    if ok and type(data) == "table" then return data end
end

--- The per-instance file for `name`, or nil outside a Hyprland session.
function M.instance_path(name, getenv)
    getenv = getenv or os.getenv
    local runtime, instance = getenv("XDG_RUNTIME_DIR"), getenv("HYPRLAND_INSTANCE_SIGNATURE")
    if not (runtime and runtime ~= "" and instance and instance ~= "") then return nil end
    return ("%s/hypr/%s/%s.lua"):format(runtime, instance, name)
end

--- The persistent file for `name` under $XDG_STATE_HOME/hypr, surviving
--- restarts and logouts. Nil when neither XDG_STATE_HOME nor HOME is set.
function M.state_path(name, getenv)
    getenv = getenv or os.getenv
    local state = getenv("XDG_STATE_HOME")
    if not (state and state ~= "") then
        local home = getenv("HOME")
        if not (home and home ~= "") then return nil end
        state = home .. "/.local/state"
    end
    return ("%s/hypr/%s.lua"):format(state, name)
end

function M.load(path)
    if not path then return nil end
    local file = io.open(path, "r")
    if not file then return nil end
    local text = file:read("a")
    file:close()
    return M.decode(text)
end

--- Atomic: a reader sees the old file or the new one, never half of one.
function M.save(path, data)
    if not path then return false end
    local temporary = path .. ".tmp"
    local file = io.open(temporary, "w")
    if not file then return false end
    local ok = file:write(M.encode(data))
    file:close()
    if not ok then os.remove(temporary); return false end
    return os.rename(temporary, path) == true
end

return M
