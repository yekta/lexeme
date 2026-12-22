--[[
Writing a note, as the Kindle's reader does: a card over the top of the page with the note under
"Text note", ⋮ (All notes, Delete) and ✕, and the keyboard at the bottom, the page in view between
them. There's no Save: closing the card keeps what's written. A note left empty is no note, and a
highlight made only to hold the new note goes with it.
Measured off the Kindle's own (amazon-reference/note-editor.png), in a Paperwhite 5's pixels.
]]
local Event = require("ui/event")
local Geom = require("ui/geometry")
local Screen = require("device").screen
local UIManager = require("ui/uimanager")

local D = require("lexeme/draw")
local Keyboard = require("lexeme/keyboard")
local View = require("lexeme/view")

local NoteEditor = View:extend{
    ui = nil,
    -- The highlight's place in ui.annotation.annotations.
    index = nil,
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
-- the baseline to 12 below, 11 px after the text.
local TEXT = { x = 145, right = 1089, baseline = 221, px = 43, pitch = 57, last_baseline = 700 }
local CURSOR = { w = 3, above = 40, below = 13, gap = 11 }
-- ⋮'s menu: 32 px items 61 px in from its left, a 4 px grey rule between them.
-- The card on screen, if any: closing the book keeps what's in it (NoteEditor.keepOpen).
local open_editor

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

function NoteEditor:init()
    View.init(self)
    self.covers_fullscreen = false
    open_editor = self
    local annotation = self.ui.annotation.annotations[self.index]
    self.text = annotation and annotation.note or ""
    self.keyboard = Keyboard.new{
        on_input = function(text)
            self.text = self.text .. text
            self:typed()
        end,
        on_backspace = function()
            self.text = self.text:gsub("[%z\1-\127\194-\244][\128-\191]*$", "")
            self:typed()
        end,
        on_enter = function()
            self.text = self.text .. "\n"
            self:typed()
        end,
    }
    self.keyboard.shift = startsSentence(self.text)
end

-- Everything that shows pressed (keys, ⋮, ✕) is on the card or the keyboard, which the editor paints
-- whole: taking a pressed look away needs only the editor drawn, not the page under it.
function NoteEditor:redrawTarget()
    return self
end

function NoteEditor:cardBox()
    return Geom:new{ x = D.px(CARD.x), y = D.px(CARD.y), w = D.px(CARD.w), h = D.px(CARD.h) }
end

-- Only the card changes while typing, and the keyboard when it turns to capitals or back: the page
-- under them is left alone.
function NoteEditor:typed()
    UIManager:setDirty(self, "fast", self:cardBox())
    local shift = startsSentence(self.text)
    if shift ~= self.keyboard.shift then
        self.keyboard.shift = shift
        local top = Keyboard.top()
        local keys = Geom:new{ x = 0, y = top, w = Screen:getWidth(), h = Screen:getHeight() - top }
        UIManager:setDirty(self, "fast", keys)
    end
end

-- The note's lines as they fit the card, each paragraph wrapped on its own.
function NoteEditor:lines(face, width)
    local lines = {}
    for paragraph in (self.text .. "\n"):gmatch("(.-)\n") do
        local wrapped = D.wrap(face, paragraph, width, 1000)
        if #wrapped == 0 then wrapped = { "" } end
        for _, line in ipairs(wrapped) do table.insert(lines, line) end
    end
    return lines
end

function NoteEditor:render(bb, x, y, w, h)
    -- Taps on the page close the card, as they do on the Kindle; taps on the card do nothing.
    self:hit(x, y, w, h, function() self:finish() end)
    local card = self:cardBox()
    self:hit(card.x, card.y, card.w, card.h, function() end)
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

-- The note from its first line, or its last lines when it runs past the card, with the cursor at its end.
function NoteEditor:paintText(bb)
    local face = D.nface("regular", TEXT.px)
    local left, pitch = D.px(TEXT.x), D.px(TEXT.pitch)
    local lines = self:lines(face, D.px(TEXT.right) - left)
    local room = math.floor((D.px(TEXT.last_baseline) - D.px(TEXT.baseline)) / pitch) + 1
    local first = math.max(1, #lines - room + 1)
    local baseline = D.px(TEXT.baseline)
    for i = first, #lines do
        D.text(bb, left, baseline, face, lines[i])
        if i < #lines then baseline = baseline + pitch end
    end
    -- Spaces typed after the last word move the cursor on, though wrapping drops them.
    local last = lines[#lines]
    local after = last == "" and 0 or D.width(face, last) + D.px(CURSOR.gap)
    local spaces = #(self.text:match(" *$"))
    if spaces > 0 then after = after + spaces * D.width(face, " ") end
    after = math.min(after, D.px(TEXT.right) - left)
    D.rect(bb, left + after, baseline - D.px(CURSOR.above), D.px(CURSOR.w), D.px(CURSOR.above + CURSOR.below))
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

-- Sets the note (nil: none) as KOReader's own note dialog does, and tells KOReader and Lexeme about it.
local function setNote(ui, index, note)
    local annotation = ui.annotation.annotations[index]
    if not annotation or annotation.note == note then return end
    local type_before = ui.bookmark.getBookmarkType(annotation)
    ui.highlight:writePdfAnnotation("content", annotation, note or "")
    annotation.note = note
    local type_after = ui.bookmark.getBookmarkType(annotation)
    local change = { annotation }
    if type_before ~= type_after then
        local added = type_after == "note" and 1 or -1
        change.nb_notes_added, change.nb_highlights_added = added, -added
    end
    ui:handleEvent(Event:new("AnnotationsModified", change))
end

function NoteEditor:keep(note)
    if not note and self.created then
        self.ui.bookmark:removeItemByIndex(self.index)
    else
        setNote(self.ui, self.index, note)
    end
end

function NoteEditor:onCloseWidget()
    if open_editor == self then open_editor = nil end
end

function NoteEditor:written()
    return trimmed(self.text) ~= "" and self.text or nil
end

-- Closes the card, keeping what's written.
function NoteEditor:finish()
    self:close("ui")
    self:keep(self:written())
end

-- The book is closing with the card open (Restart or Exit KOReader, another book): what's written is
-- kept, as ✕ would. KOReader drops the windows still open when it quits, without a word to them.
function NoteEditor.keepOpen()
    local editor = open_editor
    if not editor then return end
    open_editor = nil
    editor:stopRepeat()
    UIManager:close(editor)
    editor:keep(editor:written())
end

-- A fault closes the card, and what's written is kept.
function NoteEditor:closeAfterFault()
    NoteEditor.keepOpen()
end

function NoteEditor:delete()
    self:close("ui")
    self:keep(nil)
end

function NoteEditor:allNotes()
    self:finish()
    require("lexeme/notebook").show(self.ui, "note")
end

-- `created`: the highlight at `index` was made for this note.
function NoteEditor.show(ui, index, created, on_close)
    UIManager:show(NoteEditor:new{ ui = ui, index = index, created = created, on_close = on_close }, "ui")
end

return NoteEditor
