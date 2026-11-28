-- How the Kindle marks selected text: a bracket from a handle above its start to a handle
-- below its end, a line under every selected line, and bars in both margins beside them.
-- While the finger that selected it is still down, only the lines and the bars.
-- With Select across pages on (lexeme/across.lua), the end of a selection that goes on over the
-- page has no handle, and a highlight that does has a tab of its grey pointing that way.
local Across = require("lexeme/across")
local Geom = require("ui/geometry")
local Screen = require("device").screen
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")

local D = require("lexeme/draw")

local Marks = WidgetContainer:extend{
    ui = nil,
}

local BAR, UNDERLINE, HANDLE = 5, 6, 27
local MARGIN_BAR_W, MARGIN_BAR_X = 14, 15
-- How far a tab reaches past the text, to its point at the middle of the line.
local TAB = 29

-- One box per line, top to bottom.
local function lines(boxes)
    local sorted = {}
    for _, box in ipairs(boxes) do
        if box.w > 0 and box.h > 0 then table.insert(sorted, box) end
    end
    table.sort(sorted, function(a, b)
        if math.abs(a.y - b.y) > a.h / 2 then return a.y < b.y end
        return a.x < b.x
    end)
    local merged = {}
    for _, box in ipairs(sorted) do
        local last = merged[#merged]
        if last and math.abs(last.y - box.y) <= last.h / 2 then
            local right = math.max(last.x + last.w, box.x + box.w)
            last.x = math.min(last.x, box.x)
            last.w = right - last.x
        else
            table.insert(merged, { x = box.x, y = box.y, w = box.w, h = box.h })
        end
    end
    return merged
end

local function selectedLines(ui)
    local selected = ui.highlight and ui.highlight.selected_text
    if not (selected and selected.sboxes and #selected.sboxes > 0) then return end
    local sboxes = Across.boxes(ui, selected)
    if not (sboxes and #sboxes > 0) then return end
    if ui.paging then
        local page = selected.pos0 and selected.pos0.page or ui.view.state.page
        sboxes = {}
        for _, box in ipairs(selected.sboxes) do
            table.insert(sboxes, ui.view:pageToScreenTransform(page, box))
        end
    end
    local boxes = lines(sboxes)
    if #boxes > 0 then return boxes end
end

-- Refreshes the rows the marks take, margins included; KOReader only refreshes the words.
function Marks.refresh(ui)
    local boxes = selectedLines(ui)
    if not boxes then return end
    local last = boxes[#boxes]
    local top = boxes[1].y - D.s(14) - D.s(HANDLE)
    local bottom = last.y + last.h + D.s(20) + D.s(HANDLE)
    UIManager:setDirty(ui.dialog, "ui", Geom:new{ x = 0, y = top, w = Screen:getWidth(), h = bottom - top })
end

-- A tab of the selection's grey, as tall as the line, from `edge` to a point `TAB` px to the left
-- (`dir` -1) or right (1) of it.
local function paintTab(bb, edge, top, h, dir, factor)
    local reach, half = D.s(TAB), h / 2
    for row = 0, h - 1 do
        local w = math.floor(reach * (1 - math.abs(row + 0.5 - half) / half) + 0.5)
        if w > 0 then bb:darkenRect(dir < 0 and edge - w or edge, top + row, w, 1, factor) end
    end
end

-- Tabs on the highlights that go on from an earlier page or to a later one, at their first and
-- last line on this page, as Amazon's reader draws them.
function Marks:paintHighlightTabs(bb, x, y)
    local ui = self.ui
    local ends = {}
    for _, box in ipairs(ui.view.highlight.visible_boxes or {}) do
        local r = box.rect
        if box.drawer == "lighten" and r and r.w > 0 and r.h > 0 then
            local e = ends[box.index]
            if not e then
                ends[box.index] = { first = r, last = r }
            else
                if r.y < e.first.y or (r.y == e.first.y and r.x < e.first.x) then e.first = r end
                if r.y > e.last.y or (r.y == e.last.y and r.x > e.last.x) then e.last = r end
            end
        end
    end
    local factor = ui.view.highlight.lighten_factor
    for index, e in pairs(ends) do
        local before, after = Across.spans(ui, ui.annotation.annotations[index])
        -- Highlights are drawn a pixel in from crengine's boxes on either side (lexeme/reader.lua).
        if before then paintTab(bb, x + e.first.x + 1, y + e.first.y, e.first.h, -1, factor) end
        if after then paintTab(bb, x + e.last.x + e.last.w - 1, y + e.last.y, e.last.h, 1, factor) end
    end
end

function Marks:paintTo(bb, x, y)
    local across = Across.enabled() and self.ui.rolling
    if across then self:paintHighlightTabs(bb, x, y) end
    local boxes = selectedLines(self.ui)
    if not boxes then return end
    local first, last = boxes[1], boxes[#boxes]
    -- crengine's word boxes reach a pixel past the Kindle's on either side.
    local start_x, end_x = x + first.x + 1, x + last.x + last.w - 2
    local top, bottom = y + first.y, y + last.y + last.h - 1
    local bar, underline, handle = D.s(BAR), D.s(UNDERLINE), D.s(HANDLE)
    local holding = self.ui.highlight.lexeme_holding

    local before, after = false, false
    if across then before, after = Across.spans(self.ui, self.ui.highlight.selected_text) end

    for i, box in ipairs(boxes) do
        local left = i == 1 and start_x - (holding and 0 or D.s(3)) or x + box.x
        local right = i == #boxes and end_x + (holding and 0 or D.s(2)) or x + box.x + box.w - 1
        D.rect(bb, left, y + box.y + box.h, right - left + 1, underline)
    end

    local bar_w = D.s(MARGIN_BAR_W)
    D.rect(bb, D.s(MARGIN_BAR_X), top, bar_w, bottom - top + 1)
    D.rect(bb, Screen:getWidth() - D.s(MARGIN_BAR_X) - bar_w, top, bar_w, bottom - top + 1)
    if holding then return end

    -- An end on another page has no handle here.
    if not before then
        local start_bottom = y + first.y + first.h + underline - 1
        local handle_top_y = top - D.s(14)
        D.rect(bb, start_x - D.s(3), handle_top_y, bar, start_bottom - handle_top_y + 1)
        D.icon(bb, "selection-handle", start_x - D.s(1) - math.floor(handle / 2),
            handle_top_y - math.floor(handle / 2), handle, handle)
    end

    if not after then
        local handle_bottom_y = bottom + D.s(20)
        D.rect(bb, end_x - D.s(2), y + last.y - D.s(1), bar, handle_bottom_y - (y + last.y - D.s(1)) + 1)
        D.icon(bb, "selection-handle", end_x - math.floor(handle / 2), handle_bottom_y - math.floor(handle / 2),
            handle, handle)
    end
end

return Marks
