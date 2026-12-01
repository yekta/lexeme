--[[
Going to sleep while a book opens. KOReader can't answer the power button while a book is laid out,
which takes a long book a minute: the Kindle slept with the spinner turning and no lock screen, and
KOReader only heard of the sleep and the wake once the book was ready. While the loading screen is up,
the engine's progress reports look for power events. Sleep stops the spinner and puts up the lock
screen; waking takes it down. KOReader's own lock screen reads the cover through the busy engine, so
this one takes the library's copy of the cover, or one of the lock screen pictures.
]]
local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local Geom = require("ui/geometry")
local RenderImage = require("ui/renderimage")
local UIManager = require("ui/uimanager")
local Widget = require("ui/widget/widget")
local lfs = require("libs/libkoreader-lfs")
local time = require("ui/time")

local Loading = require("lexeme/loading")

local OpeningSleep = {}

local POLL_INTERVAL = time.ms(200)
local PICTURE = { png = true, jpg = true, jpeg = true, gif = true, bmp = true, webp = true }

local installed = false
local asleep = false
local lock
local next_poll = 0

local LockScreen = Widget:extend{
    image = nil,
    modal = true,
    covers_fullscreen = true,
}

function LockScreen:init()
    self.dimen = Geom:new{ x = 0, y = 0, w = Device.screen:getWidth(), h = Device.screen:getHeight() }
end

function LockScreen:paintTo(bb)
    local w, h = self.dimen.w, self.dimen.h
    bb:paintRect(0, 0, w, h, Blitbuffer.COLOR_WHITE)
    local iw, ih = self.image:getWidth(), self.image:getHeight()
    local x, y = math.floor((w - iw) / 2), math.floor((h - ih) / 2)
    bb:alphablitFrom(self.image, x, y, 0, 0, iw, ih)
    -- In its own colours in dark mode, as KOReader's lock screen shows it.
    if Device.screen.night_mode then bb:invertRect(x, y, iw, ih) end
end

function LockScreen:onCloseWidget()
    self.image:free()
end

local function fitted(image)
    local w, h = Device.screen:getWidth(), Device.screen:getHeight()
    local iw, ih = image:getWidth(), image:getHeight()
    local k = math.min(w / iw, h / ih)
    if k == 1 then return image end
    return RenderImage:scaleBlitBuffer(image, math.floor(iw * k + 0.5), math.floor(ih * k + 0.5), true)
end

local function coverOf(path)
    local ok, manager = pcall(require, "bookinfomanager")
    local info = ok and manager and path and manager:getBookInfo(path, true)
    return info and info.cover_bb or nil
end

local function pictureFrom(dir)
    if not dir or lfs.attributes(dir, "mode") ~= "directory" then return nil end
    local files = {}
    for file in lfs.dir(dir) do
        if PICTURE[(file:match("%.(%w+)$") or ""):lower()] then table.insert(files, dir .. "/" .. file) end
    end
    if #files == 0 then return nil end
    return RenderImage:renderImageFile(files[math.random(#files)], false)
end

-- What KOReader shows asleep, as lexeme/lockscreen sets it up: the book's cover, else one of the pictures.
local function lockImage(path)
    local kind = G_reader_settings:readSetting("screensaver_type")
    if kind ~= "cover" and kind ~= "random_image" then return nil end
    local image = kind == "cover" and coverOf(path) or pictureFrom(G_reader_settings:readSetting("screensaver_dir"))
    return image and fitted(image) or nil
end

local function sleep(device)
    asleep = true
    Loading.pause()
    local ok, image = pcall(lockImage, Loading.path())
    if ok and image then
        lock = LockScreen:new{ image = image }
        UIManager:show(lock, "full")
    end
    device.screen_saver_mode = true
    device.powerd:beforeSuspend()
    UIManager:forceRePaint()
end

local function wake(device)
    asleep = false
    if lock then
        UIManager:close(lock, "full")
        lock = nil
    end
    device.screen_saver_mode = false
    device.powerd:afterResume()
    UIManager:forceRePaint()
    Loading.resume()
end

function OpeningSleep.install()
    if installed or not Device:isKindle() then return end
    installed = true
    local intoScreenSaver, outofScreenSaver = Device.intoScreenSaver, Device.outofScreenSaver
    Device.intoScreenSaver = function(device, source)
        if asleep then return end
        if not Loading.isShown() then return intoScreenSaver(device, source) end
        sleep(device)
    end
    Device.outofScreenSaver = function(device, source)
        if not asleep then return outofScreenSaver(device, source) end
        wake(device)
    end
end

-- Takes the power events waiting, while the loading screen is up. Taps on it are dropped.
function OpeningSleep.poll()
    if not Loading.isShown() then return end
    local now = time.now()
    if now < next_poll then return end
    next_poll = now + POLL_INTERVAL
    for _, event in ipairs(Device.input:waitEvent(now, now) or {}) do
        if type(event) == "string" then UIManager:handleInputEvent(event) end
    end
end

-- Has the engine's progress reports, while `ui`'s book is laid out, look for power events.
function OpeningSleep.watch(ui)
    local rolling = ui.rolling
    if not (installed and rolling and rolling.handleEngineCallback) then return end
    local handle = rolling.handleEngineCallback
    rolling.handleEngineCallback = function(this, ...)
        OpeningSleep.poll()
        return handle(this, ...)
    end
end

return OpeningSleep
