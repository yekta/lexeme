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

-- Sizes and positions are Amazon's Quick Actions on a Paperwhite 5, in the Kindle's own pixels (D.px),
-- with the buttons spread across the width and the right-hand things pinned to the right edge.
local PANEL_HEIGHT = 1100
-- The name, battery and date line, down to above the buttons.
local HEADER_HEIGHT = 170
-- The second row of buttons on Amazon's Paperwhite 5 Quick Actions.
local ROW_PITCH = 226

function Quick:init()
    View.init(self)
    self.covers_fullscreen = false
    self.name = Status.deviceName()
end

-- The date line, the button labels and the slider names.
local function labelFace() return D.nface("regular", 36) end

-- "13:39 ● 27 Nov 2026": Amazon's dot is as wide as four fifths of the digits are tall, with a gap as
-- wide on each side, centred on them.
local function paintDateLine(bb, x, baseline)
    local face = labelFace()
    local dot = D.px(19)
    local dot_x = x + D.text(bb, x, baseline, face, Status.clock()) + dot
    D.roundRect(bb, dot_x, baseline - D.px(22), dot, dot, D.BLACK, math.floor(dot / 2))
    D.text(bb, dot_x + 2 * dot, baseline, face, Locale.date(nil, true))
end

-- `kindle` names Amazon's own drawing of the button, circle and all (KPPUIQuickSettings/Sync-Off.svg
-- for "Sync"), used where the Kindle has it; otherwise it's Lexeme's circle with `icon` in it. A button
-- Amazon doesn't have (the timer) is a whole drawing of Lexeme's in Amazon's style, `icon`-on or -off.
function Quick:button(bb, cx, cy, icon, kindle, label, on, on_tap)
    local size = D.px(101)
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
        D.icon(bb, on and icon .. "-white" or icon, cx - D.px(26), cy - D.px(26), D.px(52), D.px(52))
    end
    D.textCenter(bb, cx, cy + D.px(107), labelFace(), label)
    self:pressable(cx - D.px(127), cy - D.px(60), D.px(254), D.px(180), on_tap,
        D.around(cx, cy, D.px(95), D.px(95), { radius = D.px(48) }))
end

-- The Kindle's name, the battery, the time and the date, above the buttons.
function Quick:paintHeader(bb, x, y, w)
    D.text(bb, x + D.px(36), y + D.px(75), D.nface("bold", 43), self.name, D.BLACK, w - D.px(400))
    local power = Device:getPowerDevice()
    local level = power:getCapacity()
    Status.paintBattery(bb, x + w - D.px(94), y + D.px(37), level, power:isCharging())
    D.textRight(bb, x + w - D.px(108), y + D.px(64), labelFace(), level .. "%")
    paintDateLine(bb, x + D.px(36), y + D.px(130))
end

-- Called by Status.repaint each minute, and when a charger is plugged in or out, while the panel is up.
function Quick:repaintClock()
    local r, h = self.dimen, D.px(HEADER_HEIGHT)
    D.rect(Device.screen.bb, r.x, r.y, r.w, h, D.WHITE)
    self:paintHeader(Device.screen.bb, r.x, r.y, r.w)
    UIManager:setDirty(nil, "ui", Geom:new{ x = r.x, y = r.y, w = r.w, h = h })
end

function Quick:render(bb, x, y, w, h)
    -- With Bluetooth, the buttons take two rows of three, as on Amazon's Paperwhite 5, and what's
    -- below them moves down a row.
    local two_rows = Bluetooth.available()
    local shift = two_rows and D.px(ROW_PITCH) or 0
    local panel_h = D.px(PANEL_HEIGHT) + shift
    local bottom = y + panel_h
    D.scrim(bb, x, bottom, w, h - panel_h)
    self:hit(x, bottom, w, h - panel_h, function() self:close() end)
    self:hit(x, y, w, panel_h, function() end)
    D.rect(bb, x, y, w, panel_h, D.WHITE)
    D.rect(bb, x, bottom - D.px(4), w, D.px(4))

    self:paintHeader(bb, x, y, w)
    local power = Device:getPowerDevice()

    -- Button centres, as fractions of the width: one row of five, or Amazon's two rows of three.
    local columns = two_rows and 3 or 5
    local next_spot = 0
    local function spot()
        local column, row = next_spot % columns, math.floor(next_spot / columns)
        next_spot = next_spot + 1
        return x + math.floor(w * (2 * column + 1) / (2 * columns) + 0.5), y + D.px(262 + row * ROW_PITCH)
    end

    local airplane = not NetworkMgr:isWifiOn()
    local ax, ay = spot()
    self:button(bb, ax, ay, "plane", "Airplane", airplane and "On" or "Off", airplane, function()
        if airplane then NetworkMgr:toggleWifiOn() else NetworkMgr:toggleWifiOff() end
        UIManager:scheduleIn(1, function() self:refresh() end)
    end)
    if two_rows then
        -- Read once while the panel is up (each slider step repaints it), and again after a tap.
        if self.bluetooth_on == nil then self.bluetooth_on = Bluetooth.isOn() end
        local bluetooth = self.bluetooth_on
        local bx, by = spot()
        self:button(bb, bx, by, "bluetooth", "Bluetooth", bluetooth and "On" or "Off", bluetooth, function()
            Bluetooth.setOn(not bluetooth)
            UIManager:scheduleIn(2, function()
                self.bluetooth_on = nil
                self:refresh()
            end)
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
        self:chooseTimer(x + w - D.px(37), y + D.px(400) + shift)
    end)
    local gx, gy = spot()
    self:button(bb, gx, gy, "settings", "Settings", "All Settings", false, function()
        self:close("ui")
        if self.open_settings then UIManager:nextTick(self.open_settings) end
    end)

    D.rect(bb, x, y + D.px(467) + shift, w, D.px(2), D.gray(119))

    -- Amazon's sliders: the track from 143 px in to 141 px from the right, its - and + closer to it
    -- than the Aa panel's.
    local function slider(opts)
        opts.x0, opts.x1 = x + D.px(143), x + w - D.px(141)
        opts.knob, opts.thick, opts.thin = D.px(69), D.px(14), D.px(4)
        opts.label, opts.drag = true, true
        opts.buttons = { minus_at = D.px(76), plus_at = D.px(42), size = D.px(33), stroke = D.px(4) }
        C.slider(self, bb, opts)
    end
    if Device:hasFrontlight() then
        D.text(bb, x + D.px(66), y + D.px(511) + shift, labelFace(), "Brightness")
        slider{
            cy = y + D.px(598) + shift,
            min = power.fl_min, max = power.fl_max, value = power:frontlightIntensity(),
            on_change = function(v)
                power:setIntensity(math.floor(v + 0.5))
                self:refresh()
            end,
        }
    end
    if Device:hasNaturalLight() then
        D.text(bb, x + D.px(65), y + D.px(728) + shift, labelFace(), "Warmth")
        local warmth = math.floor(power:frontlightWarmth() * 24 / 100 + 0.5)
        slider{
            cy = y + D.px(835) + shift,
            min = 0, max = 24, value = warmth,
            on_change = function(v)
                power:setWarmth(math.floor(math.floor(v + 0.5) * 100 / 24 + 0.5))
                self:refresh()
            end,
        }
    end

    local hw = D.px(111)
    D.icon(bb, "handle-up", x + math.floor((w - hw) / 2), y + D.px(1006) + shift, hw, D.px(23))
    local hx = x + math.floor((w - hw) / 2)
    self:hit(hx - D.px(80), y + D.px(961) + shift, hw + D.px(160), D.px(110), function() self:close() end)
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
