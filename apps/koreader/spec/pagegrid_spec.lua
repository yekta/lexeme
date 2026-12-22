-- The page overview's pictures: run with `lua spec/pagegrid_spec.lua` from apps/koreader.
package.path = "spec/?.lua;" .. package.path
local S = require("stand_in")

local W, H, PAGES = 1236, 1648, 400
package.loaded["device"] = { screen = { getWidth = function() return W end, getHeight = function() return H end } }
package.loaded["ui/geometry"] = S.class()
package.loaded["lexeme/draw"] = setmetatable({
    s = function(n) return math.floor(n * W / 1272 + 0.5) end,
    width = function() return 10 end,
}, { __index = function() return function() end end })
package.loaded["lexeme/controls"] = { slider = function() end }
package.loaded["lexeme/progress"] = { page = function() return 1 end, pageCount = function() return PAGES end,
    printed = function() end }
local dirty = {}
package.loaded["ui/uimanager"] = { setDirty = function(_, _, mode, region) table.insert(dirty, { mode, region }) end }
local PageGrid = require("lexeme/pagegrid")

-- KOReader's thumbnails: pages wait in batches to be drawn in the background, one at a time; the
-- pictures go into a cache of five screens' worth, which frees the ones least lately asked for.
local function thumbnails()
    local cache, order, size, waiting = {}, {}, 0, {}
    local thumbnail = { drawn = 0 }
    local function used(page)
        for i, p in ipairs(order) do if p == page then table.remove(order, i) break end end
        table.insert(order, page)
    end
    function thumbnail:getPageThumbnail(page, w, h, batch, callback)
        if cache[page] then
            used(page)
            callback(cache[page], batch, false)
            return
        end
        table.insert(waiting, { page = page, w = w, h = h, batch = batch, callback = callback })
    end
    function thumbnail:cancelPageThumbnailRequests(batch)
        for i = #waiting, 1, -1 do
            if not batch or waiting[i].batch == batch then table.remove(waiting, i) end
        end
    end
    function thumbnail:waiting() return #waiting end
    function thumbnail:drawOne()
        local request = table.remove(waiting, 1)
        if not request then return end
        self.drawn = self.drawn + 1
        local k = math.min(request.w / W, request.h / H)
        local tw, th = math.floor(W * k), math.floor(H * k)
        local tile = { bb = { page = request.page } }
        function tile.bb.getWidth() return tw end
        function tile.bb.getHeight() return th end
        cache[request.page] = tile
        used(request.page)
        size = size + tw * th
        while size > 5 * W * H do
            local oldest = table.remove(order, 1)
            cache[oldest].bb.freed = true
            cache[oldest] = nil
            size = size - tw * th
        end
        request.callback(tile, request.batch, true)
        return true
    end
    function thumbnail:drawAll() while self:drawOne() do end end
    return thumbnail
end

local function open()
    local thumbnail = thumbnails()
    local toc = { getTocTitleByPage = function() return "" end }
    return PageGrid:new{ ui = { thumbnail = thumbnail, toc = toc } }, thumbnail
end
-- The pages whose pictures the grid draws, and how many of those were freed.
local function shown(grid)
    local pages, freed = {}, 0
    grid:render({ blitFrom = function(_, bb)
        table.insert(pages, bb.page)
        if bb.freed then freed = freed + 1 end
    end }, 0, 0, W, H)
    return table.concat(pages, " "), freed
end

local grid, thumbnail = open()
S.check("the overview asks for its nine pages as it opens", 9, thumbnail:waiting())
S.check("and shows none before they're drawn", "", (shown(grid)))
thumbnail:drawOne()
S.check("each shows as soon as it's drawn", "1", (shown(grid)))
S.check("refreshing only its own place", true, #dirty == 1 and dirty[1][2].w < W / 3 and dirty[1][2].h < H / 3)
S.check("drawing the overview again asks for nothing more", 8, thumbnail:waiting())
thumbnail:drawAll()
S.check("all nine", "1 2 3 4 5 6 7 8 9", (shown(grid)))

local freed_pictures, missing = 0, 0
for delta = 1, -1, -2 do
    for _ = 1, 12 do
        grid:turn(delta)
        thumbnail:drawAll()
        local pages, freed = shown(grid)
        freed_pictures = freed_pictures + freed
        if select(2, pages:gsub("%d+", "")) ~= 9 then missing = missing + 1 end
    end
end
S.check("forward twelve and back, no freed picture is drawn", 0, freed_pictures)
S.check("and none is missing", 0, missing)
S.check("back at the start", 1, grid.first)

grid, thumbnail = open()
for _ = 1, 10 do grid:turn(1) shown(grid) end
S.check("leafing past ten leaves only the last one's pages waiting", 9, thumbnail:waiting())
thumbnail:drawAll()
S.check("which are the ones that show", "91 92 93 94 95 96 97 98 99", (shown(grid)))
S.check("nothing was drawn for the others", 9, thumbnail.drawn)

grid:onCloseWidget()
S.check("closed, nothing waits", 0, thumbnail:waiting())
S.done()
