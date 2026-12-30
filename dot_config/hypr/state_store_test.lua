-- Run: lua state_store_test.lua
package.path = (arg[0]:match("^(.*)/") or ".") .. "/?.lua;" .. package.path
local store = require("state_store")

local checks, failures = 0, 0
local function check(name, ok)
    checks = checks + 1
    if not ok then failures = failures + 1; io.write("FAIL  ", name, "\n") end
end

local function deep_equal(a, b)
    if type(a) ~= type(b) then return false end
    if type(a) ~= "table" then return a == b end
    for k, v in pairs(a) do if not deep_equal(v, b[k]) then return false end end
    for k in pairs(b) do if a[k] == nil then return false end end
    return true
end

local state = {
    modes = { [1] = { owned = { ["0x55c8"] = true, ["42"] = true }, suspended = false } },
    pending_tile = {},
    geometries = { [1] = { ["42"] = { x = -13, y = 1491, w = 1/3, h = 1376 } } },
    names = { 'quote " and \\ backslash', "new\nline" },
}
check("encode/decode round-trips plain state", deep_equal(store.decode(store.encode(state)), state))
check("decode of nothing is nil", store.decode(nil) == nil)
check("decode of garbage is nil", store.decode("return {") == nil)
check("decode of a non-table is nil", store.decode("return 5") == nil)
check("decoded text cannot call out", store.decode("return { os.exit() }") == nil)
check("decode of a runaway file is nil", store.decode("error('x')") == nil)

local odd = store.decode(store.encode({ nan = 0/0, inf = math.huge, fn = print, ok = 1, [0/0 ~= 0/0 and 1.5 or 2] = true }))
check("non-finite numbers and functions are dropped", odd.nan == nil and odd.inf == nil and odd.fn == nil)
check("the rest survives", odd.ok == 1 and odd[1.5] == true)

local cycle = {}; cycle.self = cycle
check("a cycle encodes without hanging", store.decode(store.encode(cycle)) ~= nil)

local big = {}
for i = 1, 20000 do big[tostring(i)] = { x = i, y = i } end
check("large state round-trips", deep_equal(store.decode(store.encode(big)), big))

local env = function(values) return function(k) return values[k] end end
check("no path outside a Hyprland session",
    store.instance_path("m", env({ XDG_RUNTIME_DIR = "/run/user/1" })) == nil)
check("no path with an empty signature",
    store.instance_path("m", env({ XDG_RUNTIME_DIR = "/run/user/1", HYPRLAND_INSTANCE_SIGNATURE = "" })) == nil)
check("the path is per instance",
    store.instance_path("m", env({ XDG_RUNTIME_DIR = "/r", HYPRLAND_INSTANCE_SIGNATURE = "sig" })) == "/r/hypr/sig/m.lua")
check("state_path prefers XDG_STATE_HOME",
    store.state_path("u", env({ XDG_STATE_HOME = "/s", HOME = "/h" })) == "/s/hypr/u.lua")
check("state_path falls back to HOME/.local/state",
    store.state_path("u", env({ XDG_STATE_HOME = "", HOME = "/h" })) == "/h/.local/state/hypr/u.lua")
check("state_path is nil without XDG_STATE_HOME or HOME",
    store.state_path("u", env({})) == nil)

local dir = os.tmpname(); os.remove(dir)
local path = dir .. ".lua"
check("save then load round-trips", store.save(path, state) and deep_equal(store.load(path), state))
os.remove(path)
check("load of a missing file is nil", store.load(path) == nil)
check("save to an unwritable place fails cleanly", store.save("/nonexistent/dir/x.lua", state) == false)
check("save and load with no path are no-ops", store.save(nil, state) == false and store.load(nil) == nil)

io.write(("%d checks, %d failures\n"):format(checks, failures))
os.exit(failures == 0 and 0 or 1)
