-- A hold opens the image viewer only for a picture under the finger: run with
-- `lua spec/held_image_spec.lua` from apps/koreader.
package.path = "lexeme.koplugin/?.lua;" .. package.path

local freed, decoded
local function stub(name, module) package.loaded[name] = module end
stub("ffi", { C = { free = function(data) table.insert(freed, data) end } })
stub("logger", { info = function() end })
stub("document/credocument", {
    getImageFromPosition = function()
        decoded = decoded + 1
        return { free = function(self) table.insert(freed, self) end }
    end,
})

local HeldImage = require("lexeme/held_image")

-- A page of a book: what crengine finds at any point, and the page's line boxes (screen pixels).
local function book(found, opts)
    opts = opts or {}
    local text = opts.text or { { x0 = 150, y0 = 100, x1 = 900, y1 = 150 } }
    local pictures = opts.pictures or {}
    local raw = { box_calls = 0 }
    function raw.getImageDataFromPosition() return found[1], found[2], found[3] end
    function raw.getWordBoxesFromPositions(_, from, to, segments, with_pictures)
        assert(from == "page" and to == "next" and segments, "the page's range, in line segments")
        raw.box_calls = raw.box_calls + 1
        if not with_pictures then return text end
        local all = {}
        for _, box in ipairs(text) do table.insert(all, box) end
        for _, box in ipairs(pictures) do table.insert(all, box) end
        return all
    end
    local doc = {
        _document = raw,
        getCurrentPage = function() return opts.page or 5 end,
        getPageCount = function() return 9 end,
        getVisiblePageCount = function() return 1 end,
        getPageXPointer = function(_, page) return page == (opts.page or 5) and "page" or "next" end,
    }
    local ui = { rolling = {}, document = doc, view = { view_mode = opts.view_mode or "page" } }
    HeldImage.install(ui)
    return doc, raw
end

local failures = 0
local function it(name, test)
    freed, decoded = {}, 0
    local ok, err = pcall(test)
    if not ok then failures = failures + 1 end
    print((ok and "ok   " or "FAIL ") .. name .. (ok and "" or ("\n     " .. tostring(err))))
end

local function equal(actual, expected, what)
    if actual ~= expected then
        error(string.format("%s: expected %s, got %s", what, tostring(expected), tostring(actual)), 2)
    end
end

local DATA = "image bytes"

it("a hold on a word costs one call and finds no picture", function()
    local doc, raw = book({})
    equal(doc:getImageFromPosition({ x = 300, y = 120 }, true, true), nil, "picture")
    equal(raw.box_calls, 0, "page boxes worked out")
    equal(decoded, 0, "pictures decoded")
end)

it("a hold beside an indented line skips the picture crengine finds pages on", function()
    local doc = book({ DATA, 49 })
    equal(doc:getImageFromPosition({ x = 100, y = 120 }, true, true), nil, "picture")
    equal(freed[1], DATA, "the picture's bytes given back")
    equal(decoded, 0, "pictures decoded")
end)

it("a hold on a picture opens it", function()
    local doc = book({ DATA, 49 }, { pictures = { { x0 = 200, y0 = 300, x1 = 1000, y1 = 900 } } })
    local image = doc:getImageFromPosition({ x = 500, y = 600 }, true, true)
    equal(type(image), "table", "picture")
    equal(decoded, 1, "pictures decoded")
    equal(#freed, 1, "only the first read given back")
end)

it("a hold on text beside a picture in its line looks up the word", function()
    local doc = book({ DATA, 49 }, { pictures = { { x0 = 150, y0 = 100, x1 = 200, y1 = 150 } } })
    equal(doc:getImageFromPosition({ x = 170, y = 120 }, true, true), nil, "picture")
end)

it("a scalable picture skipped is freed", function()
    local scalable_freed = false
    local scalable = { free = function() scalable_freed = true end }
    local doc = book({ false, 0, scalable })
    equal(doc:getImageFromPosition({ x = 100, y = 120 }, true, true), nil, "picture")
    equal(scalable_freed, true, "scalable picture freed")
end)

it("on the book's last page a picture opens as before", function()
    local doc = book({ DATA, 49 }, { page = 9 })
    equal(type(doc:getImageFromPosition({ x = 100, y = 120 }, true, true)), "table", "picture")
end)

it("in scroll view a picture opens as before", function()
    local doc, raw = book({ DATA, 49 }, { view_mode = "scroll" })
    equal(type(doc:getImageFromPosition({ x = 100, y = 120 }, true, true)), "table", "picture")
    equal(raw.box_calls, 0, "page boxes worked out")
end)

it("a book laid out in pages only (a PDF) is left alone", function()
    local doc = { getImageFromPosition = "KOReader's" }
    HeldImage.install({ paging = {}, document = doc })
    equal(doc.getImageFromPosition, "KOReader's", "image lookup")
end)

if failures > 0 then
    print(failures .. " failed")
    os.exit(1)
end
print("all passed")
