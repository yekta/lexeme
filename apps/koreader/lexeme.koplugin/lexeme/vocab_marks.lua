--[[
Words being learned in Vocabulary Builder, marked where they come up in a book with a dotted line
under them, as language-learning apps mark them. Off unless Settings > Reading options turns it on.

Each page's text is read once and checked against the Learning words of the book's language; only
a page that has one is walked word by word to find where it is. What was found is kept per page
(as positions in the book, not on the screen), so turning back, or the page drawn again under a
menu, costs only the drawing. The next page's words are found a moment after a page is shown, while
it is being read, so turning on to it costs only the drawing too (as KOReader renders a PDF's next
page ahead). Page view only: in scroll view the screen is not one page.
]]
local UIManager = require("ui/uimanager")
local Utf8Proc = require("ffi/utf8proc")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local logger = require("logger")
local time = require("ui/time")

local D = require("lexeme/draw")
local Languages = require("lexeme/languages")
local Vocabulary = require("lexeme/vocabulary")

local VocabMarks = WidgetContainer:extend{
    ui = nil,
}

local MAX_WALK = 1500 -- words walked on one page at most
local MAX_PAGES = 400 -- pages remembered before starting afresh
local AHEAD_DELAY = 1 -- seconds a page is shown before the next one's words are found
local DOT, GAP, THICK = 3, 3, 2

function VocabMarks.enabled()
    return G_reader_settings:isTrue("lexeme_vocabulary_marks") and Vocabulary.enabled()
end

-- The words of a piece of text, lowercased: punctuation (quotes, dashes, apostrophes, spaces of
-- every width) splits them.
function VocabMarks.words(text)
    text = text:gsub("\226\128[\128-\191]", " "):gsub("\194[\160-\191]", " ")
    local out = {}
    for word in text:gmatch("[%w\128-\255]+") do table.insert(out, Utf8Proc.lowercase(word)) end
    return out
end

-- How many words of the text are in the set.
local function count(text, set)
    local n = 0
    for _, word in ipairs(VocabMarks.words(text)) do
        if set[word] then n = n + 1 end
    end
    return n
end

-- Where page `page` starts, and where the next one does (nil at the book's end).
local function pageRange(doc, page)
    local pages = doc:getPageCount()
    if page > pages then return nil end
    local next_page = page + (doc:getVisiblePageCount() or 1)
    return doc:getPageXPointer(page), next_page <= pages and doc:getPageXPointer(next_page) or nil
end

-- The set's words on the page from `from` to `to` (nil: the book's end), as { start, end } positions.
function VocabMarks.find(doc, from, to, set)
    local wanted = MAX_WALK
    if to then
        wanted = count(doc:getTextFromXPointers(from, to) or "", set)
        if wanted == 0 then return {} end
    end
    local found = {}
    local start = from
    for _ = 1, MAX_WALK do
        local stop = doc:getNextVisibleWordEnd(start)
        if not stop or (to and doc:compareXPointers(to, stop) == 1) then break end
        local n = count(doc:getTextFromXPointers(start, stop) or "", set)
        if n > 0 then
            table.insert(found, { start, stop })
            wanted = wanted - n
            if wanted <= 0 then break end
        end
        local next_start = doc:getNextVisibleWordStart(stop)
        if not next_start or next_start == start then break end
        start = next_start
    end
    return found
end

-- The book's language, or nil when it doesn't say: then every language's words count.
local function bookLanguage(ui)
    local props = ui.doc_props or {}
    return Languages.code(props.language)
end

function VocabMarks:paintTo(bb, x, y)
    if not (self.ui.rolling and self.ui.document and self.ui.view.view_mode == "page" and VocabMarks.enabled()) then
        return
    end
    local ok, err = pcall(self.paint, self, bb, x, y)
    if not ok then logger.warn("Lexeme: vocabulary marks:", err) end
end

-- The marks on page `page`, found now unless they were before.
function VocabMarks:marksOn(doc, page)
    local from, to = pageRange(doc, page)
    if not from then return nil end
    local key = from .. "|" .. (to or "")
    local found = self.pages[key]
    if not found then
        if self.page_count >= MAX_PAGES then self.pages, self.page_count = {}, 0 end
        local started = time.now()
        found = VocabMarks.find(doc, from, to, self.set)
        logger.dbg("Lexeme: vocabulary marks:", #found, "on page", page, "in", time.to_ms(time.since(started)), "ms")
        self.pages[key] = found
        self.page_count = self.page_count + 1
    end
    return found
end

-- Finds the next page's marks ahead of turning to it.
function VocabMarks:findAhead()
    local doc = self.ui.document
    if not (doc and self.set and self.version == Vocabulary.version and VocabMarks.enabled()) then return end
    local ok, err = pcall(self.marksOn, self, doc, doc:getCurrentPage() + (doc:getVisiblePageCount() or 1))
    if not ok then logger.warn("Lexeme: vocabulary marks ahead:", err) end
end

function VocabMarks:paint(bb, x, y)
    if self.version ~= Vocabulary.version or not self.set then
        self.set = Vocabulary.learningSet(bookLanguage(self.ui))
        self.version = Vocabulary.version
        self.pages, self.page_count = {}, 0
    end
    if not next(self.set) then return end
    local doc = self.ui.document
    local found = self:marksOn(doc, doc:getCurrentPage())
    if not found then return end
    self.ahead = self.ahead or function() self:findAhead() end
    UIManager:unschedule(self.ahead)
    UIManager:scheduleIn(AHEAD_DELAY, self.ahead)
    local thick, dot, gap = D.px(THICK), D.px(DOT), D.px(GAP)
    for _, range in ipairs(found) do
        for _, box in ipairs(doc:getScreenBoxesFromPositions(range[1], range[2], true) or {}) do
            local line_y = y + box.y + box.h - thick
            for dx = 0, box.w - dot, dot + gap do
                D.rect(bb, x + box.x + dx, line_y, dot, thick, D.gray(85))
            end
        end
    end
end

return VocabMarks
