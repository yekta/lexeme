--[[
Exit KOReader goes back to Amazon's Home, which takes the Kindle about 75 s to start if it was stopped
(lexeme/amazon_interface.lua), with nothing new on the screen meanwhile. Lexeme leaves a message there:
painted as KOReader closes its screen, it stays until Amazon's Home replaces it. A restart shows one only
when it goes by way of Amazon's Home.
]]
local Device = require("device")
local Screen = Device.screen

local D = require("lexeme/draw")

local Leaving = {}

local function paint(title, message)
    local bb = Screen.bb
    local w, h = Screen:getWidth(), Screen:getHeight()
    D.rect(bb, 0, 0, w, h, D.WHITE)
    D.textCenter(bb, w / 2, math.floor(h / 2), D.face("bold", 40), title)
    if message then
        D.textCenter(bb, w / 2, math.floor(h / 2) + D.s(70), D.face("regular", 32), message, D.gray(85))
    end
    Screen:refreshFull(0, 0, w, h)
end

local function leave(title, message)
    if Leaving.armed then return end
    Leaving.armed = true
    local exit = Device.exit
    Device.exit = function(device, ...)
        local ok, err = pcall(paint, title, message)
        if not ok then require("logger").warn("Lexeme: leaving screen", err) end
        return exit(device, ...)
    end
end

-- Called as Exit KOReader starts closing KOReader.
function Leaving.exiting()
    leave("Returning to the Kindle's Home…",
        require("lexeme/amazon_interface").isStopped() and "This takes about a minute." or nil)
end

function Leaving.restarting()
    leave("Restarting KOReader…", "The Kindle's Home shows first. KOReader opens again by itself.")
end

return Leaving
