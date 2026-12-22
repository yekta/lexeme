-- Search results in a book, and the match set in bold: run with `lua spec/search_spec.lua` from
-- apps/koreader.
package.path = "lexeme.koplugin/?.lua;" .. package.path

local W, H = 1236, 1648
local function stub(name, module) package.loaded[name] = module end
rawset(_G, "G_reader_settings", { readSetting = function() return nil end, isTrue = function() return false end,
    saveSetting = function() end })
local function class(base)
    base = base or {}
    function base:extend(o) o = o or {}; setmetatable(o, { __index = self }); return o end
    function base:new(o) o = o or {}; setmetatable(o, { __index = self }); if o.init then o:init() end; return o end
    return base
end
local shown = {}
stub("ui/event", { new = function(_, name, ...) return { name = name, args = { ... } } end })
stub("ui/geometry", class({}))
stub("ui/uimanager", { show = function(_, widget) table.insert(shown, widget) end, setDirty = function() end })
stub("ui/widget/booklist", { setBookInfoCacheProperty = function() end })
stub("ui/widget/container/widgetcontainer", class({}))
stub("device", { screen = { getWidth = function() return W end, getHeight = function() return H end } })
stub("datastorage", {})
stub("logger", { err = print, warn = print })
stub("ui/time", { s = function(n) return n end, now = function() return 0 end })
stub("libs/libkoreader-lfs", {})
-- KOReader's lowercase, for the letters used here.
local LOWER = { ["İ"] = "i\204\135", ["É"] = "é", ["Ö"] = "ö", ["Ş"] = "ş", ["Ç"] = "ç", ["Œ"] = "œ" }
stub("ffi/utf8proc", { lowercase = function(text)
    return (text:lower():gsub("[\195-\197][\128-\191]", LOWER))
end })

-- Everything drawn: { text, bold } in order.
local drawn = {}
local D = {
    s = function(n) return n end, px = function(n) return n end, bottom = function(h, y) return h - 1648 + y end,
    face = function(kind) return kind end, nface = function(kind) return kind end,
    fit = function(_, text) return text end, width = function(_, text) return #text * 10 end,
    wrap = function(_, text) return { text } end, gray = function() return 0 end,
    around = function() return {} end, rect = function() end, border = function() end,
    icon = function(_, name) table.insert(drawn, { text = "<" .. name .. ">" }) end,
}
function D.text(_, _, _, face, text)
    table.insert(drawn, { text = text, bold = face == "bold" })
    return #text * 10
end
D.textRight = D.text
D.textCenter = D.text
stub("lexeme/draw", D)
stub("lexeme/books", { query = function(books) return books end })
stub("lexeme/keyboard", { new = function() return { paint = function() end } end })
stub("lexeme/locations", { replacesPages = function() return false end, format = tostring })
stub("lexeme/status", { paint = function() end })
local link_bar = false
stub("lexeme/notes", { barActive = function() return link_bar end, paintBar = function() end })
local View = class({})
function View.init() end
function View.refresh() end
function View.close() end
function View:hit(x, y, _, _, tap) table.insert(self.hits, { x = x, y = y, tap = tap }) end
View.pressable = View.hit
stub("lexeme/view", View)

local Search = require("lexeme/search")
local SearchBar = require("lexeme/search_bar")
local Footer = require("lexeme/footer")

