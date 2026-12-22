-- The cursor in the note card: run with `lua spec/note_cursor_spec.lua` from apps/koreader.
package.path = "spec/?.lua;" .. package.path
local S = require("stand_in")

package.loaded["device"] = {
    screen = { getWidth = function() return 1236 end, getHeight = function() return 1648 end },
}
package.loaded["ui/geometry"] = S.class()
package.loaded["ui/gesturerange"] = S.class()
package.loaded["ui/uimanager"] = { setDirty = function() end }
-- Every character 20 px wide: 47 to a line.
local drawn, cursor, measured = {}, nil, 0
package.loaded["lexeme/draw"] = setmetatable({
    s = function(n) return n end, px = function(n) return n end, nface = function() return {} end,
    width = function(_, text)
        measured = measured + 1
        return 20 * #text:gsub("[\128-\191]", "")
    end,
    text = function(_, x, y, _, text) if x == 145 then table.insert(drawn, { y = y, text = text }) end end,
    rect = function(_, x, y, w, h) if w == 3 then cursor = { x = x, y = y, h = h } end end,
}, { __index = function() return function() end end })
package.loaded["lexeme/keyboard"] = { new = function(o) o.paint = function() end return o end,
    top = function() return 1080 end }
local NoteEditor = require("lexeme/note_editor")

local card
local function paint()
    drawn, cursor = {}, nil
    card:paintTo({})
end
local function open(text)
    card = NoteEditor:new{ ui = {}, item = { note = text } }
    paint()
end
local function shown()
    local lines = {}
    for _, line in ipairs(drawn) do table.insert(lines, line.text) end
    return table.concat(lines, "|")
end
-- A tap `column` characters into the row'th line shown, a little right of where that character starts.
local function tap(row, column)
    local pos = { x = 145 + 20 * column + 4, y = 221 + 57 * (row - 1) - 10 }
    local target = card:findHit(pos)
    card.last_tap = pos
    target.tap()
    paint()
end
local function typed(text)
    for char in text:gmatch("[%z\1-\127\194-\244][\128-\191]*") do card.keyboard.on_input(char) end
    paint()
end
local function erase(times)
    for _ = 1, times or 1 do card.keyboard.on_backspace() end
    paint()
end
-- Where the cursor is drawn: the line shown and the characters before it.
local function at() return ((cursor.y + 40 - 221) / 57 + 1) .. ":" .. (cursor.x - 145) / 20 end

-- At the end, as before.
open("")
S.check("an empty note has the cursor at its start", "1.0:0.0", at())
typed("One two ")
S.check("typing goes on at the end", "One two ", card.text)
S.check("spaces move the cursor too", "1.0:8.0", at())

-- In the middle.
tap(1, 3)
S.check("a tap puts the cursor there", "1.0:3.0", at())
typed("ly")
S.check("typing goes in there", "Onely two ", card.text)
erase(3)
S.check("deleting takes what's before it", "On two ", card.text)
S.check("and the cursor stays there", "1.0:2.0", at())
card.keyboard.on_enter()
paint()
S.check("so does a new line", "On\n two ", card.text)
S.check("with the cursor on it", "2.0:0.0", at())
erase()
S.check("and deleting joins them", "On two ", card.text)
tap(1, 40)
S.check("a tap past a line's end goes to its end", "1.0:7.0", at())
tap(5, 1)
S.check("and one under the note to its last line", "1.0:1.0", at())
tap(1, 0)
erase(2)
S.check("nothing is deleted at the start", "On two ", card.text)
S.check("capitals come at the start", true, card.keyboard.shift)
tap(1, 2)
S.check("but not in a sentence", false, card.keyboard.shift)

-- Letters of more than one byte.
open("şöyle → 日本")
tap(1, 2)
erase()
S.check("a letter of two bytes goes whole", "şyle → 日本", card.text)
typed("ö")
S.check("and is typed in between", "şöyle → 日本", card.text)
tap(1, 7)
erase()
S.check("so does a sign of three", "şöyle  日本", card.text)
local whole = true
for column = 0, 12 do
    tap(1, column)
    local byte = card.text:byte(card.cursor + 1)
    whole = whole and not (byte and byte >= 0x80 and byte < 0xC0)
end
S.check("a tap never lands inside a letter", true, whole)

-- Lines.
local words = ("abcd "):rep(12)
open(words .. "end")
S.check("lines break at spaces", ("abcd "):rep(9) .. "|" .. ("abcd "):rep(3) .. "end", shown())
tap(1, 46)
S.check("past the end of a line that goes on, the cursor stays on it", "1.0:44.0", at())
typed("x")
S.check("and types there", ("abcd "):rep(8) .. "abcdx " .. ("abcd "):rep(3) .. "end", card.text)
tap(2, 0)
S.check("the start of the next is on the next", "2.0:0.0", at())
open(("a"):rep(100))
S.check("a word wider than the card goes on in the next line",
    ("a"):rep(47) .. "|" .. ("a"):rep(47) .. "|" .. ("a"):rep(6), shown())
open("  two  spaces\n\n\nand lines ")
S.check("spaces and empty lines are kept", "  two  spaces|||and lines ", shown())
local all = true
local texts = { "", " ", "\n", "a\n", "a b", words, words .. "\n" .. words, ("ş"):rep(120) .. " b", (" "):rep(99) }
for _, text in ipairs(texts) do
    open(text)
    local parts, last = {}, 0
    for _, line in ipairs(card.shown) do
        table.insert(parts, text:sub(last + 1, line.from - 1) .. text:sub(line.from, line.to))
        last = line.to
    end
    all = all and table.concat(parts) == text and last == #text
end
S.check("no character is left out of the lines", true, all)

-- Longer than the card, which shows nine lines.
local long = {}
for i = 1, 30 do long[i] = "line " .. i end
open(table.concat(long, "\n"))
S.check("a long note opens at its end", "line 22", drawn[1].text)
S.check("nine lines of it", 9, #drawn)
card:onSwipe("south", { pos = { x = 600, y = 400 } })
paint()
S.check("a swipe down shows what's before, a line of it still there", "line 14", drawn[1].text)
S.check("without the cursor", nil, cursor)
tap(2, 4)
typed("!")
S.check("a tap and typing go where they're shown", "line! 15", drawn[2].text)
S.check("nothing moves", "line 14", drawn[1].text)
for _ = 1, 9 do card:onSwipe("south", { pos = { x = 600, y = 400 } }) paint() end
S.check("it stops at the start", "line 1", drawn[1].text)
typed("?")
S.check("typing shows the cursor again", "line!? 15", drawn[1 + 8].text)
for _ = 1, 9 do card:onSwipe("north", { pos = { x = 600, y = 400 } }) paint() end
S.check("and at the end", "line 30", drawn[9].text)

-- Typing measures the paragraph it's in, not the whole note.
open(("abcd "):rep(200) .. "\nb")
measured = 0
typed("c")
S.check("the paragraphs not typed in aren't measured again", true, measured < 10)

S.done()
