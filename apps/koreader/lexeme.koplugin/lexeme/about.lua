-- About this book: the cover, title and author, the reading done in it, the book itself and its
-- own description, a screen at a time.
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")

local BookStats = require("lexeme/book_stats")
local Books = require("lexeme/books")
local D = require("lexeme/draw")
local Footer = require("lexeme/footer")
local Languages = require("lexeme/languages")
local Locations = require("lexeme/locations")
local Scrollbar = require("lexeme/scrollbar")
local Shell = require("lexeme/shell")
local Status = require("lexeme/status")
local Streak = require("lexeme/streak")
local View = require("lexeme/view")

local About = View:extend{
    path = nil,
    ui = nil,
}

local TOP, BOTTOM_GAP = 250, 40
local BOOK_H, SECTION_H, ROW_H, LINE_H, NOTE_LINE_H = 420, 116, 86, 46, 38
local SIDE = 60

-- "Nov 12, 2026"; "Today" and "Yesterday" for the last two days.
local function dateLabel(time)
    local day = os.date("%Y-%m-%d", time)
    if day == os.date("%Y-%m-%d") then return "Today" end
    if day == os.date("%Y-%m-%d", os.time() - 86400) then return "Yesterday" end
    return string.format("%s %d, %s", os.date("%b", time), tonumber(os.date("%d", time)), os.date("%Y", time))
end

local function plural(n, one, many)
    return Locations.format(n) .. " " .. (n == 1 and one or many)
end

local function sizeLabel(bytes)
    if bytes >= 1024 * 1024 then return string.format("%.1f MB", bytes / 1024 / 1024) end
    return string.format("%d KB", math.max(1, math.floor(bytes / 1024 + 0.5)))
end

-- Locations, unless the footer counts pages or the book has no locations.
local function speedLabel(stats)
    local pages_first = Footer.mode() == "page" or not stats.locations_per_hour
    if pages_first and stats.pages_per_hour then
        return plural(math.floor(stats.pages_per_hour + 0.5), "page", "pages") .. " an hour"
    end
    if stats.locations_per_hour then
        return plural(math.floor(stats.locations_per_hour + 0.5), "location", "locations") .. " an hour"
    end
    return "Not enough reading yet"
end

local function readingRows(stats)
    local rows = {}
    local function add(label, value) table.insert(rows, { label = label, value = value }) end
    add("First opened", stats.first_opened and dateLabel(stats.first_opened) or "Not yet")
    add("Started reading*", stats.started and dateLabel(stats.started) or "Not yet")
    if stats.last_read then add("Last read", dateLabel(stats.last_read)) end
    if stats.finished_at then add("Finished", dateLabel(stats.finished_at)) end
    add("Time read", stats.seconds > 0 and Streak.readingTime(stats.seconds) or "None yet")
    if stats.sessions > 0 then
        add("Sessions", plural(stats.sessions, "session", "sessions") .. " on " .. plural(stats.days, "day", "days"))
        add("Average session", Streak.readingTime(stats.seconds / stats.sessions))
    end
    if stats.seconds > 0 then add("Reading speed", speedLabel(stats)) end
    if stats.seconds_left then add("Time left at your speed", Streak.readingTime(stats.seconds_left)) end
    if stats.highlights > 0 then
        local notes = stats.notes > 0 and (", " .. stats.notes .. " with notes") or ""
        add("Highlights", Locations.format(stats.highlights) .. notes)
    end
    local words = require("lexeme/vocabulary").wordsInBook(stats.title)
    if words > 0 then add("Words looked up", Locations.format(words)) end
    return rows
end

local function bookRows(book, stats, meta)
    local rows = {}
    local function add(label, value) table.insert(rows, { label = label, value = value }) end
    local length = {}
    if stats.locations then table.insert(length, plural(stats.locations, "location", "locations")) end
    if stats.pages then table.insert(length, plural(stats.pages, "page", "pages")) end
    if #length > 0 then add("Length", table.concat(length, " · ")) end
    local code = Languages.code(meta.language)
    if code then add("Language", Languages.name(code)) end
    local size = lfs.attributes(book.path, "size")
    local kind = (book.path:match("%.([^.]+)$") or ""):upper()
    if size then add("File", kind .. " · " .. sizeLabel(size)) end
    return rows
