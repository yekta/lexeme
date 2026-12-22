-- A screen that fails while drawing or taking a tap: run with `lua spec/fault_spec.lua` from apps/koreader.
package.path = "spec/?.lua;" .. package.path
local S = require("stand_in")

local now, ticks, stack, logged, painted = 0, {}, {}, {}, {}
local ignored = { taps = false, all = false }
local Device = {
    screen = { getWidth = function() return 1236 end, getHeight = function() return 1648 end },
    input = { inhibitInput = function(_, on) ignored.taps = on end },
    setIgnoreInput = function(_, on) ignored.all = on end,
}
package.loaded["device"] = Device
package.loaded["ui/geometry"] = S.class()
package.loaded["ui/gesturerange"] = S.class()
package.loaded["ui/time"] = { now = function() return now end, s = function(n) return n end,
    ms = function(n) return n / 1000 end, to_s = function(n) return n end }
package.loaded["logger"] = { err = function(...) table.insert(logged, table.concat({ ... }, " ")) end }
package.loaded["lexeme/refresh"] = { afterPanels = function() return false end }
package.loaded["lexeme/draw"] = setmetatable({
    s = function(n) return n end,
    wrap = function(_, text) return { text } end,
    width = function() return 100 end,
    textCenter = function(_, _, _, _, text) table.insert(painted, text) end,
}, { __index = function() return function() end end })
package.loaded["ui/widget/container/inputcontainer"].handleEvent = function(self, event)
    return self[event.handler] and self[event.handler](self, nil, event.ges)
end
local UIManager = { _window_stack = stack, dirty = {} }
function UIManager.show(_, widget) table.insert(stack, { widget = widget }) end
function UIManager.close(_, widget)
    for i = #stack, 1, -1 do
        if stack[i].widget == widget then
            table.remove(stack, i)
            if widget.onCloseWidget then widget:onCloseWidget() end
        end
    end
end
function UIManager.setDirty(_, widget) table.insert(UIManager.dirty, widget) end
function UIManager.nextTick(_, f) table.insert(ticks, f) end
function UIManager.scheduleIn() end
function UIManager.unschedule() end
function UIManager.forceRePaint() end
package.loaded["ui/uimanager"] = UIManager

local View = require("lexeme/view")
local Toast = require("lexeme/toast")
local Fault = require("lexeme/fault")

local toasts = {}
Toast.show = function(text) table.insert(toasts, text) end

local function settle()
    while #ticks > 0 do table.remove(ticks, 1)() end
end
local function reset()
    now = now + 1000
    logged, toasts, painted = {}, {}, {}
    while #stack > 0 do table.remove(stack) end
end
local function on(view)
    for _, window in ipairs(stack) do if window.widget == view then return true end end
    return false
end
local function tap(view, x, y)
    return view:handleEvent({ handler = "onLexemeTap", ges = { pos = { x = x or 5, y = y or 5 } } })
end

