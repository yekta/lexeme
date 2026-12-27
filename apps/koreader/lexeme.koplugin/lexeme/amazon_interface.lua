--[[
Settings > Device options > Stop Amazon's interface: KOReader runs with Amazon's Home and reader (one app)
stopped, as koreader.sh does with --framework_stop, which leaves it more memory.

koreader.sh decides that before KOReader starts, so it gets a few lines that look for a file Lexeme keeps
while the setting is on; that way it holds however KOReader is opened. A KOReader update replaces
koreader.sh, and the lines are added again at the next start. A restart in place keeps the mode KOReader
was opened in: changing it takes closing KOReader (relaunch.sh opens it again).
]]
local DataStorage = require("datastorage")
local Device = require("device")
local UIManager = require("ui/uimanager")
local ffi = require("ffi")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")

pcall(ffi.cdef, "int getppid(void);")

local AmazonInterface = {}

local FLAG = "settings/lexeme_stop_amazon_interface"
-- What follows koreader.sh's reading of its own --framework_stop and --asap.
local BEFORE = "\n# If we were started by KUAL (either Kindlet or Booklet)"
local LINES = [[

# Added by Lexeme: Settings > Device options > Stop Amazon's interface.
if [ "${STOP_FRAMEWORK}" = "no" ] && [ -e "${KOREADER_DIR}/]] .. FLAG .. [[" ]; then
    STOP_FRAMEWORK="yes"
    NO_SLEEP="no"
    REEXEC_FLAGS="--framework_stop"
    [ "${FROM_KUAL}" = "no" ] || REEXEC_FLAGS="--kual --framework_stop"
fi
]]

local turned_off = false

local function folder()
    return DataStorage:getFullDataDir()
end

local function flagPath()
    return folder() .. "/" .. FLAG
end

local function readAll(path)
    local file = io.open(path, "rb")
    if not file then return nil end
    local text = file:read("*a")
    file:close()
    return text
end

local function writeAll(path, text)
    local file = io.open(path, "wb")
    if not file then return false end
    local ok = file:write(text)
    return file:close() and ok and readAll(path) == text
end

-- koreader.sh with the lines added, or nil if this version of it has no place for them.
local function withLines(script)
    if script:find(LINES, 1, true) then return script end
    local at = script:find(BEFORE, 1, true)
    if not at then return nil end
    return script:sub(1, at - 1) .. LINES .. script:sub(at)
end

local function addLines()
    local path = folder() .. "/koreader.sh"
    local script = readAll(path)
    local changed = script and withLines(script)
    if not changed then return false end
    if changed == script then return true end
    local new = path .. ".new"
    if writeAll(new, changed) and os.execute(("sh -n '%s'"):format(new)) == 0 and os.rename(new, path) then
        return true
    end
    os.remove(new)
    logger.warn("Lexeme: koreader.sh couldn't be changed")
    return false
end

local available
function AmazonInterface.available()
    if available ~= nil then return available end
    local script = Device:isKindle() and lfs.attributes("/etc/upstart", "mode") == "directory"
        and readAll(folder() .. "/koreader.sh")
    available = script and withLines(script) ~= nil or false
    return available
end

function AmazonInterface.isStopped()
    return os.getenv("STOP_FRAMEWORK") == "yes"
end

-- The setting, which counts from the next time KOReader is opened.
function AmazonInterface.stops()
    return lfs.attributes(flagPath(), "mode") == "file"
end

-- Whether the setting was saved.
function AmazonInterface.setStops(on)
    if on then
        turned_off = false
        return addLines() and writeAll(flagPath(), "")
    end
    os.remove(flagPath())
    turned_off = not AmazonInterface.stops()
    return turned_off
end

-- "stop" or "start" while the setting waits for KOReader to be opened again. KOReader opened with
-- --framework_stop by hand isn't waiting for anything.
function AmazonInterface.pending()
    if AmazonInterface.stops() then return not AmazonInterface.isStopped() and "stop" or nil end
    return turned_off and AmazonInterface.isStopped() and "start" or nil
end

-- After a KOReader update.
local kept = false
function AmazonInterface.keep()
    if kept then return end
    kept = true
    if AmazonInterface.stops() then addLines() end
end

-- Restarts KOReader once its screens are closed, without Amazon's interface if that's waiting.
function AmazonInterface.restart()
    if AmazonInterface.pending() ~= "stop" then return UIManager:restartKOReader() end
    require("lexeme/leaving").restarting()
    -- From /var/tmp, as koreader.sh runs, so nothing holds the Kindle's storage open.
    local script = "/var/tmp/lexeme-relaunch.sh"
    local plugin = debug.getinfo(1, "S").source:match("^@(.*)/lexeme/[^/]*$")
    os.execute(("cp '%s/relaunch.sh' %s && setsid sh %s %d '%s' </dev/null >/dev/null 2>&1 &"):format(
        plugin, script, script, ffi.C.getppid(), folder()))
end

return AmazonInterface
