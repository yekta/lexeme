-- Stands in for KOReader in the specs: a module that isn't Lexeme's own answers anything asked of it
-- with itself. Set package.loaded for the ones a spec looks at.
local anything = {}
local meta = { __index = function() return anything end, __call = function() return anything end }
setmetatable(anything, meta)

package.path = "lexeme.koplugin/?.lua;" .. package.path
table.insert(package.searchers or package.loaders, function() -- luacheck: ignore
    return function() return setmetatable({}, meta) end
end)

-- LuaJIT's, for a newer Lua.
math.atan2 = math.atan2 or math.atan -- luacheck: ignore
unpack = unpack or table.unpack -- luacheck: ignore
loadstring = loadstring or load -- luacheck: ignore

-- KOReader's `extend` and `new`, for the views.
local function class(base)
    base = base or {}
    function base:extend(o)
        o = o or {}
        return setmetatable(o, { __index = self })
    end
    function base:new(o)
        o = setmetatable(o or {}, { __index = self })
        if o.init then o:init() end
        return o
    end
    return base
end
package.loaded["ui/widget/container/inputcontainer"] = class()

local StandIn = { failures = 0, class = class }

StandIn.settings = {}
G_reader_settings = { -- luacheck: ignore
    readSetting = function(_, key) return StandIn.settings[key] end,
    saveSetting = function(_, key, value) StandIn.settings[key] = value end,
    delSetting = function(_, key) StandIn.settings[key] = nil end,
    isTrue = function(_, key) return StandIn.settings[key] == true end,
    nilOrTrue = function(_, key) return StandIn.settings[key] ~= false end,
}

function StandIn.check(name, expected, got)
    if expected == got then
        print("ok   " .. name)
        return
    end
    StandIn.failures = StandIn.failures + 1
    print(string.format("FAIL %s: expected %s, got %s", name, tostring(expected), tostring(got)))
end

function StandIn.done()
    os.exit(StandIn.failures == 0 and 0 or 1)
end

return StandIn