-- Drawing.
local Broken = View:extend{}
function Broken:render() error("no cover") end
reset()
local closes = 0
local view = Broken:new{ on_close = function() closes = closes + 1 end }
view:show()
S.check("a paint that fails doesn't leave the view", true, (pcall(view.paintTo, view, {})))
view:paintTo({})
S.check("it closes after the paint, not in it", true, on(view))
settle()
S.check("it's closed", false, on(view))
S.check("as closing it does", 1, closes)
S.check("with one message", 1, #toasts)
S.check("the log has the error", true, logged[1]:find("no cover", 1, true) ~= nil)
S.check("and where it came from", true, logged[1]:find("stack traceback", 1, true) ~= nil
    and logged[1]:find("fault_spec.lua", 1, true) ~= nil)

-- A screen that whatever is under it opens again.
reset()
local opened = 0
local function open()
    opened = opened + 1
    if opened > 20 then return end
    local again = Broken:new{ on_close = open }
    again:show()
    again:paintTo({})
end
open()
settle()
S.check("one that opens itself again doesn't go round", 2, opened)
S.check("and nothing is left open", 0, #stack)
S.check("each time is in the log", 2, #logged)
now = now + 61
local later = Broken:new{ on_close = function() closes = closes + 1 end }
later:show()
later:paintTo({})
settle()
S.check("a minute later it closes as the first time", 2, closes)

-- Taps.
reset()
local Panel = View:extend{}
function Panel:render(_, x, y) self:hit(x, y, 100, 100, function() error("no database") end) end
local panel = Panel:new{}
panel:show()
panel:paintTo({})
S.check("a tap that fails goes no further", true, tap(panel))
settle()
S.check("the panel is closed", false, on(panel))
S.check("the log says why", true, logged[1]:find("no database", 1, true) ~= nil)
S.check("with a message", 1, #toasts)

-- KOReader lays the book out, ignoring input as it does, and that fails.
local LaysOut = View:extend{}
function LaysOut:render(_, x, y)
    self:hit(x, y, 100, 100, function()
        ignored.taps, ignored.all = true, true
        error("no page")
    end)
end
for _, asleep in ipairs{ false, true } do
    reset()
    Device.screen_saver_mode = asleep
    local lays_out = LaysOut:new{}
    lays_out:show()
    lays_out:paintTo({})
    tap(lays_out)
    settle()
    S.check(asleep and "asleep, taps stay off" or "taps are taken again", asleep, ignored.taps)
    S.check(asleep and "and all input with them" or "and all other input", asleep, ignored.all)
end
Device.screen_saver_mode = nil

-- One that fails as it closes too.
reset()
local Stuck = Panel:extend{ onClose = nil }
function Stuck.close() error("can't close") end
local stuck = Stuck:new{}
stuck:show()
stuck:paintTo({})
tap(stuck)
settle()
S.check("one that can't close itself is closed", false, on(stuck))
S.check("both errors are in the log", 2, #logged)

-- One that keeps something (the note card) keeps it however soon it fails again.
reset()
local kept = 0
local Card = Panel:extend{ closeAfterFault = function(self) kept = kept + 1; UIManager:close(self) end }
for _ = 1, 2 do
    local card = Card:new{}
    card:show()
    card:paintTo({})
    tap(card)
    settle()
end
S.check("a card keeps what's written both times", 2, kept)

-- A message that can't be drawn.
reset()
local wrong = Toast:new{ text = "Saved" }
wrong.render = function() error("no font") end
UIManager:show(wrong)
wrong:paintTo({})
settle()
S.check("a message that fails goes", 0, #stack)
S.check("without another", 0, #toasts)

-- Home.
reset()
local left, tab = false, "home"
local Home = View:extend{ stays_open = true }
function Home.render(self, _, x, y)
    self:hit(x, y, 1236, 1648, function() error("no library") end)
    if tab == "home" then error("no books") end
end
function Home.waysOut()
    return { { text = "Go to Library", callback = function() tab = "library" end },
        { text = "Exit KOReader", callback = function() left = true end } }
end
local home = Home:new{}
home:show()
for _ = 1, 5 do home:paintTo({}) end
settle()
S.check("Home stays", true, on(home))
S.check("without a message, which would have it drawn again", 0, #toasts)
S.check("drawn five times, the error is in the log once", 1, #logged)
S.check("it says so instead", "Something went wrong|Go to Library|Exit KOReader", table.concat(painted, "|", 1, 3))
tap(home, 618, 900)
S.check("Exit KOReader leaves", true, left)
S.check("and nothing under it is tapped", 1, #logged)
tap(home, 618, 750)
home:paintTo({})
tap(home)
settle()
S.check("the other tab works, and stays when a tap in it fails", true, on(home))
S.check("with a message", 1, #toasts)
now = now + 61
tab = "home"
home:paintTo({})
S.check("a minute later the error is logged again", 3, #logged)

-- What's drawn over the page.
reset()
local calls = 0
local Marks = S.class{ paintTo = function(_, _, x) calls = calls + 1; error("no box " .. x) end }
local marks = Fault.guarded(Marks:new{})
for _ = 1, 5 do marks:paintTo({}, 0, 0) end
S.check("marks that fail stop after the second time", 2, calls)
S.check("both in the log", 2, #logged)

-- A closed screen, refreshed by something it had started.
reset()
local quiet = View:new{}
quiet:show()
UIManager.dirty = {}
quiet:refresh()
S.check("an open screen refreshes", 1, #UIManager.dirty)
quiet:close()
UIManager.dirty = {}
quiet:refresh()
S.check("a closed one doesn't", 0, #UIManager.dirty)
quiet:show()
quiet:refresh()
S.check("opened again, it does", 1, #UIManager.dirty)

S.done()
