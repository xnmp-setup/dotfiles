-- gaps.lua — step the tiling gaps up and down at runtime (Super+Alt+-/=).
--
-- Gaps move in whole multiples of the configured base, so inner and outer keep
-- their configured proportion at every step, and level 1 is exactly the config
-- file's values. The current level is read back from Hyprland on every press
-- rather than kept here, so a config reload (which restores the base values)
-- can never leave this module out of step.

local sides = require("floating_snap").sides

local M = {}

M.MAX_LEVEL = 12
M.NOTICE_MS = 3000

-- The level a reported gaps_in corresponds to: the nearest whole multiple of
-- the base, clamped to the supported range.
function M.level_of(gaps_in, base_in)
    if not base_in or base_in <= 0 then return 1 end
    local current = sides(gaps_in)
    local widest = math.max(current.top, current.right, current.bottom, current.left)
    local level = math.floor(widest / base_in + 0.5)
    return math.max(0, math.min(M.MAX_LEVEL, level))
end

-- The gaps one step from `level` in `direction` (+1 or -1), or nil at a limit.
function M.step(level, direction, base)
    local next_level = level + direction
    if next_level < 0 or next_level > M.MAX_LEVEL then return nil end
    return {
        gaps_in = base.gaps_in * next_level,
        gaps_out = base.gaps_out * next_level,
    }
end

--- @param options table|nil {
---   blocked = function(): a message when gaps would have no visible effect
---     (an untiled workspace), else nil. The press then shows the message and
---     leaves the gaps alone, instead of silently stepping them to a limit.
--- }
function M.new(hl, base, options)
    local blocked = options and options.blocked or function() end

    -- The binds repeat while held, so a notice still on screen is not repeated.
    -- Hyprland's own notifications need no daemon or notify-send.
    local notice
    local function notify(text)
        pcall(function()
            if notice and notice:is_alive() then return end
            notice = hl.notification.create({ text = text, timeout = M.NOTICE_MS, icon = "info" })
        end)
    end

    local function adjust(direction)
        return function()
            local message = blocked()
            if message then
                notify(message)
                return false
            end
            local ok, reported = pcall(hl.get_config, "general.gaps_in")
            local level = M.level_of(ok and reported or base.gaps_in, base.gaps_in)
            local gaps = M.step(level, direction, base)
            if not gaps then return false end
            hl.config({ general = gaps })
            return true
        end
    end

    return {
        widen = adjust(1),
        narrow = adjust(-1),
    }
end

return M
