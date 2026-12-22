-- The numbers Go To, the contents list and the page overview give pages, in books that show their
-- printed edition's: run with `lua spec/printed_pages_spec.lua` from apps/koreader.
package.path = "lexeme.koplugin/?.lua;" .. package.path

local function stub(name, module) package.loaded[name] = module end
local settings, shown = {}, nil
rawset(_G, "G_reader_settings", {
    readSetting = function(_, key) return settings[key] end,
    isTrue = function(_, key) return settings[key] == true end,
})
local View = {}
View.__index = View
function View:extend(fields) fields.__index = fields; return setmetatable(fields, self) end
function View:new(fields) setmetatable(fields, self); fields:init(); return fields end
function View.init() end
function View.close() end
stub("ui/event", { new = function(_, name, ...) return { name = name, args = { ... } } end })
stub("ui/geometry", {})
stub("ui/uimanager", { show = function(_, widget) shown = widget end })
stub("ui/widget/booklist", {})
stub("ui/widget/container/widgetcontainer", { extend = function(_, fields) return fields end })
stub("device", { screen = {} })
stub("docsettings", { getSidecarDir = function() return "/nowhere" end })
stub("libs/libkoreader-lfs", { attributes = function() return nil end })
stub("logger", {})
stub("ffi/utf8proc", {})
for _, name in ipairs({ "books", "controls", "dialog", "draw", "keyboard", "kfx", "status" }) do
    stub("lexeme/" .. name, {})
end
package.loaded["lexeme/draw"].s = function(n) return n end
package.loaded["lexeme/books"].homeDir = function() return "/nowhere" end
stub("lexeme/view", View)
stub("lexeme/toolbar", { actions_for = {}, show = function() end })

local GoTo = require("lexeme/goto")
local PageGrid = require("lexeme/pagegrid")

-- A book of `count` screen pages, the reader on `at`. An xpointer is "p" and its page. `map` lists the
-- printed pages as { label, screen page }: a page list of the book's own, or with `converted`, the
-- print pages kept beside a converted book.
local function book(count, at, map, converted)
    local document = { file = "/book.epub", info = {} }
    local function pageOf(xp) return tonumber(xp:sub(2)) end
    function document.getCurrentPage() return at end
    function document.getPageCount() return count end
    function document.getPageXPointer(_, page) return "p" .. page end
    function document.getPageFromXPointer(_, xp) return pageOf(xp) end
    function document.getNormalizedXPointer(_, xp) return xp end
    function document.getXPointer() return "p" .. at end
    function document.getTextFromXPointers(_, a, b) return ("x"):rep(150 * (pageOf(b) - pageOf(a))) end
    function document.compareXPointers(_, a, b)
        local x, y = pageOf(a), pageOf(b)
        return x < y and 1 or x > y and -1 or 0
    end
    function document.getDocumentFileContent()
        return converted and "lexeme-locations 1\n0 1-5\n" or nil
    end
    function document.getPageMap()
        local list = {}
        for i, entry in ipairs(map) do list[i] = { label = "Page " .. entry[1], page = entry[2] } end
        return list
    end
    local ui = { document = document, rolling = {}, toc = { toc = {} }, doc_settings = {},
        thumbnail = { getPageThumbnail = function() end } }
    function ui.doc_settings.readSetting(_, key)
        if not converted or key ~= "lexeme_print_page_map" then return nil end
        local pages = {}
        for i, entry in ipairs(map) do pages[i] = { label = entry[1], target = "p" .. entry[2] } end
        return pages
    end
    local own = map and not converted
    ui.pagemap = { has_pagemap = own and true or false, cleanPageLabel = function(_, label)
        return (label:gsub("Page ", ""))
    end }
    function ui.handleEvent(_, event)
        if event.name == "GotoPage" then at = event.args[1] end
    end
    function ui.at() return at end
    return ui
end

local failures = 0
local function it(name, test)
    settings, shown = {}, nil
    local ok, err = pcall(test)
    if not ok then failures = failures + 1 end
    print((ok and "ok   " or "FAIL ") .. name .. (ok and "" or ("\n     " .. tostring(err))))
end

local function equal(actual, expected, what)
    if actual ~= expected then
        error(string.format("%s: expected %s, got %s", what, tostring(expected), tostring(actual)), 2)
    end
