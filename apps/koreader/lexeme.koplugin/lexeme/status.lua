-- The status line at the top of every screen: clock, pull-down handle, Wi-Fi and battery.
local Device = require("device")
local Geom = require("ui/geometry")
local NetworkMgr = require("ui/network/manager")
local UIManager = require("ui/uimanager")

local Bluetooth = require("lexeme/bluetooth")
local D = require("lexeme/draw")

local Status = { HEIGHT = 90 }

local CONNECTED = 2

-- Amazon's own status bar icons, used where the Kindle has them.
local function kindleIcon(name)
    return D.kindleIcon("core/systemStatus/" .. name .. ".svg")
end

-- Amazon's four Wi-Fi strengths, 0 to 3 arcs, for KOReader's signal quality (0 to 100).
function Status.wifiLevel(quality)
    return quality > 50 and 3 or quality > 25 and 2 or quality > 5 and 1 or 0
end

local WIFI_LEVELS = { [0] = "zero", "one", "two", "three" }

-- Amazon's icon for a network in its list (under D.KINDLE_RES), with a lock when it needs a password.
function Status.wifiIconFile(quality, locked)
    return "KPPUIComponents/internal/icons/wifi-" .. WIFI_LEVELS[Status.wifiLevel(quality)]
        .. (locked and "-locked" or "") .. ".svg"
end

-- KOReader's quality for each of the 1 to 5 bars Amazon's Wi-Fi service gives a network.
local BAR_QUALITY = { [0] = 0, 0, 6, 31, 56, 81 }
local signal = { level = 3, at = -math.huge }

-- How strong the connected network is (0 to 3 arcs), from Amazon's Wi-Fi service ("4/5"), asked at most
-- once a minute: the status line is drawn far more often than that.
local function signalLevel()
    local now = os.time()
    if now - signal.at < 60 then return signal.level end
    signal.at = now
    local ok, lipc = pcall(require, "libopenlipclua")
    local handle = ok and lipc.open_no_name()
    if handle then
        local got, value = pcall(handle.get_string_property, handle, "com.lab126.wifid", "signalStrength")
        handle:close()
        local bars = got and type(value) == "string" and tonumber(value:match("^(%d+)/"))
        if bars then signal.level = Status.wifiLevel(BAR_QUALITY[bars] or 100) end
    end
    return signal.level
end

-- The name the Kindle was registered with ("Y's Kindle"), or "Kindle".
function Status.deviceName()
    local file = io.open("/var/local/java/prefs/reginfo", "r")
    if not file then return "Kindle" end
    local name
    for line in file:lines() do
        name = line:match("^deviceName=(.+)$")
        if name then break end
    end
    file:close()
    return name or "Kindle"
end

-- The time as the Kindle shows it, for `at` (epoch seconds) or now.
function Status.clock(at)
    local hour = tonumber(os.date("%H", at))
    if G_reader_settings:isFalse("lexeme_twelve_hour_clock") then
        return string.format("%02d:%s", hour, os.date("%M", at))
    end
    local suffix = hour < 12 and "AM" or "PM"
    hour = hour % 12
    if hour == 0 then hour = 12 end
    return string.format("%d:%s %s", hour, os.date("%M", at), suffix)
end

-- Paints a rectangle with fractional edges, shading the pixels it partly covers, on white: the whole
-- pixels as one rectangle, the partly covered ones around it one by one.
local function paintCovered(bb, x0, y0, x1, y1)
    local ix0, iy0, ix1, iy1 = math.ceil(x0), math.ceil(y0), math.floor(x1), math.floor(y1)
    if ix1 > ix0 and iy1 > iy0 then D.rect(bb, ix0, iy0, ix1 - ix0, iy1 - iy0, D.gray(0)) end
    for py = math.floor(y0), math.ceil(y1) - 1 do
        local cy = math.min(y1, py + 1) - math.max(y0, py)
        for px = math.floor(x0), math.ceil(x1) - 1 do
            if cy < 1 or px < ix0 or px >= ix1 then
                local cover = cy * (math.min(x1, px + 1) - math.max(x0, px))
                D.rect(bb, px, py, 1, 1, D.gray(math.floor(255 * (1 - cover) + 0.5)))
            end
        end
    end
end

-- Amazon's battery, measured off its status bar: the outline and the charging bolt are icons,
-- the level fills 35.5 px inside them, starting 7.15 px in from the corner.
function Status.paintBattery(bb, x, y, level, charging)
    D.icon(bb, charging and "battery-charging" or "battery", x, y, D.px(58), D.px(29))
    if charging or level <= 0 then return end
    local k = D.px(1000) / 1000
    local left, top = x + 7.15 * k, y + 7.15 * k
    paintCovered(bb, left, top, left + 35.5 * k * math.min(level, 100) / 100, y + 21.35 * k)
end

