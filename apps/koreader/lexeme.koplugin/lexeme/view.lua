--[[
Base for every Lexeme screen and panel. A view paints itself in `render` and
registers tap targets with `hit` while painting, so what you see is what you
can tap.
]]
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local InputContainer = require("ui/widget/container/inputcontainer")
local Screen = require("device").screen
local UIManager = require("ui/uimanager")

local D = require("lexeme/draw")
local Fault = require("lexeme/fault")

local time = require("ui/time")

local paintPressed

local View = InputContainer:extend{
    -- Geom of the painted area; nil covers the whole screen.
    region = nil,
    -- A view that takes every tap; tapping outside its region closes it. (Not
    -- `modal`: KOReader stacks modal windows above anything shown later.)
    takes_all_taps = true,
    background = D.WHITE,
    -- A view with the keyboard: two thumbs typing put fingers down together, which KOReader reads as
    -- two-finger gestures (pinch, two-finger tap, ...). Those stop here rather than reach the page.
    swallows_gestures = false,
    -- Home: a fault in it doesn't close it, and `waysOut` lists what its plain page offers (see lexeme/fault.lua).
    stays_open = false,
}

local TWO_FINGER_GESTURES = { "double_tap", "two_finger_tap", "two_finger_swipe", "two_finger_pan",
    "two_finger_pan_release", "two_finger_hold", "two_finger_hold_pan", "pinch", "spread", "rotate",
    "inward_pan", "outward_pan", "multiswipe" }

function View:init()
    local full = Geom:new{ x = 0, y = 0, w = Screen:getWidth(), h = Screen:getHeight() }
    self.dimen = self.region or full
    self.covers_fullscreen = self.region == nil
    self.hits = {}
    self.drags = {}
    local range = self.takes_all_taps and full or self.dimen
    self.ges_events = {
        -- A finger touching down: what it's on shows pressed at once, as on the Kindle.
        LexemeTouch = { GestureRange:new{ ges = "touch", range = range } },
        LexemeTap = { GestureRange:new{ ges = "tap", range = range } },
        LexemeHold = { GestureRange:new{ ges = "hold", range = range } },
        LexemeSwipe = { GestureRange:new{ ges = "swipe", range = range } },
        -- Dragging (see draggable()): a finger that moves at once makes a pan, one that rests first a hold.
        LexemePan = { GestureRange:new{ ges = "pan", range = range } },
        LexemePanRelease = { GestureRange:new{ ges = "pan_release", range = range } },
        LexemeHoldPan = { GestureRange:new{ ges = "hold_pan", range = range } },
        LexemeHoldRelease = { GestureRange:new{ ges = "hold_release", range = range } },
    }
    if self.swallows_gestures then
        for _, ges in ipairs(TWO_FINGER_GESTURES) do
            self.ges_events.LexemeSwallow = self.ges_events.LexemeSwallow or {}
            table.insert(self.ges_events.LexemeSwallow, GestureRange:new{ ges = ges, range = range })
        end
    end
end

function View:onLexemeSwallow()
    return true
end

local function paint(self, bb)
    self.hits = {}
    self.drags = {}
    local r = self.dimen
    if self.background then D.rect(bb, r.x, r.y, r.w, r.h, self.background) end
    self:render(bb, r.x, r.y, r.w, r.h)
    -- What was tapped stays pressed a moment after the finger lifts, through what the tap redraws.
    local lingering = self.lingering
    if lingering and time.now() < lingering.untill then paintPressed(bb, lingering.pressed) end
    -- A key held down stays pressed while it repeats.
    if self.repeating then paintPressed(bb, self.repeating.pressed) end
end

function View:paintTo(bb)
    local ok, err = xpcall(paint, Fault.trace, self, bb)
    if not ok then Fault.painting(self, err, bb) end
end

function View:handleEvent(event)
    local ok, result = xpcall(InputContainer.handleEvent, Fault.trace, self, event)
    if ok then return result end
    Fault.handling(self, result)
    return self.takes_all_taps
end

function View:render() end

-- Registers a tap target; later registrations win when targets overlap.
function View:hit(x, y, w, h, on_tap, on_hold)
    table.insert(self.hits, { x = x, y = y, w = w, h = h, tap = on_tap, hold = on_hold })
