-- Which highlights a new one takes in: run with `lua spec/join_highlights_spec.lua` from apps/koreader.
package.path = "spec/?.lua;" .. package.path
local S = require("stand_in")
package.loaded["lexeme/translation"] = {}
local Selection = require("lexeme/selection")

-- Places are "p1", "p2", ... in reading order; any other isn't in the book.
local function compareXPointers(_, a, b)
    a, b = tonumber(a:match("^p(%d+)$")), tonumber(b:match("^p(%d+)$"))
    if not (a and b) then return end
    return b > a and 1 or b < a and -1 or 0
end

-- Highlights p40 to p50 in a book that has `annotations` already; returns what the book has then.
local function highlight(annotations, text)
    local ui = {
        rolling = true,
        annotation = { annotations = annotations },
        document = {
            compareXPointers = compareXPointers,
            getTextFromXPointers = function(_, a, b) return text or a .. " to " .. b end,
        },
    }
    ui.highlight = {
        selected_text = { pos0 = "p40", pos1 = "p50", text = "new" },
        deleteHighlight = function(_, index) table.remove(annotations, index) end,
        saveHighlight = function(self) table.insert(annotations, self.selected_text) end,
    }
    Selection.highlight{ ui = ui, close = function() end }
    local lines = {}
    for _, item in ipairs(annotations) do
        table.insert(lines, item.pos0 .. "-" .. item.pos1 .. (item.note and " (" .. item.note .. ")" or ""))
    end
    return table.concat(lines, ", ")
end

local function old(pos0, pos1, note) return { pos0 = pos0, pos1 = pos1, text = "old", note = note } end

S.check("one whose place is gone stays", "gone1-gone2 (mine), p40-p50", highlight{ old("gone1", "gone2", "mine") })
S.check("one whose start is gone stays", "gone-p45 (mine), p40-p50", highlight{ old("gone", "p45", "mine") })
S.check("one whose end is gone stays", "p45-gone (mine), p40-p50", highlight{ old("p45", "gone", "mine") })
S.check("one before and one after stay", "p10-p39, p51-p60, p40-p50",
    highlight{ old("p10", "p39"), old("p51", "p60") })
S.check("one overlapping the start is joined, its note kept", "p30-p50 (mine)", highlight{ old("p30", "p45", "mine") })
S.check("one within is joined", "p40-p50 (mine)", highlight{ old("p42", "p44", "mine") })
S.check("ones that touch either end are joined, with both notes", "p30-p60 (one\n\ntwo)",
    highlight{ old("p30", "p40", "one"), old("p50", "p60", "two") })
S.check("a bookmark isn't a highlight", 2, (function()
    local annotations = { { page = "p45" } }
    pcall(highlight, annotations)
    return #annotations
end)())
S.check("nothing goes when the joined text can't be read", "p30-p45 (mine), p40-p50",
    highlight({ old("p30", "p45", "mine") }, ""))
S.done()
