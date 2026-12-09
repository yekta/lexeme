-- The page being read, translated: from the reader's ⋮ menu, a screen with the page's text in the
-- translation language, laid out like the dictionary sheet's Translate tab.
local UIManager = require("ui/uimanager")
local logger = require("logger")

local D = require("lexeme/draw")
local Menu = require("lexeme/menu")
local Scrollbar = require("lexeme/scrollbar")
local TitleBar = require("lexeme/titlebar")
local Translation = require("lexeme/translation")
local View = require("lexeme/view")

local PageTranslation = View:extend{
    ui = nil,
    text = nil,
}

local TOP, BOTTOM_GAP, SIDE, FOOTER = 250, 40, 60, 90

local MESSAGES = {
    offline = "Translation needs a Wi-Fi connection.",
    failed = "Translation isn't available right now. Try again later.",
    empty = "There's no text on this page to translate.",
}

-- The text on the screen: from the page's start to the next page's (or the book's end).
function PageTranslation.pageText(ui)
    local doc = ui.document
    if ui.rolling then
        local page, count = doc:getCurrentPage(), doc:getPageCount()
        local from = doc:getPageXPointer(page)
        local next_page = page + (doc:getVisiblePageCount() or 1)
        local to
        if next_page <= count then
            to = doc:getPageXPointer(next_page)
        else
            to = from
            for _ = 1, 5000 do
                local further = doc:getNextVisibleWordEnd(to)
                if not further or further == to then break end
                to = further
            end
        end
        return from and to and doc:getTextFromXPointers(from, to) or nil
    end
    local boxes = doc.getTextBoxes and doc:getTextBoxes(ui.paging.current_page)
    if not boxes then return nil end
    local text = {}
    for _, line in ipairs(boxes) do
        local words = {}
        for _, word in ipairs(line) do
            if word.word then table.insert(words, word.word) end
        end
        table.insert(text, table.concat(words, " "))
    end
    return table.concat(text, "\n")
end

function PageTranslation:init()
    View.init(self)
    self.screen = 1
    self:translate()
end

-- Asks the translation service in a subprocess, so the screen stays responsive; closing it cancels it.
function PageTranslation:translate()
    self.result, self.error, self.pages = nil, nil, nil
    if not self.text or not self.text:find("%S") then
        self.error = "empty"
        return
    end
    local NetworkMgr = require("ui/network/manager")
    local rerun = function()
        if self.closed then return end
        self:translate()
        self:refresh()
    end
    if NetworkMgr:willRerunWhenOnline(rerun) then
        self.error = "offline"
        return
    end
    local source, target = Translation.languages()
    self.source, self.target = source, target
    self.translating = true
    local text = self.text
    local trap = {}
    self.trap = trap
    local Trapper = require("ui/trapper")
    Trapper:wrap(function()
        local completed, result = Trapper:dismissableRunInSubprocess(function()
            return Translation.fetchText(text, source, target)
        end, trap)
        trap.dismiss_callback = nil
        if self.trap ~= trap or self.closed then return end
        self.trap = nil
        self.translating = false
        if not completed then return end
        if type(result) == "table" and not result.error then
            self.result = result
        else
            self.error = type(result) == "table" and result.error or "failed"
        end
        self.screen = 1
        self:refresh()
    end)
end

function PageTranslation:close(refresh)
    self.closed = true
    if self.trap and self.trap.dismiss_callback then self.trap.dismiss_callback() end
    self.trap = nil
    View.close(self, refresh)
end

function PageTranslation:render(bb, x, y, w, h)
    self.scrollbar = nil
    TitleBar.paint(self, bb, x, y, w, {
        title = "Translation",
        on_back = function() self:close("flashui") end,
        on_more = function(right, top) self:openTargetMenu(right, top) end,
    })

    local ok, err = pcall(self.paintContent, self, bb, x, y, w, h)
    if not ok then
        logger.warn("Lexeme: page translation:", err)
        D.text(bb, x + D.s(SIDE), y + D.s(TOP + 60), D.face("regular", 32), MESSAGES.failed)
    end
end

function PageTranslation:paintContent(bb, x, y, w, h)
    local face = D.face("regular", 32)
    local left, top = x + D.s(SIDE), y + D.s(TOP)
    local bottom = y + h - D.s(BOTTOM_GAP) - D.s(FOOTER)
    if self.translating then
        D.text(bb, left, top + D.s(36), face, "Translating…")
        return
    end
    if not self.result then
        for i, line in ipairs(D.wrap(face, MESSAGES[self.error] or MESSAGES.failed, w - 2 * D.s(SIDE), 3)) do
            D.text(bb, left, top + D.s(36 + (i - 1) * 44), face, line)
        end
        return
    end
    D.textRight(bb, x + w - D.s(SIDE), y + h - D.s(BOTTOM_GAP), D.face("regular", 28), "Google Translate",
        D.gray(85))
    local width = w - D.s(SIDE) - D.s(120)
    if not self.pages or self.pages_w ~= width then
        local paragraphs = Translation.pageParagraphs(self.result, self.source, self.target)
        self.pages, self.pages_w = Translation.pages(paragraphs, width, bottom - top), width
    end
    self.screen = math.max(1, math.min(self.screen, #self.pages))
    for _, line in ipairs(self.pages[self.screen]) do
        local baseline = top + line.y + math.floor(line.h * 0.75)
        if not line.rule then
            for _, word in ipairs(line.words) do
                if word.style ~= "hidden" then
                    D.text(bb, left + word.x, baseline, word.face, word.text,
                        word.style == "gray" and D.gray(85) or D.BLACK)
                end
            end
        end
    end
    if #self.pages > 1 then
        Scrollbar.paint(self, bb, x + w, top - D.s(20), bottom, { at = self.screen, last = self.screen,
            count = #self.pages, go = function(screen) self:showScreen(screen) end })
    end
end

function PageTranslation:openTargetMenu(right, top)
    local current = self.target or select(2, Translation.languages())
    local items = {}
    for _, lang in ipairs(Translation.TARGETS) do
        if lang ~= current then
            table.insert(items, { text = "Translate into " .. Translation.languageName(lang), callback = function()
                G_reader_settings:saveSetting("translator_to_language", lang)
                self:translate()
                self:refresh()
            end })
        end
    end
    Menu:new{ items = items, right = right, top = top }:show()
end

function PageTranslation:showScreen(screen)
    if not self.pages then return end
    screen = math.max(1, math.min(#self.pages, screen))
    if screen == self.screen then return end
    self.screen = screen
    self:refresh()
end

function PageTranslation:onSwipe(direction, ges)
    if Scrollbar.onSwipe(self, ges) then return true end
    if direction == "east" then
        self:close("flashui")
    elseif direction == "north" or direction == "west" then
        self:showScreen(self.screen + 1)
    elseif direction == "south" then
        self:showScreen(self.screen - 1)
    end
    return true
end

function PageTranslation.open(ui)
    local ok, text = pcall(PageTranslation.pageText, ui)
    if not ok then
        logger.warn("Lexeme: page text:", text)
        text = nil
    end
    UIManager:nextTick(function()
        PageTranslation:new{ ui = ui, text = text }:show("flashui")
    end)
end

Scrollbar.extend(PageTranslation)

return PageTranslation
