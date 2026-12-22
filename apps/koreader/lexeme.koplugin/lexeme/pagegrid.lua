-- Page overview: the book's pages as a 3 x 3 grid of thumbnails.
local Geom = require("ui/geometry")
local UIManager = require("ui/uimanager")

local C = require("lexeme/controls")
local D = require("lexeme/draw")
local Progress = require("lexeme/progress")
local View = require("lexeme/view")

local PageGrid = View:extend{
    ui = nil,
}

local COLS, ROWS = 3, 3
local CELL_X = { 128, 479, 836 }
local CELL_Y = { 44, 521, 998 }
local CELL_W, CELL_H = 344, 465

function PageGrid:init()
    View.init(self)
    self.current = Progress.page(self.ui)
    self.count = Progress.pageCount(self.ui)
    self.printed = Progress.printed(self.ui)
    self:turnTo(self.current)
end

local batches = 0

-- Shows the pages around `page`. As KOReader's own page browser does, only the grid on show has requests
-- waiting and holds pictures: the pictures are KOReader's, whose cache of five screens' worth frees the
-- oldest as others come in.
function PageGrid:turnTo(page)
    local thumbnail = self.ui.thumbnail
    if self.batch then thumbnail:cancelPageThumbnailRequests(self.batch) end
    batches = batches + 1
    local batch = "lexeme_pages_" .. batches
    self.batch, self.tiles = batch, {}
    self.first = math.floor((page - 1) / (COLS * ROWS)) * COLS * ROWS + 1
    for i = 0, COLS * ROWS - 1 do
        local shown = self.first + i
        if shown > self.count then break end
        thumbnail:getPageThumbnail(shown, D.s(CELL_W), D.s(CELL_H), batch, function(tile, _, later)
            if batch ~= self.batch or not tile then return end
            self.tiles[shown] = tile.bb
            if not later then return end
            local cx, cy = self:cellAt(i)
            UIManager:setDirty(self, "ui", Geom:new{ x = cx, y = cy, w = D.s(CELL_W), h = D.s(CELL_H) })
        end)
    end
end

function PageGrid:cellAt(i)
    return self.dimen.x + D.s(CELL_X[i % COLS + 1]), self.dimen.y + D.s(CELL_Y[math.floor(i / COLS) + 1])
end

function PageGrid:render(bb, x, y, w, h)
    for i = 0, COLS * ROWS - 1 do
        local page = self.first + i
        if page > self.count then break end
        local cx, cy = self:cellAt(i)
        local tile = self.tiles[page]
        if tile then
            local tw, th = math.min(tile:getWidth(), D.s(CELL_W)), math.min(tile:getHeight(), D.s(CELL_H))
            bb:blitFrom(tile, cx, cy, 0, 0, tw, th)
        end
        local current = page == self.current
        D.border(bb, cx, cy, D.s(CELL_W), D.s(CELL_H), D.s(current and 5 or 2))
        local label = self.printed and self.printed.at(page) or tostring(page)
        local face = D.face("bold", 28)
        local tw = D.width(face, label) + D.s(20)
        D.rect(bb, cx, cy, tw, D.s(46))
        D.text(bb, cx + D.s(10), cy + D.s(34), face, label, D.WHITE)
        self:hit(cx, cy, D.s(CELL_W), D.s(CELL_H), function()
            self:close("flashui")
            require("lexeme/backstack").jump(self.ui, function() Progress.goToPage(self.ui, page) end)
        end)
    end

    D.icon(bb, "x", x + w - D.s(90), y + D.s(40), D.s(56), D.s(56))
    self:pressable(x + w - D.s(120), y, D.s(120), D.s(120), function() self:close("flashui") end,
        { x = x + w - D.s(86), y = y + D.s(43), w = D.s(51), h = D.s(51), radius = D.s(5) })
    local mid = y + D.s(CELL_Y[2] + CELL_H / 2)
    local can_back, can_forward = self.first > 1, self.first + COLS * ROWS <= self.count
    D.icon(bb, can_back and "chevron-left" or "chevron-left-gray", x + D.s(22), mid - D.s(40), D.s(80), D.s(80))
    D.icon(bb, can_forward and "chevron-right" or "chevron-right-gray", x + w - D.s(102), mid - D.s(40), D.s(80),
        D.s(80))
    local function chevron(cx) return D.around(cx, mid, D.s(57), D.s(56), { radius = D.s(10) }) end
    self:pressable(x, y + D.s(120), D.s(120), D.s(1350), function() self:turn(-1) end, chevron(x + D.s(59)))
    self:pressable(x + w - D.s(120), y + D.s(120), D.s(120), D.s(1350), function() self:turn(1) end,
        chevron(x + w - D.s(61)))

    local bottom = y + h - D.s(1696 - 1500)
    D.rect(bb, x, bottom, w, D.s(4))
    -- Dragged, the chapter above follows the knob, and the grid turns to it once the finger lifts.
    local preview = self.slider_preview
    local shown = preview and math.floor(preview.value + 0.5) or self.first
    local chapter = self.ui.toc:getTocTitleByPage(shown) or ""
    D.textCenter(bb, x + w / 2, bottom + D.s(66), D.face("regular", 36), chapter, D.BLACK, w - D.s(260))
    C.slider(self, bb, {
        x0 = x + D.s(186), x1 = x + D.s(1086), cy = bottom + D.s(140),
        min = 1, max = self.count, value = self.first, continuous = true,
        knob = D.s(60), thick = D.s(12), thin = D.s(3), drag = true, settle = true, id = "pages",
        preview_region = Geom:new{ x = x, y = bottom, w = w, h = y + h - bottom },
        on_change = function(value)
            self:turnTo(math.max(1, math.min(self.count, math.floor(value + 0.5))))
            self:refresh()
        end,
    })
end

function PageGrid:turn(delta)
    local first = self.first + delta * COLS * ROWS
    if first < 1 or first > self.count then return end
    self:turnTo(first)
    self:refresh()
end

function PageGrid:onSwipe(direction)
    if direction == "west" or direction == "north" then self:turn(1)
    elseif direction == "east" or direction == "south" then self:turn(-1) end
    return true
end

function PageGrid:onCloseWidget()
    self.batch = nil
    self.ui.thumbnail:cancelPageThumbnailRequests()
end

function PageGrid.show(ui)
    UIManager:show(PageGrid:new{ ui = ui }, "flashui")
end

return PageGrid
