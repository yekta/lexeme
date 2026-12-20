--[[
Where a dragged selection handle puts the end of the selection, as Android's text handles do
(Editor.HandleView): the end keeps the offset it had from the finger that took hold of it, and it
stays on its line until the finger is half a line past it.

A handle is drawn beside its line (the end's below it, the start's above), so the finger that takes
hold of it is over the next line, or between the two. Selecting to the point under the finger moved
the end there at once, and a finger resting near the border between two lines flipped the end
between them at every touch report: the marks jumped back and forth, as if they kept vanishing and
coming back. The point is also always put on a line of text: between lines or in a margin, which
side crengine looks to for text depends on the screen's half the finger is in.
]]
local HandleDrag = {}

-- One row per line of text, top to bottom, from the page's line boxes ({ x, y, w, h }).
function HandleDrag.rows(boxes)
    local sorted = {}
    for _, box in ipairs(boxes or {}) do
        if box.w > 0 and box.h > 0 then table.insert(sorted, box) end
    end
    table.sort(sorted, function(a, b) return a.y < b.y end)
    local rows = {}
    for _, box in ipairs(sorted) do
        local last = rows[#rows]
        -- A box on the same line overlaps its row by more than half its height.
        if last and box.y < last.y + last.h - box.h / 2 then
            local right, bottom = math.max(last.x + last.w, box.x + box.w), math.max(last.y + last.h, box.y + box.h)
            last.x, last.y = math.min(last.x, box.x), math.min(last.y, box.y)
            last.w, last.h = right - last.x, bottom - last.y
        else
            table.insert(rows, { x = box.x, y = box.y, w = box.w, h = box.h })
        end
    end
    return rows
end

-- The text rows of the page shown.
function HandleDrag.pageRows(doc)
    local page, count = doc:getCurrentPage(), doc:getPageCount()
    local from = doc:getPageXPointer(page)
    local next_page = page + (doc:getVisiblePageCount() or 1)
    local to
    if next_page <= count then
        to = doc:getPageXPointer(next_page)
    else
        -- The book's last page: its last word ends the range.
        to = from
        for _ = 1, 5000 do
            local further = doc:getNextVisibleWordEnd(to)
            if not further or further == to then break end
            to = further
        end
    end
    if not from or from == "" or not to or to == "" then return {} end
    return HandleDrag.rows(doc:getScreenBoxesFromPositions(from, to, true))
end

local function rowOf(rows, y)
    for _, row in ipairs(rows) do
        if y >= row.y and y < row.y + row.h then return row end
    end
end

local function nearestRow(rows, y)
    local best, best_d
    for _, row in ipairs(rows) do
        local d = 0
        if y < row.y then d = row.y - y elseif y >= row.y + row.h then d = y - (row.y + row.h - 1) end
        if not best_d or d < best_d then best, best_d = row, d end
    end
    return best
end

-- The middle of the selection's first word (`last` false) or last word, on the screen. Taken from
-- there, a finger that trembles stays on the word, where an edge would flip it to the next one.
function HandleDrag.wordMiddle(doc, pos0, pos1, last)
    if type(pos0) ~= "string" or type(pos1) ~= "string" then return end
    local ok, boxes = pcall(function()
        local a, b = pos0, doc:getNextVisibleWordEnd(pos0)
        if last then a, b = doc:getPrevVisibleWordStart(pos1), pos1 end
        return a and b and doc:getScreenBoxesFromPositions(a, b, true)
    end)
    local box = ok and boxes and (last and boxes[#boxes] or boxes[1])
    if box and box.w > 0 and box.h > 0 then
        return { x = box.x + math.floor(box.w / 2), y = box.y + math.floor(box.h / 2) }
    end
end

-- A drag of the end at `at` (a point on the selection's text) by a finger put down at `grab`.
function HandleDrag.start(rows, at, grab)
    return {
        rows = rows,
        dx = at.x - grab.x,
        dy = at.y - grab.y,
        row = rowOf(rows, at.y) or nearestRow(rows, at.y),
    }
end

-- The point to select to with the finger at `pos`: on a line of text, the dragged end's line kept
-- until the finger is half a line past it.
function HandleDrag.target(drag, pos)
    local x, y = pos.x + drag.dx, pos.y + drag.dy
    local row = drag.row
    if not (row and y >= row.y - row.h / 2 and y < row.y + row.h * 1.5) then
        row = nearestRow(drag.rows, y)
    end
    if not row then return { x = x, y = y } end
    drag.row = row
    x = math.max(row.x + 1, math.min(row.x + row.w - 2, x))
    return { x = x, y = row.y + math.floor(row.h / 2) }
end

return HandleDrag
