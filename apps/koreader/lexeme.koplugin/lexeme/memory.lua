--[[
Gives memory back to the Kindle once it's no longer needed.

KOReader kept the memory a book or a look-up had used after it was put away. crengine frees a
closed book, but the C allocator keeps the freed pages for the process; and Lua collects the
dictionary's and the covers' bitmaps only when its own small objects add up, so their memory waits
for a collection that seldom comes. Measured on a Paperwhite 5 (about 470 MB, much of it taken by
Amazon's own software): five long books opened and closed left KOReader at 95 MB in Home instead
of 32 MB, a dozen look-ups added 19 MB; with that, KOReader was killed laying out a long book, and
look-ups, which run the dictionary in a copy of the process, took minutes.

So when something big has been put away (a book, a look-up, covers), once nothing has been touched
for IDLE, one full collection runs and malloc_trim(0) hands the freed pages back to the system:
measured, 0.2-0.35 s for the collection and a few ms for the trim. A look every CHECK_S does the
same whenever KOReader has grown by GROWTH_KB since, whatever it was that grew it.
]]
local ffi = require("ffi")
local UIManager = require("ui/uimanager")
local time = require("ui/time")

-- Longer than Home's own wait before it collects (see main.lua), which then does it.
local IDLE = time.s(4)
local CHECK_S = 60
local GROWTH_KB = 8 * 1024

local Memory = {}

pcall(ffi.cdef, "int malloc_trim(size_t pad);")
local trim_ok, malloc_trim = pcall(function() return ffi.C.malloc_trim end)
if not trim_ok then malloc_trim = nil end

local installed = false
local last_input = 0
local scheduled = false
local clean_kb = 0
-- When memory was last asked to go back, and last given back.
local wanted_at, given_at = 0, 0

-- KOReader's resident memory, in KB.
local function residentKB()
    local f = io.open("/proc/self/statm")
    if not f then return 0 end
    local line = f:read("*l")
    f:close()
    local pages = line and tonumber(line:match("^%d+%s+(%d+)"))
    return pages and pages * 4 or 0
end

-- Hands back what was freed; after a full collection, or with `collect`, after running one.
function Memory.giveBack(collect)
    if collect then collectgarbage() end
    if malloc_trim then malloc_trim(0) end
    clean_kb = residentKB()
    given_at = UIManager:getTime()
end

local function run()
    local wait = IDLE - (UIManager:getTime() - last_input)
    if wait > 0 then
        UIManager:scheduleIn(time.to_s(wait), run)
        return
    end
    scheduled = false
    -- Given back meanwhile (Home does it after its own collections, see lexeme/engine.lua).
    if given_at >= wanted_at then return end
    Memory.giveBack(true)
end

-- Something big was put away: its memory goes back once the Kindle is left alone a moment.
function Memory.soon()
    wanted_at = UIManager:getTime()
    if scheduled then return end
    scheduled = true
    UIManager:scheduleIn(time.to_s(IDLE), run)
end

local function check()
    UIManager:scheduleIn(CHECK_S, check)
    if residentKB() > clean_kb + GROWTH_KB then Memory.soon() end
end

local function onInput()
    last_input = UIManager:getTime()
end

function Memory.install()
    if installed then return end
    installed = true
    last_input = UIManager:getTime()
    clean_kb = residentKB()
    UIManager.event_hook:register("InputEvent", onInput)
    UIManager:scheduleIn(CHECK_S, check)
end

return Memory
