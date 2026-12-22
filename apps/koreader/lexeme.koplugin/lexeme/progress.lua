-- Where the reader is in the book, as the footer and toolbar describe it.
local Progress = {}

function Progress.page(ui)
    if ui.document.info.has_pages then return ui.paging.current_page end
    return ui.document:getCurrentPage()
end

function Progress.pageCount(ui)
    return ui.document:getPageCount()
end

-- The page as the Kindle numbers it: the print edition's page when the book
-- carries a page map, the screen page otherwise. A page map of Kindle locations
-- isn't pages; a converted book may keep its print pages beside it.
function Progress.pageLabel(ui)
    local Locations = require("lexeme/locations")
    if Locations.replacesPages(ui) then
        return Locations.printPage(ui) or tostring(Progress.page(ui))
    end
    local pagemap = ui.pagemap
    if pagemap and pagemap.has_pagemap then
        local label = pagemap:getCurrentPageLabel(true)
        if label and label ~= "" then return label end
    end
    return tostring(Progress.page(ui))
end

-- A book's own page list can end in plates numbered i, ii...: its count is then its highest
-- numbered page (Locations.lastPage), found once per book, as KOReader builds the list afresh at
-- every call.
local page_counts = setmetatable({}, { __mode = "k" })

local function lastNumberedPage(ui, last)
    local document = ui.document
    local known = page_counts[document]
    if known == nil then
        local ok, list = pcall(document.getPageMap, document)
        local pagemap = ui.pagemap
        known = ok and type(list) == "table" and require("lexeme/locations").lastPage(#list, function(i)
            local label = list[i] and list[i].label
            return label and pagemap:cleanPageLabel(label) or nil
        end) or last
        page_counts[document] = known
    end
    return known
end

function Progress.pageCountLabel(ui)
    local Locations = require("lexeme/locations")
    if Locations.replacesPages(ui) then
        return select(2, Locations.printPage(ui)) or tostring(Progress.pageCount(ui))
    end
    local pagemap = ui.pagemap
    if pagemap and pagemap.has_pagemap then
        local label = pagemap:getLastPageLabel(true)
        if label and not label:match("^%d+$") then label = lastNumberedPage(ui, label) end
        if label and label ~= "" then return label end
    end
    return tostring(Progress.pageCount(ui))
end

-- The print edition's page at a place in the book (an xpointer), nil when the book has no print pages.
function Progress.printedLabel(ui, xpointer)
    if not ui.rolling then return nil end
    local Locations = require("lexeme/locations")
    if Locations.replacesPages(ui) then
        return (Locations.printPage(ui, ui.document:getPageFromXPointer(xpointer)))
    end
    local pagemap = ui.pagemap
    if not (pagemap and pagemap.has_pagemap) then return nil end
    local label = pagemap:getXPointerPageLabel(xpointer, true)
    return label ~= "" and label or nil
end

-- A book's print pages in order: how many, and the label and page of each as functions of its number.
local function printedPages(ui)
    local Locations = require("lexeme/locations")
    if Locations.replacesPages(ui) then return Locations.printedPages(ui) end
    local pagemap = ui.pagemap
    if not (pagemap and pagemap.has_pagemap) then return nil end
    local list = ui.document:getPageMap()
    if type(list) ~= "table" or #list == 0 then return nil end
    return #list, function(i) return pagemap:cleanPageLabel(list[i].label) end, function(i) return list[i].page end
end

--[[
The print edition's page numbers, when they're what the page shows, for the screens that name other
pages; nil when it shows the book's own pages or locations. Made as a screen opens and gone with it,
as it's only right for the layout the book has.

    at(page)      what the page shows once the book is on `page`
    range()       the lowest and highest numbered page; nil when none is, all being i, ii...
    find(number)  the page to go to for a number typed: where that print page starts or, when the
                  book hasn't it, where the one before it does. In a book of several volumes, each
                  numbered from 1, in the volume being read.
]]
function Progress.printed(ui)
    if not ui.rolling or require("lexeme/footer").mode() == "location" then return nil end
    local count, label, start = printedPages(ui)
    if not count then return nil end
    local printed = {}

    -- The last print page starting on `page` or before; 0 when the first starts after it.
    local function indexAt(page)
        local low, high = 1, count
        while low <= high do
            local mid = math.floor((low + high) / 2)
            if (start(mid) or math.huge) <= page then low = mid + 1 else high = mid - 1 end
        end
        return high
    end

    function printed.at(page)
        local index = indexAt(page)
        if index > 0 then return tostring(label(index)) end
        -- Before the first one, as Progress.pageLabel: KOReader's page map gives the first label.
        return ui.pagemap and ui.pagemap.has_pagemap and not require("lexeme/locations").replacesPages(ui)
            and label(1) or tostring(page)
    end

    local function numberOf(i)
        return tonumber(tostring(label(i)):match("^%d+$"))
    end

    function printed.range()
        local first, last
        for i = 1, count do
            local n = numberOf(i)
            if n then first, last = math.min(n, first or n), math.max(n, last or n) end
        end
        return first, last
    end

    function printed.find(number)
        local wanted
        for i = 1, count do
            local n = numberOf(i)
            if n and n <= number and (not wanted or n > wanted) then wanted = n end
        end
        -- A new volume starts where the numbers go down.
        local here = indexAt(Progress.page(ui))
        local volume, volume_here, previous, found, found_here = 1, 1, nil, nil, nil
        for i = 1, count do
            local n = numberOf(i)
            if n then
                if previous and n < previous then volume = volume + 1 end
                previous = n
                if n == wanted then
                    found = found or i
                    if volume == volume_here or i <= here then found_here = i end
                end
            end
            if i == here then volume_here = volume end
        end
        return start(found_here or found)
    end
    return printed
