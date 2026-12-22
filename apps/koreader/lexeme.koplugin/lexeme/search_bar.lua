--[[
The bar under the page after a search result is opened: "Back to results" on the left, then the result
before and the one after ("3 of 27"), and an X. It takes the place of the line under the page, as the
bar after a link does (lexeme/notes.lua), and stays page after page until one of them is tapped, so
the reader can read around a result and go on to the next. The words found are shown inverted, as the
number "Go to footnotes" goes to is.

What was found is kept with the book, so the search isn't run again, and goes with it.
]]
local Event = require("ui/event")
local Geom = require("ui/geometry")
local Screen = require("device").screen
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")

local Back = require("lexeme/backstack")
local D = require("lexeme/draw")
local Locations = require("lexeme/locations")

-- PER_PAGE: how many results the search screen shows at a time.
local SearchBar = { PER_PAGE = 6 }

-- By document: the last search in it, { query, flags, results, page, index }: `index` is the result
-- open, with the bar shown for it, and `page` the page of results with the one last open.
local searches = setmetatable({}, { __mode = "k" })

function SearchBar.kept(ui)
    return ui and ui.document and searches[ui.document]
end

function SearchBar.keep(ui, search)
    searches[ui.document] = search
end

function SearchBar.active(ui)
    local search = SearchBar.kept(ui)
    return search ~= nil and search.index ~= nil
end

-- On a Paperwhite 5, as the bar after a link: its rule's top is 93 px up.
local BAR_TOP, BASELINE, UNDERLINE = 1555, 1606, 1616
-- From the right edge: the X, the arrows and between them the count.
local CLOSE, NEXT, COUNT, PREVIOUS = 78, 226, 426, 626
local ICON, TARGET = 48, 72

local function strip()
    local w, h = Screen:getWidth(), Screen:getHeight()
    local top = D.bottom(h, BAR_TOP)
    return Geom:new{ x = 0, y = top, w = w, h = h - top }
end

function SearchBar.paint(bb, ui)
    local search = SearchBar.kept(ui)
    local area = strip()
    local w, h = area.w, Screen:getHeight()
    D.rect(bb, 0, area.y, w, area.h, D.WHITE)
    D.rect(bb, 0, area.y, w, D.px(4))
    local face, baseline = D.nface("bold", 37), D.bottom(h, BASELINE)
    local back_w = D.text(bb, D.px(56), baseline, face, "Back to results")
    D.rect(bb, D.px(56), D.bottom(h, UNDERLINE), back_w + D.px(1), D.px(4))
    local size = D.px(ICON)
    local function icon(name, from_right)
        D.icon(bb, name, w - D.px(from_right) - math.floor(size / 2), baseline - D.px(12) - math.floor(size / 2),
            size, size)
    end
    icon(search.index > 1 and "chevron-left" or "chevron-left-gray", PREVIOUS)
    icon(search.index < #search.results and "chevron-right" or "chevron-right-gray", NEXT)
    icon("x", CLOSE)
    D.textCenter(bb, w - D.px(COUNT), baseline, face,
        Locations.format(search.index) .. " of " .. Locations.format(#search.results))
end

-- The words of the result open, inverted, while their page is on the screen.
local Match = WidgetContainer:extend{}

function Match:paintTo(bb)
    if not (self.ui.rolling and SearchBar.active(self.ui)) then return end
    local document, search = self.ui.document, SearchBar.kept(self.ui)
    local item = search.results[search.index]
    local page = document:getCurrentPage()
    if page < document:getPageFromXPointer(item.start) or page > document:getPageFromXPointer(item["end"]) then
        return
    end
    for _, box in ipairs(document:getScreenBoxesFromPositions(item.start, item["end"], true) or {}) do
        bb:invertRect(box.x, box.y, box.w, box.h)
        bb:lightenRect(box.x, box.y, box.w, box.h, 65 / 255)
    end
end

local function onTap(ui, x)
    local search = SearchBar.kept(ui)
    local from_right = Screen:getWidth() - x
    if from_right < D.px((CLOSE + NEXT) / 2) then
        search.index = nil
        UIManager:setDirty(ui.dialog, "ui")
    elseif math.abs(from_right - D.px(NEXT)) <= D.px(TARGET) then
        if search.index < #search.results then SearchBar.open(ui, search.index + 1) end
    elseif math.abs(from_right - D.px(PREVIOUS)) <= D.px(TARGET) then
        if search.index > 1 then SearchBar.open(ui, search.index - 1) end
    elseif from_right > D.px(PREVIOUS + TARGET) then
        require("lexeme/search").showResults(ui)
    end
end

local function install(ui)
    if ui.lexeme_search_bar then return end
    ui.lexeme_search_bar = true
    ui.view:registerViewModule("lexeme_search_match", require("lexeme/fault").guarded(Match:new{ ui = ui }))
    local area, h = strip(), Screen:getHeight()
    ui:registerTouchZones({
        {
            id = "lexeme_search_bar_tap",
            ges = "tap",
            screen_zone = { ratio_x = 0, ratio_y = area.y / h, ratio_w = 1, ratio_h = area.h / h },
            handler = function(ges)
                -- A link followed from a result has its own bar, over this one until it's closed.
                if not SearchBar.active(ui) or require("lexeme/notes").barActive(ui) then return false end
                onTap(ui, ges.pos.x)
                return true
            end,
            overrides = {
                "lexeme_progress_tap", "tap_link",
                "readerconfigmenu_ext_tap", "readerconfigmenu_tap", "tap_forward", "tap_backward",
                "readermenu_tap", "readermenu_ext_tap", "readerhighlight_tap", "tap_top_left_corner",
                "tap_top_right_corner", "tap_left_bottom_corner", "tap_right_bottom_corner",
            },
        },
    })
end

-- Goes to a result of the search kept, with the bar under it.
function SearchBar.open(ui, index)
    local search = SearchBar.kept(ui)
    install(ui)
    search.index, search.page = index, math.ceil(index / SearchBar.PER_PAGE)
    -- In a PDF a result's place is its page.
    local go = Event:new(ui.paging and "GotoPage" or "GotoXPointer", search.results[index].start)
    Back.jump(ui, function() ui:handleEvent(go) end)
    UIManager:setDirty(ui.dialog, "ui")
end

return SearchBar