end

local function bookInfo(path)
    local ok, manager = pcall(require, "bookinfomanager")
    return ok and manager and manager:getBookInfo(path, false) or {}
end

function About:init()
    View.init(self)
    -- Shell:paintCover keeps where it drew each cover, for the library's taps.
    self.cover_boxes = {}
    self.book = Books.forPath(self.path)
    local ok, stats = pcall(BookStats.of, self.book, self.ui)
    if not ok then
        logger.warn("Lexeme: about this book:", stats)
        stats = { seconds = 0, sessions = 0, days = 0, highlights = 0, notes = 0, status = self.book.status,
            percent = self.book.percent }
    end
    self.stats = stats
    self.stats.title = self.book.title
    self.reading_rows = readingRows(self.stats)
    self.book_rows = bookRows(self.book, self.stats, bookInfo(self.path))
    self.description = Books.description(self.path)
    self.screen = 1
end

function About:progressLabel()
    local stats = self.stats
    if stats.status == "complete" then return "Finished" end
    if stats.status == "new" or not stats.percent then return "Not started" end
    local label = math.floor(stats.percent * 100 + 0.5) .. "% read"
    if stats.location_exact and stats.locations then
        label = label .. " · Loc " .. Locations.format(stats.location) .. " of " .. Locations.format(stats.locations)
    end
    return label
end

-- Everything below the title bar, as blocks of fixed height painted at (left, top) `width` wide.
function About:blocks(width)
    local blocks = {}
    local function add(h, paint) table.insert(blocks, { h = D.s(h), paint = paint }) end
    add(BOOK_H, function(bb, left, top, w) self:paintBook(bb, left, top, w) end)
    local function section(title, rows)
        if #rows == 0 then return end
        add(SECTION_H, function(bb, left, top) D.text(bb, left, top + D.s(84), D.face("bold", 34), title) end)
        for _, row in ipairs(rows) do
            add(ROW_H, function(bb, left, top, w) self:paintRow(bb, left, top, w, row) end)
        end
    end
    section("Your reading", self.reading_rows)
    section("This book", self.book_rows)
    if self.description then
        local body = D.face("regular", 32)
        add(SECTION_H, function(bb, left, top) D.text(bb, left, top + D.s(84), D.face("bold", 34), "Description") end)
        for paragraph in (self.description .. "\n\n"):gmatch("(.-)\n\n") do
            for _, line in ipairs(D.wrap(body, paragraph, width, 1000)) do
                add(LINE_H, function(bb, left, top) D.text(bb, left, top + D.s(34), body, line) end)
            end
            add(LINE_H / 2, function() end)
        end
    end
    local note = "* Started reading: the day your reading time in this book passed "
        .. math.floor(BookStats.STARTED_SECONDS / 60) .. " minutes."
    if Streak.hidesShortSessions() then
        note = note .. " Sessions under " .. math.floor(Streak.SHORT_SESSION_SECONDS / 60)
            .. " minutes aren't counted as reading."
    end
    local small = D.face("regular", 26)
    add(LINE_H / 2, function() end)
    for _, line in ipairs(D.wrap(small, note, width, 6)) do
        add(NOTE_LINE_H, function(bb, left, top) D.text(bb, left, top + D.s(28), small, line, D.gray(102)) end)
    end
    return blocks
end

