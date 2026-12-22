--[[
Writing a note, as the Kindle's reader does: a card over the top of the page with the note under
"Text note", ⋮ (All notes, Delete) and ✕, and the keyboard at the bottom, the page in view between
them. There's no Save: closing the card keeps what's written. A note left empty is no note, and a
highlight made only to hold the new note goes with it. A tap in the note puts the cursor there; swiping
up or down shows the rest of a long one.
Measured off the Kindle's own (amazon-reference/note-editor.png), in a Paperwhite 5's pixels.
]]
local Geom = require("ui/geometry")
local Screen = require("device").screen
local UIManager = require("ui/uimanager")

local Annotations = require("lexeme/annotations")
local D = require("lexeme/draw")
local Keyboard = require("lexeme/keyboard")
local View = require("lexeme/view")

local NoteEditor = View:extend{
    ui = nil,
    -- The highlight or bookmark, one of ui.annotation.annotations.
    item = nil,
    -- The highlight was made for this note, and goes if the note does.
    created = false,
    background = false,
    swallows_gestures = true,
}

local CARD = { x = 119, y = 54, w = 998, h = 686, border = 4, bar = 14 }
local TITLE = { x = 177, baseline = 119, px = 32, text = "Text note" }
local TAB = { x = 163, y = 148, w = 170, h = 7 }
local DIVIDER = { y = 155, h = 4 }
-- Icon boxes: the dots are 7 px across and 35 tall, the cross 35 square.
local MORE = { x = 938, y = 85, size = 47, hit_x = 910, hit_w = 100 }
local CLOSE = { x = 1032, y = 78, size = 60, hit_x = 1012, hit_w = 104 }
local HEADER = { y = 60, h = 94 }
-- The note: 43 px text from x 145, its first baseline at 221; the cursor 3 px wide, from 40 px above
-- the baseline to 12 below.
local TEXT = { x = 145, right = 1089, baseline = 221, px = 43, pitch = 57, last_baseline = 700 }
local CURSOR = { w = 3, above = 40, below = 13 }
-- The card on screen, if any: closing the book keeps what's in it (NoteEditor.keepOpen).
local open_editor

-- ⋮'s menu: 32 px items 61 px in from its left, a 4 px grey rule between them.
local MENU = { x = 482, y = 159, w = 553, h = 268, border = 4, text_x = 543, px = 32,
    items = { { baseline = 233, top = 163, h = 138 }, { baseline = 374, top = 305, h = 117 } },
    rule = { y = 301, h = 4, gray = 215 } }

local function trimmed(text)
    return (text:gsub("^%s+", ""):gsub("%s+$", ""))
end

-- A sentence starts with a capital, as on the Kindle's keyboard: at the start, after a line break, or
-- after a sentence's end and a space.
local function startsSentence(text)
    return text == "" or text:sub(-1) == "\n" or text:match("[.!?]%s$") ~= nil
end

-- The byte before the character that ends at byte `at`.
local function characterBefore(text, at)
    while at > 1 and text:byte(at) >= 0x80 and text:byte(at) < 0xC0 do at = at - 1 end
    return math.max(0, at - 1)
end

-- The last byte of the character after byte `at`.
local function characterAfter(text, at)
    at = at + 1
    while at < #text and text:byte(at + 1) >= 0x80 and text:byte(at + 1) < 0xC0 do at = at + 1 end
    return at
end

function NoteEditor:init()
    View.init(self)
    self.covers_fullscreen = false
    open_editor = self
    self.text = self.item.note or ""
    -- How many bytes of the text are before the cursor, always whole characters.
    self.cursor = #self.text
    -- The first line shown, and whether the cursor's has to be: until a swipe looks elsewhere.
    self.top, self.follow = 1, true
    self.keyboard = Keyboard.new{
        on_input = function(text) self:replaceBefore(self.cursor, text) end,
        on_backspace = function() self:replaceBefore(characterBefore(self.text, self.cursor), "") end,
        on_enter = function() self:replaceBefore(self.cursor, "\n") end,
    }
    self.keyboard.shift = startsSentence(self.text)
end

