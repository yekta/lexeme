-- Removing highlights, notes and bookmarks and putting them back: run with `lua spec/undo_spec.lua`
-- from apps/koreader.
package.path = "spec/?.lua;" .. package.path
local S = require("stand_in")

package.loaded["device"] = {
    screen = { getWidth = function() return 1236 end, getHeight = function() return 1648 end },
}
package.loaded["ui/geometry"] = S.class()
package.loaded["ui/gesturerange"] = S.class()
package.loaded["ui/event"] = { new = function(_, name, ...) return { handler = "on" .. name, args = { ... } } end }
package.loaded["ui/time"] = { now = function() return 0 end, s = function(n) return n end,
    ms = function(n) return n end, to_s = function(n) return n end }
package.loaded["lexeme/refresh"] = { afterPanels = function() return false end }
package.loaded["lexeme/draw"] = setmetatable({
    s = function(n) return n end, px = function(n) return n end, nface = function() return {} end,
    wrap = function(_, text) return { text } end,
    width = function(_, text) return #text * 10 end,
}, { __index = function() return function() end end })
package.loaded["lexeme/translation"] = {}
local InputContainer = package.loaded["ui/widget/container/inputcontainer"]
function InputContainer:handleEvent(event)
    local ges = event.args[1]
    if event.handler == "onGesture" and self.onLexemeTap and self:isInside(ges.pos) then
        return self:onLexemeTap(nil, ges)
    end
end
local stack, timers = {}, {}
local UIManager = { _window_stack = stack }
function UIManager.show(_, widget) table.insert(stack, { widget = widget }) end
function UIManager.close(_, widget)
    for i = #stack, 1, -1 do
        if stack[i].widget == widget then
            table.remove(stack, i)
            if widget.onCloseWidget then widget:onCloseWidget() end
        end
    end
end
function UIManager.setDirty() end
function UIManager.forceRePaint() end
function UIManager.scheduleIn(_, _, f) timers[f] = true end
function UIManager.unschedule(_, f) timers[f] = nil end
package.loaded["ui/uimanager"] = UIManager

local Annotations = require("lexeme/annotations")
local NoteEditor = require("lexeme/note_editor")
local Selection = require("lexeme/selection")

-- KOReader with a book: `at` is an annotation's place in it, nil when the place is gone.
local pdf, dogear, events
local function book(items)
    pdf, dogear, events = {}, nil, {}
    local list = items
    local ui = { document = {}, annotation = { annotations = list }, view = { footer = {} } }
    function ui.view.footer.maybeUpdateFooter() end
    function ui.annotation.addItem(_, item)
        local index = #list + 1
        for i, other in ipairs(list) do
            if item.at and other.at and item.at < other.at then index = i break end
        end
        table.insert(list, index, item)
        return index
    end
    ui.highlight = { clear = function() end }
    function ui.highlight.writePdfAnnotation(_, action, item, note)
        table.insert(pdf, action .. " " .. item.text .. (note and " " .. note or ""))
    end
    ui.bookmark = {}
    function ui.bookmark.getBookmarkType(item)
        return item.drawer and (item.note and "note" or "highlight") or "bookmark"
    end
    function ui.bookmark:removeItem(item, index)
        if item.drawer then ui.highlight:writePdfAnnotation("delete", item) end
        table.remove(list, index)
        if item.drawer then
            local change = { item, index_modified = -index }
            change[item.note and "nb_notes_added" or "nb_highlights_added"] = -1
            ui:handleEvent({ handler = "onAnnotationsModified", args = { change } })
        end
    end
    function ui.bookmark.isPageBookmarked(_, page)
        for _, item in ipairs(list) do if not item.drawer and item.page == page then return true end end
        return false
    end
    function ui.bookmark.getCurrentPageNumber() return "here" end
    function ui.bookmark.setDogearVisibility(_, page) dogear = page end
    function ui.handleEvent(_, event)
        local change = event.args[1]
        table.insert(events, change)
        if not change.index_modified then change[1].datetime_updated = "now" end
    end
    return ui, list
end
local function highlight(at, text, note)
    return { at = at, page = at, pos0 = "from " .. text, pos1 = "to " .. text, text = text, note = note, color = "gray",
        drawer = "lighten", datetime = "then", datetime_updated = note and "later" }
end
local function bookmark(at) return { at = at, page = at, text = "in One", datetime = "then" } end
local function texts(list)
    local names = {}
    for _, item in ipairs(list) do table.insert(names, item.text) end
    return table.concat(names, " ")
end
local function same(a, b)
    for k, v in pairs(a) do if b[k] ~= v then return false end end
    for k, v in pairs(b) do if a[k] ~= v then return false end end
    return true
end
local function copy(item)
    local c = {}
    for k, v in pairs(item) do c[k] = v end
    return c
