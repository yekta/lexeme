-- The panel the handle at the top of the screen pulls down: quick toggles, reading timer, brightness and warmth.
local Device = require("device")
local Event = require("ui/event")
local Geom = require("ui/geometry")
local NetworkMgr = require("ui/network/manager")
local UIManager = require("ui/uimanager")

local Bluetooth = require("lexeme/bluetooth")
local C = require("lexeme/controls")
local D = require("lexeme/draw")
local Locale = require("lexeme/locale")
local Menu = require("lexeme/menu")
local NumberEntry = require("lexeme/numberentry")
local Status = require("lexeme/status")
local Timer = require("lexeme/timer")
local Toast = require("lexeme/toast")
local View = require("lexeme/view")

local Quick = View:extend{
    background = false,
    -- Opens Lexeme's settings; provided by whoever shows the panel.
    open_settings = nil,
}

local PANEL_HEIGHT = 1184
-- The name, battery and date line, down to above the buttons.
local HEADER_HEIGHT = 170
-- The second row of buttons on Amazon's Paperwhite 5 Quick Actions.
local ROW_PITCH = 232

function Quick:init()
    View.init(self)
    self.covers_fullscreen = false
    self.name = Status.deviceName()
end

-- "13:39 ● 27 Nov 2026": Amazon's dot is as wide as four fifths of the digits are tall, with a gap as
-- wide on each side, centred on them.
local function paintDateLine(bb, x, baseline)
    local face = D.face("regular", 32)
    local dot = D.s(16)
    local dot_x = x + D.text(bb, x, baseline, face, Status.clock()) + dot
    D.roundRect(bb, dot_x, baseline - D.s(18), dot, dot, D.BLACK, math.floor(dot / 2))
    D.text(bb, dot_x + 2 * dot, baseline, face, Locale.date(nil, true))
end

-- `kindle` names Amazon's own drawing of the button, circle and all (KPPUIQuickSettings/Sync-Off.svg
-- for "Sync"), used where the Kindle has it; otherwise it's Lexeme's circle with `icon` in it. A button
-- Amazon doesn't have (the timer) is a whole drawing of Lexeme's in Amazon's style, `icon`-on or -off.
function Quick:button(bb, cx, cy, icon, kindle, label, on, on_tap)
    local size = D.s(101)
    local left, top = cx - math.floor(size / 2), cy - math.floor(size / 2)
    local whole
    if kindle then
        whole = D.kindleIcon("KPPUIQuickSettings/" .. kindle .. (on and "-On" or "-Off") .. ".svg")
    else
        whole = icon .. (on and "-on" or "-off")
    end
    if whole then
        D.icon(bb, whole, left, top, size, size)
    else
        D.icon(bb, on and "circle-button-on" or "circle-button", left, top, size, size)
        D.icon(bb, on and icon .. "-white" or icon, cx - D.s(26), cy - D.s(26), D.s(52), D.s(52))
    end
    D.textCenter(bb, cx, cy + D.s(100), D.face("regular", 32), label)
    self:pressable(cx - D.s(127), cy - D.s(60), D.s(254), D.s(180), on_tap,
        D.around(cx, cy, D.s(95), D.s(95), { radius = D.s(48) }))
end

-- The Kindle's name, the battery, the time and the date, above the buttons.
function Quick:paintHeader(bb, x, y, w)
    D.text(bb, x + D.s(37), y + D.s(71), D.face("bold", 40), self.name, D.BLACK, w - D.s(400))
    local power = Device:getPowerDevice()
    local level = power:getCapacity()
    Status.paintBattery(bb, x + w - D.s(94), y + D.s(47), level, power:isCharging())
    D.textRight(bb, x + w - D.s(111), y + D.s(71), D.face("regular", 34), level .. "%")
    paintDateLine(bb, x + D.s(40), y + D.s(129))
end

-- Called by Status.repaint each minute, and when a charger is plugged in or out, while the panel is up.
function Quick:repaintClock()
    local r, h = self.dimen, D.s(HEADER_HEIGHT)
    D.rect(Device.screen.bb, r.x, r.y, r.w, h, D.WHITE)
    self:paintHeader(Device.screen.bb, r.x, r.y, r.w)
    UIManager:setDirty(nil, "ui", Geom:new{ x = r.x, y = r.y, w = r.w, h = h })
end

