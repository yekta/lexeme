--[[
Marking a book read or unread, from the Library or the end of the open book. The status and the day
it was marked go into the book's settings, where KOReader keeps them, and Home's count of finished
books is made afresh.
]]
local BookList = require("ui/widget/booklist")
local DocSettings = require("docsettings")

local Books = require("lexeme/books")

local ReadMark = {}

-- The books marked unread, by path, as { title, authors }: none of them counts as finished, though
-- it was read to its last page or Amazon's history finished it.
local UNREAD = "lexeme_marked_unread"
-- The status a book marked read had, to go back to.
local STATUS_BEFORE = "lexeme_status_before_read"

function ReadMark.unread()
    return G_reader_settings:readSetting(UNREAD) or {}
end

local function setUnread(path, book)
    local unread = ReadMark.unread()
    unread[path] = book and { title = book.title, authors = book.authors } or nil
    if next(unread) then
        G_reader_settings:saveSetting(UNREAD, unread)
    else
        G_reader_settings:delSetting(UNREAD)
    end
end

-- Forgets what was marked of a book that's gone.
function ReadMark.forget(path)
    if ReadMark.unread()[path] then setUnread(path, nil) end
    require("lexeme/streak").forget()
end

-- Marks `book` (as the library describes it) read or unread. `open_settings` are its settings when
-- it's open in the reader, which writes them as it closes.
function ReadMark.set(book, read, open_settings)
    local path = book.path
    local settings = open_settings or DocSettings:open(path)
    local summary = settings:readSetting("summary") or {}
    if read then
        if summary.status ~= "complete" then settings:saveSetting(STATUS_BEFORE, summary.status) end
        summary.status = "complete"
    else
        summary.status = settings:readSetting(STATUS_BEFORE) or "reading"
        settings:delSetting(STATUS_BEFORE)
    end
    -- The day it was marked, as KOReader writes it.
    summary.modified = os.date("%Y-%m-%d")
    settings:saveSetting("summary", summary)
    if open_settings then
        BookList.setBookInfoCacheProperty(path, "status", summary.status)
    else
        settings:flush()
        BookList.resetBookInfoCache(path)
    end
    setUnread(path, not read and book or nil)
    Books.describeAgain(path)
    require("lexeme/streak").forget()
end

return ReadMark
