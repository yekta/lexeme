--[[
Drawing primitives for the Kindle look. Every measurement is in pixels of the
Paperwhite 12 in portrait (1272 px wide) and scaled to the actual screen.
]]
local Blitbuffer = require("ffi/blitbuffer")
local Font = require("ui/font")
local RenderImage = require("ui/renderimage")
local RenderText = require("ui/rendertext")
local Device = require("device")
local Screen = Device.screen
local lfs = require("libs/libkoreader-lfs")

local D = {}

local REFERENCE_WIDTH = 1272

D.BLACK = Blitbuffer.COLOR_BLACK
D.WHITE = Blitbuffer.COLOR_WHITE

function D.gray(value)
    return Blitbuffer.Color8(value)
end

function D.s(n)
    local k = math.min(Screen:getWidth(), Screen:getHeight()) / REFERENCE_WIDTH
    return math.floor(n * k + 0.5)
end

-- Pixels as the Kindle's own reader draws them. On its 300 dpi screens (a Paperwhite 5 as a
-- Paperwhite 12) it draws the same sizes and pins things to the screen's edges, rather than scaling
-- them to the screen's width as D.s does. Other screens scale.
function D.px(n)
    local dpi = Screen:getDPI()
    if dpi and dpi >= 280 and dpi <= 320 then return math.floor(n + 0.5) end
    return D.s(n)
end

-- Home and the library were measured on a Paperwhite 5 on firmware 5.19.2, whose covers carry how far
-- they're read (lexeme/cover_marks.lua). On it they're drawn as measured, in its own pixels; every other
-- Kindle keeps the look measured on a Paperwhite 12, scaled to its screen, until its own is measured.
function D.measuredHere()
    return Device.model == "KindlePaperWhite5"
end

-- A size in Home's and the library's layout (see D.measuredHere): the Kindle's pixels on the Kindle
-- they were measured on, else scaled from the Paperwhite 12's. The same on a Paperwhite 12 either way.
function D.shell(n)
    return D.measuredHere() and D.px(n) or D.s(n)
end

-- A face in Home's and the library's layout, `em` sized as D.shell sizes.
function D.shellFace(kind, em)
    return D.measuredHere() and D.nface(kind, em) or D.face(kind, em)
end

-- Measurements taken on a Paperwhite 5 (1236 x 1648), pinned to the right or bottom edge.
function D.right(w, x) return w - D.px(1236 - x) end
function D.bottom(h, y) return h - D.px(1648 - y) end

local FACE_FILES = {
    regular = { "Amazon-Ember-Regular.ttf", "NotoSans-Regular.ttf" },
    medium = { "Amazon-Ember-Medium.ttf", "NotoSans-Regular.ttf" },
    bold = { "Amazon-Ember-Bold.ttf", "NotoSans-Bold.ttf" },
    italic = { "Amazon-Ember-RegularItalic.ttf", "NotoSans-Italic.ttf" },
    serif = { "Bookerly-Regular.ttf", "NotoSerif-Regular.ttf" },
    serif_bold = { "Bookerly-Bold.ttf", "NotoSerif-Bold.ttf" },
    -- The Kindle's section headings: Bookerly Display drawn a pixel heavier.
    display = { "BookerlyDisplay-Regular.ttf", "NotoSerif-Regular.ttf", double_strike = true },
}

local SYSTEM_FONT_DIRS = { "/usr/java/lib/fonts", "/mnt/us/fonts" }

-- Font:getFace only takes names relative to KOReader's fonts folder or fonts in
-- its font list, which leaves out some Kindle UI fonts (Ember Medium).
local function fontName(file)
    for _, dir in ipairs(SYSTEM_FONT_DIRS) do
        if lfs.attributes(dir .. "/" .. file, "mode") == "file" then
            local depth = select(2, (lfs.currentdir() .. "/fonts"):gsub("/[^/]+", ""))
            return string.rep("../", depth) .. dir:sub(2) .. "/" .. file
        end
    end
    return file
end

local face_cache = {}

-- `kind` is one of FACE_FILES or a font file of the Kindle's; `em` is the font size in reference pixels.
function D.face(kind, em)
    return D.faceAt(kind, D.s(em))
end

-- A face `px` pixels as the Kindle's reader sizes its own text (see D.px).
function D.nface(kind, px)
    return D.faceAt(kind, D.px(px))
end