end

-- How far into the book the page is, 0 to 1: by screen pages, or with "Progress by location" on, as
-- Amazon's reader counts it, by the page's location out of the book's, which no layout changes.
function Progress.fraction(ui)
    if ui.rolling and G_reader_settings:isTrue("lexeme_progress_by_location") then
        local location, total = require("lexeme/locations").current(ui)
        if location and total and total > 0 then return math.min(1, location / total) end
    end
    return Progress.page(ui) / math.max(1, Progress.pageCount(ui))
end

function Progress.percent(ui)
    return math.floor(Progress.fraction(ui) * 100 + 0.5)
end

function Progress.chapter(ui)
    return ui.toc:getTocTitleByPage(Progress.page(ui)) or ""
end

local function pageSeconds(ui)
    local stats = ui.statistics
    if stats and stats.avg_time and stats.avg_time > 0 then return stats.avg_time end
    return 60
end

-- "1 hr 57 mins", "12 mins", "1 min"
function Progress.duration(seconds)
    local minutes = math.max(1, math.floor(seconds / 60 + 0.5))
    local hours = math.floor(minutes / 60)
    minutes = minutes % 60
    local parts = {}
    if hours > 0 then table.insert(parts, hours .. (hours == 1 and " hr" or " hrs")) end
    if minutes > 0 then table.insert(parts, minutes .. (minutes == 1 and " min" or " mins")) end
    return table.concat(parts, " ")
end

-- Whether time left comes from the reader's speed in the book, in locations, as About this book gives it,
-- rather than from KOReader's average time per page.
function Progress.timeLeftBySpeed()
    return G_reader_settings:nilOrTrue("lexeme_time_left_by_speed")
end

function Progress.toggleTimeLeftBySpeed()
    G_reader_settings:flipNilOrTrue("lexeme_time_left_by_speed")
end

-- Seconds to read from the page to the start of the chapter on `next_chapter` (nil: to the end of the book) at
-- the reader's speed, when time left goes by it and there's a speed and location to go by.
local function secondsBySpeed(ui, next_chapter)
    if not ui.rolling or not Progress.timeLeftBySpeed() then return end
    local per_hour = require("lexeme/book_stats").openSpeed(ui)
    if not per_hour then return end
    local Locations = require("lexeme/locations")
    local location, stop = Locations.current(ui)
    if next_chapter then stop = Locations.ahead(ui, ui.document:getPageXPointer(next_chapter)) end
    if not location or not stop then return end
    return math.max(0, stop - location) / per_hour * 3600
end

function Progress.chapterTimeLeft(ui)
    local page = Progress.page(ui)
    local seconds = secondsBySpeed(ui, ui.toc:getNextChapter(page))
    if seconds then return Progress.duration(seconds) end
    -- In screen pages: with a page map (Kindle locations, print pages) KOReader counts its entries.
    local left = ui.toc:getChapterPagesLeft(page, true) or (Progress.pageCount(ui) - page)
    return Progress.duration(left * pageSeconds(ui))
end

function Progress.bookTimeLeft(ui)
    local seconds = secondsBySpeed(ui)
    if seconds then return Progress.duration(seconds) end
    return Progress.duration((Progress.pageCount(ui) - Progress.page(ui)) * pageSeconds(ui))
end

function Progress.goToPage(ui, page)
    local Event = require("ui/event")
    page = math.max(1, math.min(Progress.pageCount(ui), page))
    ui:handleEvent(Event:new("GotoPage", page))
end

return Progress