-- A book of 100 pages with `count` results, on pages 2, 4, 6...; an xpointer is "p" and its page.
local function book(count)
    local at, searches = 1, 0
    local document = { info = {}, file = "/book.epub" }
    function document.getCurrentPage() return at end
    function document.getPageCount() return 100 end
    function document.getXPointer() return "p" .. at end
    function document.getPageFromXPointer(_, xp) return tonumber(xp:sub(2)) end
    function document.getScreenBoxesFromPositions() return { { x = 1, y = 2, w = 5, h = 6 } } end
    function document.findAllText()
        searches = searches + 1
        local results = {}
        for i = 1, count do
            local xp = "p" .. 2 * i
            results[i] = { start = xp, ["end"] = xp, matched_text = "garden", next_text = "again" }
        end
        return results
    end
    local ui = { document = document, rolling = {}, zones = {}, modules = {}, doc_props = { language = "en" } }
    ui.view = { footer = {}, registerViewModule = function(_, name, module) ui.modules[name] = module end }
    ui.link = { addCurrentLocationToStack = function() end }
    ui.bookmark = { getBookmarkPageString = function(_, xp) return xp:sub(2) end }
    ui.doc_settings = { readSetting = function() return nil end, saveSetting = function() end }
    function ui:registerTouchZones(zones) for _, zone in ipairs(zones) do self.zones[zone.id] = zone end end
    function ui.handleEvent(_, event)
        if event.name == "GotoXPointer" then at = tonumber(event.args[1]:sub(2)) end
        if event.name == "GotoPage" then at = event.args[1] end
    end
    function ui.at() return at end
    function ui.searches() return searches end
    -- A tap `from_right` px from the right edge, on the bar's height; whether the bar took it.
    function ui:tap(from_right)
        return self.zones.lexeme_search_bar_tap.handler({ pos = { x = W - from_right, y = H - 30 } })
    end
    return ui
end

