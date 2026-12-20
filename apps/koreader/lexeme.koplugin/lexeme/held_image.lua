--[[
Holding a word could fill the screen with a picture from pages away. KOReader asks crengine for the
image at the held point, and when the point is beside a block rather than on it (in the margin of
an indented line, as in a poem set one line to a block), crengine passes over every block beside
the point and takes the next one as wide as the page, however far on. When that block is a section
break drawn as a 1-px rule, KOReader showed the rule full screen: a blank page with a black line,
its image buttons coming and going at each tap. The image viewer now opens only for a picture under
the finger on the page shown, and never for a rule or a spacer; any other hold looks up the word.
]]
local CreDocument = require("document/credocument")
local ffi = require("ffi")
local logger = require("logger")

local HeldImage = {}

-- A picture narrower or shorter than this is a rule or a spacer, nothing to look at.
HeldImage.MIN_SIDE = 8

-- The boxes on the page shown of what's between `from` and `to`, line by line: text only, or
-- pictures too.
local function boxes(doc, from, to, pictures)
    local ok, found = pcall(doc._document.getWordBoxesFromPositions, doc._document, from, to, true, pictures)
    return ok and type(found) == "table" and found or {}
end

local function inAny(list, pos)
    for _, box in ipairs(list) do
        if pos.x >= box.x0 and pos.x < box.x1 and pos.y >= box.y0 and pos.y < box.y1 then return true end
    end
    return false
end

-- Whether a picture, and no text, is under `pos` on the page shown. Nil on the book's last page,
-- which has no next page to end the page's range with.
function HeldImage.underFinger(doc, pos)
    local page, count = doc:getCurrentPage(), doc:getPageCount()
    local next_page = page + (doc:getVisiblePageCount() or 1)
    if next_page > count then return nil end
    local from, to = doc:getPageXPointer(page), doc:getPageXPointer(next_page)
    if not from or from == "" or not to or to == "" then return nil end
    if not inAny(boxes(doc, from, to, true), pos) then return false end
    return not inAny(boxes(doc, from, to, false), pos)
end

-- Whether a picture KOReader made is a rule or a spacer. Only a single picture's size is known
-- before drawing: an animated one's frames and a scalable one are taken as pictures.
function HeldImage.thin(image)
    if type(image) ~= "cdata" then return false end
    return image:getWidth() < HeldImage.MIN_SIDE or image:getHeight() < HeldImage.MIN_SIDE
end

local function release(image)
    if type(image) == "function" then
        image(false)
    elseif type(image) == "cdata" or (type(image) == "table" and image.free) then
        image:free()
    end
end

function HeldImage.install(ui)
    if not ui.rolling then return end
    ui.document.getImageFromPosition = function(doc, pos, want_frames, accept_scalable)
        -- Most holds are on words, where crengine finds no picture: those cost one call, as before.
        -- A picture is read only to see there is one; it's decoded once it has passed.
        local data, size, scalable = doc._document:getImageDataFromPosition(pos.x, pos.y, accept_scalable)
        if data and size then
            ffi.C.free(data)
        elseif scalable then
            scalable:free()
        end
        if not ((data and size) or scalable) then return end
        local skipped
        -- A page's range is what's on the screen only in page view; in scroll view it's left to crengine.
        if ui.view.view_mode == "page" and HeldImage.underFinger(doc, pos) == false then
            skipped = "not under the finger"
        end
        local image = not skipped and CreDocument.getImageFromPosition(doc, pos, want_frames, accept_scalable)
        if image and HeldImage.thin(image) then skipped = "a rule or a spacer" end
        if not skipped then return image end
        if image then release(image) end
        logger.info("Lexeme: held picture skipped:", skipped)
    end
end

return HeldImage
