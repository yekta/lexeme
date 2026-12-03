--[[
Selecting across pages as Amazon's reader does (Settings > Reading options > Select across pages, on
unless turned off).

While text is being selected, a finger resting in the page's bottom-right corner (its right fifth
and bottom tenth) turns to the next page, which shows 1.7 s after the finger got there. The
selection then runs only to the end of the new page's first sentence, wherever the finger is;
1.3 s later it follows the finger again, and a finger still in the corner turns again 1.2 s after
that. KOReader's own way, scrolling the page while the finger is in a corner, is off meanwhile.
Measured on a Paperwhite 5.

Backwards it goes the same way, as Amazon's guides describe it: a finger resting in the top-left
corner (left fifth, top tenth) turns to the previous page, and the selection first runs back only
to the start of that page's last sentence.

Once the finger lifts, it stays a selection, as one on a single page does (Amazon's reader
highlights it by itself); its end on another page has no handle (lexeme/marks.lua).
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

-- The way a finger resting at `pos` turns: 1 in the bottom-right corner, -1 in the top-left one.
local function cornerTurn(pos)
    local w, h = Screen:getWidth(), Screen:getHeight()
    if pos.x >= w * 0.8 and pos.y >= h * 0.9 then return 1 end
    if pos.x <= w * 0.2 and pos.y <= h * 0.1 then return -1 end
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

-- The start of the last sentence that starts on this page (after the last . ? or ! before the page's
-- end), or of the page's first word when none does: firstSentenceEnd() the other way round.
local function lastSentenceStart(document)
    local page = document:getCurrentPage()
    if page >= document:getPageCount() then return end
    local from = document:getPageXPointer(page + 1)
    local first
    for _ = 1, MAX_WORDS do
        local word_start = from and document:getPrevVisibleWordStart(from)
        if not word_start or not document:isXPointerInCurrentPage(word_start) then break end
        first = word_start
        local before = document:getPrevVisibleWordEnd(word_start)
        if not before then break end
        if sentenceEndLength(document:getTextFromXPointers(before, word_start) or "") > 0 then
            return word_start
        end
        from = word_start
    end
    return first
end

-- The text from `a` to `b`, either way round, with its boxes on this page.
function Across.range(document, a, b)
    if document:compareXPointers(a, b) == -1 then a, b = b, a end
    local text = document:getTextFromXPointers(a, b)
    if not text then return end
    return { text = text, pos0 = a, pos1 = b, sboxes = document:getScreenBoxesFromPositions(a, b, true) }
end

-- The word under `pos`, or under the nearest point towards the text with one: a finger in the
-- bottom corner is often below the page's last line, one in the top corner above its first.
local function wordAt(document, pos)
    local raw = document._document
    local towards = pos.y < Screen:getHeight() / 2 and 1 or -1
    for dy = 0, REACH_UP, REACH_STEP do
        local y = pos.y + towards * dy
        local word = raw:getTextFromPositions(pos.x, y, pos.x, y, false, false)
        if word and word.pos0 and word.pos1 then return word end
    end
end

-- The selection from `anchor` to the word under `pos`, that word included on either side of it.
function Across.selectTo(document, anchor, pos)
    local word = wordAt(document, pos)
    if not word then return end
    local before = document:compareXPointers(word.pos0, anchor) == 1
    return Across.range(document, anchor, before and word.pos0 or word.pos1)
end

-- Whether the selection starts before this page and goes on after it.
function Across.spans(ui, selected)
    if not (ui.rolling and selected and selected.pos0 and selected.pos1) then return false, false end
    local document = ui.document
    local before = type(selected.pos0) == "string" and not document:isXPointerInCurrentPage(selected.pos0)
    local after = type(selected.pos1) == "string" and not document:isXPointerInCurrentPage(selected.pos1)
    return before, after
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

    -- Once the page's first (or last) sentence has been shown a while, the selection follows the
    -- finger again.
    local function follow()
        state.waiting = false
        if not (hl.hold_pos and state.anchor) then return end
        setSelection(Across.selectTo(document, state.anchor, state.finger))
        if state.corner then scheduleTurn(AGAIN_S) end
    end

    turn = function()
        state.turn_scheduled = nil
        local by = state.corner
        local selected = hl.selected_text
        if not (by and hl.hold_pos and selected and selected.pos0) then return end
        local page = document:getCurrentPage()
        if (by > 0 and page >= document:getPageCount()) or (by < 0 and page <= 1) then return end
        -- The selection keeps the word the finger first held: from its start going on, to its end going back.
        if not state.anchor then
            if by > 0 then
                state.anchor = hl.selected_text_start_xpointer or selected.pos0
            else
                state.anchor = state.held_end or selected.pos1
            end
        end
        ui:handleEvent(Event:new("GotoViewRel", by))
        state.turned = true
        state.waiting = true
        local stop = by > 0 and firstSentenceEnd(document) or lastSentenceStart(document)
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
        local handled = on_hold(self, arg, ges)
        state.held_end = self.selected_text and self.selected_text.pos1
        return handled
    end
    hl.onHoldPan = function(self, arg, ges)
        if not (Across.enabled() and ui.view.view_mode == "page" and self.hold_pos) then
            return on_hold_pan(self, arg, ges)
        end
        state.finger = ges.pos
        -- A corner counts from when the finger goes in; while the page's first (or last) sentence
        -- shows, follow() looks at where the finger is.
        local was = state.corner
        state.corner = cornerTurn(ges.pos)
        if not state.waiting and state.corner ~= was then
            unscheduleTurn()
            if state.corner then scheduleTurn(DWELL_S) end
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