function D.faceAt(kind, px)
    local key = kind .. "@" .. px
    if face_cache[key] then return face_cache[key] end
    local size = (px - 0.5) / (Screen:scaleBySize(10000) / 10000)
    local files = FACE_FILES[kind] or { kind }
    local face
    for _, file in ipairs(files) do
        face = Font:getFace(fontName(file), size)
        if face then break end
    end
    face = face or Font:getFace("cfont", size)
    -- Faces are shared per font file and size; only Lexeme uses these files.
    if files.double_strike then face.lexeme_double = true end
    face_cache[key] = face
    return face
end

function D.width(face, text)
    local width = RenderText:sizeUtf8Text(0, Screen:getWidth() * 8, face, text, true, false).x
    return face.lexeme_double and width + 1 or width
end

-- How far the text's ink reaches above its baseline.
function D.inkTop(face, text)
    return RenderText:sizeUtf8Text(0, Screen:getWidth() * 8, face, text, true, false).y_top
end

function D.fit(face, text, max_w)
    if not max_w or D.width(face, text) <= max_w then return text end
    return RenderText:truncateTextByWidth(text, face, max_w, true, false)
end

function D.text(bb, x, baseline, face, text, color, max_w)
    text = D.fit(face, text, max_w)
    local width = RenderText:renderUtf8Text(bb, x, baseline, face, text, true, false, color or D.BLACK)
    if face.lexeme_double then
        RenderText:renderUtf8Text(bb, x + 1, baseline, face, text, true, false, color or D.BLACK)
    end
    -- Drawing gives the width, but stops counting at the buffer's edge.
    if width >= bb:getWidth() - x then return D.width(face, text) end
    return face.lexeme_double and width + 1 or width
end

function D.textRight(bb, right, baseline, face, text, color)
    return D.text(bb, right - D.width(face, text), baseline, face, text, color)
end

function D.textCenter(bb, center, baseline, face, text, color, max_w)
    text = D.fit(face, text, max_w)
    return D.text(bb, math.floor(center - D.width(face, text) / 2), baseline, face, text, color)
end