end

local function goTo(ui, number)
    GoTo.askPage(setmetatable({ ui = ui }, { __index = GoTo }))
    if number then
        shown.digits = tostring(number)
        equal(shown:value(), number, "the number taken")
        shown.on_ok(number)
    end
    return shown
end

local function contents(ui, page)
    return GoTo:new{ ui = ui }:number({ page = page })
end

-- A cover, a preface numbered in roman, chapters, a page list without 4, and plates at the end.
local LABELS = { { "i", 2 }, { "ii", 4 }, { "1", 5 }, { "2", 7 }, { "3", 10 }, { "5", 14 }, { "6", 16 }, { "vii", 19 } }

for _, converted in ipairs({ false, true }) do
    local kind = converted and "a converted book's print pages: " or "a book's own page list: "

    it(kind .. "contents and overview give the numbers the page shows", function()
        local ui = book(20, 7, LABELS, converted)
        equal(contents(ui, 2), "i", "the preface")
        equal(contents(ui, 5), "1", "chapter 1")
        equal(contents(ui, 12), "3", "a chapter inside a printed page")
        equal(contents(ui, 20), "vii", "the plates")
        equal(PageGrid:new{ ui = ui }.printed.at(15), "5", "a page of the overview")
    end)

    it(kind .. "a number typed goes where that printed page starts", function()
        local ui = book(20, 2, LABELS, converted)
        local dialog = goTo(ui, 3)
        equal(ui.at(), 10, "page 3")
        equal(dialog.intro, "Enter a page number (from 1 to 6).", "what may be typed")
        goTo(ui, 4)
        equal(ui.at(), 10, "page 4, which the book hasn't")
        goTo(ui, 6)
        equal(ui.at(), 16, "page 6")
    end)

    it(kind .. "of two volumes' pages, the one near the reader", function()
        local volumes = { { "1", 1 }, { "2", 5 }, { "3", 9 }, { "1", 13 }, { "2", 17 }, { "3", 21 } }
        local ui = book(24, 14, volumes, converted)
        goTo(ui, 3)
        equal(ui.at(), 21, "page 3 from the second volume")
        ui = book(24, 2, volumes, converted)
        goTo(ui, 3)
        equal(ui.at(), 9, "page 3 from the first")
    end)

    it(kind .. "with only roman numbers, the book's own pages are asked for", function()
        local ui = book(20, 1, { { "i", 1 }, { "ii", 9 } }, converted)
        equal(goTo(ui, 12).intro, "Enter a page number (from 1 to 20).", "what may be typed")
        equal(ui.at(), 12, "page 12")
    end)

    it(kind .. "reading by location, everything stays as it was", function()
        local ui = book(20, 7, LABELS, converted)
        settings.lexeme_progress_mode = "location"
        equal(PageGrid:new{ ui = ui }.printed, nil, "the overview's printed pages")
        equal(goTo(ui).title, "Go to location", "what Go To asks for")
    end)
end

it("a book whose printed pages start at 7 takes no number below", function()
    local ui = book(20, 1, { { "7", 3 }, { "8", 6 } })
    goTo(ui).digits = "6"
    equal(shown:value(), nil, "6")
    equal(shown.intro, "Enter a page number (from 7 to 8).", "what may be typed")
end)

it("a book without printed pages is as it was", function()
    local ui = book(20, 7)
    equal(contents(ui, 12), "12", "a chapter")
    equal(PageGrid:new{ ui = ui }.printed, nil, "the overview's printed pages")
    equal(goTo(ui, 15).intro, "Enter a page number (from 1 to 20).", "what may be typed")
    equal(ui.at(), 15, "page 15")
end)

it("a new layout with as many pages moves the printed pages with the text", function()
    local map = { { "1", 1 }, { "2", 8 } }
    local ui = book(20, 1, map, true)
    ui.rolling.rendering_hash = 1
    equal(contents(ui, 7), "1", "page 7")
    map[2][2] = 6
    ui.rolling.rendering_hash = 2
    equal(contents(ui, 7), "2", "page 7, laid out again")
end)

if failures > 0 then
    print(failures .. " failed")
    os.exit(1)
end
print("all passed")
