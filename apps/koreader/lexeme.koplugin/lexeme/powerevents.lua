--[[
Keeps KOReader hearing the Kindle's power events (going to sleep, waking up, charging) when the
process passing them on dies.

KOReader starts a small process of its own that runs lipc-wait-event and passes the events on
through a pipe. When the Kindle can't find memory for something, the kernel picks the process it
would rather lose, KOReader, and kills one of its children in its place: this one, or a
dictionary look-up. The pipe then read as ended on every look and KOReader's input loop went round
without pause, logging the error each time: on a Paperwhite 5, over a thousand lines a second and
a Kindle slow at everything until KOReader was restarted. The dead pipe is closed and another
helper started; when one can't be started yet, it's tried again later, less and less often.
]]
local logger = require("logger")
local UIManager = require("ui/uimanager")

local PowerEvents = {}

local EPIPE = 32
local FIRST_RETRY_S, MAX_RETRY_S = 10, 300

local installed = false

function PowerEvents.install()
    if installed then return end
    installed = true
    local Device = require("device")
    local input = Device.input
    local raw = input and input.input
    if not (Device:isKindle() and raw and raw.waitForEvent and not raw.is_ffi) then return end

    local restarting, retry_s = false, FIRST_RETRY_S
    local function restart()
        if input.opened_devices["fake_events"] then
            restarting = false
            return
        end
        local ok, err = pcall(input.open, input, "fake_events")
        if ok then
            logger.info("Lexeme: the power events helper started again")
            restarting, retry_s = false, FIRST_RETRY_S
        else
            logger.warn("Lexeme: couldn't start the power events helper:", err)
            UIManager:scheduleIn(retry_s, restart)
            retry_s = math.min(retry_s * 2, MAX_RETRY_S)
        end
    end

    -- Everything waitForEvent returns goes back as it came: a third value says which timer expired,
    -- and without it KOReader never saw its hold timer go off, so every hold ended as a tap.
    local function checked(ok, ev, ...)
        if ok == false and ev == EPIPE and not restarting and input.opened_devices["fake_events"] then
            logger.warn("Lexeme: the power events helper stopped")
            restarting = true
            input:close("fake_events")
            UIManager:nextTick(restart)
        end
        return ok, ev, ...
    end
    local wait = raw.waitForEvent
    raw.waitForEvent = function(...)
        return checked(wait(...))
    end
end

return PowerEvents
