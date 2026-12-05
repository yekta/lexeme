--[[
Books as a list, a screen at a time: by the time read in each (Home's Total) or the finished
ones, newest first (Home's Finished, this year or all time). Lexeme's books while an account is
connected, otherwise this Kindle's.
]]
local UIManager = require("ui/uimanager")

local D = require("lexeme/draw")
local Locale = require("lexeme/locale")
local Scrollbar = require("lexeme/scrollbar")
local StatsPage = require("lexeme/stats_page")
local Streak = require("lexeme/streak")

local BooksScreen = StatsPage:extend{
    mode = "time",
    range = 1,
}

local RANGES = { "This year", "All time" }
local ROW_H = 140
-- Less than shows as "0m".
local MIN_SECONDS = 30

local function count(n)
    return string.format("%d %s", n, n == 1 and "book" or "books")
end

-- "Nov 12, 2026", or "12 Nov 2026" in British English.
local function dateLabel(time)
    return Locale.date(time, true)
end

function BooksScreen:init()
    StatsPage.init(self)
    self.screen = 1
end

function BooksScreen:rows(books)
    local rows = {}
    if self.mode == "time" then
        for _, book in ipairs(books) do
            if book.seconds >= MIN_SECONDS then table.insert(rows, book) end
        end
        table.sort(rows, function(a, b) return a.seconds > b.seconds end)
        return rows
    end
    local year = os.date("%Y")
    for _, book in ipairs(books) do
        local in_range = self.range == 2 or (book.finished_at and os.date("%Y", book.finished_at) == year)
        if book.finished and in_range then table.insert(rows, book) end
    end
    table.sort(rows, function(a, b) return (a.finished_at or 0) > (b.finished_at or 0) end)
    return rows
end

function BooksScreen:render(bb, x, y, w, h)
    self.scrollbar = nil
    self:paintHeader(bb, x, y, w, self.mode == "time" and "Reading by Book" or "Finished Books")
    local top = y + D.s(330)
    if self.mode == "finished" then
        self:paintChips(bb, x, y, RANGES, self.range, function(i)
            self.range = i
            self.screen = 1
        end)
        top = y + D.s(430)
    end
    local books, is_lexeme = self:load("books", Streak.fetchBooks, Streak.keptBooks, Streak.localBooks)
    if not books then return self:paintLoading(bb, x, y, w) end
    local rows = self:rows(books)
    local left = x + D.s(36)
    if self.mode == "time" then
        local total = 0
        for _, book in ipairs(rows) do total = total + book.seconds end
        D.text(bb, left, top, D.face("bold", 48), Streak.readingTime(total))
        D.text(bb, left, top + D.s(60), D.face("regular", 30), "across " .. count(#rows))
    else
        D.text(bb, left, top, D.face("bold", 48), count(#rows))
    end
    self:paintRows(bb, x, top + D.s(self.mode == "time" and 100 or 40), w, y + h - D.s(150), rows)
    self:paintNote(bb, x, y, w, h, is_lexeme and StatsPage.LEXEME_NOTE or StatsPage.LOCAL_NOTE)
end

function BooksScreen:paintRows(bb, x, top, w, bottom, rows)
    if #rows == 0 then
        local message = self.mode == "time" and "No reading yet." or "No books finished in this time yet."
        D.text(bb, x + D.s(36), top + D.s(80), D.face("regular", 32), message)
        return
    end
    local screens = Scrollbar.screens(#rows, function() return D.s(ROW_H) end, bottom - top)
    self.screen_count = #screens
    self.screen = math.min(self.screen, #screens)
    local shown = screens[self.screen]
    local paged = #screens > 1
    local left, right = x + D.s(36), x + w - D.s(paged and 120 or 36)
    local peak = rows[1].seconds
    local title_face, author_face, value_face = D.face("bold", 32), D.face("regular", 28), D.face("regular", 30)
    for i = shown.first, shown.last do
        local book, row_top = rows[i], top + (i - shown.first) * D.s(ROW_H)
        local value
        if self.mode == "time" then
            value = Streak.readingTime(book.seconds)
        else
            value = book.finished_at and dateLabel(book.finished_at) or ""
        end
        local value_w = D.width(value_face, value)
        D.textRight(bb, right, row_top + D.s(50), value_face, value)
        D.text(bb, left, row_top + D.s(50), title_face, book.title, D.BLACK, right - left - value_w - D.s(30))
        if book.authors then
            D.text(bb, left, row_top + D.s(92), author_face, book.authors, D.gray(102), right - left)
        end
        if self.mode == "time" then
            local bar_w = math.max(D.s(4), math.floor((right - left) * book.seconds / peak + 0.5))
            D.rect(bb, left, row_top + D.s(112), bar_w, D.s(8), D.BLACK)
        end
        D.rect(bb, left, row_top + D.s(ROW_H) - D.s(2), right - left, D.s(2), D.gray(200))
    end
    if paged then
        Scrollbar.paint(self, bb, x + w, top - D.s(20), bottom, { at = self.screen, last = self.screen,
            count = #screens, go = function(screen) self:showScreen(screen) end })
    end
end

function BooksScreen:showScreen(screen)
    screen = math.max(1, math.min(self.screen_count or 1, screen))
    if screen == self.screen then return end
    self.screen = screen
    self:refresh()
end

function BooksScreen:onSwipe(direction, ges)
    if Scrollbar.onSwipe(self, ges) then return true end
    if direction == "east" then
        self:close("flashui")
    elseif direction == "north" then
        self:showScreen(self.screen + 1)
    elseif direction == "south" then
        self:showScreen(self.screen - 1)
    end
    return true
end

-- `mode` is "time" or "finished"; `range` picks This year (1) or All time (2) for finished.
function BooksScreen.open(mode, range)
    UIManager:show(BooksScreen:new{ mode = mode, range = range or 1 }, "flashui")
end

Scrollbar.extend(BooksScreen)

return BooksScreen