end
local function toast()
    local top = stack[#stack]
    return top and top.widget.toast and top.widget
end
-- A tap `from_right` of the message's right edge; whether the page under it would get it too.
local function tapToast(from_right, kind)
    local r = toast().dimen
    toast():paintTo({})
    local event = { handler = "onGesture", args = { { ges = kind or "tap",
        pos = { x = r.x + r.w - from_right, y = r.y + 10 } } } }
    toast():handleEvent(event)
    return event.handler == "onGesture"
end
local function counts()
    local notes, highlights = 0, 0
    for _, change in ipairs(events) do
        notes, highlights = notes + (change.nb_notes_added or 0), highlights + (change.nb_highlights_added or 0)
    end
    return notes .. " " .. highlights
end

-- A highlight with a note.
local ui, list = book{ highlight(1, "one"), highlight(2, "two", "a note"), highlight(3, "three") }
local item = list[2]
local was = copy(item)
Annotations.remove(ui, item, "Removed")
S.check("a highlight is removed", "one three", texts(list))
S.check("the message says so", "Removed", toast().text)
S.check("a tap beside Undo doesn't reach the page", false, tapToast(toast().dimen.w - 5))
S.check("and does nothing", "one three", texts(list))
S.check("a selection that ends on it is the page's", true, tapToast(toast().dimen.w - 5, "hold_release"))
S.check("a tap on Undo doesn't either", false, tapToast(5))
S.check("it's back in its place", "one two three", texts(list))
S.check("as it was", true, list[2] == item and same(was, item))
S.check("the message is gone", false, toast() or false)
S.check("and its timer", nil, next(timers))
S.check("KOReader's counts are what they were", "0 0", counts())
S.check("a PDF has it again", "delete two|save two|content two a note", table.concat(pdf, "|"))
S.check("and it's told where", 2, events[#events].index_modified)

-- One whose place in the book is gone.
ui, list = book{ highlight(1, "one"), highlight(nil, "lost"), highlight(3, "three") }
Annotations.remove(ui, list[2], "Removed")
tapToast(5)
S.check("one whose place is gone goes back between the same two", "one lost three", texts(list))

-- A bookmark.
ui, list = book{ bookmark(1), highlight(2, "two") }
Annotations.remove(ui, list[1], "Removed")
S.check("a bookmark is removed", "two", texts(list))
S.check("and KOReader told, so the highlights after it move", -1, events[1].index_modified)
tapToast(5)
S.check("it's back", "in One two", texts(list))
S.check("the page's corner is looked at again", "here", dogear)
Annotations.remove(ui, list[1], "Removed")
table.insert(list, 1, bookmark(1))
tapToast(5)
S.check("a page bookmarked again meanwhile has one bookmark", "in One two", texts(list))

-- Only a note.
ui, list = book{ highlight(1, "one", "a note"), highlight(2, "two") }
was = copy(list[1])
Annotations.removeNote(ui, list[1], "Note removed")
S.check("the note is removed, the highlight stays", true, list[1].note == nil and #list == 2)
tapToast(5)
S.check("the note is back, with the date it had", true, same(was, list[1]))
S.check("no other highlight is taken to have moved", true, events[#events].index_modified > #list)
S.check("the counts are what they were", "0 0", counts())

-- One message at a time, and none once the book closes.
Annotations.remove(ui, list[1], "First")
Annotations.remove(ui, list[1], "Second")
S.check("the next message takes the place of the one before", true, #stack == 1 and toast().text == "Second")
Annotations.forgetUndo()
S.check("it goes when the book closes", 0, #stack)
Annotations.forgetUndo()

-- From the page.
ui, list = book{ highlight(1, "one"), highlight(2, "two") }
ui.highlight.selected_text = { text = "two", pos0 = "from two", pos1 = "to two" }
local function toolbar(index)
    return setmetatable({ ui = ui, highlight_index = index, close = function() end }, { __index = Selection })
end
toolbar(2):highlight()
S.check("a tapped highlight is removed", "one", texts(list))
tapToast(5)
S.check("and comes back", "one two", texts(list))
toolbar(1):highlight()
S.check("one an Undo moved on is still the one tapped", "one", texts(list))
Annotations.forgetUndo()

-- The note card.
local function card(at, created)
    NoteEditor.show(ui, at, created)
    return stack[#stack].widget
end
ui, list = book{ highlight(1, "one", "a note") }
local editor = card(1)
editor.keyboard.on_input("s")
editor:delete()
S.check("Delete on the card takes the note off", nil, list[1].note)
tapToast(5)
S.check("Undo brings what was on the card", "a notes", list[1].note)
ui, list = book{ highlight(1, "one", "a") }
was = copy(list[1])
editor = card(1)
editor.keyboard.on_backspace()
editor:finish()
S.check("a note emptied goes", nil, list[1].note)
tapToast(5)
S.check("Undo brings it back as it was", true, same(was, list[1]))
ui, list = book{ highlight(1, "one") }
card(1, true):finish()
S.check("a highlight made for a note never written goes", 0, #list)
S.check("without a word", false, toast() or false)
ui, list = book{ highlight(1, "one") }
editor = card(1, true)
editor.keyboard.on_input("Idea")
editor:delete()
S.check("one with a note deleted goes too", 0, #list)
tapToast(5)
S.check("and comes back with it", "Idea", list[1] and list[1].note)

-- Going to sleep, and closing the book, with the card open.
ui, list = book{ highlight(1, "one") }
editor = card(1, true)
NoteEditor.storeOpen()
S.check("sleep keeps a highlight whose note isn't begun", true, #list == 1 and #events == 0)
editor.keyboard.on_input("Half")
NoteEditor.storeOpen()
S.check("sleep stores the note so far", "Half", list[1].note)
S.check("the card stays open", editor, stack[#stack].widget)
NoteEditor.storeOpen()
S.check("the next sleep has nothing to store", 1, #events)
for _ = 1, 4 do editor.keyboard.on_backspace() end
NoteEditor.storeOpen()
S.check("an emptied one stays as it was", "Half", list[1].note)
NoteEditor.keepOpen()
S.check("until the card closes", 0, #list)
S.check("with the book, without a message", 0, #stack)
NoteEditor.storeOpen()

S.done()