-- Splits text into at most max_lines lines no wider than width; the last one is ellipsized.
function D.wrap(face, text, width, max_lines)
    local lines, line, rest = {}, nil, nil
    for word in text:gmatch("%S+") do
        if rest then
            rest[#rest + 1] = word
        elseif line and D.width(face, line .. " " .. word) > width then
            lines[#lines + 1] = line
            line = word
        else
            line = line and (line .. " " .. word) or word
        end
        -- The last line takes the rest of the text unmeasured.
        if not rest and #lines == max_lines - 1 then rest = { line } end
    end
    if rest then line = table.concat(rest, " ") end
    if line then lines[#lines + 1] = line end
    for i, l in ipairs(lines) do lines[i] = D.fit(face, l, width) end
    return lines
end

function D.rect(bb, x, y, w, h, color)
    bb:paintRect(x, y, w, h, color or D.BLACK)
end

function D.border(bb, x, y, w, h, thickness, color, radius)
    -- Anti-aliasing breaks thin borders with small radii.
    local anti_alias = radius ~= nil and radius > thickness * 6
    bb:paintBorder(x, y, w, h, thickness, color or D.BLACK, radius, anti_alias)
end

function D.roundRect(bb, x, y, w, h, color, radius)
    bb:paintRoundedRect(x, y, w, h, color or D.BLACK, radius)
end

-- A w x h area centred on cx, cy; `extra` fields are kept.
function D.around(cx, cy, w, h, extra)
    local area = extra or {}
    area.x, area.y, area.w, area.h = cx - math.floor(w / 2), cy - math.floor(h / 2), w, h
    return area
end

-- The area inside a border `by` thick; `extra` fields are kept.
function D.inset(x, y, w, h, by, extra)
    local area = extra or {}
    area.x, area.y, area.w, area.h = x + by, y + by, w - 2 * by, h - 2 * by
    return area
end

-- Inverts a rectangle with rounded corners.
function D.invert(bb, x, y, w, h, radius)
    local r = math.min(radius or 0, math.floor(w / 2), math.floor(h / 2))
    for row = 0, r - 1 do
        local dy = r - row - 0.5
        local inset = r - math.floor(math.sqrt(r * r - dy * dy) + 0.5)
        bb:invertRect(x + inset, y + row, w - 2 * inset, 1)
        bb:invertRect(x + inset, y + h - 1 - row, w - 2 * inset, 1)
    end
    bb:invertRect(x, y + r, w, h - 2 * r)
end

local scrim_tile

-- The checkerboard the Kindle lays over whatever is behind a sheet.
function D.scrim(bb, x, y, w, h)
    if not scrim_tile or scrim_tile:getWidth() < w then
        if scrim_tile then scrim_tile:free() end
        scrim_tile = Blitbuffer.new(w, 2, Blitbuffer.TYPE_BB8A)
        for ty = 0, 1 do
            for tx = 0, w - 1 do
                local dot = (tx + ty) % 2 == 0
                scrim_tile:setPixel(tx, ty, Blitbuffer.Color8A(0, dot and 0xFF or 0))
            end
        end
    end
    for row = y, y + h - 1, 2 do
        bb:alphablitFrom(scrim_tile, x, row, 0, 0, w, math.min(2, y + h - row))
    end
end

local icon_dir
local icon_cache = {}

function D.setIconDir(dir)
    icon_dir = dir
end

-- `name` is one of Lexeme's icons, or the full path of an SVG of the Kindle's own: drawn at w x h once.
function D.iconImage(name, w, h)
    local key = name .. "|" .. w .. "|" .. h
    local image = icon_cache[key]
    if image == nil then
        local file = name:sub(1, 1) == "/" and name or icon_dir .. "/" .. name .. ".svg"
        image = RenderImage:renderSVGImageFile(file, w, h) or false
        icon_cache[key] = image
    end
    return image or nil
end

function D.icon(bb, name, x, y, w, h)
    local image = D.iconImage(name, w, h)
    if not image then return end
    bb:alphablitFrom(image, x, y, 0, 0, image:getWidth(), image:getHeight())
end

-- Where Amazon keeps the icons of its Quick Actions, Settings, status bar and lists.
D.KINDLE_RES = "/app/KPPMainApp/res/"
local kindle_files = {}

-- The full path of one of the Kindle's own SVGs (`file`, under D.KINDLE_RES) when this Kindle has it,
-- else `fallback`, one of Lexeme's icons.
function D.kindleIcon(file, fallback)
    local found = kindle_files[file]
    if found == nil then
        local path = D.KINDLE_RES .. file
        found = lfs.attributes(path, "mode") == "file" and path or false
        kindle_files[file] = found
    end
    return found or fallback
end

-- A PNG of the Kindle's own (`path`, w x h reference pixels), centred in the given box.
function D.kindleImage(bb, path, w, h, box_x, box_y, box_w, box_h)
    local key = path .. "|" .. w .. "|" .. h
    local image = icon_cache[key]
    if image == nil then
        image = lfs.attributes(path, "mode") == "file" and RenderImage:renderImageFile(path, false, D.s(w), D.s(h))
            or false
        icon_cache[key] = image
    end
    if not image then return false end
    local iw, ih = image:getWidth(), image:getHeight()
    -- Some Kindles' images are gray with alpha; copied as they are, their transparent pixels come out black.
    bb:alphablitFrom(image, box_x + math.floor((box_w - iw) / 2), box_y + math.floor((box_h - ih) / 2), 0, 0, iw, ih)
    return true
end

-- Draws a picture, such as a book cover, whole at x, y, dithered to the screen's greys where KOReader
-- dithers its own images. Dark mode inverts the whole screen, so the picture is inverted first and
-- shows in its own colours, as KOReader's images do.
function D.picture(bb, image, x, y)
    local w, h = image:getWidth(), image:getHeight()
    if Device.screen.sw_dithering then
        bb:ditherblitFrom(image, x, y, 0, 0, w, h)
    else
        bb:blitFrom(image, x, y, 0, 0, w, h)
    end
    if Device.screen.night_mode then bb:invertRect(x, y, w, h) end
end

-- Draws an image scaled to fit w x h, aligned to the bottom centre of that box.
-- Returns the rectangle it covered.
function D.image(bb, image, x, y, w, h)
    local iw, ih = image:getWidth(), image:getHeight()
    local k = math.min(w / iw, h / ih)
    local dw, dh = math.floor(iw * k + 0.5), math.floor(ih * k + 0.5)
    local scaled = RenderImage:scaleBlitBuffer(image, dw, dh, false)
    local dx, dy = x + math.floor((w - dw) / 2), y + h - dh
    D.picture(bb, scaled, dx, dy)
    scaled:free()
    return dx, dy, dw, dh
end

return D
