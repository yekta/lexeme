--[[
The Kindle's mark for a note: a small page drawn where a highlight with a note ends, which opens
the note when tapped. Measured off the Kindle's reader (amazon-reference/note-mark-*.png): 20 x 26
for a 60 px line, from where the highlight ends, its top a pixel under the top of the line; it scales
with the line. It's drawn over the page after the highlights, from the boxes KOReader drew them in.
]]
local D = require("lexeme/draw")

local NoteMarks = {}

local MARK_W, MARK_H, LINE_H, TOP = 20, 26, 60, 1
-- Room around the mark for a finger, but little on the left, where the highlight's last word is.
local TAP_LEFT, TAP_AROUND = 4, 16

-- The marks on the page, as { x, y, w, h, index } boxes, where the highlights were last drawn.
local function marksOf(ui)
    local view = ui.view
    local last = {}
    for _, box in ipairs(view.highlight.visible_boxes or {}) do
        last[box.index] = box.rect
    end
    local marks = {}
    local annotations = ui.annotation.annotations
    local screen_w = view.dimen and view.dimen.w or require("device").screen:getWidth()
    for index, rect in pairs(last) do
        local item = annotations[index]
        -- Drawn where the highlight ends, not where a page cuts it.
        if item and item.note and rect.h > 0 and ui.document:isXPointerInCurrentPage(item.pos1) then
            local k = rect.h / LINE_H
            local w, h = math.max(1, math.floor(MARK_W * k + 0.5)), math.max(1, math.floor(MARK_H * k + 0.5))
            local x = math.min(rect.x + rect.w, screen_w - w - 2)
            table.insert(marks, { x = x, y = rect.y + math.floor(TOP * k + 0.5), w = w, h = h, k = k, index = index })
        end
    end
    return marks
end

function NoteMarks.paint(ui, bb)
    local marks = marksOf(ui)
    ui.view.lexeme_note_marks = marks
    for _, mark in ipairs(marks) do
        D.icon(bb, "note-mark", mark.x, mark.y, mark.w, mark.h)
    end
end

-- The annotation whose mark is at `pos` (on the page), if any.
function NoteMarks.at(ui, pos)
    for _, mark in ipairs(ui.view.lexeme_note_marks or {}) do
        local around = math.floor(TAP_AROUND * mark.k + 0.5)
        if pos.x >= mark.x - TAP_LEFT and pos.x < mark.x + mark.w + around
            and pos.y >= mark.y - around and pos.y < mark.y + mark.h + around then
            return mark.index
        end
    end
end

function NoteMarks.install(ui)
    if not ui.rolling then return end
    local view = ui.view
    local draw = view.drawSavedHighlight
    view.drawSavedHighlight = function(v, bb, x, y)
        local result = draw(v, bb, x, y)
        local ok, err = xpcall(NoteMarks.paint, debug.traceback, ui, bb)
        if not ok then require("logger").warn("Lexeme: note marks:", err) end
        return result
    end
    -- A tap on a mark opens its note, as on the Kindle.
    local on_tap = ui.highlight.onTap
    ui.highlight.onTap = function(highlight, arg, ges)
        local index = ges and not highlight.hold_pos and NoteMarks.at(ui, view:screenToPageTransform(ges.pos))
        if index and ui.annotation.annotations[index] then
            require("lexeme/note_editor").show(ui, index, false)
            return true
        end
        return on_tap(highlight, arg, ges)
    end
end

return NoteMarks
