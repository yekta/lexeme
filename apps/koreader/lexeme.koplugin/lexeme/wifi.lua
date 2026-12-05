--[[
Wi-Fi the way Amazon's Kindle does it.

KOReader says each step of turning Wi-Fi on in a box of its own: "Turning on Wi-Fi…", "Scanning
for networks…" (up to 20 s), "Connecting to network …", "Connection failed". Lexeme shows the same
words in its toast instead, one at a time: the newest one still open.

And in Airplane mode, something that needs the internet (Translate, Wikipedia, Receive books) first
asks Amazon's question, "Do you want to turn Airplane mode off?", rather than turning Wi-Fi on by
itself. Everything in KOReader that needs the internet goes through NetworkMgr:beforeWifiAction,
so that is where Lexeme asks. Something waiting in the background (KOReader's goOnlineToRun, which
passes no callback) never leaves Airplane mode. With Wi-Fi on but not connected, Lexeme reconnects
without asking, as Amazon does.
]]
local InfoMessage = require("ui/widget/infomessage")
local NetworkMgr = require("ui/network/manager")
local UIManager = require("ui/uimanager")
local translate = require("gettext")

local Locale = require("lexeme/locale")

local Wifi = {}

-- KOReader's Wi-Fi messages (ui/network/manager.lua), in the language KOReader shows them in, and
-- how long each stays up when KOReader doesn't close it itself (true: until it does).
local MESSAGES = {}
for text, seconds in pairs{
    ["Turning on Wi-Fi…"] = true,
    ["Turning off Wi-Fi…"] = true,
    ["Scanning for networks…"] = true,
    ["Connecting to Wi-Fi…"] = true,
    ["Waiting for network connectivity…"] = true,
    ["Connection failed"] = 3,
    -- KOReader leaves this one up until it's tapped; a toast can't be.
    ["Error connecting to the network"] = 3,
    ["You can now retry the action that required network access"] = 3,
    ["A previous connection attempt is still ongoing, this one will be ignored!"] = 3,
} do
    MESSAGES[translate(text)] = seconds
end
-- "Connecting to network %1…", with the network's name.
local CONNECTING_TO = translate("Connecting to network %1…"):match("^(.-)%%1")
-- KOReader closes its progress messages once Wi-Fi has connected or given up (45 s at most); in
-- case one is never closed, its toast goes after this long anyway.
local LONGEST = 60

-- How long KOReader's message `widget` stays up as a toast, or nil if it isn't a Wi-Fi message.
local function wifiMessageSeconds(widget)
    if getmetatable(widget) ~= InfoMessage or type(widget.text) ~= "string" then return nil end
    local seconds = MESSAGES[widget.text]
    if not seconds and CONNECTING_TO and CONNECTING_TO ~= ""
        and widget.text:sub(1, #CONNECTING_TO) == CONNECTING_TO then
        seconds = 3
    end
    if not seconds then return nil end
    if widget.timeout then return math.min(widget.timeout, 3) end
    return seconds == true and LONGEST or seconds
end

-- KOReader's Wi-Fi messages still open, oldest first, and the toast showing the newest.
local open = {}
local toast

local show, close = UIManager.show, UIManager.close

local function showNewest()
    if toast then
        close(UIManager, toast, "ui", toast.dimen)
        toast = nil
    end
    local newest = open[#open]
    if newest then
        toast = require("lexeme/toast"):new{ text = newest.text }
        show(UIManager, toast, "ui")
    end
end

local function closeMessage(widget)
    for i = #open, 1, -1 do
        if open[i] == widget then
            table.remove(open, i)
            showNewest()
            return true
        end
    end
    return false
end

-- Amazon's question before leaving Airplane mode; `on_yes` turns Wi-Fi on.
function Wifi.askToLeaveAirplaneMode(on_yes)
    local british = Locale.british()
    local mode = Locale.airplaneMode()
    require("lexeme/dialog"):new{
        title = british and "Aeroplane Mode" or "Airplane Mode",
        message = "It looks like your Kindle is in " .. mode .. " and unable to connect to Wi-Fi. Do you want to turn "
            .. mode .. " off?",
        ok_text = "Yes",
        cancel_text = "No",
        on_ok = on_yes,
    }:show()
end

local installed = false

function Wifi.setup()
    if installed then return end
    installed = true

    UIManager.show = function(manager, widget, ...)
        local seconds = wifiMessageSeconds(widget)
        if not seconds then return show(manager, widget, ...) end
        table.insert(open, widget)
        UIManager:scheduleIn(seconds, function() closeMessage(widget) end)
        showNewest()
    end
    UIManager.close = function(manager, widget, ...)
        if widget and closeMessage(widget) then return end
        return close(manager, widget, ...)
    end

    NetworkMgr.beforeWifiAction = function(manager, callback)
        manager:setBeforeActionFlag()
        if manager:isWifiOn() then return manager:turnOnWifiAndWaitForConnection(callback) end
        if not callback then return false end
        Wifi.askToLeaveAirplaneMode(function() manager:turnOnWifiAndWaitForConnection(callback) end)
    end
end

return Wifi
