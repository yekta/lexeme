--[[
The bordered dropdown used by every ⋮ button. Items are
{ text = ..., callback = ..., enabled = true, more = { items } }; `"-"` draws a separator.
An item with `more` gets its own ⋮ that opens those items as a submenu over the dropdown.
With `columns`, the items between separators fill rows that many across.
]]
local Geom = require("ui/geometry")
local Screen = require("device").screen
local UIManager = require("ui/uimanager")

local D = require("lexeme/draw")
local View = require("lexeme/view")

local Menu = View:extend{
    items = nil,
    right = nil, -- right edge of the box, or:
    left = nil,
    top = nil, -- top edge of the box, or:
    bottom = nil,
    -- The dropdown this submenu opened from; picking an item closes both.
    parent = nil,
    columns = 1,
}

-- Rows of up to `columns` items with their baselines, and separator offsets, from the top of the
-- box in reference pixels.
local function layout(items, columns)
    local rows, y, i = {}, 95, 1
    while items[i] do
        if items[i] == "-" then
            local line = y + 71
            table.insert(rows, { separator = line })
            y = line + 93
            i = i + 1
        else
            local cells = {}
            while #cells < columns and items[i] and items[i] ~= "-" do
                table.insert(cells, items[i])
                i = i + 1
            end
            table.insert(rows, { cells = cells, baseline = y })
            if items[i] and items[i] ~= "-" then y = y + 103.5 end
        end
    end
    return rows, y + 76
end

function Menu:init()
    self.face = D.face("regular", 36)
    local text_w, more_w = 0, 0
    for _, item in ipairs(self.items) do
        if item ~= "-" then text_w = math.max(text_w, D.width(self.face, item.text)) end
        if item ~= "-" and item.more then more_w = D.s(80) end
    end
    local rows, height = layout(self.items, self.columns)
    self.rows = rows
    self.cell_w = math.max(text_w + more_w + D.s(132), math.ceil(D.s(440) / self.columns))
    local w = self.cell_w * self.columns
    local h = D.s(height)
    -- Kept on screen, whichever edges it was placed by.
    local x = math.max(0, math.min(self.left or (self.right - w), Screen:getWidth() - w))
    local y = math.max(0, math.min(self.top or (self.bottom - h), Screen:getHeight() - h))
    self.region = Geom:new{ x = x, y = y, w = w, h = h }
    View.init(self)
end

function Menu:render(bb, x, y, w, h)
    D.border(bb, x, y, w, h, D.s(5))
    -- Columns are divided down each group with more than one item a row, from separator to separator.
    local group_top, divided = y, false
    local function divide(bottom)
        if divided then
            for c = 1, self.columns - 1 do
                D.rect(bb, x + c * self.cell_w - D.s(2), group_top, D.s(4), bottom - group_top)
            end
        end
        divided = false
    end
    for _, row in ipairs(self.rows) do
        if row.separator then
            local line = y + D.s(row.separator)
            D.rect(bb, x, line, w, D.s(4))
            divide(line)
            group_top = line + D.s(4)
        else
            local baseline = y + D.s(row.baseline)
            for c, item in ipairs(row.cells) do
                self:paintItem(bb, x + (c - 1) * self.cell_w, baseline, self.cell_w, item)
            end
            divided = divided or #row.cells > 1
        end
    end
    divide(y + h)
end

function Menu:paintItem(bb, x, baseline, w, item)
    local enabled = item.enabled ~= false
    D.text(bb, x + D.s(66), baseline, self.face, item.text, enabled and D.BLACK or D.gray(136))
    if not enabled then return end
    self:pressable(x, baseline - D.s(70), w, D.s(103), function()
        self:close()
        if self.parent then self.parent:close() end
        UIManager:nextTick(item.callback)
    end, { x = x + D.s(34), y = baseline - D.s(62), w = w - D.s(68) })
    if item.more then self:paintMore(bb, x + w, baseline, item.more) end
end

function Menu:paintMore(bb, right, baseline, items)
    D.icon(bb, "ellipsis-vertical", right - D.s(86), baseline - D.s(34), D.s(40), D.s(40))
    self:pressable(right - D.s(126), baseline - D.s(70), D.s(126), D.s(103), function()
        Menu:new{ items = items, parent = self, right = right - D.s(40), top = baseline + D.s(40) }:show()
    end, D.around(right - D.s(66), baseline - D.s(14), D.s(86), D.s(86)))
end

return Menu
