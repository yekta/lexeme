-- The status line and the title bar at the top of Lexeme's full-screen pages (Settings, the notebook,
-- statistics, About this book, ...): a back arrow, the title, an X and a gray rule.
--
-- Drawn as Amazon draws its Settings and Notebook title bars on a Paperwhite 5: in the Kindle's own
-- pixels (D.px), with its own 44 px icons, and the X pinned to the right edge.
local D = require("lexeme/draw")
local Status = require("lexeme/status")

local TitleBar = {}

local ICON = 44
local ICON_Y = 158 -- the icons' centre

local function icon(bb, file, fallback, cx, cy)
    local size = D.px(ICON)
    D.icon(bb, D.kindleIcon("KPPUIComponents/internal/icons/" .. file .. ".svg", fallback),
        cx - math.floor(size / 2), cy - math.floor(size / 2), size, size)
end

-- `opts`: `title`; `on_back` and `on_close`, which show the arrow and the X and are called on a tap;
-- `on_more(right, top)`, which shows a ⋮ at the right edge (in place of the X) and is called with where
-- its menu goes; `right_w`, room the page keeps right of the title for its own drawing.
function TitleBar.paint(view, bb, x, y, w, opts)
    Status.paint(view, bb, x, y, w)
    local cy = y + D.px(ICON_Y)
    local title_x = x + D.px(66)
    if opts.on_back then
        icon(bb, "arrow-left", "arrow-left", x + D.px(57), cy)
        view:pressable(x, y + D.px(100), D.px(120), D.px(112), opts.on_back,
            { x = x + D.px(7), y = y + D.px(108), w = D.px(101), h = D.px(101) })
        title_x = x + D.px(136)
    end
    local title_right = x + w - D.px((opts.on_close or opts.on_more) and 120 or 36) - (opts.right_w or 0)
    D.text(bb, title_x, y + D.px(168), D.nface("bold", 36), opts.title or "", D.BLACK, title_right - title_x)
    if opts.on_close then
        icon(bb, "close", "x", x + w - D.px(57), cy)
        view:pressable(x + w - D.px(120), y + D.px(100), D.px(120), D.px(112), opts.on_close,
            { x = x + w - D.px(108), y = y + D.px(108), w = D.px(101), h = D.px(101) })
    elseif opts.on_more then
        local size = D.px(40)
        D.icon(bb, "ellipsis-vertical", x + w - D.px(57) - math.floor(size / 2), cy - math.floor(size / 2), size, size)
        view:pressable(x + w - D.px(120), y + D.px(100), D.px(120), D.px(112), function()
            opts.on_more(x + w - D.px(37), y + D.px(223))
        end, { x = x + w - D.px(108), y = y + D.px(108), w = D.px(101), h = D.px(101) })
    end
    D.rect(bb, x, y + D.px(212), w, D.px(4), D.gray(215))
end

return TitleBar