function About:paintBook(bb, left, top, w)
    local cover_w, cover_h = D.s(240), D.s(360)
    Shell.paintCover(self, bb, 0, 0, self.book, left, top + D.s(20), cover_w, cover_h, false)
    local tx = left + cover_w + D.s(50)
    local tw = left + w - tx
    local line_y = top + D.s(70)
    local title_face = D.face("bold", 38)
    for _, line in ipairs(D.wrap(title_face, self.book.title or "", tw, 3)) do
        D.text(bb, tx, line_y, title_face, line)
        line_y = line_y + D.s(50)
    end
    if self.book.authors then
        D.text(bb, tx, line_y + D.s(4), D.face("regular", 30), self.book.authors, D.gray(68), tw)
        line_y = line_y + D.s(50)
    end
    line_y = line_y + D.s(30)
    D.text(bb, tx, line_y, D.face("regular", 30), self:progressLabel(), D.BLACK, tw)
    local percent = self.stats.status == "complete" and 1 or (self.stats.percent or 0)
    D.rect(bb, tx, line_y + D.s(26), tw, D.s(8), D.gray(204))
    D.rect(bb, tx, line_y + D.s(26), math.floor(tw * math.min(1, percent) + 0.5), D.s(8), D.BLACK)
end

function About:paintRow(bb, left, top, w, row)
    local face = D.face("regular", 31)
    local value_w = D.width(face, row.value)
    D.text(bb, left, top + D.s(54), face, row.label, D.gray(68), w - value_w - D.s(30))
    D.textRight(bb, left + w, top + D.s(54), face, row.value)
    D.rect(bb, left, top + D.s(ROW_H) - D.s(2), w, D.s(2), D.gray(204))
end

-- The blocks for the screen and how they split into screens; narrower when they need a scrollbar.
function About:layout(w, space)
    local width = w - 2 * D.s(SIDE)
    if self.laid_out and self.laid_out.w == w then return self.laid_out end
    local blocks = self:blocks(width)
    local function height(i) return blocks[i].h end
    local screens = Scrollbar.screens(#blocks, height, space)
    if #screens > 1 then
        width = w - D.s(SIDE) - D.s(120)
        blocks = self:blocks(width)
        screens = Scrollbar.screens(#blocks, height, space)
    end
    self.laid_out = { w = w, width = width, blocks = blocks, screens = screens }
    return self.laid_out
end

function About:render(bb, x, y, w, h)
    self.scrollbar = nil
    Status.paint(self, bb, x, y, w)
    D.icon(bb, "arrow-left", x + D.s(30), y + D.s(131), D.s(53), D.s(53))
    self:pressable(x, y + D.s(100), D.s(120), D.s(112), function() self:close("flashui") end,
        { x = x + D.s(7), y = y + D.s(108), w = D.s(101), h = D.s(101) })
    D.text(bb, x + D.s(139), y + D.s(168), D.face("bold", 34), "About this book")
    D.rect(bb, x, y + D.s(212), w, D.s(4), D.gray(170))

    local ok, err = pcall(self.paintContent, self, bb, x, y, w, h)
    if not ok then
        logger.warn("Lexeme: about this book:", err)
        D.text(bb, x + D.s(SIDE), y + D.s(TOP + 60), D.face("regular", 32), "This book's details couldn't be shown.")
    end
end

function About:paintContent(bb, x, y, w, h)
    local top, bottom = y + D.s(TOP), y + h - D.s(BOTTOM_GAP)
    local layout = self:layout(w, bottom - top)
    self.screen_count = #layout.screens
    self.screen = math.max(1, math.min(self.screen, #layout.screens))
    local shown = layout.screens[self.screen]
    local block_y = top
    for i = shown.first, shown.last do
        layout.blocks[i].paint(bb, x + D.s(SIDE), block_y, layout.width)
        block_y = block_y + layout.blocks[i].h
    end
    if #layout.screens > 1 then
        Scrollbar.paint(self, bb, x + w, top - D.s(20), bottom, { at = self.screen, last = self.screen,
            count = #layout.screens, go = function(screen) self:showScreen(screen) end })
    end
end

function About:showScreen(screen)
    screen = math.max(1, math.min(self.screen_count or 1, screen))
    if screen == self.screen then return end
    self.screen = screen
    self:refresh()
end

function About:onSwipe(direction, ges)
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

-- `ui`: the reader, when the book is the one open in it.
function About.open(path, ui)
    About:new{ path = path, ui = ui }:show("flashui")
end

Scrollbar.extend(About)

return About
