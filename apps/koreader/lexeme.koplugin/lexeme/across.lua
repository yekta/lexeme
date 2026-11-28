--[[
Selecting across pages as Amazon's reader does (Settings > Reading options > Select across pages, on
unless turned off).

While text is being selected, a finger resting in the page's bottom-right corner (its right fifth
and bottom tenth) turns to the next page, which shows 1.7 s after the finger got there. The
selection then runs only to the end of the new page's first sentence, wherever the finger is;
1.3 s later it follows the finger again, and a finger still in the corner turns again 1.2 s after
that. KOReader's own way, scrolling the page while the finger is in a corner, is off meanwhile.
Measured on a Paperwhite 5.

As the finger lifts, a selection that goes on over the page is kept as a highlight, as Amazon's
reader does (lexeme/reader.lua), and a highlight that goes on over the page has a tab pointing
that way (lexeme/marks.lua).
]]
local Event = require("ui/event")
local Screen = require("device").screen
local UIManager = require("ui/uimanager")

local Across = {}

-- Amazon's page shows 1.7 s after the finger reaches the corner; drawing the page takes 0.5 s of that.
local DWELL_S, FIRST_SENTENCE_S, AGAIN_S = 1.2, 1.3, 1.2
-- How far up from the finger a word is looked for, when the finger is below the text.
local REACH_UP, REACH_STEP = 360, 24
-- Words looked at for the end of the page's first sentence.
local MAX_WORDS = 600

function Across.enabled()
    return G_reader_settings:nilOrTrue("lexeme_select_across_pages")
end

local function inCorner(pos)
    return pos.x >= Screen:getWidth() * 0.8 and pos.y >= Screen:getHeight() * 0.9
end

-- A sentence's last mark, and the closing quotes and brackets that may follow it.
local SENTENCE_MARKS = { ["."] = true, ["?"] = true, ["!"] = true }
local CLOSERS = {
    ["\""] = true, ["'"] = true, [")"] = true, ["]"] = true,
    ["\u{201D}"] = true, ["\u{2019}"] = true, ["\u{00BB}"] = true,
}

-- How many characters at the start of `text` end a sentence (a . ? or !, with what closes after
-- it); 0 when it doesn't start so.
local function sentenceEndLength(text)
    local n, ended = 0, false
    for char in text:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
        if SENTENCE_MARKS[char] then
            ended = true
        elseif not CLOSERS[char] then
            break
        end
        n = n + 1
    end
    return ended and n or 0
end

-- The end of the first sentence that ends on this page (its first . ? or !, across paragraphs too),
-- or of the page's last word when none does. crengine's words end before their punctuation, so
-- each word's is at the start of the text up to the next word's end.
local function firstSentenceEnd(document)
    local from = document:getXPointer()
    local last
    for _ = 1, MAX_WORDS do
        local word_end = document:getNextVisibleWordEnd(from)
        if not word_end or not document:isXPointerInCurrentPage(word_end) then break end
        local n = sentenceEndLength(document:getTextFromXPointers(from, word_end) or "")
        if n > 0 and last then
            local stop = from
            for _ = 1, n do stop = document:getNextVisibleChar(stop) or stop end
            return stop
        end
        last = word_end
        from = word_end
    end
    return last
end

-- The text from `a` to `b`, either way round, with its boxes on this page.
function Across.range(document, a, b)
    if document:compareXPointers(a, b) == -1 then a, b = b, a end
    local text = document:getTextFromXPointers(a, b)
    if not text then return end
    return { text = text, pos0 = a, pos1 = b, sboxes = document:getScreenBoxesFromPositions(a, b, true) }
end

-- The end of the word under `pos`, or under the nearest point above it with text: a finger in the
-- corner is often below the page's last line.
local function wordEndAt(document, pos)
    local raw = document._document
    for dy = 0, REACH_UP, REACH_STEP do
        local y = pos.y - dy
        local word = raw:getTextFromPositions(pos.x, y, pos.x, y, false, false)
        if word and word.pos1 then return word.pos1 end
    end
end

-- The selection from `anchor` to the word under `pos`.
function Across.selectTo(document, anchor, pos)
    local stop = wordEndAt(document, pos)
    if stop then return Across.range(document, anchor, stop) end
end

