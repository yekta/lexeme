-- A short message at the bottom of the screen that goes away by itself.
local Geom = require("ui/geometry")
local Screen = require("device").screen
local UIManager = require("ui/uimanager")

local D = require("lexeme/draw")
local Spinner = require("lexeme/spinner")
local View = require("lexeme/view")

local SPINNER, SPINNER_GAP = 44, 20
local MAX_LINES, LINE_HEIGHT = 3, 44
-- The button of a message with one, right of the text behind a rule.
local ACTION_PAD, RULE = 40, 2

local Toast = View:extend{
    text = nil,
    spinning = false,
    takes_all_taps = false,
    background = false,
    -- KOReader sends taps on to the page under a toast; under any other window they'd go nowhere
    -- while it's up.
    toast = true,
    -- A button's label and what a tap on it does.
    action = nil,
    on_action = nil,
}

function Toast:init()
    self.face = D.face("medium", 32)
    self.action_w = self.action and D.width(D.face("bold", 32), self.action) + 2 * D.s(ACTION_PAD) or 0
    self.text_x = self.spinning and D.s(48 + SPINNER + SPINNER_GAP) or D.s(48)
    local max_text_w = Screen:getWidth() - D.s(2 * 60) - self.text_x - D.s(48) - self.action_w
    self.lines = D.wrap(self.face, self.text, max_text_w, MAX_LINES)
    local text_w = 0
    for _, line in ipairs(self.lines) do text_w = math.max(text_w, D.width(self.face, line)) end
    local w = text_w + self.text_x + D.s(48) + self.action_w
    local h = D.s(96 + (#self.lines - 1) * LINE_HEIGHT)
    self.region = Geom:new{
        x = math.floor((Screen:getWidth() - w) / 2),
        y = Screen:getHeight() - D.s(164) - h,
        w = w,
        h = h,
    }
    View.init(self)
end

function Toast:render(bb, x, y, w, h)
    D.roundRect(bb, x, y, w, h, D.WHITE, D.s(48))
    D.border(bb, x, y, w, h, D.s(3), D.BLACK, D.s(48))
    for i, line in ipairs(self.lines) do
        D.text(bb, x + self.text_x, y + D.s(60 + (i - 1) * LINE_HEIGHT), self.face, line, D.BLACK)
    end
    if self.spinning then D.icon(bb, "spinner", self:spinnerBox()) end
    if self.action then
        local left = x + w - self.action_w
        D.rect(bb, left, y + D.s(24), D.s(RULE), h - D.s(48))
        D.textCenter(bb, left + self.action_w / 2, y + h / 2 + D.s(12), D.face("bold", 32), self.action)
        self:hit(left, y, self.action_w, h, self.on_action)
    end
end

-- KOReader gives a toast's touches to what's under it too: a tap on the button would turn the page as well.
-- One that ends here but began on the page, as selecting text can, is the page's.
local BEGINS = { touch = true, tap = true, double_tap = true, hold = true, swipe = true }

function Toast:handleEvent(event)
    local ges = self.action and event.handler == "onGesture" and event.args[1]
    local handled = View.handleEvent(self, event)
    if ges and BEGINS[ges.ges] and ges.pos and self:isInside(ges.pos) then event.handler = "onLexemeToastGesture" end
    return handled
end

function Toast:spinnerBox()
    local size = D.s(SPINNER)
    return self.region.x + D.s(48), self.region.y + math.floor((self.region.h - size) / 2), size, size
end

-- Up for `seconds` (2 unless given).
function Toast.show(text, seconds)
    local toast = Toast:new{ text = text }
    UIManager:show(toast, "ui")
    UIManager:scheduleIn(seconds or 2, function() UIManager:close(toast, "ui", toast.dimen) end)
end

-- With a button, `action`, that runs `on_action`; returns a function that closes it.
function Toast.offer(text, action, on_action, seconds)
    local toast
    local function close()
        UIManager:unschedule(close)
        if toast then UIManager:close(toast, "ui", toast.dimen) end
        toast = nil
    end
    toast = Toast:new{ text = text, action = action, on_action = function()
        close()
        on_action()
    end }
    UIManager:show(toast, "ui")
    UIManager:scheduleIn(seconds, close)
    return close
end

-- Stays up with its spinner turning while what comes next blocks; returns a function that closes it.
function Toast.busy(text)
    local toast = Toast:new{ text = text, spinning = true }
    UIManager:show(toast, "ui")
    UIManager:forceRePaint()
    local x, y, size = toast:spinnerBox()
    Spinner.start(x, y, size)
    return function()
        Spinner.stop()
        UIManager:close(toast, "ui", toast.dimen)
    end
end

return Toast
