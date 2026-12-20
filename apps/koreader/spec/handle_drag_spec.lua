-- Where a dragged selection handle puts the selection's end: run with
-- `lua spec/handle_drag_spec.lua` from apps/koreader.
package.path = "lexeme.koplugin/?.lua;" .. package.path

local HandleDrag = require("lexeme/handle_drag")

local failures = 0
local function check(name, ok)
    if not ok then
        failures = failures + 1
        print("FAIL " .. name)
    else
        print("ok   " .. name)
    end
end

-- A page of five lines, 60 pixels tall with no gap, as crengine gives them: words in pieces.
local LINE_H = 60
local function page()
    local boxes = {}
    for line = 0, 4 do
        local y = 100 + line * LINE_H
        table.insert(boxes, { x = 150, y = y, w = 400, h = LINE_H })
        table.insert(boxes, { x = 560, y = y + 2, w = 500, h = LINE_H - 4 })
    end
    table.insert(boxes, { x = 0, y = 0, w = 0, h = 0 })
    return HandleDrag.rows(boxes)
end

local function middle(row) return row.y + math.floor(row.h / 2) end

do
    local rows = page()
    check("one row per line", #rows == 5)
    check("a row spans its line", rows[1].x == 150 and rows[1].w == 910 and rows[1].h == LINE_H)
    check("rows go top to bottom", rows[2].y == rows[1].y + LINE_H)
end

do
    -- The end is the middle of a word on the second line; its handle is below it, so the finger
    -- that takes hold of it is over the third line.
    local rows = page()
    local at = { x = 700, y = middle(rows[2]) }
    local grab = { x = 705, y = middle(rows[3]) + 10 }
    local drag = HandleDrag.start(rows, at, grab)
    local first = HandleDrag.target(drag, grab)
    check("taking hold doesn't move the end", first.y == middle(rows[2]) and first.x == at.x)

    -- A finger resting near the border between two lines trembles by a few pixels.
    local flips = 0
    local last_y = first.y
    for i = 1, 60 do
        local jitter = (i % 2 == 0) and 4 or -4
        local t = HandleDrag.target(drag, { x = grab.x, y = grab.y + 20 + jitter })
        if t.y ~= last_y then flips = flips + 1 end
        last_y = t.y
    end
    check("a resting finger doesn't flip the end between lines", flips == 0)
end

do
    -- A finger moving down three lines, with touch reports as uneven as a real panel's.
    local rows = page()
    local at = { x = 700, y = middle(rows[1]) }
    local drag = HandleDrag.start(rows, at, { x = 700, y = middle(rows[2]) })
    local back, last_y = 0, nil
    local y = middle(rows[2])
    for i = 1, 100 do
        y = y + 3 + ((i % 3 == 0) and -3 or 0)
        local t = HandleDrag.target(drag, { x = 700, y = y })
        if last_y and t.y < last_y then back = back + 1 end
        last_y = t.y
    end
    check("a finger moving one way never sends the end back", back == 0)
    check("the end reached the line three down", last_y == middle(rows[4]))
end

do
    local rows = page()
    local drag = HandleDrag.start(rows, { x = 700, y = middle(rows[3]) }, { x = 700, y = middle(rows[3]) })
    local left = HandleDrag.target(drag, { x = 5, y = middle(rows[3]) })
    local right = HandleDrag.target(drag, { x = 1230, y = middle(rows[3]) })
    check("in the left margin, the end is on the line's first word", left.x == rows[3].x + 1)
    check("in the right margin, the end is on the line's last word", right.x == rows[3].x + rows[3].w - 2)
    local below = HandleDrag.target(drag, { x = 700, y = 1500 })
    check("below the text, the end is on the last line", below.y == middle(rows[5]))
    local nowhere = HandleDrag.target(HandleDrag.start({}, { x = 3, y = 4 }, { x = 3, y = 4 }), { x = 10, y = 20 })
    check("a page without text leaves the point alone", nowhere.x == 10 and nowhere.y == 20)
end

do
    -- The selection's first and last words, from a page that knows where its words are.
    local doc = {
        getNextVisibleWordEnd = function(_, pos) return pos .. ">" end,
        getPrevVisibleWordStart = function(_, pos) return "<" .. pos end,
        getScreenBoxesFromPositions = function(_, a, b)
            if a == "start" and b == "start>" then return { { x = 100, y = 200, w = 80, h = 40 } } end
            if a == "<end" and b == "end" then
                return { { x = 900, y = 300, w = 60, h = 40 }, { x = 150, y = 360, w = 40, h = 40 } }
            end
            return {}
        end,
    }
    local first = HandleDrag.wordMiddle(doc, "start", "end", false)
    check("the start is held at its word's middle", first and first.x == 140 and first.y == 220)
    local last = HandleDrag.wordMiddle(doc, "start", "end", true)
    check("a word split over two lines is held on its second line", last and last.x == 170 and last.y == 380)
    check("a PDF's positions give no word", HandleDrag.wordMiddle(doc, { page = 1 }, { page = 1 }, true) == nil)
    local broken = { getNextVisibleWordEnd = function() error("no word") end }
    check("a page that can't say gives no word", HandleDrag.wordMiddle(broken, "a", "b", false) == nil)
end

if failures > 0 then
    print(failures .. " failed")
    os.exit(1)
end
print("all passed")