-- Whether the selection starts before this page and goes on after it.
function Across.spans(ui, selected)
    if not (ui.rolling and selected and selected.pos0 and selected.pos1) then return false, false end
    local document = ui.document
    local before = type(selected.pos0) == "string" and not document:isXPointerInCurrentPage(selected.pos0)
    local after = type(selected.pos1) == "string" and not document:isXPointerInCurrentPage(selected.pos1)
    return before, after
end

-- Whether the selection goes on from an earlier page or to a later one.
function Across.continues(ui, selected)
    local before, after = Across.spans(ui, selected)
    return before or after
end

-- The selection's boxes on the page shown: a selection kept while the page turns gets them again.
function Across.boxes(ui, selected)
    if not (ui.rolling and selected.pos0 and selected.pos1 and type(selected.pos0) == "string") then
        return selected.sboxes
    end
    local at = ui.document:getCurrentPos()
    if selected.lexeme_at == nil then
        selected.lexeme_at = at
    elseif selected.lexeme_at ~= at then
        selected.sboxes = ui.document:getScreenBoxesFromPositions(selected.pos0, selected.pos1, true)
        selected.lexeme_at = at
    end
    return selected.sboxes
end

function Across.install(ui)
    if not ui.rolling then return end
    local hl = ui.highlight
    local document = ui.document
    -- One selection's turns: where it started, where the finger is, and what's scheduled.
    local state = {}

    local function setSelection(selected)
        if not selected then return end
        local current = hl.selected_text
        if current and current.pos0 == selected.pos0 and current.pos1 == selected.pos1 then return end
        selected.lexeme_at = document:getCurrentPos()
        hl.selected_text = selected
        hl.is_word_selection = false
        hl:_resetHoldTimer()
        UIManager:setDirty(hl.dialog, "ui")
    end

    local turn

    local function unscheduleTurn()
        if state.turn_scheduled then
            UIManager:unschedule(turn)
            state.turn_scheduled = nil
        end
    end

    local function scheduleTurn(delay)
        if state.turn_scheduled then return end
        state.turn_scheduled = true
        UIManager:scheduleIn(delay, turn)
    end

    -- Once the page's first sentence has been shown a while, the selection follows the finger again.
    local function follow()
        state.waiting = false
        if not (hl.hold_pos and state.anchor) then return end
        setSelection(Across.selectTo(document, state.anchor, state.finger))
        if inCorner(state.finger) then scheduleTurn(AGAIN_S) end
    end

    turn = function()
        state.turn_scheduled = nil
        if not (hl.hold_pos and hl.selected_text and hl.selected_text.pos0) then return end
        if document:getCurrentPage() >= document:getPageCount() then return end
        state.anchor = state.anchor or hl.selected_text_start_xpointer or hl.selected_text.pos0
        ui:handleEvent(Event:new("GotoViewRel", 1))
        state.turned = true
        state.waiting = true
        local stop = firstSentenceEnd(document)
        if stop then setSelection(Across.range(document, state.anchor, stop)) end
        UIManager:scheduleIn(FIRST_SENTENCE_S, follow)
    end

    local function reset()
        unscheduleTurn()
        UIManager:unschedule(follow)
        state = {}
    end

    local on_hold, on_hold_pan, on_hold_release = hl.onHold, hl.onHoldPan, hl.onHoldRelease
    hl.onHold = function(self, arg, ges)
        reset()
        return on_hold(self, arg, ges)
    end
    hl.onHoldPan = function(self, arg, ges)
        if not (Across.enabled() and ui.view.view_mode == "page" and self.hold_pos) then
            return on_hold_pan(self, arg, ges)
        end
        state.finger = ges.pos
        -- The corner counts from when the finger goes in; while the page's first sentence shows,
        -- follow() looks at where the finger is.
        local was_in = state.in_corner
        state.in_corner = inCorner(ges.pos)
        if not state.waiting then
            if not state.in_corner then
                unscheduleTurn()
            elseif not was_in then
                scheduleTurn(DWELL_S)
            end
        end
        -- After a turn the selection is made from where it started, which is on an earlier page.
        if state.turned then
            if not state.waiting then setSelection(Across.selectTo(document, state.anchor, ges.pos)) end
            return true
        end
        local allow = self.allow_corner_scroll
        self.allow_corner_scroll = false
        local handled = on_hold_pan(self, arg, ges)
        self.allow_corner_scroll = allow
        return handled
    end
    hl.onHoldRelease = function(self, ...)
        reset()
        return on_hold_release(self, ...)
    end
end

return Across