local function bookResults(ui)
    Search.showBook(ui, "garden")
    return shown[#shown]
end

local function texts(paint)
    drawn = {}
    paint()
    local list = {}
    for _, item in ipairs(drawn) do list[#list + 1] = item.text end
    return table.concat(list, "|")
end

local function footer(ui)
    return texts(function() Footer.paintTo({ ui = ui, recordProgress = function() end }, {}) end)
end

local failures = 0
local function it(name, test)
    shown, drawn, link_bar = {}, {}, false
    local ok, err = pcall(test)
    if not ok then failures = failures + 1 end
    print((ok and "ok   " or "FAIL ") .. name .. (ok and "" or ("\n     " .. tostring(err))))
end

local function equal(actual, expected, what)
    if actual ~= expected then
        error(string.format("%s: expected %s, got %s", what, tostring(expected), tostring(actual)), 2)
    end
end

local CLOSE, NEXT, PREVIOUS, RESULTS = 78, 226, 626, 1000

it("a result opened has the next and the previous one under the page", function()
    local ui = book(20)
    bookResults(ui):openResult(3)
    equal(ui.at(), 6, "the page")
    equal(footer(ui), "Back to results|<chevron-left>|<chevron-right>|<x>|3 of 20", "the line under it")
    ui:tap(NEXT)
    equal(ui.at(), 8, "the page after next")
    ui:tap(PREVIOUS)
    ui:tap(PREVIOUS)
    ui:tap(PREVIOUS)
    ui:tap(PREVIOUS)
    equal(ui.at(), 2, "the page after going back to the first")
    equal(footer(ui), "Back to results|<chevron-left-gray>|<chevron-right>|<x>|1 of 20", "the line under it")
end)

it("going back to the results shows the page of them with the one open, without searching again", function()
    local ui = book(20)
    bookResults(ui):openResult(6)
    ui:tap(NEXT)
    ui:tap(RESULTS)
    local screen = shown[#shown]
    equal(screen.query, "garden", "the query")
    equal(#screen.results, 20, "results")
    equal(screen.page, 2, "the page of results")
    equal(ui.searches(), 1, "searches")
end)

it("the same search again shows what was kept; another one replaces it", function()
    local ui = book(20)
    bookResults(ui):openResult(15)
    ui:tap(CLOSE)
    equal(bookResults(ui).page, 3, "the page of results")
    equal(ui.searches(), 1, "searches")
    Search.showBook(ui, "gate")
    equal(ui.searches(), 2, "searches, for another word")
    equal(shown[#shown].page, 1, "its page of results")
end)

it("a search that failed is tried again", function()
    local ui = book(20)
    local works = ui.document.findAllText
    function ui.document.findAllText() error("no memory") end
    Search.showBook(ui, "garden")
    ui.document.findAllText = works
    Search.showBook(ui, "garden")
    equal(ui.searches(), 1, "searches")
    equal(#shown[#shown].results, 20, "results")
end)

it("closed, the bar gives the line and the taps back", function()
    local ui = book(20)
    bookResults(ui):openResult(1)
    equal(ui:tap(CLOSE), true, "the X taken")
    equal(footer(ui), "Page 2|2%", "the line under the page")
    equal(ui:tap(NEXT), false, "a tap taken")
    equal(ui.at(), 2, "the page")
end)

it("a link followed from a result has its own bar", function()
    local ui = book(20)
    bookResults(ui):openResult(1)
    link_bar = true
    equal(ui:tap(NEXT), false, "a tap taken")
end)

it("the words found are inverted on their page only", function()
    local ui = book(20)
    bookResults(ui):openResult(2)
    local inverted = 0
    local bb = { invertRect = function() inverted = inverted + 1 end, lightenRect = function() end }
    ui.modules.lexeme_search_match:paintTo(bb)
    equal(inverted, 1, "on their page")
    ui:handleEvent({ name = "GotoPage", args = { 5 } })
    ui.modules.lexeme_search_match:paintTo(bb)
    equal(inverted, 1, "on the next page")
end)

it("another book has nothing of it", function()
    local ui = book(20)
    bookResults(ui):openResult(2)
    equal(SearchBar.active(book(20)), false, "a bar")
end)

local function bold(title, query)
    local screen = Search:new{ mode = "library", shell = { all = {} }, hits = {}, query = query }
    screen.suggested_query, screen.suggested_books = query, { { title = title } }
    drawn = {}
    screen:paintSuggestions({}, 0, 0, W)
    for _, item in ipairs(drawn) do
        if item.bold then return item.text end
    end
end

it("the match is bold whatever the accents and capitals", function()
    equal(bold("The Garden", "garden"), "Garden", "plain")
    equal(bold("Bir İstanbul Masalı", "istanbul"), "İstanbul", "a dotted capital")
    equal(bold("L’École du soir", "ecole"), "École", "accents left out")
    equal(bold("Une ecole", "ÉCOLE"), "ecole", "accents typed")
    equal(bold("Cœur simple", "coeur"), "Cœur", "a letter that folds to two")
    equal(bold("Cafe\204\129 noir", "cafe"), "Cafe\204\129", "an accent written as its own mark")
    equal(bold("The Garden", "gate"), "\"gate\"", "no match but the row under the suggestions")
end)

local function snippet(item)
    item.matched_text = item.matched_text or "égout"
    local screen = Search:new{ mode = "book", hits = {}, results = { item }, page = 1,
        ui = book(1), placeLabel = function() return "" end }
    drawn = {}
    screen:paintBookResults({}, 0, 0, W, H)
    local parts = {}
    for i = 2, #drawn - 1 do parts[#parts + 1] = drawn[i].text end
    return table.concat(parts)
end

it("a result has the book's spacing around the match", function()
    local function result(before, after) return snippet({ start = "p1", prev_text = before, next_text = after }) end
    equal(result("Il sortit de l’", ", couvert"), "Il sortit de l’égout, couvert", "an apostrophe")
    equal(result("Un mot (", ") ici"), "Un mot (égout) ici", "a bracket")
    equal(result("dans un ", " sombre"), "dans un égout sombre", "spaces")
    equal(result("dans un", "sombre"), "dans un égout sombre", "words of other lines")
    equal(result("", ""), "égout", "nothing around it")
end)

it("a match inside a word shows the whole word", function()
    equal(snippet({ start = "p1", prev_text = "the ", next_text = " again", matched_text = "gard",
        matched_word_suffix = "ens" }), "the gardens again", "the end of the word")
    equal(snippet({ start = "p1", prev_text = "the ", next_text = " again", matched_text = "den",
        matched_word_prefix = "gar" }), "the garden again", "its start")
end)

it("a PDF's words are always apart", function()
    equal(snippet({ start = 3, prev_text = "he “said”", next_text = "(there) again", matched_text = "garden" }),
        "he “said” garden (there) again", "the line")
end)

if failures > 0 then
    print(failures .. " failed")
    os.exit(1)
end
print("all passed")
