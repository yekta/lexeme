-- The books read before the one open, to switch to from the reader's ⋮ menu without going Home.
local ReadHistory = require("readhistory")
local Screen = require("device").screen
local lfs = require("libs/libkoreader-lfs")

local D = require("lexeme/draw")

local Recent = {}

Recent.LIMIT = 5
local TITLE_W = 820 -- the widest a title is shown, in the Kindle's pixels

-- Up to `limit` books from the reading history, newest first, leaving out `current` and any that
-- are gone.
function Recent.paths(current, limit)
    limit = limit or Recent.LIMIT
    local paths = {}
    for _, entry in ipairs(ReadHistory.hist) do
        if #paths >= limit then break end
        local file = entry.file
        if file and file ~= current and not entry.dim and lfs.attributes(file, "mode") == "file" then
            table.insert(paths, file)
        end
    end
    return paths
end

-- The menu's rows: each book's title, cut to fit, opening it in place of the one open.
function Recent.items(ui)
    local Books = require("lexeme/books")
    local face = D.face("regular", 36)
    local items = {}
    for _, path in ipairs(Recent.paths(ui.document.file)) do
        local title = Books.forPath(path).title
        table.insert(items, {
            text = D.fit(face, title, D.px(TITLE_W)),
            callback = function() Recent.open(ui, path) end,
        })
    end
    return items
end

-- Opens the book as Home does (its cache read ahead, the loading screen for a slow one); the
-- reader showing a new book closes the one open, which saves its place.
function Recent.open(ui, path)
    if ui.lexeme and ui.lexeme.openBook then
        ui.lexeme:openBook(path)
    else
        ui:switchDocument(path, true)
    end
end

-- Shows the list where the ⋮ menu was.
function Recent.show(ui)
    local items = Recent.items(ui)
    if #items == 0 then return end
    local Menu = require("lexeme/menu")
    Menu:new{ items = items, right = Screen:getWidth() - D.px(37), top = D.px(223) }:show()
end

return Recent
