-- minimize_bridge.lua — where build-minimize-bridge.sh leaves the compiled
-- plugins/minimize_bridge.cpp for the running Hyprland.

local M = {}

-- Named after the Hyprland commit it was built for, which is also how the
-- instance signature starts, so a plugin left over from before an upgrade is
-- never picked up. Nil outside a Hyprland session.
---@param getenv? fun(name: string): string|nil
---@return string|nil
function M.path(getenv)
    getenv = getenv or os.getenv
    local commit = (getenv("HYPRLAND_INSTANCE_SIGNATURE") or ""):match("^(%x+)_")
    local cache = getenv("XDG_CACHE_HOME")
    if not cache or cache == "" then
        local home = getenv("HOME")
        cache = home and home ~= "" and home .. "/.cache"
    end
    if not (commit and cache) then return nil end
    return ("%s/hypr/minimize_bridge-%s.so"):format(cache, commit)
end

-- Declares the plugin while the config is being read. Hyprland reloads the
-- config whenever it loads a plugin; declared here that happens before
-- `hyprland.start`, whereas `hyprctl plugin load` afterwards would reset the
-- night shader and cancel a session restore. Without a built plugin this does
-- nothing, and apps' minimize buttons stay inert.
function M.declare(hl, getenv)
    local path = M.path(getenv)
    local file = path and io.open(path, "r")
    if not file then return false end
    file:close()
    hl.plugin.load(path)
    return true
end

return M
