--[[
A Kindle plugged into a computer shows nothing while KOReader runs: the USB drive the computer would open is
the storage KOReader runs from, so KOReader keeps the Kindle's own USB mode from starting. A toast says to exit
KOReader first, once the computer has set the connection up (a wall charger never does), and only once per
cable: charging that stops and starts again while the cable stays in says nothing.
]]
local Device = require("device")
local UIManager = require("ui/uimanager")
local lfs = require("libs/libkoreader-lfs")

local Usb = {}

local UDC = "/sys/class/udc"
-- Seconds between looks after the cable goes in: a computer sets the connection up within a second or two.
local WAITS = { 1, 2, 4 }
local MESSAGE = "To use your Kindle as a USB drive, exit KOReader first."

local told = false -- for the cable that's in
local pending

-- The USB controller's state is "configured" once a computer has set the connection up.
local function toComputer()
    if lfs.attributes(UDC, "mode") ~= "directory" then return false end
    for name in lfs.dir(UDC) do
        if name ~= "." and name ~= ".." then
            local file = io.open(UDC .. "/" .. name .. "/state", "r")
            if file then
                local state = file:read("*l")
                file:close()
                if state == "configured" then return true end
            end
        end
    end
    return false
end

local function cancel()
    if pending then
        UIManager:unschedule(pending)
        pending = nil
    end
end

-- Looks after each wait in turn until the computer has set the connection up, then calls `fn`.
local function after(fn, i)
    i = i or 1
    pending = function()
        pending = nil
        if toComputer() then return fn() end
        if WAITS[i + 1] then after(fn, i + 1) end
    end
    UIManager:scheduleIn(WAITS[i], pending)
end

-- The cable went in, or charging started again.
function Usb.charging()
    if not Device:isKindle() or (told and toComputer()) then return end
    told = false
    cancel()
    after(function()
        if told or Device.screen_saver_mode then return end
        told = true
        require("lexeme/toast").show(MESSAGE, 4)
    end)
end

-- The cable came out, or charging stopped with it still in; only the first lets the next cable say it again.
function Usb.notCharging()
    cancel()
    if not told then return end
    UIManager:scheduleIn(WAITS[2], function()
        if not toComputer() then told = false end
    end)
end

return Usb
