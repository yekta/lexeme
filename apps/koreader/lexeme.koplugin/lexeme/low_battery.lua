--[[
Amazon's warnings as the battery runs down: "Battery Level is Low" at 10% and "Very Low Battery" at
5% (powerd's primary_low_batt_limit and primary_very_low_batt_limit on a Paperwhite 5), in Amazon's
words. Amazon's framework shows them, and it doesn't run beside KOReader, so Lexeme does: each once
as the level falls to it, and again only after the Kindle has been charging or is back above 10%.
Checked with the status line's clock, once a minute while the Kindle is awake.
]]
local Device = require("device")
local NetworkMgr = require("ui/network/manager")

local LowBattery = {}

local LOW, VERY_LOW = 10, 5

-- The lowest limit warned about since the battery was last above LOW or charging.
local warned

function LowBattery.check()
    local power = Device:getPowerDevice()
    if not (power and Device:hasBattery()) then return end
    local level = power:getCapacity()
    if power:isCharging() or level > LOW then
        warned = nil
        return
    end
    local limit = level <= VERY_LOW and VERY_LOW or LOW
    if warned and warned <= limit then return end
    warned = limit
    local title, message
    if limit == VERY_LOW then
        title = "Very Low Battery"
        message = "Your battery is almost depleted and your Kindle will soon shut down. To continue using your "
            .. "Kindle, connect it to a power source."
    else
        title = "Battery Level is Low"
        message = "Your battery is running low. Please charge your Kindle."
        if NetworkMgr:isWifiOn() then
            message = message .. " If your wireless is turned on, try turning it off to extend your reading time."
        end
    end
    require("lexeme/dialog"):new{ title = title, message = message, ok_text = "Close", cancel_text = false }:show()
end

return LowBattery