-- Puts `text` in place of what's between byte `from` and the cursor.
function NoteEditor:replaceBefore(from, text)
    self.text = self.text:sub(1, from) .. text .. self.text:sub(self.cursor + 1)
    self:moveCursor(from + #text)
end

function NoteEditor:moveCursor(at)
    self.cursor, self.follow = at, true
    self:typed()
end

-- Everything that shows pressed (keys, ⋮, ✕) is on the card or the keyboard, which the editor paints
-- whole: taking a pressed look away needs only the editor drawn, not the page under it.
function NoteEditor:redrawTarget()
    return self
end

function NoteEditor:cardBox()
    return Geom:new{ x = D.px(CARD.x), y = D.px(CARD.y), w = D.px(CARD.w), h = D.px(CARD.h) }
end

-- Only the card changes while typing and moving the cursor, and the keyboard when it turns to capitals
-- or back: the page under them is left alone.
function NoteEditor:typed()
    UIManager:setDirty(self, "fast", self:cardBox())
    local shift = startsSentence(self.text:sub(1, self.cursor))
    if shift ~= self.keyboard.shift then
        self.keyboard.shift = shift
        local top = Keyboard.top()
        local keys = Geom:new{ x = 0, y = top, w = Screen:getWidth(), h = Screen:getHeight() - top }
        UIManager:setDirty(self, "fast", keys)
    end
end

-- Where a paragraph's lines start and end, in bytes, broken at spaces: those at a line's end stay on
-- it, past the edge if need be. A word wider than the card goes on in the next line.
local function wrap(face, text, width)
    local lines, from, to = {}, 1, 0
    local function fits(last) return D.width(face, text:sub(from, last)) <= width end
    local function breakAfter(last)
        table.insert(lines, { from = from, to = last })
        from, to = last + 1, last
    end
    while to < #text do
        local _, spaces = text:find("^ *", to + 1)
        local _, word = text:find("^[^ ]*", spaces + 1)
        if word == spaces or fits(word) then
            to = word
        elseif to >= from then
            breakAfter(spaces)
        else
            to = characterAfter(text, to)
            while to < word and fits(characterAfter(text, to)) do to = characterAfter(text, to) end
            if to < word then breakAfter(to) end
        end
    end
    table.insert(lines, { from = from, to = to })
    return lines
end

-- The note's lines as they fit the card, each paragraph wrapped on its own, and again only once it changes.
function NoteEditor:lines(face, width)
    local lines, wrapped, start = {}, {}, 0
    for paragraph in (self.text .. "\n"):gmatch("(.-)\n") do
        wrapped[paragraph] = wrapped[paragraph] or self.wrapped and self.wrapped[paragraph]
            or wrap(face, paragraph, width)
        for _, line in ipairs(wrapped[paragraph]) do
            table.insert(lines, { from = start + line.from, to = start + line.to })
        end
        start = start + #paragraph + 1
    end
    self.wrapped = wrapped
    return lines
end

function NoteEditor:render(bb, x, y, w, h)
    -- Taps on the page close the card, as they do on the Kindle; taps on the card do nothing.
    self:hit(x, y, w, h, function() self:finish() end)
    local card = self:cardBox()
    self:hit(card.x, card.y, card.w, card.h, function() end)
    local text_top = D.px(DIVIDER.y + DIVIDER.h)
    self:hit(card.x, text_top, card.w, card.y + card.h - text_top, function() self:placeCursor(self.last_tap) end)
    D.rect(bb, card.x, card.y, card.w, card.h, D.WHITE)
    D.border(bb, card.x, card.y, card.w, card.h, D.px(CARD.border))
    D.rect(bb, card.x, card.y, card.w, D.px(CARD.bar))

    D.text(bb, D.px(TITLE.x), D.px(TITLE.baseline), D.nface("bold", TITLE.px), TITLE.text)
    D.rect(bb, D.px(TAB.x), D.px(TAB.y), D.px(TAB.w), D.px(TAB.h))
    D.rect(bb, card.x, D.px(DIVIDER.y), card.w, D.px(DIVIDER.h))
    D.icon(bb, "ellipsis-vertical", D.px(MORE.x), D.px(MORE.y), D.px(MORE.size), D.px(MORE.size))
    self:pressable(D.px(MORE.hit_x), D.px(HEADER.y), D.px(MORE.hit_w), D.px(HEADER.h), function() self:openMenu() end,
        { x = D.px(MORE.x) - D.px(8), y = D.px(MORE.y) - D.px(8), w = D.px(MORE.size + 16), h = D.px(MORE.size + 16) })
    D.icon(bb, "x", D.px(CLOSE.x), D.px(CLOSE.y), D.px(CLOSE.size), D.px(CLOSE.size))
    self:pressable(D.px(CLOSE.hit_x), D.px(HEADER.y), D.px(CLOSE.hit_w), D.px(HEADER.h), function() self:finish() end,
        { x = D.px(CLOSE.x), y = D.px(CLOSE.y), w = D.px(CLOSE.size), h = D.px(CLOSE.size) })

    self:paintText(bb)
    self.keyboard:paint(self, bb, x, w)
    if self.menu_open then self:paintMenu(bb, x, y, w, h) end
end

-- As many lines as the card holds, the cursor's among them.
function NoteEditor:paintText(bb)
    local face = D.nface("regular", TEXT.px)
    local left, pitch = D.px(TEXT.x), D.px(TEXT.pitch)
    local lines = self:lines(face, D.px(TEXT.right) - left)
    local room = math.floor((D.px(TEXT.last_baseline) - D.px(TEXT.baseline)) / pitch) + 1
    local at = 1
    while lines[at + 1] and lines[at + 1].from <= self.cursor + 1 do at = at + 1 end
    if self.follow then self.top = math.max(at - room + 1, math.min(self.top, at)) end
    self.top = math.max(1, math.min(self.top, #lines - room + 1))
    self.shown, self.room = lines, room
    for i = self.top, math.min(#lines, self.top + room - 1) do
        local line, baseline = lines[i], D.px(TEXT.baseline) + (i - self.top) * pitch
        D.text(bb, left, baseline, face, self.text:sub(line.from, line.to))
        if i == at then
            local x = math.min(D.width(face, self.text:sub(line.from, self.cursor)), D.px(TEXT.right) - left)
            D.rect(bb, left + x, baseline - D.px(CURSOR.above), D.px(CURSOR.w), D.px(CURSOR.above + CURSOR.below))
        end
    end
end

-- Puts the cursor between the two characters nearest `pos`.
function NoteEditor:placeCursor(pos)
    local lines = self.shown
    local row = math.floor((pos.y - D.px(TEXT.baseline - CURSOR.above)) / D.px(TEXT.pitch))
    local i = math.min(#lines, self.top + math.max(0, math.min(self.room - 1, row)))
    local line, face = lines[i], D.nface("regular", TEXT.px)
    -- After the last character of a line that goes on in the next is where that one starts.
    local last = line.to
    if lines[i + 1] and lines[i + 1].from == last + 1 then last = characterBefore(self.text, last) end
    local x, at, before = pos.x - D.px(TEXT.x), line.from - 1, 0
    while at < last do
        local next_at = characterAfter(self.text, at)
        local after = D.width(face, self.text:sub(line.from, next_at))
        if x < (before + after) / 2 then break end
        at, before = next_at, after
    end
    self:moveCursor(at)
end

function NoteEditor:onSwipe(direction, ges)
    if self.menu_open or ges.pos.y >= D.px(CARD.y + CARD.h) then return end
    local by = direction == "north" and 1 or direction == "south" and -1
    if not by or #self.shown <= self.room then return end
    self.top, self.follow = self.top + by * (self.room - 1), false
    UIManager:setDirty(self, "ui", self:cardBox())
    return true
end

function NoteEditor:openMenu()
    self.menu_open = true
    UIManager:setDirty(self, "ui", self:cardBox())
end

-- The menu over the card; a tap anywhere else puts it away.
function NoteEditor:paintMenu(bb, x, y, w, h)
    self:hit(x, y, w, h, function()
        self.menu_open = false
        UIManager:setDirty(self, "ui", self:cardBox())
    end)
    local mx, my, mw = D.px(MENU.x), D.px(MENU.y), D.px(MENU.w)
    D.rect(bb, mx, my, mw, D.px(MENU.h), D.WHITE)
    D.border(bb, mx, my, mw, D.px(MENU.h), D.px(MENU.border))
    local border = D.px(MENU.border)
    D.rect(bb, mx + border, D.px(MENU.rule.y), mw - 2 * border, D.px(MENU.rule.h), D.gray(MENU.rule.gray))
    local face = D.nface("regular", MENU.px)
    local actions = { { "All notes", function() self:allNotes() end }, { "Delete", function() self:delete() end } }
    for i, action in ipairs(actions) do
        local item = MENU.items[i]
        D.text(bb, D.px(MENU.text_x), D.px(item.baseline), face, action[1])
        self:pressable(mx + border, D.px(item.top), mw - 2 * border, D.px(item.h), action[2])
    end
end

function NoteEditor:onCloseWidget()
    if open_editor == self then open_editor = nil end
end

function NoteEditor:written()
    return trimmed(self.text) ~= "" and self.text or nil
end

-- The note goes, and a highlight made only for it; `message` offers to put them back.
function NoteEditor:remove(message)
    if self.created then
        Annotations.remove(self.ui, self.item, self.item.note and message)
    else
        Annotations.removeNote(self.ui, self.item, message)
    end
end

function NoteEditor:keep(message)
    local note = self:written()
    if note then return Annotations.setNote(self.ui, self.item, note) end
    self:remove(message)
end

-- Closes the card, keeping what's written.
function NoteEditor:finish()
    self:close("ui")
    self:keep("Note removed")
end

-- The book is closing with the card open (Restart or Exit KOReader, another book): what's written is
-- kept, as ✕ would. KOReader drops the windows still open when it quits, without a word to them.
function NoteEditor.keepOpen()
    local editor = open_editor
    if not editor then return end
    open_editor = nil
    editor:stopRepeat()
    UIManager:close(editor)
    editor:keep()
end

-- What's written so far, stored with the card still open. One emptied meanwhile stays as it was.
function NoteEditor.storeOpen()
    local note = open_editor and open_editor:written()
    if note then Annotations.setNote(open_editor.ui, open_editor.item, note) end
end

-- A fault closes the card, and what's written is kept.
function NoteEditor:closeAfterFault()
    NoteEditor.keepOpen()
end

function NoteEditor:delete()
    self:close("ui")
    -- What was on the card is what Undo puts back.
    local note = self:written()
    if note then Annotations.setNote(self.ui, self.item, note) end
    self:remove("Note removed")
end

function NoteEditor:allNotes()
    self:finish()
    require("lexeme/notebook").show(self.ui, "note")
end

-- The note of the annotation at `index`; `created`: the highlight was made for it.
function NoteEditor.show(ui, index, created, on_close)
    local item = ui.annotation.annotations[index]
    if not item then return end
    UIManager:show(NoteEditor:new{ ui = ui, item = item, created = created, on_close = on_close }, "ui")
end

return NoteEditor