function Quick:render(bb, x, y, w, h)
    -- With Bluetooth, the buttons take two rows of three, as on Amazon's Paperwhite 5, and what's
    -- below them moves down a row.
    local two_rows = Bluetooth.available()
    local shift = two_rows and D.s(ROW_PITCH) or 0
    local panel_h = D.s(PANEL_HEIGHT) + shift
    local bottom = y + panel_h
    D.scrim(bb, x, bottom, w, h - panel_h)
    self:hit(x, bottom, w, h - panel_h, function() self:close() end)
    self:hit(x, y, w, panel_h, function() end)
    D.rect(bb, x, y, w, panel_h, D.WHITE)
    D.rect(bb, x, bottom - D.s(4), w, D.s(4))

    self:paintHeader(bb, x, y, w)
    local power = Device:getPowerDevice()

    -- Button centres: one row of five, or Amazon's two rows of three.
    local spots = two_rows and {
        { 212, 262 }, { 636, 262 }, { 1060, 262 }, { 212, 262 + ROW_PITCH }, { 636, 262 + ROW_PITCH },
        { 1060, 262 + ROW_PITCH },
    } or { { 127, 262 }, { 382, 262 }, { 636, 262 }, { 890, 262 }, { 1145, 262 } }
    local next_spot = 0
    local function spot()
        next_spot = next_spot + 1
        return x + D.s(spots[next_spot][1]), y + D.s(spots[next_spot][2])
    end

    local airplane = not NetworkMgr:isWifiOn()
    local ax, ay = spot()
    self:button(bb, ax, ay, "plane", "Airplane", airplane and "On" or "Off", airplane, function()
        if airplane then NetworkMgr:toggleWifiOn() else NetworkMgr:toggleWifiOff() end
        UIManager:scheduleIn(1, function() self:refresh() end)
    end)
    if two_rows then
        local bluetooth = Bluetooth.isOn()
        local bx, by = spot()
        self:button(bb, bx, by, "bluetooth", "Bluetooth", bluetooth and "On" or "Off", bluetooth, function()
            Bluetooth.setOn(not bluetooth)
            UIManager:scheduleIn(2, function() self:refresh() end)
        end)
    end
    local night = G_reader_settings:isTrue("night_mode")
    local nx, ny = spot()
    self:button(bb, nx, ny, "contrast", "Darkmode", "Dark Mode", night, function()
        UIManager:broadcastEvent(Event:new("ToggleNightMode"))
        self:refresh("full")
    end)
    local sx, sy = spot()
    self:button(bb, sx, sy, "refresh-cw", "Sync", "Sync", false, function()
        self:close()
        UIManager:broadcastEvent(Event:new("LexemeSync"))
    end)
    local running = Timer.isRunning()
    local timer_label = running and Timer.statusLabel(true) or "Timer"
    local tx, ty = spot()
    self:button(bb, tx, ty, "quick-timer", nil, timer_label, running, function()
        self:chooseTimer(x + w - D.s(37), y + D.s(400) + shift)
    end)
    local gx, gy = spot()
    self:button(bb, gx, gy, "settings", "Settings", "All Settings", false, function()
        self:close("ui")
        if self.open_settings then UIManager:nextTick(self.open_settings) end
    end)

    D.rect(bb, x, y + D.s(467) + shift, w, D.s(2), D.gray(136))

    if Device:hasFrontlight() then
        D.text(bb, x + D.s(68), y + D.s(539) + shift, D.face("regular", 32), "Brightness")
        C.slider(self, bb, {
            x0 = x + D.s(177), x1 = x + D.s(1096), cy = y + D.s(652) + shift,
            min = power.fl_min, max = power.fl_max, value = power:frontlightIntensity(),
            knob = D.s(69), thick = D.s(10), thin = D.s(3), label = true, buttons = true, drag = true,
            on_change = function(v)
                power:setIntensity(math.floor(v + 0.5))
                self:refresh()
            end,
        })
    end
    if Device:hasNaturalLight() then
        D.text(bb, x + D.s(66), y + D.s(779) + shift, D.face("regular", 32), "Warmth")
        local warmth = math.floor(power:frontlightWarmth() * 24 / 100 + 0.5)
        C.slider(self, bb, {
            x0 = x + D.s(177), x1 = x + D.s(1096), cy = y + D.s(888) + shift,
            min = 0, max = 24, value = warmth,
            knob = D.s(69), thick = D.s(10), thin = D.s(3), label = true, buttons = true, drag = true,
            on_change = function(v)
                power:setWarmth(math.floor(math.floor(v + 0.5) * 100 / 24 + 0.5))
                self:refresh()
            end,
        })
    end

    local hw = D.s(111)
    D.icon(bb, "handle-up", x + math.floor((w - hw) / 2), y + D.s(1089) + shift, hw, D.s(23))
    local hx = x + math.floor((w - hw) / 2)
    self:hit(hx - D.s(80), y + D.s(1044) + shift, hw + D.s(160), D.s(110), function() self:close() end)
end

local function startTimer(m)
    Timer.start(m)
    Toast.show("Reading timer set for " .. Timer.label(m) .. ".")
end

-- The durations, last used first, and Custom; picking one starts the timer.
function Quick:chooseTimer(right, top)
    local items = {}
    if Timer.isRunning() then
        for _, item in ipairs(Timer.controlItems(function() self:refresh() end)) do table.insert(items, item) end
        table.insert(items, "-")
    end
    for _, m in ipairs(Timer.choices()) do
        local more = Timer.isCustom(m) and { { text = "Remove", callback = function()
            Timer.removeCustom(m)
            self:chooseTimer(right, top)
        end } } or nil
        table.insert(items, { text = Timer.label(m), more = more, callback = function() self:startTimer(m) end })
    end
    table.insert(items, "-")
    table.insert(items, { text = "Custom…", callback = function()
        self:close("ui")
        NumberEntry:new{
            title = "Reading timer",
            intro = "Enter the minutes to read (from 1 to 600).",
            legend = "Minutes",
            ok_text = "Start",
            max = 600,
            on_ok = startTimer,
        }:show()
    end })
    Menu:new{ items = items, right = right, top = top, columns = 2 }:show()
end

function Quick:startTimer(m)
    self:close()
    startTimer(m)
end

function Quick:onSwipe(direction)
    if direction == "north" then self:close() end
    return true
end

return Quick
