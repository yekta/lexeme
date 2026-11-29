--[[
The rows of Settings and the Aa panel's More tab: a bold title, a subtitle, and a chevron, value or
toggle on the right. A row with `page` calls the view's openPage(row.page).
]]
local C = require("lexeme/controls")
local D = require("lexeme/draw")

local Rows = {}

-- Room for a row's title and subtitle: after its icon, a gap short of whatever sits on the right.
function Rows.textWidth(row, w, icons)
    local left = icons and D.s(131) or row.icon and D.s(142) or D.s(59)
    if row.toggle ~= nil then return w - left - D.s(140 + 84 + 30) end
    if row.check then return w - left - D.s(210 + 30) end
    local right = D.s(icons and 89 or 140) + D.s(50)
    if row.value then right = right + D.width(D.face("regular", 32), row.value) + D.s(30) end
    return w - left - right
end

function Rows.height(row, w, icons)
    if icons then return D.s(138) end
    if row.plain then return D.s(126) end
    local h = D.s(112)
    if row.subtitle then
        h = h + #D.wrap(D.face("regular", 28), row.subtitle, Rows.textWidth(row, w, icons), 3) * D.s(37)
    end
    return h
end

function Rows.paint(view, bb, x, top, w, row_h, row, icons)
    local enabled = row.enabled ~= false
    local color = enabled and D.BLACK or D.gray(150)
    local tx = x + (icons and D.s(131) or row.icon and D.s(142) or D.s(59))
    if row.icon then
        local ix = icons and D.s(64) or D.s(66)
        D.icon(bb, row.icon, x + ix, top + math.floor(row_h / 2) - D.s(22), D.s(44), D.s(44))
        if row.locked then D.icon(bb, "lock", x + ix + D.s(26), top + math.floor(row_h / 2), D.s(22), D.s(22)) end
    end
    local face = (row.plain or row.network) and D.face("regular", 34) or D.face("bold", 34)
    if row.subtitle and not icons then
        D.text(bb, tx, top + D.s(62), face, row.title, color, Rows.textWidth(row, w, icons))
        local line_y = top + D.s(98)
        for _, line in ipairs(D.wrap(D.face("regular", 28), row.subtitle, Rows.textWidth(row, w, icons), 3)) do
            D.text(bb, tx, line_y, D.face("regular", 28), line, color)
            line_y = line_y + D.s(37)
        end
    else
        D.text(bb, tx, top + math.floor(row_h / 2) + D.s(12), face, row.title, color, Rows.textWidth(row, w, icons))
    end

    local cy = top + math.floor(row_h / 2)
    local right = x + w - D.s(icons and 89 or 140)
    if row.toggle ~= nil then
        C.toggle(bb, x + w - D.s(140), cy, row.toggle)
    elseif row.check then
        D.icon(bb, "check", x + w - D.s(210), cy - D.s(24), D.s(48), D.s(48))
    elseif row.dropdown then
        D.icon(bb, "chevron-down", right - D.s(10), cy - D.s(22), D.s(44), D.s(44))
        D.textRight(bb, right - D.s(40), cy + D.s(12), D.face("regular", 32), row.value, color)
    elseif row.page or row.chevron or row.value then
        if row.page or row.chevron or row.tap then
            D.icon(bb, "chevron-right", right - D.s(10), cy - D.s(22), D.s(44), D.s(44))
            right = right - D.s(30)
        end
        if row.value then D.textRight(bb, right - D.s(10), cy + D.s(12), D.face("regular", 32), row.value, color) end
    end
    D.rect(bb, x + D.s(36), top + row_h - D.s(2), w - D.s(icons and 72 or 128), D.s(2), D.gray(200))

    if not enabled then return end
    -- Toggles and choices change in place; rows that open something show they were pressed.
    local pressedRow = (row.toggle == nil and not row.check) and {
        x = x + D.s(36), y = top + D.s(7), w = w - D.s(icons and 72 or 128), h = row_h - D.s(16),
    } or nil
    if row.dropdown then
        view:pressable(x, top, w, row_h, function()
            require("lexeme/menu"):new{
                items = row.dropdown, right = right + D.s(34), top = top + row_h - D.s(20),
            }:show()
        end, pressedRow)
    elseif row.page then
        view:pressable(x, top, w, row_h, function() view:openPage(row.page) end, pressedRow)
    elseif row.tap then
        view:pressable(x, top, w, row_h, row.tap, pressedRow)
    end
end

return Rows
