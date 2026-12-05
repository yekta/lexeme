--[[
The rows of Settings and the Aa panel's More tab: a bold title, a subtitle, and a chevron, value or
toggle on the right. A row with `page` calls the view's openPage(row.page).

Two looks: Settings' (Rows.SETTINGS), as Amazon's Settings on a Paperwhite 5 in the Kindle's own pixels
with the right-hand things pinned to the right edge; and the Aa panel's (the default), measured on a
Paperwhite 12 and scaled to the screen. Distances on the right are from the right edge.
]]
local C = require("lexeme/controls")
local D = require("lexeme/draw")

local Rows = {}

local AMAZON_ICONS = "KPPUIComponents/internal/icons/"

local AA = {
    unit = D.s, face = D.face,
    left = 59, left_icon = 142, left_icons = 131,
    title = 34, subtitle = 28, value = 32,
    base = 112, line = 37, title_y = 62, subtitle_y = 98, plain = 126, with_icons = 138,
    chevron = 128, chevron_icons = 77, chevron_size = 44, value_gap = 52, value_alone = 22,
    toggle = 140, check = 210, rule_right = 92, rule_right_icons = 36, rule_gray = 200,
}

Rows.SETTINGS = {
    unit = D.px, face = D.nface, kindle_icons = true,
    left = 65, left_icon = 142, left_icons = 131,
    title = 36, subtitle = 29, value = 32,
    base = 118, line = 39, title_y = 70, subtitle_y = 109, plain = 126, with_icons = 138,
    chevron = 97, chevron_icons = 97, chevron_size = 44, value_gap = 33, value_alone = -9,
    toggle = 69, check = 135, rule_right = 36, rule_right_icons = 36, rule_gray = 221,
}

-- A chevron centred on (cx, cy): Amazon's own in Settings, where the Kindle has it.
local function chevron(look, bb, name, cx, cy)
    local size = look.unit(look.chevron_size)
    local file = look.kindle_icons and D.kindleIcon(AMAZON_ICONS .. name .. ".svg", name) or name
    D.icon(bb, file, cx - math.floor(size / 2), cy - math.floor(size / 2), size, size)
end

local function left(look, row, icons)
    local u = look.unit
    return u(icons and look.left_icons or row.icon and look.left_icon or look.left)
end

-- Room for a row's title and subtitle: after its icon, a gap short of whatever sits on the right.
function Rows.textWidth(row, w, icons, look)
    look = look or AA
    local u = look.unit
    local tx = left(look, row, icons)
    if row.toggle ~= nil then return w - tx - u(look.toggle + 84 + 30) end
    if row.check then return w - tx - u(look.check + 30) end
    local right = u((icons and look.chevron_icons or look.chevron) + 62)
    if row.value then right = right + D.width(look.face("regular", look.value), row.value) + u(30) end
    return w - tx - right
end

function Rows.height(row, w, icons, look)
    look = look or AA
    local u = look.unit
    if icons then return u(look.with_icons) end
    if row.plain then return u(look.plain) end
    local h = u(look.base)
    if row.subtitle then
        local face = look.face("regular", look.subtitle)
        h = h + #D.wrap(face, row.subtitle, Rows.textWidth(row, w, icons, look), 3) * u(look.line)
    end
    return h
end

function Rows.paint(view, bb, x, top, w, row_h, row, icons, look)
    look = look or AA
    local u, face = look.unit, look.face
    local enabled = row.enabled ~= false
    local color = enabled and D.BLACK or D.gray(150)
    local tx = x + left(look, row, icons)
    local text_w = Rows.textWidth(row, w, icons, look)
    if row.icon then
        local ix = icons and u(64) or u(66)
        D.icon(bb, row.icon, x + ix, top + math.floor(row_h / 2) - u(22), u(44), u(44))
        if row.locked then D.icon(bb, "lock", x + ix + u(26), top + math.floor(row_h / 2), u(22), u(22)) end
    end
    local title_face = face((row.plain or row.network) and "regular" or "bold", look.title)
    if row.subtitle and not icons then
        D.text(bb, tx, top + u(look.title_y), title_face, row.title, color, text_w)
        local subtitle_face = face("regular", look.subtitle)
        local line_y = top + u(look.subtitle_y)
        for _, line in ipairs(D.wrap(subtitle_face, row.subtitle, text_w, 3)) do
            D.text(bb, tx, line_y, subtitle_face, line, color)
            line_y = line_y + u(look.line)
        end
    else
        D.text(bb, tx, top + math.floor(row_h / 2) + u(12), title_face, row.title, color, text_w)
    end

    local cy = top + math.floor(row_h / 2)
    local chevron_x = x + w - u(icons and look.chevron_icons or look.chevron)
    local value_face = face("regular", look.value)
    if row.toggle ~= nil then
        C.toggle(bb, x + w - u(look.toggle), cy, row.toggle)
    elseif row.check then
        D.icon(bb, "check", x + w - u(look.check), cy - u(24), u(48), u(48))
    elseif row.dropdown then
        chevron(look, bb, "chevron-down", chevron_x, cy)
        D.textRight(bb, chevron_x - u(look.value_gap), cy + u(12), value_face, row.value, color)
    elseif row.page or row.chevron or row.value then
        local value_right = chevron_x - u(look.value_alone)
        if row.page or row.chevron or row.tap then
            chevron(look, bb, "chevron-right", chevron_x, cy)
            value_right = chevron_x - u(look.value_gap)
        end
        if row.value then D.textRight(bb, value_right, cy + u(12), value_face, row.value, color) end
    end
    local rule_w = w - u(36) - u(icons and look.rule_right_icons or look.rule_right)
    D.rect(bb, x + u(36), top + row_h - u(2), rule_w, u(2), D.gray(look.rule_gray))

    if not enabled then return end
    -- Toggles and choices change in place; rows that open something show they were pressed.
    local pressedRow = (row.toggle == nil and not row.check) and {
        x = x + u(36), y = top + u(7), w = rule_w, h = row_h - u(16),
    } or nil
    if row.dropdown then
        view:pressable(x, top, w, row_h, function()
            require("lexeme/menu"):new{
                items = row.dropdown, right = chevron_x + u(22), top = top + row_h - u(20),
            }:show()
        end, pressedRow)
    elseif row.page then
        view:pressable(x, top, w, row_h, function() view:openPage(row.page) end, pressedRow)
    elseif row.tap then
        view:pressable(x, top, w, row_h, row.tap, pressedRow)
    end
end

return Rows
