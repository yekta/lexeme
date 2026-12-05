--[[
Exit KOReader goes back to Amazon's Home, which takes the Kindle about 75 s to start, with nothing
new on the screen meanwhile. Lexeme leaves a message there: painted as KOReader closes its screen,
it stays until Amazon's Home replaces it. Restarting KOReader doesn't show it.
]]
local Device = require("device")
local Screen = Device.screen

local D = require("lexeme/draw")

local Leaving = {}

local function paint()
    local bb = Screen.bb
    local w, h = Screen:getWidth(), Screen:getHeight()
    D.rect(bb, 0, 0, w, h, D.WHITE)
    D.textCenter(bb, w / 2, math.floor(h / 2), D.face("bold", 40), "Returning to the Kindle's Home…")
    D.textCenter(bb, w / 2, math.floor(h / 2) + D.s(70), D.face("regular", 32), "This takes about a minute.",
        D.gray(85))
    Screen:refreshFull(0, 0, w, h)
end

-- Called as Exit KOReader starts closing KOReader.
function Leaving.exiting()
    if Leaving.armed then return end
    Leaving.armed = true
    local exit = Device.exit
    Device.exit = function(device, ...)
        local ok, err = pcall(paint)
        if not ok then require("logger").warn("Lexeme: leaving screen", err) end
        return exit(device, ...)
    end
end

return Leaving