-- Paints the status line across the top of a view and returns its height. It's drawn at the Kindle's
-- own sizes (D.px), as on every screen of Amazon's.
function Status.paint(view, bb, x, y, w, on_handle)
    Status.last = Status.last or {}
    Status.last.view, Status.last.x, Status.last.y, Status.last.w = view, x, y, w
    local clock_w = D.text(bb, x + D.px(32), y + D.px(59), D.nface("regular", 28), Status.clock())
    -- Dev mode (scripts/dev-mode.sh) pauses syncing; it says so, so it isn't left on.
    if G_reader_settings:isTrue("lexeme_dev_mode") then
        local face = D.nface("bold", 28)
        local bx, bw = x + D.px(32) + clock_w + D.px(18), D.width(face, "Dev Mode") + D.px(16)
        D.roundRect(bb, bx, y + D.px(29), bw, D.px(42), D.BLACK, D.px(8))
        D.text(bb, bx + D.px(8), y + D.px(59), face, "Dev Mode", D.WHITE)
    end

    local hw, hh = D.px(130), D.px(22)
    local hx = x + math.floor((w - hw) / 2)
    D.icon(bb, "handle", hx, y + D.px(23), hw, hh)
    if on_handle then view:hit(hx - D.px(60), y, hw + D.px(120), D.px(Status.HEIGHT), on_handle) end

    local power = Device:getPowerDevice()
    local level = power:getCapacity()
    Status.paintBattery(bb, x + w - D.px(86), y + D.px(37), level, power:isCharging())
    D.textRight(bb, x + w - D.px(93), y + D.px(60), D.nface("regular", 28), level .. "%")
    -- Amazon keeps the Wi-Fi icon in place however wide the percentage is, Bluetooth beside it, and a
    -- speaker beside that while a Bluetooth audio device is connected.
    local bluetooth = Bluetooth.stateCached()
    if bluetooth > 0 then
        local icon = kindleIcon("Bluetooth")
        if icon then
            D.icon(bb, icon, x + w - D.px(268.5), y + D.px(35), D.px(19.5), D.px(33))
        else
            D.icon(bb, "bluetooth", x + w - D.px(282), y + D.px(31), D.px(38), D.px(38))
        end
    end
    local speaker = bluetooth == CONNECTED and kindleIcon("Volume")
    if speaker then D.icon(bb, speaker, x + w - D.px(337.5), y + D.px(33), D.px(37), D.px(37)) end
    -- In the Wi-Fi icon's place: the strength while connected, Amazon's crossed-out Wi-Fi while not, and
    -- its aeroplane in airplane mode (Wi-Fi off).
    if not NetworkMgr:isWifiOn() then
        local plane = kindleIcon("AirplaneMode")
        if plane then D.icon(bb, plane, x + w - D.px(212.5), y + D.px(31.5), D.px(37), D.px(37)) end
    elseif NetworkMgr:isConnected() then
        local arcs = signalLevel()
        D.icon(bb, arcs == 3 and "status-wifi" or "status-wifi-" .. arcs, x + w - D.px(216), y + D.px(33),
            D.px(44), D.px(34))
    else
        D.icon(bb, kindleIcon("WirelessNone") or "wifi-off", x + w - D.px(216), y + D.px(30), D.px(44), D.px(44))
    end
    return D.px(Status.HEIGHT)
end

-- Draws the status line of the screen on top again, by itself, when what it shows may have changed:
-- the clock, the battery, a charger plugged in or out, Wi-Fi. Only that strip is drawn and refreshed,
-- and only while the screen that last drew it is on top; under a menu or a toast it waits for the
-- next time. A panel on top with a clock of its own (Quick Actions) draws that instead.
function Status.repaint()
    local stack = UIManager._window_stack
    local top = stack and stack[#stack] and stack[#stack].widget
    if top and top.repaintClock then return top:repaintClock() end
    local last = Status.last
    if not (last and top and top == last.view) then return end
    local h = D.px(Status.HEIGHT)
    local bb = Device.screen.bb
    D.rect(bb, last.x, last.y, last.w, h, D.WHITE)
    Status.paint(last.view, bb, last.x, last.y, last.w)
    UIManager:setDirty(nil, "ui", Geom:new{ x = last.x, y = last.y, w = last.w, h = h })
end

-- A second after each minute turns, while the Kindle is awake; the battery's warnings are checked
-- with it.
local function tick()
    Status.repaint()
    require("lexeme/low_battery").check()
    UIManager:scheduleIn(61 - tonumber(os.date("%S")), tick)
end

function Status.startClock()
    UIManager:unschedule(tick)
    UIManager:scheduleIn(61 - tonumber(os.date("%S")), tick)
end

function Status.stopClock()
    UIManager:unschedule(tick)
end

-- After a charger or Wi-Fi changes, once the Kindle's own state has caught up.
function Status.repaintSoon()
    UIManager:unschedule(Status.repaint)
    UIManager:scheduleIn(1, Status.repaint)
end

return Status