end

-- Registers a drag target: a finger put down in it and moved calls on_drag(pos, done) as it moves,
-- `done` once it lifts. Painted like tap targets, so what's on screen is what can be dragged.
function View:draggable(x, y, w, h, on_drag)
    table.insert(self.drags, { x = x, y = y, w = w, h = h, drag = on_drag })
end

-- A tap target that shows itself pressed when tapped, as on the Kindle. `pressed` ({ x, y, w, h },
-- each defaulting to the target's) is inverted, with `radius` corners, or gets a black `outline`
-- that thick, or is drawn by `paint(bb)`.
function View:pressable(x, y, w, h, on_tap, pressed)
    pressed = pressed or {}
    self:hit(x, y, w, h, on_tap)
    self.hits[#self.hits].pressed = {
        x = pressed.x or x, y = pressed.y or y, w = pressed.w or w, h = pressed.h or h,
        radius = pressed.radius, outline = pressed.outline, paint = pressed.paint,
    }
end

-- A keyboard key: it acts as the finger goes down. Typing fast with two thumbs puts the next finger
-- down before the last one lifts, and KOReader makes a tap of neither then, only a touch of each.
-- `on_hold` runs when the finger stays down (after the key has acted).
function View:key(x, y, w, h, on_press, pressed, on_hold)
    self:pressable(x, y, w, h, on_press, pressed)
    self.hits[#self.hits].on_touch = true
    self.hits[#self.hits].hold = on_hold
end

-- A key that, held down, goes on acting until the finger lifts, as the Kindle's delete key does.
function View:repeatingKey(x, y, w, h, on_press, pressed)
    self:key(x, y, w, h, on_press, pressed)
    self.hits[#self.hits].repeats = true
end

-- A pressable that, held down, repeats `on_tap` until the finger lifts or slides off it, as the
-- Kindle's delete key does.
function View:repeatable(x, y, w, h, on_tap, pressed)
    self:pressable(x, y, w, h, on_tap, pressed)
    self.hits[#self.hits].repeats = true
end

function paintPressed(bb, p)
    if p.paint then return p.paint(bb) end
    if p.outline then return D.border(bb, p.x, p.y, p.w, p.h, p.outline) end
    D.invert(bb, p.x, p.y, p.w, p.h, p.radius)
end

local shown = Fault.isShown

-- How long the pressed look stays after the finger lifts: the Kindle's key outlines last about that.
local LINGER = time.ms(250)

-- A held key repeats once KOReader sees the hold (half a second), then every REPEAT_S. At most
-- REPEAT_MAX times, should the finger lifting ever go unseen.
local REPEAT_S = 0.1
local REPEAT_MAX = 300

function View:stopRepeat()
    local r = self.repeating
    if not r then return end
    self.repeating = nil
    UIManager:unschedule(r.tick)
    local p = r.pressed
    if not shown(self) then return end
    UIManager:setDirty(self:redrawTarget(), "fast", Geom:new{ x = p.x, y = p.y, w = p.w, h = p.h })
end

function View:startRepeat(target)
    self:stopRepeat()
    local r = { target = target, pressed = target.pressed, count = 0 }
    local action = target.tap
    r.tick = function()
        if self.repeating ~= r then return end
        if not shown(self) or r.count >= REPEAT_MAX then return self:stopRepeat() end
        r.count = r.count + 1
        action()
        if self.repeating == r then UIManager:scheduleIn(REPEAT_S, r.tick) end
    end
    self.repeating = r
    r.tick()
end

-- Shows `p` pressed now, on the screen, while the finger is still down.
function View:pressNow(p)
    UIManager:forceRePaint()
    paintPressed(Screen.bb, p)
    UIManager:setDirty(nil, "fast", Geom:new{ x = p.x, y = p.y, w = p.w, h = p.h })
    UIManager:forceRePaint()
end

-- What to redraw to take a pressed look away: a view that doesn't paint its whole area (the toolbar
-- over the page) needs what's under it drawn too.
function View:redrawTarget()
    return self.background and self or "all"
end

-- A touch that didn't end in a tap: whatever showed pressed is drawn as it was.
function View:releaseTouch()
    local p = self.touched
    self.touched = nil
    if not (p and shown(self)) then return end
    UIManager:setDirty(self:redrawTarget(), "fast", Geom:new{ x = p.x, y = p.y, w = p.w, h = p.h })
end

function View:onLexemeTouch(_, ges)
    -- A new touch: whatever was held has been let go, and a touch that made no tap (another finger
    -- came down first) is drawn plain again.
    self:stopRepeat()
    self:releaseTouch()
    local target = self:findHit(ges.pos)
    if target and target.on_touch and target.tap then
        self:pressNow(target.pressed)
        self:linger(target.pressed)
        target.tap()
        return true
    end
    if target and target.tap and target.pressed then
        self:pressNow(target.pressed)
        self.touched = target.pressed
    end
    -- Like a tap, a touch goes no further than a view that takes every tap.
    return self.takes_all_taps or self:isInside(ges.pos)
end


-- Keeps `p` pressed through the redraws the tap causes, for LINGER after it, then draws it plain.
-- A key tapped before then takes over the pressed look, and the next redraw paints this one plain;
-- its place on the screen is still refreshed here, as a view that refreshes only part of itself
-- while typing (the note card) would leave the outline showing.
function View:linger(p)
    local region = Geom:new{ x = p.x, y = p.y, w = p.w, h = p.h }
    local lingering = { pressed = p, untill = time.now() + LINGER }
    self.lingering = lingering
    local flashes = self.flashes
    UIManager:scheduleIn(time.to_s(LINGER), function()
        if self.lingering == lingering then self.lingering = nil end
        -- A flashing refresh since drew the whole view plain, and the pressed look within it.
        local r = self.dimen
        if self.flashes ~= flashes and self.background and p.x >= r.x and p.y >= r.y
            and p.x + p.w <= r.x + r.w and p.y + p.h <= r.y + r.h then
            return
        end
        if shown(self) then UIManager:setDirty(self:redrawTarget(), "fast", region) end
    end)
end

-- As on the Kindle, the pressed look stays until the screen is next drawn, after the tap has done its work.
function View:showPressed(p)
    local region = Geom:new{ x = p.x, y = p.y, w = p.w, h = p.h }
    -- Whatever was waiting to be drawn goes first, or it would draw over the pressed look.
    UIManager:forceRePaint()
    paintPressed(Screen.bb, p)
    UIManager:setDirty(nil, "fast", region)
    UIManager:forceRePaint()
    UIManager:setDirty(self, "fast", region)
end

function View:findHit(pos)
    for i = #self.hits, 1, -1 do
        local t = self.hits[i]
        if pos.x >= t.x and pos.x < t.x + t.w and pos.y >= t.y and pos.y < t.y + t.h then
            return t
        end
    end
end

function View:isInside(pos)
    local r = self.dimen
    return pos.x >= r.x and pos.x < r.x + r.w and pos.y >= r.y and pos.y < r.y + r.h
end

function View:onLexemeTap(_, ges)
    self:stopRepeat()
    self.last_tap = ges.pos
    local target = self:findHit(ges.pos)
    -- A key did its work when the finger went down.
    if target and target.on_touch then return true end
    local touched = self.touched
    self.touched = nil
    if target and target.tap then
        if target.pressed then
            if touched ~= target.pressed then self:showPressed(target.pressed) end
            self:linger(target.pressed)
        end
        target.tap()
        return true
    end
    if touched then
        self.touched = touched
        self:releaseTouch()
    end
    if not self:isInside(ges.pos) then
        self:onTapOutside(ges)
    end
    return self.takes_all_taps
end

function View:onLexemeHold(_, ges)
    local target = self:findHit(ges.pos)
    if target and target.repeats and target.tap then
        -- It shows pressed already, from the touch, and stays so while it repeats.
        self.touched = nil
        self:startRepeat(target)
        return true
    end
    self:releaseTouch()
    if target and target.hold then
        target.hold()
        return true
    end
    -- A finger resting on a drag target before it moves.
    local drag = self:findDrag(ges.pos)
    if drag then
        self.dragging, self.drag_start = drag, nil
        drag.drag(ges.pos, false)
        return true
    end
    return self.takes_all_taps
end

function View:findDrag(pos)
    for i = #self.drags, 1, -1 do
        local t = self.drags[i]
        if pos.x >= t.x and pos.x < t.x + t.w and pos.y >= t.y and pos.y < t.y + t.h then return t end
    end
end

-- Moves the drag under way to `pos`; whether there was one.
function View:dragTo(pos, done)
    local drag = self.dragging
    if not drag then return false end
    if done then self.dragging, self.drag_start = nil, nil end
    drag.drag(pos, done)
    return true
end

function View:onLexemePan(_, ges)
    self:releaseTouch()
    local start = ges.start_pos or ges.pos
    local same = self.drag_start and self.drag_start.x == start.x and self.drag_start.y == start.y
    if not (self.dragging and same) then
        self.dragging, self.drag_start = self:findDrag(start), start
    end
    if self:dragTo(ges.pos, false) then return true end
end

function View:onLexemePanRelease(_, ges)
    if self:dragTo(ges.pos, true) then return true end
end

function View:onLexemeHoldPan(_, ges)
    local r = self.repeating
    if r then
        -- Sliding off the key stops it, as on the Kindle.
        local t, pos = r.target, ges.pos
        if not (pos.x >= t.x and pos.x < t.x + t.w and pos.y >= t.y and pos.y < t.y + t.h) then self:stopRepeat() end
        return true
    end
    if self:dragTo(ges.pos, false) then return true end
end

function View:onLexemeHoldRelease(_, ges)
    if self.repeating then
        self:stopRepeat()
        return true
    end
    if self:dragTo(ges.pos, true) then return true end
end

local SLANTED = { northeast = true, northwest = true, southeast = true, southwest = true }

-- KOReader names a slanted swipe (30° to 60° off the edges) "northeast" and the like; the views
-- here go by the four directions, so a slanted one counts as the one it leans to.
function View.straighten(direction, from, to)
    if not (SLANTED[direction] and from and to) then return direction end
    local dx, dy = to.x - from.x, to.y - from.y
    if math.abs(dx) > math.abs(dy) then return dx < 0 and "west" or "east" end
    return dy < 0 and "north" or "south"
end

function View:onLexemeSwipe(_, ges)
    self:stopRepeat()
    self:releaseTouch()
    -- A quick drag ends as a swipe, from where the finger went down to where it lifted.
    local drag = self.dragging or self:findDrag(ges.pos)
    if drag then
        self.dragging = drag
        self:dragTo(ges.end_pos or ges.pos, true)
        return true
    end
    if not self:isInside(ges.pos) then return self.takes_all_taps end
    local handled = self:onSwipe(View.straighten(ges.direction, ges.pos, ges.end_pos), ges)
    return handled or self.takes_all_taps
end

function View:onSwipe() end

function View:onTapOutside()
    self:close()
end

function View:show(refresh)
    UIManager:show(self, refresh or "ui")
end

local function readerOnTop()
    local stack = UIManager._window_stack
    local top = stack and stack[#stack]
    local reader = require("apps/reader/readerui").instance
    return top ~= nil and reader ~= nil and top.widget == reader
end

-- Without `refresh`, a panel over the page that leaves the page alone flashes the whole screen, when
-- Settings > Reading options asks for it. Pass "ui" when another panel takes its place.
function View:close(refresh)
    self:stopRepeat()
    UIManager:close(self, refresh or "ui", self.dimen)
    if not refresh and require("lexeme/refresh").afterPanels() and readerOnTop() then
        UIManager:setDirty(nil, "full")
    end
    if self.on_close then self.on_close() end
end

-- A flashing refresh draws a new page: what was pressed on the old one isn't there to keep pressed.
-- A closed one, refreshed by something it started (Wi-Fi turning on), has nothing to draw.
function View:refresh(kind)
    if not shown(self) then return end
    if kind == "flashui" or kind == "full" then
        self.lingering = nil
        self.flashes = (self.flashes or 0) + 1
    end
    UIManager:setDirty(self, kind or "ui", self.dimen)
end

return View
