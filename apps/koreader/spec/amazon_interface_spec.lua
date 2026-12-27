-- Stopping Amazon's interface, on a Kindle played by a folder: run with
-- `lua spec/amazon_interface_spec.lua` from apps/koreader.
package.path = "spec/?.lua;" .. package.path
local S = require("stand_in")

local function output(command)
    local pipe = io.popen(command)
    local text = pipe:read("*a")
    pipe:close()
    return (text:gsub("%s+$", ""))
end
local function write(path, text)
    local file = assert(io.open(path, "wb"))
    file:write(text)
    file:close()
end
local function read(path)
    local file = io.open(path, "rb")
    if not file then return nil end
    local text = file:read("*a")
    file:close()
    return text
end

local root = output("mktemp -d")
assert(root:match("^/.*/"))
local ko, bin = root .. "/ko", root .. "/bin"
os.execute(("mkdir -p '%s/settings' '%s'"):format(ko, bin))

local script = ko .. "/koreader.sh"
local flag = ko .. "/settings/lexeme_stop_amazon_interface"
-- koreader.sh's reading of its flags, then what it would run.
local STOCK = ([[#!/bin/sh
KOREADER_DIR="%s"
STOP_FRAMEWORK="no"
FROM_KUAL="no"
if [ "${1}" = "--kual" ]; then FROM_KUAL="yes"; shift 1; fi
if [ "${1}" = "--framework_stop" ]; then STOP_FRAMEWORK="yes"; fi

# If we were started by KUAL (either Kindlet or Booklet), we have a few more things to do...
echo "stopped=${STOP_FRAMEWORK}${REEXEC_FLAGS}" | tee "${KOREADER_DIR}/opened"
]]):format(ko)
write(script, STOCK)

local env = {}
local getenv = os.getenv
os.getenv = function(name) -- luacheck: ignore
    if name == "STOP_FRAMEWORK" then return env.STOP_FRAMEWORK end
    return getenv(name)
end
package.loaded["datastorage"] = { getFullDataDir = function() return ko end }
package.loaded["device"] = { isKindle = function() return true end }
package.loaded["libs/libkoreader-lfs"] = { attributes = function(path)
    if path == "/etc/upstart" then return "directory" end
    return read(path) and "file" or nil
end }
local execute = os.execute
os.execute = function(command) -- luacheck: ignore
    local ok = execute(command)
    return (ok == true or ok == 0) and 0 or 1
end

local function fresh()
    package.loaded["lexeme/amazon_interface"] = nil
    return require("lexeme/amazon_interface")
end
local function open(flags) return output(("sh '%s' %s"):format(script, flags or "")) end

local Interface = fresh()
S.check("offered on a Kindle", true, Interface.available())
S.check("off at first", false, Interface.stops())
S.check("turned on", true, Interface.setStops(true))
S.check("it waits for KOReader to be opened again", "stop", Interface.pending())
S.check("opened, KOReader stops the interface", "stopped=yes--framework_stop", open("--asap"))
S.check("from KUAL too", "stopped=yes--kual --framework_stop", open("--kual"))
local changed = read(script)
Interface.setStops(true)
S.check("the lines are added once", changed, read(script))
S.check("turned off, nothing waits", nil, Interface.setStops(false) and Interface.pending())
S.check("opened, the interface stays", "stopped=no", open("--asap"))

Interface.setStops(true)
env.STOP_FRAMEWORK = "yes"
S.check("on and stopped, nothing waits", nil, Interface.pending())
Interface.setStops(false)
S.check("turned off, it waits for KOReader to be closed", "start", Interface.pending())
S.check("stopped by hand, nothing waits", nil, fresh().pending())

fresh().setStops(true)
write(script, STOCK)
fresh().keep()
S.check("after a KOReader update the lines come back", changed, read(script))
fresh().setStops(false)
write(script, STOCK)
fresh().keep()
S.check("but not when it's off", STOCK, read(script))

write(script, "#!/bin/sh\necho another\n")
S.check("a koreader.sh with no place for them isn't offered it", false, fresh().available())
S.check("nor changed", false, fresh().setStops(true))
S.check("and the setting stays off", nil, read(flag))

-- relaunch.sh, with seconds that pass at once.
write(script, STOCK)
local function command(name, text)
    write(bin .. "/" .. name, "#!/bin/sh\n" .. text .. "\n")
    execute(("chmod +x '%s/%s'"):format(bin, name))
end
local function relaunch(status, battery, reader)
    os.remove(ko .. "/opened")
    os.remove(ko .. "/crash.log")
    command("sleep", "exit 0")
    command("status", "echo lab126_gui " .. status)
    command("lipc-get-prop", "echo " .. battery)
    command("pidof", "exit " .. (reader and 0 or 1))
    execute(("PATH='%s':\"$PATH\" sh lexeme.koplugin/relaunch.sh 99999999 '%s' >/dev/null 2>&1"):format(bin, ko))
    return read(ko .. "/opened")
end
S.check("with the services up, KOReader opens again", "stopped=yes\n", relaunch("start/running", 80))
S.check("not while they're coming up", nil, relaunch("start/pre-start", 80))
S.check("and the log says why", true, (read(ko .. "/crash.log") or ""):find("services", 1, true) ~= nil)
S.check("nor before the battery can be read", nil, relaunch("start/running", "''"))
S.check("nor over a KOReader opened by hand", nil, relaunch("start/running", 80, true))

execute(("rm -r '%s'"):format(root))
S.done()
