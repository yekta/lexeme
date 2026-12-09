--[[
Brightness and warmth by sliding a finger up or down along the page's edges, as on a Kobo: the left
edge sets the brightness, the right edge the warmth; up is more. The light follows the finger, and
a short message says where it ended. Only a slide that starts in the edge strip and goes mostly
up or down counts, below the top (where a swipe down opens Quick Actions) and above the progress
line, so taps, page turns and selections near the edges are left as they were. Off unless Settings >
Screen and brightness turns it on.
]]
local Device = require("device")
local Screen = Device.screen

local Toast = require("lexeme/toast")

local EdgeLight = {}

local EDGE = 1 / 10 -- the strip's width, a share of the screen's
local TOP, BOTTOM = 1 / 8, 1 / 16 -- left out at the top and the bottom, shares of the screen's height
local TRAVEL = 0.6 -- a slide this share of the screen's height goes from one end of the range to the other
local WARMTH_STEPS = 24 -- the Kindle's warmth scale, as Quick Actions shows it

function EdgeLight.enabled()
    return G_reader_settings:isTrue("lexeme_edge_light")
end

-- "brightness" or "warmth" for a slide starting at `pos`, or nil.
function EdgeLight.side(pos)
    if not EdgeLight.enabled() then return nil end
    local w, h = Screen:getWidth(), Screen:getHeight()
    if pos.y < h * TOP or pos.y > h * (1 - BOTTOM) then return nil end
    if pos.x < w * EDGE then return Device:hasFrontlight() and "brightness" or nil end
    if pos.x > w * (1 - EDGE) then return Device:hasNaturalLight() and "warmth" or nil end
end

local function range(kind)
    local power = Device:getPowerDevice()
    if kind == "brightness" then return power.fl_min, power.fl_max, power:frontlightIntensity() end
    return 0, WARMTH_STEPS, math.floor(power:frontlightWarmth() * WARMTH_STEPS / 100 + 0.5)
end

local function set(kind, value)
    local power = Device:getPowerDevice()
    if kind == "brightness" then
        power:setIntensity(value)
    else
        power:setWarmth(math.floor(value * 100 / WARMTH_STEPS + 0.5))
    end
end

-- The value a slide of `dy` pixels (down is positive) makes of `start`, within the range.
function EdgeLight.valueFor(min, max, start, dy)
    local steps = -dy / (Screen:getHeight() * TRAVEL) * (max - min)
    local value = start + (steps >= 0 and math.floor(steps + 0.5) or -math.floor(-steps + 0.5))
    return math.max(min, math.min(max, value))
end

local function vertical(dx, dy)
    return math.abs(dy) > 2 * math.abs(dx)
end

-- The slide under way: { kind, start, value, min, max }.
local sliding

local function apply(dy)
    local value = EdgeLight.valueFor(sliding.min, sliding.max, sliding.start, dy)
    if value ~= sliding.value then
        sliding.value = value
        set(sliding.kind, value)
    end
end

local function finish()
    if not sliding then return end
    local label = sliding.kind == "brightness" and "Brightness" or "Warmth"
    Toast.show(label .. " " .. sliding.value, 1.5)
    sliding = nil
end

-- A finger moving: the light follows it from the slide's start.
function EdgeLight.onPan(ges)
    local start = ges.start_pos or ges.pos
    if not sliding then
        local kind = EdgeLight.side(start)
        if not kind or not vertical(ges.relative.x, ges.relative.y) then return nil end
        local min, max, value = range(kind)
        sliding = { kind = kind, start = value, value = value, min = min, max = max }
    end
    apply(ges.relative.y)
    return true
end

function EdgeLight.onPanRelease()
    if not sliding then return nil end
    finish()
    return true
end

-- A quick slide comes as a swipe, after the pans it made if any.
function EdgeLight.onSwipe(ges)
    if sliding then
        finish()
        return true
    end
    if ges.direction ~= "north" and ges.direction ~= "south" then return nil end
    local kind = EdgeLight.side(ges.pos)
    if not kind then return nil end
    local min, max, value = range(kind)
    sliding = { kind = kind, start = value, value = value, min = min, max = max }
    apply(ges.direction == "north" and -ges.distance or ges.distance)
    finish()
    return true
end

return EdgeLight
