-- The toolbar's small pictures of the pages: run with `lua spec/thumbnails_spec.lua` from apps/koreader.
package.path = "spec/?.lua;" .. package.path
local S = require("stand_in")

local W, H = 1236, 1648
package.loaded["device"] = { screen = { getWidth = function() return W end, getHeight = function() return H end,
    bb = { getType = function() return 1 end } } }
package.loaded["ui/geometry"] = S.class()
package.loaded["lexeme/draw"] = setmetatable({ px = function(n) return n end },
    { __index = function() return function() end end })
package.loaded["lexeme/progress"] = { page = function() return 50 end, pageCount = function() return 300 end }
local kept, drawn, hash = 0, 0, 7
package.loaded["ffi/blitbuffer"] = { new = function() return { fill = function() end } end }
package.loaded["ui/renderimage"] = { scaleBlitBuffer = function()
    kept = kept + 1
    return { free = function() kept = kept - 1 end }
end }
local Toolbar = require("lexeme/toolbar")

local document = {
    getPageCount = function() return 300 end,
    getDocumentRenderingHash = function() return hash end,
    getCurrentPage = function() return 50 end,
    gotoPage = function() end,
    drawCurrentViewByPage = function() drawn = drawn + 1 end,
}
local bb = { blitFrom = function() end }
local function strip()
    drawn = 0
    Toolbar.paintStrip({ ui = { rolling = true, document = document }, hit = function() end }, bb, 0, 338, W, 700)
    return drawn
end

S.check("the page and the ones beside it are drawn", 3, strip())
S.check("once", 0, strip())
hash = 8
S.check("another font draws them again, the page count the same", 3, strip())
S.check("and the old ones are freed", 3, kept)
Toolbar.forgetThumbnails()
S.check("a changed highlight, or the book closing, frees them", 0, kept)
S.check("and they're drawn again", 3, strip())

S.done()
