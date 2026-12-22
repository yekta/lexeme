--[[
What happens when a Lexeme screen fails while drawing or taking a tap. KOReader treats an error there as
fatal and quits. Here the error goes to KOReader's log with its traceback, the screen closes with a short
message, and the page under it is back. Home can't close (KOReader's file browser is under it): it shows
a plain page with the way out instead.
]]
local Device = require("device")
local UIManager = require("ui/uimanager")
local logger = require("logger")
local time = require("ui/time")

local D = require("lexeme/draw")

local Fault = {}

-- A screen that fails again this soon after the last one of its kind closes without its own closing,
-- which could open it again. Home, drawn over and over, doesn't log the same error again this soon.
local AGAIN = time.s(60)

function Fault.trace(err)
    return debug.traceback(tostring(err), 2)
end

local function log(err)
    logger.err("Lexeme:", err)
end

function Fault.isShown(view)
    for _, window in ipairs(UIManager._window_stack or {}) do
        if window.widget == view then return true end
    end
    return false
end

-- KOReader ignores input while it lays a book out: an error there would leave it so, with no tap taken any
-- more. Asleep, it's left as it is.
local function takeInput()
    if Device.screen_saver_mode then return end
    Device.input:inhibitInput(false)
    Device:setIgnoreInput(false)
end

local failed_at = {}
local function close(view, err)
    log(err)
    if view.faulted then return end
    view.faulted = true
    local class = getmetatable(view)
    class = class and class.__index or view
    local now = time.now()
    local again = failed_at[class] and now - failed_at[class] < AGAIN
    failed_at[class] = now
    UIManager:nextTick(function()
        local was_shown = Fault.isShown(view)
        if was_shown and (view.closeAfterFault or not again) then
            local ok, close_err = xpcall(view.closeAfterFault or view.close, Fault.trace, view, "ui")
            if not ok then
                takeInput()
                log(close_err)
            end
        end
        if Fault.isShown(view) then UIManager:close(view, "ui") end
        view.faulted = nil
        if view.toast then return end
        local message = was_shown and "Something went wrong, so this closed." or "Something went wrong."
        require("lexeme/toast").show(message, 4)
    end)
end

-- `view` failed while taking an event.
function Fault.handling(view, err)
    takeInput()
    if not view.stays_open then return close(view, err) end
    log(err)
    UIManager:nextTick(function() require("lexeme/toast").show("Something went wrong.", 4) end)
end

local function paintPlain(view, bb)
    local r = view.dimen
    D.rect(bb, r.x, r.y, r.w, r.h, D.WHITE)
    D.textCenter(bb, r.x + r.w / 2, r.y + D.s(600), D.face("bold", 40), "Something went wrong")
    local w, h = D.s(560), D.s(110)
    local x, y = r.x + math.floor((r.w - w) / 2), r.y + D.s(700)
    for _, way in ipairs(view:waysOut()) do
        D.border(bb, x, y, w, h, D.s(3), D.BLACK, D.s(55))
        D.textCenter(bb, r.x + r.w / 2, y + D.s(67), D.face("medium", 36), way.text)
        view:hit(x, y, w, h, way.callback)
        y = y + h + D.s(40)
    end
end

-- `view` failed while drawing itself on `bb`. No message on Home: it would have Home drawn, and fail, again.
function Fault.painting(view, err, bb)
    if not view.stays_open then return close(view, err) end
    local now = time.now()
    if view.logged ~= err or now - view.logged_at >= AGAIN then
        view.logged, view.logged_at = err, now
        log(err)
    end
    view.hits, view.drags = {}, {}
    local ok, plain_err = xpcall(paintPlain, Fault.trace, view, bb)
    if not ok then log(plain_err) end
end

-- What's drawn over the page (the footer, the selection's marks): left out while it fails, and after
-- the second time until the next book.
function Fault.guarded(module)
    local paint, failures = module.paintTo, 0
    module.paintTo = function(...)
        if failures == 2 then return end
        local ok, err = xpcall(paint, Fault.trace, ...)
        if ok then return end
        failures = failures + 1
        log(err)
    end
    return module
end

return Fault
