-- Marking books read and unread, and what Home counts of it: run with
-- `lua spec/finished_books_spec.lua` from apps/koreader.
package.path = "spec/?.lua;" .. package.path
local Kindle = require("standin")
local check, settings = Kindle.check, Kindle.settings

-- Books finished in the imported Amazon history, and the days read on this Kindle.
local imported, account_goal = {}, nil
Kindle.stub("lexeme/amazon_history", { books = function() return imported end })
Kindle.stub("luasettings", { open = function()
    return { readSetting = function() return account_goal and { daily_minutes = account_goal } end }
end })
Kindle.stub("lexeme/api", { token = function() return settings.lexeme_token end })
-- KOReader's statistics: the books it knows, as { title, authors, seconds read }.
local statistics = {}
local function column(f)
    local values = {}
    for i, book in ipairs(statistics) do values[i] = f(i, book) end
    return values
end
Kindle.stub("lua-ljsqlite3/init", { open = function()
    return { close = function() end, exec = function(_, sql)
        if sql:find("lexeme_amazon", 1, true) then error("no such table") end
        if sql:find("^SELECT id, title, authors") then
            return { column(function(i) return i end), column(function(_, b) return b[1] end),
                column(function(_, b) return b[2] end) }
        elseif sql:find("^SELECT id_book, total") then
            return { column(function(i) return i end), column(function(_, b) return b[3] end) }
        elseif sql:find("FROM book;", 1, true) then
            return { { #statistics }, { #statistics } }
        elseif sql:find("^SELECT date") then
            return nil
        end
        return { { 0 }, { 0 }, { 0 }, { 0 } }
    end }
end })
-- reading.lua only has to load.
for _, name in ipairs({ "locations", "headwords" }) do Kindle.stub("lexeme/" .. name, {}) end
Kindle.stub("ffi/sha2", { md5 = function() return function() return ("0"):rep(32) end end })

local Books = require("lexeme/books")
local BookList = require("ui/widget/booklist")
local ReadMark = require("lexeme/read_mark")
local Reading = require("lexeme/reading")
local Streak = require("lexeme/streak")

local TODAY, YEAR = os.date("%Y-%m-%d"), os.date("%Y")
local LONG_AGO = os.time{ year = 2020, month = 3, day = 1, hour = 12 }

local function listed(path)
    for _, book in ipairs(Books.lastScan()) do
        if book.path == path then return book end
    end
end
local function finished()
    local summary = Streak.localSummary()
    return summary.finished .. " (" .. summary.finished_this_year .. " this year)"
end
local function start(...)
    Kindle.reset()
    settings.lexeme_marked_unread = nil
    imported = {}
    for _, book in ipairs({ ... }) do Kindle.addBook(table.unpack(book)) end -- luacheck: ignore
    Books.scan()
    Streak.forget()
end

-- Counting -------------------------------------------------------------------------------
start(
    { "/books/a.epub", "Alpha", { percent_finished = 0.9, summary = { status = "complete", modified = "2024-05-01" } },
        LONG_AGO },
    { "/books/b.epub", "Beta", { summary = { status = "complete", modified = YEAR .. "-01-02" } } },
    { "/books/c.epub", "Gamma", { summary = { status = "complete" } } },
    { "/books/d.epub", "Delta", { percent_finished = 1, summary = { status = "reading" } }, LONG_AGO },
    { "/books/e.epub", "Epsilon", { percent_finished = 1 } },
    { "/books/f.epub", "Zeta" })
check("books marked read outside the history count, the last page alone doesn't", finished(), "3 (1 this year)")
local dated = {}
for _, book in ipairs(Streak.localBooks()) do
    if book.finished then dated[book.title] = book.finished_at and os.date("%Y-%m-%d", book.finished_at) or "none" end
end
check("in Finished Books with the day marked", dated.Alpha, "2024-05-01")
check("outside the history too", dated.Beta, YEAR .. "-01-02")
check("one with no day has none", dated.Gamma, "none")
check("their settings are read once", Kindle.opened["/books/b.epub"], 1)
Books.scan()
Streak.forget()
Streak.localSummary()
check("not again at the next scan", Kindle.opened["/books/b.epub"], 1)

start(
    { "/books/a.epub", "Alpha", { summary = { status = "complete", modified = "2024-05-01" } }, LONG_AGO },
    { "/books/b.epub", "Beta: A Story", { summary = { status = "complete", modified = "2024-05-01" } } },
    { "/books/Converted/b.epub", "Beta", { summary = { status = "complete" } } })
Kindle.files["/books/Converted"] = { mode = "directory" }
imported = { { key = "x", title = "Beta", authors = "Ann Example", finished_at = os.time() },
    { key = "y", title = "Omega", finished_at = LONG_AGO } }
Books.scan()
Streak.forget()
check("a book in several places counts once, at Amazon's date", finished(), "3 (1 this year)")

start({ "/books/a.epub", "Alpha" })
Kindle.amazon["/books/a.epub"] = { percent = 0.98, read = true }
Books.scan()
Streak.forget()
check("one the Kindle's own reader has as read counts, as the Library shows it", finished(), "1 (0 this year)")

-- A converted copy's title and Amazon's differ, and only the plain title KOReader's statistics have ties them.
start({ "/books/a.epub", "Alpha (Classics - Example", { percent_finished = 0.9,
    summary = { status = "complete", modified = "2024-05-01" } }, LONG_AGO })
imported = { { key = "x", title = "Alpha: On Beginnings", authors = "Ann Example", finished_at = LONG_AGO } }
Kindle.files["/settings/statistics.sqlite3"] = { mode = "file", modification = 1, size = 1 }
statistics = { { "Alpha", "Ann Example", 60 }, { "Beta", "Ann Example", 30 }, { "Alpha: On Beginnings", nil, 5 } }
Streak.forget()
local function finishedList()
    local n = 0
    for _, book in ipairs(Streak.localBooks()) do if book.finished then n = n + 1 end end
    return n
end
check("Home counts one book known by two titles once", finished(), "1 (0 this year)")
check("as Finished Books lists it", finishedList(), 1)
local alpha = Streak.localBooks()[1]
check("with the time read under each", alpha.title .. " " .. alpha.seconds, "Alpha 65")
statistics = { { "Alpha", "Ann Example", 60 }, { "Beta", "Ann Example", 30 },
    { "Alpha: On Beginnings", "Ann Example", 5 }, { "Gamma", "Bo Example", 7 } }
Kindle.files["/settings/statistics.sqlite3"] = { mode = "file", modification = 2, size = 2 }
check("a book read since is there", #Streak.localBooks(), 3)
statistics = {}

-- A converted copy whose title shares only its start with Amazon's: the Amazon id it keeps ties them.
start({ "/books/copy1.epub", "Alpha (Classics)", { lexeme_amazon_import = { cde_key = "B000000001" },
    summary = { status = "complete", modified = "2024-05-01" } } },
    { "/books/copy2.epub", "Beta (Classics)", { identifiers = "urn:asin:B000000002",
        summary = { status = "complete", modified = "2024-05-02" } }, LONG_AGO },
    { "/books/copy3.epub", "Gamma (Classics)", { summary = { status = "complete", modified = "2024-05-03" } } })
imported = { { key = "kindle:B000000001", title = "Alpha: On Beginnings", finished_at = os.time() },
    { key = "kindle:B000000002", title = "Beta: On Seconds", finished_at = os.time() },
    { key = "kindle:B000000003", title = "Gamma: On Thirds", finished_at = os.time() } }
Kindle.files["/settings/statistics.sqlite3"] = { mode = "file", modification = 3, size = 3 }
statistics = { { "Alpha (Classics)", "Ann Example", 60 }, { "Alpha: On Beginnings", "Ann Example", 5 },
    { "Delta", "Ann Example", 7 } }
Books.scan()
Streak.forget()
check("a converted copy and its Amazon book are one by the id, at Amazon's date", finished(), "4 (3 this year)")
check("as Finished Books lists them", finishedList(), 4)
local times = {}
for _, book in ipairs(Streak.localBooks()) do table.insert(times, book.title .. " " .. (book.seconds or 0)) end
table.sort(times)
check("with the time read under both names in one", table.concat(times, ", "),
    "Alpha (Classics) 65, Beta (Classics) 0, Delta 7, Gamma (Classics) 0, Gamma: On Thirds 0")
statistics = {}

-- Marking --------------------------------------------------------------------------------
start({ "/books/new.epub", "Alpha" })
check("a book never opened is new", listed("/books/new.epub").status, "new")
check("nothing finished yet", finished(), "0 (0 this year)")
ReadMark.set(listed("/books/new.epub"), true)
check("marked read, it's read at once", listed("/books/new.epub").status, "complete")
check("on the day it was marked", Kindle.sidecars["/books/new.epub"].summary.modified, TODAY)
check("and counted at once", finished(), "1 (1 this year)")
ReadMark.set(listed("/books/new.epub"), false)
check("marked unread, it's new again", listed("/books/new.epub").status, "new")
check("and counts no more", finished(), "0 (0 this year)")
Books.scan()
check("still new at the next scan", listed("/books/new.epub").status, "new")

start({ "/books/a.epub", "Alpha", { percent_finished = 0.4, summary = { status = "reading",
    modified = "2024-05-01" } }, LONG_AGO })
ReadMark.set(listed("/books/a.epub"), true)
check("a book opened weeks ago is finished the day it's marked, not then",
    Kindle.sidecars["/books/a.epub"].summary.modified, TODAY)
ReadMark.set(listed("/books/a.epub"), false)
check("unread, it's back in progress", listed("/books/a.epub").status, "reading")
check("where it was", listed("/books/a.epub").percent, 0.4)

start({ "/books/a.epub", "Alpha", { percent_finished = 0.4, summary = { status = "abandoned" } }, LONG_AGO })
ReadMark.set(listed("/books/a.epub"), true)
ReadMark.set(listed("/books/a.epub"), false)
check("a book on hold goes back to on hold", listed("/books/a.epub").status, "abandoned")

start({ "/books/a.epub", "Alpha" }, { "/books/b.epub", "Beta" })
Kindle.amazon["/books/a.epub"] = { percent = 0.35, read = false }
Kindle.amazon["/books/b.epub"] = { percent = 0.99, read = true }
Books.scan()
ReadMark.set(listed("/books/a.epub"), true)
ReadMark.set(listed("/books/a.epub"), false)
check("a book read in Amazon's reader is in progress again", listed("/books/a.epub").status, "reading")
check("with the percentage it had there", listed("/books/a.epub").percent, 0.35)
ReadMark.set(listed("/books/b.epub"), false)
check("one marked read there can be marked unread here", listed("/books/b.epub").status, "reading")
check("with its percentage", listed("/books/b.epub").percent, 0.99)

start({ "/books/a.epub", "Alpha", { percent_finished = 0.97 } })
imported = { { key = "x", title = "Alpha", authors = "Ann Example", finished_at = LONG_AGO } }
Streak.forget()
check("a book Amazon's history finished counts", finished(), "1 (0 this year)")
ReadMark.set(listed("/books/a.epub"), false)
check("not once it's marked unread", finished(), "0 (0 this year)")
ReadMark.set(listed("/books/a.epub"), true)
check("and again marked read", finished(), "1 (0 this year)")
ReadMark.set(listed("/books/a.epub"), false)
ReadMark.forget("/books/a.epub")
check("nothing is kept of a deleted book", settings.lexeme_marked_unread == nil)

-- From the end of the open book: its settings are the reader's, saved as it closes.
start({ "/books/a.epub", "Alpha", { percent_finished = 1, partial_md5_checksum = "k",
    summary = { status = "reading", modified = "2024-05-01" } }, LONG_AGO })
local open_settings = require("docsettings"):open("/books/a.epub")
BookList.getBookInfo("/books/a.epub")
local function finishedForLexeme()
    open_settings:flush()
    return (Reading.books())[1].status
end
check("Lexeme still takes the last page as finished", finishedForLexeme(), "finished")
ReadMark.set(Books.forPath("/books/a.epub"), true, open_settings)
check("the open book's settings are marked", open_settings:readSetting("summary").status, "complete")
check("and dated", open_settings:readSetting("summary").modified, TODAY)
check("the library shows it read", listed("/books/a.epub").status, "complete")
ReadMark.set(Books.forPath("/books/a.epub"), false, open_settings)
check("a book marked unread isn't finished at 100% either", finishedForLexeme(), "reading")
check("nor here", finished(), "0 (0 this year)")

-- The daily goal -------------------------------------------------------------------------
check("the goal is 15 minutes until one is chosen", Streak.localSummary().goal_minutes, 15)
Streak.setGoalMinutes(30)
check("then the one chosen, at once", Streak.localSummary().goal_minutes, 30)
settings.lexeme_token, account_goal = "token", 45
Streak.forget()
check("a Lexeme account's goal wins", Streak.localSummary().goal_minutes, 45)
settings.lexeme_token = nil
Streak.forget()
check("until it's disconnected", Streak.localSummary().goal_minutes, 30)

Kindle.finish()
