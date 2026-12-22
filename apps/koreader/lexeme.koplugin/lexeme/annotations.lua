-- Removing highlights, notes and bookmarks, and putting back just what was removed.
local Event = require("ui/event")
local UIManager = require("ui/uimanager")

local Annotations = {}

local UNDO_SECONDS = 6
-- Closes the message with Undo, while one is up.
local withdraw

local function offerUndo(message, undo)
    Annotations.forgetUndo()
    withdraw = require("lexeme/toast").offer(message, "Undo", undo, UNDO_SECONDS)
end

-- When the book closes there's nothing left to put anything back into.
function Annotations.forgetUndo()
    if withdraw then withdraw() end
    withdraw = nil
end

-- Where `item` is now: an Undo moves the ones after it.
function Annotations.indexOf(ui, item)
    for i, other in ipairs(ui.annotation.annotations) do
        if other == item then return i end
    end
end

-- Sets the note (nil: none) as KOReader's own note dialog does, and tells KOReader and Lexeme about it.
-- `restored`: { updated = when it was last changed }, for a note put back, whose date isn't today's.
function Annotations.setNote(ui, item, note, restored)
    if item.note == note or not Annotations.indexOf(ui, item) then return end
    local type_before = ui.bookmark.getBookmarkType(item)
    ui.highlight:writePdfAnnotation("content", item, note or "")
    item.note = note
    local type_after = ui.bookmark.getBookmarkType(item)
    local change = { item }
    if type_before ~= type_after then
        local added = type_after == "note" and 1 or -1
        change.nb_notes_added, change.nb_highlights_added = added, -added
    end
    if restored then
        item.datetime_updated = restored.updated
        -- KOReader dates a change that has no index, and moves the highlights from the index on: none here.
        change.index_modified = #ui.annotation.annotations + 1
    end
    ui:handleEvent(Event:new("AnnotationsModified", change))
end

-- Takes the note off a highlight; `message` offers to put it back.
function Annotations.removeNote(ui, item, message)
    local note, updated = item.note, item.datetime_updated
    if not note then return end
    Annotations.setNote(ui, item, nil)
    if not message then return end
    offerUndo(message, function()
        if item.note then return end
        Annotations.setNote(ui, item, note, { updated = updated })
        UIManager:setDirty("all", "ui")
    end)
end

-- KOReader sorts it in by its place in the book. One whose place is gone can't be sorted: it goes back
-- between the two it was between, if they're still side by side.
local function putBack(ui, item, before, after)
    local list = ui.annotation.annotations
    local at = before and Annotations.indexOf(ui, before) or 0
    local between = (at > 0 or not before) and list[at + 1] == after
    local index = ui.annotation:addItem(item)
    if between and index ~= at + 1 then
        table.remove(list, index)
        index = at + 1
        table.insert(list, index, item)
    end
    ui.highlight:writePdfAnnotation("save", item)
    if item.note then ui.highlight:writePdfAnnotation("content", item, item.note) end
    local change = { item, index_modified = index }
    if item.drawer then change[item.note and "nb_notes_added" or "nb_highlights_added"] = 1 end
    ui:handleEvent(Event:new("AnnotationsModified", change))
    if not item.drawer then ui.bookmark:setDogearVisibility(ui.bookmark:getCurrentPageNumber()) end
    ui.view.footer:maybeUpdateFooter()
    UIManager:setDirty("all", "ui")
end

function Annotations.removedMessage(item)
    if not item.drawer then return "Bookmark removed" end
    return item.note and "Highlight and note removed" or "Highlight removed"
end

-- Removes a highlight, with its note, or a bookmark; `message` offers to put it back.
function Annotations.remove(ui, item, message)
    local index = Annotations.indexOf(ui, item)
    if not index then return end
    local list = ui.annotation.annotations
    local before, after = list[index - 1], list[index + 1]
    ui.bookmark:removeItem(item, index)
    -- KOReader says nothing of a bookmark removed this way: the highlights after it on the page would
    -- be taken for the ones next to them when tapped, and it would be saved only later.
    if not item.drawer then
        ui:handleEvent(Event:new("AnnotationsModified", { item, index_modified = -index }))
    end
    if not message then return end
    offerUndo(message, function()
        if Annotations.indexOf(ui, item) then return end
        -- The page bookmarked again since.
        if not item.drawer and ui.bookmark:isPageBookmarked(item.page) then return end
        putBack(ui, item, before, after)
    end)
end

return Annotations
